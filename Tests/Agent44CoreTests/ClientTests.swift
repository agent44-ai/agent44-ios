import Foundation
import XCTest

@testable import Agent44Core

@MainActor
final class ClientTests: XCTestCase {
    func testPingSendsTheDeviceAttributes() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        let client = try await makeClient(transport)
        try await client.ping()
        let body = transport.body(0)
        XCTAssertEqual(transport.paths(), ["POST /v1/identify"])
        XCTAssertNotNil(body["anonymous_id"]?.string)
        XCTAssertNil(body["external_user_id"])
        XCTAssertEqual(body["attributes"]?["app_version"]?.string, "2.0.0")
        XCTAssertEqual(body["attributes"]?["sdk"]?.string, "ios")
    }

    func testTheGreetingLosesItsEmojiAndWaves() async {
        let strings = Agent44Strings()
        XCTAssertEqual(strings.plainGreeting("Hi there 👋"), "Hi there!")
        XCTAssertEqual(strings.plainGreeting("Hello 👋🏽!"), "Hello!")
        XCTAssertEqual(strings.plainGreeting("How are you?"), "How are you?")
        XCTAssertEqual(strings.plainGreeting("👋"), "Hi there!")
        XCTAssertEqual(strings.plainGreeting(""), "Hi there!")
        XCTAssertTrue(Agent44Strings.greetingWaves("Hi there 👋"))
        XCTAssertTrue(Agent44Strings.greetingWaves(""))
        XCTAssertFalse(Agent44Strings.greetingWaves("Welcome to Acme"))
    }

    func testARefusedPublicKeyIsTold() async throws {
        let client = try await makeClient(FakeTransport { _, _ in json(401, ["error": "Missing or invalid public SDK key"]) })
        do {
            _ = try await client.conversations.settings()
            XCTFail()
        } catch let e as Agent44Error {
            XCTAssertTrue(e.isInvalidKey)
        }
        XCTAssertFalse(Agent44Error("This user couldn't be verified", statusCode: 401).isInvalidKey)
    }

    func testIdentifyIsSentAsTheNewUserAndKeptOnlyAfterItWorks() async throws {
        let fail = Locked(true)
        let transport = FakeTransport { _, _ in fail.get() ? json(401, ["error": "This user couldn't be verified", "code": "identity_hash_invalid"]) : HTTPResponse(statusCode: 204) }
        let storage = MemoryStorage()
        let client = try await makeClient(transport, storage: storage)
        let sig = String(repeating: "A", count: 64)
        let user = Agent44User(userId: "u1", email: "a@b.co", signature: sig, attributes: ["plan": "pro"])
        do {
            try await client.identify(user)
            XCTFail()
        } catch let e as Agent44Error {
            XCTAssertTrue(e.isUnauthorized)
            XCTAssertEqual(e.message, "This user couldn't be verified")
        }
        let r = transport.requests[0]
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-User-Id"), "u1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-User-Hash"), sig.lowercased())
        XCTAssertEqual(transport.body(0)["user_hash"]?.string, sig.lowercased())
        XCTAssertEqual(transport.body(0)["attributes"]?["plan"]?.string, "pro")
        let notKept = await client.identity.userId
        XCTAssertNil(notKept)
        fail.set(false)
        try await client.identify(user)
        let kept = await client.identity.userId
        XCTAssertEqual(kept, "u1")
        // Later requests carry the user.
        try await client.setAttributes(["plan": .null])
        let last = transport.requests.last!
        XCTAssertEqual(last.value(forHTTPHeaderField: "X-A44-User-Id"), "u1")
        XCTAssertEqual(transport.body(transport.requests.count - 1)["attributes"], ["plan": nil])
    }

    func testALogoutDuringIdentifyWins() async throws {
        let transport = FakeTransport { request, _ in
            if request.value(forHTTPHeaderField: "X-A44-User-Id") != nil { Thread.sleep(forTimeInterval: 0.2) }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        async let signIn: Void = client.identify(Agent44User(userId: "u1"))
        try await Task.sleep(nanoseconds: 50_000_000)
        try await client.logout()
        try await signIn
        let user = await client.identity.userId
        XCTAssertNil(user)
    }

    func testLocalAndWelcomeMessages() async throws {
        let client = try await makeClient(FakeTransport { _, _ in HTTPResponse(statusCode: 204) })
        client.setWelcomeMessages([.text("Hi 👋"), .picker(PickerContent(id: "t", text: "About?", choices: [PickerChoice(value: "a", label: "A")]))])
        XCTAssertEqual(client.welcomeMessages.map(\.id), ["welcome_0", "welcome_1"])
        let local = client.showMessage(.text("Local"))
        client.updateLocalMessage("welcome_1", content: .picker(PickerContent(id: "t", text: "About?", choices: [PickerChoice(value: "a", label: "A", selected: true)])))
        guard case .picker(let p) = client.welcomeMessages[1].content else { return XCTFail() }
        XCTAssertEqual(p.selected?.value, "a")
        XCTAssertEqual(client.localMessages.map(\.id), [local.id])
        try await client.logout()
        XCTAssertTrue(client.localMessages.isEmpty)
    }

    func testRunWorkflow() async throws {
        let transport = FakeTransport { request, _ in
            request.url!.path.hasSuffix("/missing/run")
                ? json(404, ["error": "Workflow not found"]) : json(200, ["conversation": conversation("c1"), "messages": []])
        }
        let client = try await makeClient(transport)
        let thread = try await client.runWorkflow(" onboarding ")
        XCTAssertEqual(thread.conversation.id, "c1")
        XCTAssertEqual(transport.requests[0].url?.path, "/v1/workflows/onboarding/run")
        do {
            _ = try await client.runWorkflow("missing")
            XCTFail()
        } catch let e as Agent44Error { XCTAssertTrue(e.isNotFound) }
        do {
            _ = try await client.runWorkflow("  ")
            XCTFail()
        } catch { XCTAssertTrue(error is Agent44ArgumentError) }
    }

    func testInAppMessageQuery() async throws {
        let storage = MemoryStorage(["last_app_version": "1.9.0"])
        let transport = FakeTransport { _, _ in json(200, ["prompts": [["id": "p1", "kind": "whats_new"]]]) }
        let client = try await makeClient(transport, storage: storage)
        let messages = try await client.engagement.inAppMessages()
        XCTAssertEqual(messages.map(\.id), ["p1"])
        let query = transport.requests[0].url!.query!
        for part in ["platform=ios", "app_version=2.0.0", "previous_version=1.9.0", "os_version=17.4"] {
            XCTAssertTrue(query.contains(part), part)
        }
        XCTAssertFalse(query.contains("os_api_level"))
    }

    func testStoreLinks() async throws {
        let transport = FakeTransport { request, _ in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return request.url!.query!.contains("country=gb") ? json(200, ["results": []]) : json(200, ["results": [["trackId": 123]]])
        }
        let client = try await makeClient(transport)
        let given = try await StoreLink.resolve(client: client, storeUrl: "https://apps.apple.com/app/id9")
        XCTAssertEqual(given?.absoluteString, "https://apps.apple.com/app/id9")
        let looked = try await StoreLink.resolve(client: client, storeUrl: "itms-apps://bad")
        XCTAssertEqual(looked?.absoluteString, "https://apps.apple.com/app/id123")
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertTrue(transport.requests[0].url!.absoluteString.hasPrefix("https://itunes.apple.com/lookup"))
    }
}

/// Shows nothing; records what it was asked to show.
@MainActor
final class FakePresenter: InAppMessagePresenter {
    var canPresent = true
    var shown: [String] = []
    func present(_ message: InAppMessage, storeLink: URL?, onEvent: @escaping (InAppMessageEvent) -> Void) async {
        shown.append(message.id)
        onEvent(.shown)
        onEvent(.clicked)
    }
}

@MainActor
final class CoordinatorTests: XCTestCase {
    func testShowsTheFirstEligibleMessageOncePerLaunch() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/prompts" {
                return json(200, ["prompts": [["id": "f", "kind": "force_update"], ["id": "a", "kind": "announcement"]]])
            }
            return HTTPResponse(statusCode: 204)
        }
        let storage = MemoryStorage()
        let client = try await Agent44Client.create(
            publicKey: testKey, baseURL: URL(string: "https://api.test")!, storage: storage, transport: transport, device: DeviceContext(appVersion: "1.0"))
        let presenter = FakePresenter()
        let coordinator = InAppMessageCoordinator(client: client, presenter: presenter)
        // No bundle id, no store link: the force update is skipped.
        let shown = await coordinator.check()
        XCTAssertEqual(shown?.id, "a")
        await eventually { presenter.shown == ["a"] }
        let again = await coordinator.check()
        XCTAssertNil(again)
        await eventually { transport.paths().filter { $0.hasPrefix("POST /v1/prompts/a/events") }.count == 2 }
        let seen = await client.identity.readSet("in_app.seen")
        XCTAssertEqual(seen, ["a"])
    }

    func testAHandlerCanTakeAMessageOver() async throws {
        let transport = FakeTransport { _, _ in json(200, ["prompts": [["id": "a", "kind": "announcement"]]]) }
        let client = try await makeClient(transport)
        let presenter = FakePresenter()
        var handled: [String] = []
        let coordinator = InAppMessageCoordinator(client: client, presenter: presenter, handler: { handled.append($0.id); return true })
        _ = await coordinator.check()
        XCTAssertEqual(handled, ["a"])
        XCTAssertTrue(presenter.shown.isEmpty)
    }

    func testRunsAgainWhenItCouldNotShow() async throws {
        let transport = FakeTransport { _, _ in json(200, ["prompts": [["id": "a", "kind": "announcement"]]]) }
        let client = try await makeClient(transport)
        let presenter = FakePresenter()
        presenter.canPresent = false
        let coordinator = InAppMessageCoordinator(client: client, presenter: presenter)
        let none = await coordinator.check()
        XCTAssertNil(none)
        presenter.canPresent = true
        let shown = await coordinator.retryIfIncomplete()
        XCTAssertEqual(shown?.id, "a")
    }
}

@MainActor
final class ConversationControllerTests: XCTestCase {
    func testLoadsPollsAndMergesWithTheOutbox() async throws {
        let transport = FakeTransport { request, n in
            let path = request.url!.path
            if path == "/v1/messenger" { return json(200, ["name": "Acme", "idempotent_sends": true]) }
            if path == "/v1/conversations/c1/messages" {
                return json(200, ["message": message("m3", "user", at: "2026-11-25T10:00:03.000000Z", clientId: "x")])
            }
            if path == "/v1/conversations/c1" {
                let since = request.url!.query?.contains("since") ?? false
                if !since {
                    return json(200, ["conversation": conversation("c1", unread: true), "messages": [message("m1", at: "2026-11-25T10:00:01.000000Z"), message("m2", "agent", at: "2026-11-25T10:00:02.000000Z")]], headers: ["X-A44-Poll-After": "1"])
                }
                return json(200, ["conversation": conversation("c1", typing: ["author": "agent", "name": "Ana"]), "messages": [message("m4", "agent", at: "2026-11-25T10:00:04.000000Z")]], headers: ["X-A44-Poll-After": "60"])
            }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client, conversationId: "c1")
        var received: [String] = []
        let sub = client.events.observe { event in
            if case .messageReceived(_, let m) = event { Task { @MainActor in received.append(m.id) } }
        }
        controller.start()
        XCTAssertTrue(controller.loading)
        await eventually { controller.messages.count == 2 }
        XCTAssertFalse(controller.loading)
        // Marked read: the conversation was unread.
        await eventually { transport.paths().contains("POST /v1/conversations/c1/read") }
        await eventually(5) { controller.messages.map(\.id).contains("m4") }
        XCTAssertEqual(controller.typing?.name, "Ana")
        await eventually { received == ["m4"] }
        controller.send("hello")
        XCTAssertEqual(controller.entries().last?.body, "hello")
        XCTAssertTrue(controller.entries().last?.isOutgoing ?? false)
        await eventually { client.outbox.isEmpty }
        XCTAssertTrue(controller.messages.contains { $0.id == "m3" })
        XCTAssertEqual(controller.entries().filter(\.isOutgoing).count, 0)
        XCTAssertTrue(ConversationController.isOpen("c1"))
        controller.stop()
        XCTAssertFalse(ConversationController.isOpen("c1"))
        sub.cancel()
    }

    func testResumeLatestSendsToTheConversationFound() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/v1/conversations": return json(200, ["conversations": [conversation("closed1", status: "closed"), conversation("open1")]])
            case "/v1/conversations/open1": return json(200, ["conversation": conversation("open1"), "messages": []])
            case "/v1/conversations/open1/messages": return json(200, ["message": message("m9", "user", at: "2026-11-25T10:00:09Z")])
            default: return json(200, ["name": "Acme"])
            }
        }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client, resumeLatest: true)
        controller.start()
        controller.send("written while looking")
        await eventually { controller.id == "open1" }
        await eventually { transport.paths().contains("POST /v1/conversations/open1/messages") }
        controller.stop()
    }

    func testWelcomeMessagesOpenANewChatAndAnAnswerOpensTheConversation() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/conversations", request.httpMethod == "POST" {
                return json(200, ["conversation": conversation("c5"), "messages": [message("m1", "user", at: "2026-11-25T10:00:01Z", body: "A")]])
            }
            return json(200, ["name": "Acme", "conversation": conversation("c5"), "messages": []])
        }
        let client = try await makeClient(transport)
        let picker = PickerContent(id: "topic", text: "About?", choices: [PickerChoice(value: "a", label: "A")])
        client.setWelcomeMessages([.text("Hi"), .picker(picker)])
        let controller = ConversationController(client: client)
        controller.start()
        let entries = controller.entries()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].body, "Hi")
        await controller.choose(entries[1], picker: picker, choice: picker.choices[0])
        XCTAssertEqual(controller.id, "c5")
        let create = transport.requests.firstIndex { $0.httpMethod == "POST" && $0.url!.path == "/v1/conversations" }!
        XCTAssertEqual(transport.body(create)["choice"]?["value"]?.string, "a")
        XCTAssertNil(transport.body(create)["reply_to"])
        guard case .picker(let answered) = client.welcomeMessages[1].content else { return XCTFail() }
        XCTAssertEqual(answered.selected?.value, "a")
        controller.stop()
    }

    nonisolated static let starterSettings: JSONValue = [
        "name": "Acme", "idempotent_sends": true,
        "starter": [
            "workflow": "welcome", "version": 3, "sender": ["name": "Acme", "kind": "workflow"],
            "messages": [
                ["type": "text", "text": "Hi there"],
                ["type": "picker", "id": "q1", "text": "What brings you here?", "style": "quick_replies",
                 "choices": [["value": "billing", "label": "Billing"], ["value": "bug", "label": "A bug"]]],
            ],
        ],
    ]

    func testStarterShowsAsQuickRepliesAndATapOpensTheConversation() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/conversations", request.httpMethod == "POST" {
                var bot = message("m1", "agent", at: "2026-11-25T10:00:01Z", body: "Hi there").object!
                bot["sender_kind"] = "workflow"
                return json(200, ["conversation": conversation("c7"), "messages": [.object(bot), message("m2", "user", at: "2026-11-25T10:00:02Z", clientId: "x", body: "Billing")]])
            }
            if request.url!.path == "/v1/messenger" { return json(200, Self.starterSettings) }
            return json(200, ["conversation": conversation("c7"), "messages": []])
        }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client)
        controller.start()
        await eventually { controller.opening != nil }
        let entries = controller.entries()
        XCTAssertEqual(entries.map(\.body), ["Hi there", "What brings you here?"])
        XCTAssertTrue(entries.allSatisfy { $0.isStarter && !$0.isAiAgent })
        let picker = try XCTUnwrap(controller.quickReplies(entries))
        await controller.choose(entries[1], picker: picker, choice: picker.choices[0])
        await eventually { controller.id == "c7" }
        let create = transport.requests.firstIndex { $0.httpMethod == "POST" && $0.url!.path == "/v1/conversations" }!
        XCTAssertEqual(transport.body(create)["body"]?.string, "Billing")
        XCTAssertEqual(transport.body(create)["starter"]?["workflow"]?.string, "welcome")
        XCTAssertEqual(transport.body(create)["starter"]?["choice"]?.string, "billing")
        XCTAssertNil(controller.opening)
        XCTAssertFalse(controller.entries().contains(where: \.isStarter))
        XCTAssertEqual(controller.messages.first?.senderKind, .workflow)
        controller.stop()
    }

    func testTypingInANewChatCarriesTheStarterWithNoChoice() async throws {
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/conversations", request.httpMethod == "POST" {
                return json(200, ["conversation": conversation("c8"), "messages": [message("m1", "user", at: "2026-11-25T10:00:01Z", body: "billing please")]])
            }
            if request.url!.path == "/v1/messenger" { return json(200, Self.starterSettings) }
            return json(200, ["conversation": conversation("c8"), "messages": []])
        }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client)
        controller.start()
        await eventually { controller.opening != nil }
        controller.send("billing please")
        await eventually { controller.id == "c8" }
        let create = transport.requests.firstIndex { $0.httpMethod == "POST" && $0.url!.path == "/v1/conversations" }!
        XCTAssertEqual(transport.body(create)["starter"]?["version"]?.int, 3)
        XCTAssertEqual(transport.body(create)["starter"]?["choice"], .null)
        controller.stop()
    }

    func testAQuickReplyQuestionTheAppShowedKeepsItsText() async throws {
        let transport = FakeTransport { _, _ in json(200, ["name": "Acme"]) }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client)
        _ = client.showMessage(.picker(PickerContent(id: "q", text: "What is it about?", choices: [PickerChoice(value: "bug", label: "A bug")], style: .quickReplies)))
        let entries = controller.entries()
        XCTAssertEqual(entries.last?.body, "What is it about?")
        XCTAssertNotNil(controller.quickReplies(entries))
    }

    func testQuickRepliesOnlyForTheNewestUnansweredQuestion() async throws {
        var question = message("m1", "agent", at: "2026-11-25T10:00:01Z", body: "Pick one\n• A").object!
        question["sender_kind"] = "workflow"
        question["content"] = ["type": "picker", "id": "q", "text": "Pick one", "style": "quick_replies", "choices": [["value": "a", "label": "A"]]]
        let q = question
        let transport = FakeTransport { request, _ in
            if request.url!.path == "/v1/conversations/c9" { return json(200, ["conversation": conversation("c9"), "messages": [.object(q)]]) }
            return json(200, ["name": "Acme"])
        }
        let client = try await makeClient(transport)
        let controller = ConversationController(client: client, conversationId: "c9")
        controller.start()
        await eventually { !controller.messages.isEmpty }
        let entries = controller.entries()
        XCTAssertEqual(entries.last?.body, "Pick one")
        XCTAssertNotNil(controller.quickReplies(entries))
        controller.send("A")
        XCTAssertNil(controller.quickReplies(controller.entries()))
        controller.stop()
    }
}
