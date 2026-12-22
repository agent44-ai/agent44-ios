import Foundation
import XCTest

@testable import Agent44Core

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private func expired() -> HTTPResponse {
    json(401, ["error": "This user couldn't be verified", "code": "identity_token_expired"])
}

private func card(status: String = "waiting", expiresIn: TimeInterval = 600) -> JSONValue {
    [
        "type": "confirm", "title": "Cancel my subscription", "body": "Plan: Pro", "confirm_label": "Confirm", "cancel_label": "Cancel",
        "expires_at": .string(ISODate.format(Date().addingTimeInterval(expiresIn))), "status": .string(status),
    ]
}

private func agentMessage(_ id: String, content: JSONValue) -> JSONValue {
    ["id": .string(id), "author": "agent", "body": "x", "created_at": "2026-11-25T10:00:02.000000Z", "content": content]
}

private func path(_ r: URLRequest) -> String { "\(r.httpMethod ?? "GET") \(r.url!.path)" }

@MainActor
final class SignInTokenTests: XCTestCase {
    func testIdentifySendsTheTokenKeepsItAndEveryRequestCarriesIt() async throws {
        let transport = FakeTransport { r, _ in
            path(r) == "GET /v1/conversations" ? json(200, ["conversations": []]) : HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        try await client.identify(Agent44User(userId: "u1", token: " eyJ.a.b "))
        let identify = transport.requests.lastIndex { path($0) == "POST /v1/identify" }!
        XCTAssertEqual(transport.body(identify)["user_token"], "eyJ.a.b")
        XCTAssertEqual(transport.requests[identify].value(forHTTPHeaderField: "X-A44-User-Token"), "eyJ.a.b")
        let stored = await client.identity.userToken
        XCTAssertEqual(stored, "eyJ.a.b")

        _ = try await client.conversations.list()
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-A44-User-Token"), "eyJ.a.b")

        try await client.updateUserToken("eyJ.c.d")
        _ = try await client.conversations.list()
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-A44-User-Token"), "eyJ.c.d")
    }

    func testAnonymousRequestsNeverCarryATokenAndLogoutForgetsIt() async throws {
        let storage = MemoryStorage()
        let transport = FakeTransport { r, _ in
            path(r) == "GET /v1/conversations" ? json(200, ["conversations": []]) : HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport, storage: storage)
        try await client.updateUserToken("eyJ.a.b")
        var token = await client.identity.userToken
        XCTAssertNil(token, "nobody is signed in")
        try await client.identify(Agent44User(userId: "u1", token: "eyJ.a.b"))
        let kept = await storage.values["user_token"]
        XCTAssertEqual(kept, "eyJ.a.b")
        try await client.logout()
        token = await client.identity.userToken
        XCTAssertNil(token)
        _ = try await client.conversations.list()
        XCTAssertNil(transport.requests.last?.value(forHTTPHeaderField: "X-A44-User-Token"))
    }

    func testAnExpiredTokenAsksTheAppOnceThenSendsTheRequestAgain() async throws {
        let transport = FakeTransport { r, _ in
            if path(r) == "POST /v1/conversations/c1/messages" {
                return r.value(forHTTPHeaderField: "X-A44-User-Token") == "fresh"
                    ? json(200, ["message": message("m1", "user", at: "2026-11-25T10:00:01.000000Z")]) : expired()
            }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        try await client.identify(Agent44User(userId: "u1", token: "old"))
        let asked = Locked(0)
        client.onTokenExpired = {
            asked.set(asked.get() + 1)
            return "fresh"
        }
        let sent = try await client.conversations.send("c1", body: "Hi", clientId: "id-1")
        XCTAssertEqual(sent.id, "m1")
        XCTAssertEqual(asked.get(), 1)
        let sends = transport.requests.indices.filter { path(transport.requests[$0]) == "POST /v1/conversations/c1/messages" }
        XCTAssertEqual(sends.count, 2)
        XCTAssertEqual(sends.map { transport.body($0)["client_id"] }, ["id-1", "id-1"], "the same message")
        let stored = await client.identity.userToken
        XCTAssertEqual(stored, "fresh")
    }

    func testTheLaunchPingRecoversFromAnExpiredStoredToken() async throws {
        // The server reads identify's body before the header, so a stale token left in the body
        // would refuse the retry too.
        let signedIn = Locked(false)
        let transport = FakeTransport { r, _ in
            guard path(r) == "POST /v1/identify" else { return HTTPResponse(statusCode: 204) }
            if !signedIn.get() {
                signedIn.set(true)
                return HTTPResponse(statusCode: 204)
            }
            var token = r.value(forHTTPHeaderField: "X-A44-User-Token")
            if case .string(let inBody)? = JSONCoding.decode(r.httpBody ?? Data())?.object?["user_token"] { token = inBody }
            return token == "fresh" ? HTTPResponse(statusCode: 204) : expired()
        }
        let client = try await makeClient(transport)
        try await client.identify(Agent44User(userId: "u1", token: "old"))
        let asked = Locked(0)
        client.onTokenExpired = {
            asked.set(asked.get() + 1)
            return "fresh"
        }
        try await client.ping()
        XCTAssertEqual(asked.get(), 1)
        let pings = Array(transport.requests.indices.filter { path(transport.requests[$0]) == "POST /v1/identify" }.dropFirst())
        XCTAssertEqual(pings.count, 2)
        for i in pings { XCTAssertNil(transport.body(i)["user_token"], "the stored token travels in the header only") }
        XCTAssertEqual(transport.requests[pings.last!].value(forHTTPHeaderField: "X-A44-User-Token"), "fresh")
    }

    func testConcurrentRefusalsShareOneRefreshAndASecondRefusalIsFinal() async throws {
        let transport = FakeTransport { r, _ in path(r) == "GET /v1/conversations" ? expired() : HTTPResponse(statusCode: 204) }
        let client = try await makeClient(transport)
        try await client.identify(Agent44User(userId: "u1", token: "old"))
        let asked = Locked(0)
        client.onTokenExpired = {
            asked.set(asked.get() + 1)
            try? await Task.sleep(nanoseconds: 20_000_000)
            return "still-expired"
        }
        let api = client.conversations
        async let a: Error? = { do { _ = try await api.list(); return nil } catch { return error } }()
        async let b: Error? = { do { _ = try await api.list(); return nil } catch { return error } }()
        let results = await [a, b]
        XCTAssertEqual(asked.get(), 1)
        for r in results { XCTAssertTrue((r as? Agent44Error)?.isTokenExpired == true) }
        XCTAssertEqual(transport.requests.filter { path($0) == "GET /v1/conversations" }.count, 4, "each request once more, never a third time")
    }

    func testNoCallbackANilTokenOrAThrowingCallbackLeavesTheRequestRefused() async throws {
        let transport = FakeTransport { r, _ in path(r) == "GET /v1/conversations" ? expired() : HTTPResponse(statusCode: 204) }
        let client = try await makeClient(transport)
        try await client.identify(Agent44User(userId: "u1", token: "old"))
        do {
            _ = try await client.conversations.list()
            XCTFail("should throw")
        } catch {}
        client.onTokenExpired = { nil }
        do {
            _ = try await client.conversations.list()
            XCTFail("should throw")
        } catch {}
        client.onTokenExpired = { throw URLError(.userAuthenticationRequired) }
        do {
            _ = try await client.conversations.list()
            XCTFail("should throw")
        } catch {}
        XCTAssertEqual(transport.requests.filter { path($0) == "GET /v1/conversations" }.count, 3)
        let stored = await client.identity.userToken
        XCTAssertEqual(stored, "old")
    }
}

@MainActor
final class ConfirmCardTests: XCTestCase {
    func testParseUnknownStatusesReadAsExpiredAndMalformedCardsHide() async throws {
        guard case .confirm(let c)? = MessageContent.from(card().object!) else { return XCTFail("not a card") }
        XCTAssertEqual(c.title, "Cancel my subscription")
        XCTAssertTrue(c.isOpen())
        guard case .confirm(let odd)? = MessageContent.from(card(status: "exploded").object!) else { return XCTFail("not a card") }
        XCTAssertEqual(odd.status, .expired)
        guard case .confirm(let late)? = MessageContent.from(card(expiresIn: -60).object!) else { return XCTFail("not a card") }
        XCTAssertFalse(late.isOpen())
        XCTAssertNil(MessageContent.from(["type": "confirm"]))
        guard case .confirm(let again)? = MessageContent.from(MessageContent.confirm(c).toJSON().object!) else { return XCTFail("round trip") }
        XCTAssertEqual(again.status, .waiting)
    }

    func testMessagesDeclareTheCapabilityOnlyWhenItIsSet() async throws {
        let transport = FakeTransport { _, _ in json(200, ["message": message("m1", "user", at: "2026-11-25T10:00:01.000000Z")]) }
        let client = try await makeClient(transport)
        _ = try await client.conversations.send("c1", body: "Hi")
        XCTAssertNil(transport.body(transport.requests.count - 1)["capabilities"])
        client.conversations.capabilities = ["confirm_card"]
        _ = try await client.conversations.send("c1", body: "Hi")
        XCTAssertEqual(transport.body(transport.requests.count - 1)["capabilities"], ["confirm_card"])
    }

    func testConfirmPostsTheDecisionAndA409HandsBackTheCard() async throws {
        let transport = FakeTransport { r, _ in
            let body = JSONCoding.decode(r.httpBody ?? Data())?.object ?? [:]
            if body["decision"] == "confirm" { return json(200, ["message": agentMessage("m2", content: card(status: "confirmed"))]) }
            return json(409, ["error": "This request expired.", "message": agentMessage("m2", content: card(status: "expired"))])
        }
        let client = try await makeClient(transport)
        let done = try await client.conversations.confirm("c1", messageId: "m2", confirm: true)
        guard case .confirm(let c)? = done.content else { return XCTFail("not a card") }
        XCTAssertEqual(c.status, .confirmed)
        XCTAssertEqual(transport.requests.last.map(path), "POST /v1/conversations/c1/messages/m2/confirm")
        do {
            _ = try await client.conversations.confirm("c1", messageId: "m2", confirm: false)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual((error as? Agent44Error)?.statusCode, 409)
            guard case .confirm(let now)? = ConversationsAPI.confirmRefusal(error)?.content else { return XCTFail("no card") }
            XCTAssertEqual(now.status, .expired)
        }
        XCTAssertEqual(transport.body(transport.requests.count - 1)["decision"], "cancel")
        XCTAssertNil(ConversationsAPI.confirmRefusal(Agent44Error("x", statusCode: 404)))
    }

    func testTheChatHidesTheCardsBodyAndConfirmUpdatesIt() async throws {
        let transport = FakeTransport { r, _ in
            switch path(r) {
            case "GET /v1/conversations/c1":
                return json(200, ["conversation": conversation("c1"), "messages": [agentMessage("m2", content: card())]])
            case "POST /v1/conversations/c1/messages/m2/confirm":
                return json(200, ["message": agentMessage("m2", content: card(status: "confirmed"))])
            default: return HTTPResponse(statusCode: 204)
            }
        }
        let client = try await makeClient(transport)
        let chat = ConversationController(client: client, conversationId: "c1")
        chat.start()
        await eventually { chat.entries().contains { $0.id == "m2" } }
        let entry = chat.entries().first { $0.id == "m2" }!
        XCTAssertEqual(entry.body, "")
        guard case .confirm(let c)? = entry.content else { return XCTFail("not a card") }
        await chat.confirm(entry, card: c, confirm: true)
        guard case .confirm(let after)? = chat.entries().first(where: { $0.id == "m2" })?.content else { return XCTFail("not a card") }
        XCTAssertEqual(after.status, .confirmed)
        XCTAssertNil(chat.busyEntry)
        XCTAssertEqual(transport.requests.filter { path($0) == "POST /v1/conversations/c1/messages/m2/confirm" }.count, 1)
        chat.stop()
    }
}
