import Foundation
import XCTest

@testable import Agent44Core

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@MainActor
final class EngagementGapsTests: XCTestCase {
    func testCapabilitiesGoSortedAndPushOnlyOnceGranted() async throws {
        let transport = FakeTransport { _, _ in json(200, ["prompts": []]) }
        let client = try await makeClient(transport)
        _ = try await client.engagement.inAppMessages()
        let plain = transport.requests[0].url!.query!
        XCTAssertFalse(plain.contains("caps="), "a headless client declares nothing by itself")
        XCTAssertFalse(plain.contains("push="))

        client.engagement.capabilities = ["triggers", "survey", "deep_link"]
        client.engagement.pushGranted = true
        _ = try await client.engagement.inAppMessages()
        let query = transport.requests[1].url!.query!.removingPercentEncoding!
        XCTAssertTrue(query.contains("caps=deep_link,survey,triggers"), query)
        XCTAssertTrue(query.contains("push=granted"), query)
    }

    func testASurveyAnswerCarriesWhatWasGiven() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        let client = try await makeClient(transport)
        try await client.engagement.respondToSurvey("p1", score: 9, comment: "  Love it ")
        XCTAssertEqual(transport.paths(), ["POST /v1/prompts/p1/response"])
        XCTAssertEqual(transport.body(0), ["score": 9, "comment": "Love it", "app_version": "2.0.0"])
        try await client.engagement.respondToSurvey("p1", choice: 0)
        XCTAssertEqual(transport.body(1), ["choice": 0, "app_version": "2.0.0"])
        do {
            try await client.engagement.respondToSurvey("p1", comment: "  ")
            XCTFail("an empty answer is refused")
        } catch is Agent44ArgumentError {
        }
        XCTAssertEqual(transport.requests.count, 2, "nothing is sent without an answer")
    }

    func testADeviceRegistersWithItsTimeZone() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        var devices = DevicesAPI(http: makeHTTP(transport), device: { DeviceContext(appVersion: "1.0") })
        devices.timeZone = { TimeZone(identifier: "Australia/Sydney")! }
        try await devices.register("abc123", environment: "production")
        let body = transport.body(0)
        XCTAssertEqual(body["timezone"], "Australia/Sydney")
        let offset = body["utc_offset_minutes"]?.int
        XCTAssertTrue(offset == 600 || offset == 660, "\(String(describing: offset))")

        devices.timeZone = { TimeZone(secondsFromGMT: -5 * 3600)! }
        try await devices.register("abc123", environment: nil)
        XCTAssertNil(transport.body(1)["timezone"], "a fixed offset has no IANA name")
        XCTAssertEqual(transport.body(1)["utc_offset_minutes"], -300)
    }

    func testParsesASurveyItsTriggerAndTheNewActions() async {
        let survey = InAppMessage.from(
            [
                "id": "p1", "kind": "survey", "trigger": ["event": "Order_Placed"],
                "survey": ["kind": "rating", "options": [], "comment": true, "store_threshold": 4],
            ], media: .none)
        XCTAssertEqual(survey?.kind, .survey)
        XCTAssertEqual(survey?.triggerEvent, "Order_Placed")
        XCTAssertEqual(survey?.survey, InAppSurvey(kind: .rating, comment: true, storeThreshold: 4))
        XCTAssertEqual(survey?.survey?.scoreRange, 1...5)

        let deep = InAppMessage.from(["id": "p", "kind": "announcement", "primary": ["label": "Go", "action": "deep_link", "url": "myapp://x"]], media: .none)
        XCTAssertEqual(deep?.primary.action, .deepLink)
        let push = InAppMessage.from(["id": "p", "kind": "announcement", "primary": ["label": "Go", "action": "request_push"]], media: .none)
        XCTAssertEqual(push?.primary.action, .requestPush)
        let chat = InAppMessage.from(["id": "p", "kind": "announcement", "primary": ["label": "Chat", "action": "open_chat"]], media: .none)
        XCTAssertEqual(chat?.primary.action, .openChat)
        XCTAssertNil(push?.triggerEvent)
    }

    func testASurveyThisVersionCannotAskIsSkipped() async {
        XCTAssertNil(InAppMessage.from(["id": "p", "kind": "survey"], media: .none))
        XCTAssertNil(InAppMessage.from(["id": "p", "kind": "survey", "survey": ["kind": "matrix"]], media: .none))
        XCTAssertNil(InAppMessage.from(["id": "p", "kind": "survey", "survey": ["kind": "choice", "options": []]], media: .none))
        // A threshold only means something for stars.
        XCTAssertNil(InAppMessage.from(["id": "p", "kind": "survey", "survey": ["kind": "nps", "store_threshold": 5]], media: .none)?.survey?.storeThreshold)
    }

    func testTheAppStoreOpensOnItsReviewForm() async {
        XCTAssertEqual(StoreLink.reviewLink(URL(string: "https://apps.apple.com/app/id1")!).absoluteString, "https://apps.apple.com/app/id1?action=write-review")
        XCTAssertEqual(
            StoreLink.reviewLink(URL(string: "https://apps.apple.com/app/id1?mt=8")!).absoluteString, "https://apps.apple.com/app/id1?mt=8&action=write-review")
        let play = URL(string: "https://play.google.com/store/apps/details?id=a.b")!
        XCTAssertEqual(StoreLink.reviewLink(play), play)
    }

    func testACampaignImageMustBeHttps() async {
        XCTAssertEqual(Agent44PushPayload.imageURL(["a44_image": "https://cdn.test/a.png"])?.absoluteString, "https://cdn.test/a.png")
        XCTAssertNil(Agent44PushPayload.imageURL(["a44_image": "http://cdn.test/a.png"]))
        XCTAssertNil(Agent44PushPayload.imageURL(["a44_image": "file:///etc/passwd"]))
        XCTAssertNil(Agent44PushPayload.imageURL([:]))
    }

    func testATriggeredMessageWaitsForItsEventAndShowsOnce() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/prompts" {
                return json(200, ["prompts": [["id": "t", "kind": "announcement", "trigger": ["event": "Order_Placed"]], ["id": "n", "kind": "announcement"]]])
            }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        let presenter = FakePresenter()
        let coordinator = InAppMessageCoordinator(client: client, presenter: presenter)
        let launch = await coordinator.check()
        XCTAssertEqual(launch?.id, "n", "the triggered one isn't for launch")
        await eventually { presenter.shown == ["n"] }

        let other = await coordinator.onEvent("something_else")
        XCTAssertNil(other)
        // The event shows its message, whatever the case: straight away once the launch
        // message is gone, or as soon as it closes if it's still up.
        _ = await coordinator.onEvent(" order_placed ")
        await eventually { presenter.shown == ["n", "t"] }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let again = await coordinator.onEvent("order_placed")
        XCTAssertNil(again, "once per launch")
        XCTAssertEqual(transport.paths().filter { $0 == "GET /v1/prompts" }.count, 1, "an event asks the server nothing")
    }

    func testASurveysClickIsNotTrackedTwice() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/prompts" { return json(200, ["prompts": [["id": "s", "kind": "survey", "survey": ["kind": "nps"]]]]) }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        let presenter = FakePresenter()
        let coordinator = InAppMessageCoordinator(client: client, presenter: presenter)
        _ = await coordinator.check()
        await eventually { await client.identity.readSet("in_app.clicked") == ["s"] }
        XCTAssertEqual(transport.paths().filter { $0 == "POST /v1/prompts/s/events" }.count, 1, "shown only: the server counts the answer as the click")
    }
}
