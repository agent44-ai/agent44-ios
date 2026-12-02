import Foundation
import XCTest
@testable import Agent44Core
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Keeps a message on screen until close().
@MainActor
final class HoldingPresenter: InAppMessagePresenter {
    var canPresent = true
    var shown: [String] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func present(_ message: InAppMessage, storeLink: URL?, onEvent: @escaping (InAppMessageEvent) -> Void) async {
        shown.append(message.id)
        onEvent(.shown)
        await withCheckedContinuation { waiters.append($0) }
        onEvent(.dismissed)
    }
    func close() {
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// An event tracked early in a session must still show its message (found in the Lingoroo
/// app: a survey triggered by `checkout_done` was lost in both of these cases).
@MainActor
final class TriggerRaceTests: XCTestCase {
    static let survey: JSONValue = ["id": "s", "kind": "survey", "trigger": ["event": "checkout_done"], "survey": ["kind": "rating"]]
    static let launch: JSONValue = ["id": "n", "kind": "announcement"]

    func slowTransport() -> FakeTransport {
        FakeTransport { request, _ in
            if request.url!.path == "/v1/prompts" {
                Thread.sleep(forTimeInterval: 0.3)  // slow network (runs off the main actor)
                return json(200, ["prompts": [Self.survey]])
            }
            return HTTPResponse(statusCode: 204)
        }
    }

    func bothTransport() -> FakeTransport {
        FakeTransport { request, _ in
            if request.url!.path == "/v1/prompts" { return json(200, ["prompts": [Self.survey, Self.launch]]) }
            return HTTPResponse(statusCode: 204)
        }
    }

    func testAnEventDuringTheLaunchFetchShowsItsMessageWhenTheFetchLands() async throws {
        let transport = slowTransport()
        let presenter = HoldingPresenter()
        let coordinator = InAppMessageCoordinator(client: try await makeClient(transport), presenter: presenter)
        let checking = Task { await coordinator.check() }
        await eventually { transport.paths().contains("GET /v1/prompts") }
        _ = await coordinator.onEvent("checkout_done")  // fetch still in flight
        _ = await checking.value
        await eventually(1.5) { presenter.shown == ["s"] }
    }

    func testAnEventWhileALaunchMessageIsUpShowsItsMessageAfterItCloses() async throws {
        let presenter = HoldingPresenter()
        let coordinator = InAppMessageCoordinator(client: try await makeClient(bothTransport()), presenter: presenter)
        let launch = await coordinator.check()
        XCTAssertEqual(launch?.id, "n")
        await eventually { presenter.shown == ["n"] }
        _ = await coordinator.onEvent("checkout_done")  // launch message still up
        XCTAssertEqual(presenter.shown, ["n"], "it doesn't cover the launch message")
        presenter.close()
        await eventually(1.5) { presenter.shown == ["n", "s"] }
    }

    func testAnEventAfterTheFetchLandsShowsItsMessage() async throws {
        let presenter = HoldingPresenter()
        let coordinator = InAppMessageCoordinator(client: try await makeClient(slowTransport()), presenter: presenter)
        _ = await coordinator.check()
        let shown = await coordinator.onEvent("checkout_done")
        XCTAssertEqual(shown?.id, "s")
        await eventually { presenter.shown == ["s"] }
    }

    func testAnEventThatWaitedLongerThanAMinuteIsForgotten() async throws {
        let presenter = HoldingPresenter()
        let coordinator = InAppMessageCoordinator(client: try await makeClient(slowTransport()), presenter: presenter)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        coordinator.now = { clock }
        _ = await coordinator.onEvent("checkout_done")  // nothing fetched yet
        clock = clock.addingTimeInterval(InAppMessageCoordinator.pendingEventAge + 1)
        let checked = await coordinator.check()
        XCTAssertNil(checked)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(presenter.shown, [])
    }
}
