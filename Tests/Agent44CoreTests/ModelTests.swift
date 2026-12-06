import Foundation
import XCTest

@testable import Agent44Core

final class ModelTests: XCTestCase {
    /// The app's welcome and `showMessage` messages speak for the team: never labelled "AI".
    func testTheAppsOwnMessagesAreNotFromTheAIAgent() {
        let welcome = LocalMessage(id: "welcome_0", content: .text("Welcome! How can we help?"), createdAt: Date())
        let entry = ChatEntry.from(welcome, name: "Acme", avatarUrl: nil)
        XCTAssertEqual(entry.author, .agent)
        XCTAssertFalse(entry.isAiAgent)
    }

    func testDocFixtureKeepsEveryNode() throws {
        let doc = Doc.from(JSONCoding.decode(try fixture("every_node")))
        let types = doc.content.map(\.type)
        XCTAssertEqual(
            types,
            ["heading", "paragraph", "paragraph", "heading", "orderedList", "blockquote", "codeBlock", "horizontalRule", "image", "callout", "embed", "table", "futureNode"])
        XCTAssertEqual(doc.content[0].intAttr("level"), 2)
        let marks = doc.content[1].content.flatMap(\.marks).map(\.type)
        XCTAssertEqual(Set(marks), ["bold", "italic", "underline", "strike", "code", "link"])
        XCTAssertEqual(doc.content[4].intAttr("start"), 3)
        XCTAssertEqual(doc.content[8].attr("src"), "/media/help/c1/f1")
        XCTAssertEqual(doc.firstImageSrc, "/media/help/c1/f1")
        XCTAssertTrue(doc.plainText.contains("From a newer server"))
        XCTAssertTrue(doc.content[1].plainText.contains("\n"))
    }

    func testMediaResolver() {
        let media = MediaResolver(base: "https://acme.agent44.ai/help-center/media/", prefix: "/media/help/c1/")
        XCTAssertEqual(media.resolve("/media/help/c1/f1"), "https://acme.agent44.ai/help-center/media/f1")
        XCTAssertEqual(media.resolve("/media/help/c1/f1", width: 300, scale: 3), "https://acme.agent44.ai/help-center/media/f1?w=1024")
        XCTAssertEqual(media.resolve("https://other.com/a.png", width: 300), "https://other.com/a.png")
        XCTAssertNil(media.resolve("/somewhere/else"))
    }

    func testMessageAndContent() throws {
        let json: JSONValue = [
            "id": "m1", "author": "agent", "author_name": "Ana", "body": "See [1]", "created_at": "2026-11-25T10:00:00.123456+00:00",
            "client_id": "ABC", "sources": [["n": 1, "title": "Refunds", "url": "https://x.com/a"]],
            "attachments": [["id": "a1", "name": "p.png", "type": "image/png", "size": 10, "url": "https://x.com/p"], ["id": "broken"]],
            "content": ["type": "picker", "id": "topic", "text": "What?", "choices": [["value": "b", "label": "Billing", "icon": "💳"], ["label": "no value"]]],
        ]
        let m = try XCTUnwrap(Message.from(json.object!))
        XCTAssertEqual(m.author, .agent)
        XCTAssertEqual(m.clientId, "abc")
        XCTAssertEqual(m.createdAtRaw, "2026-11-25T10:00:00.123456+00:00")
        XCTAssertEqual(m.attachments.count, 1)
        XCTAssertTrue(m.attachments[0].isImage)
        XCTAssertEqual(m.sources.first?.title, "Refunds")
        guard case .picker(let picker) = m.content else { return XCTFail() }
        XCTAssertEqual(picker.choices.count, 1)
        XCTAssertEqual(picker.choosing("b").selected?.label, "Billing")
        XCTAssertNil(Message.from(["id": "x", "author": "robot", "created_at": "2026-11-25T10:00:00Z"]))
        XCTAssertNil(MessageContent.from(["type": "hologram"]))
        let field = MessageContent.field(FieldContent(id: "email", text: "Your email?", explain: "you@example.com"))
        XCTAssertEqual(MessageContent.from(field.toJSON().object!), field)
    }

    func testConversationTyping() {
        let c = Conversation.from(conversation("c1", typing: ["author": "agent", "name": " Ana "]).object!)!
        XCTAssertEqual(c.typing, ConversationTyping(author: .agent, name: "Ana"))
        XCTAssertNil(Conversation.from(conversation("c1", typing: ["author": "agent", "name": "  "]).object!)!.typing)
        XCTAssertEqual(Conversation.from(conversation("c1", typing: ["author": "bot", "name": "B"]).object!)!.typing?.author, .teammate)
    }

    func testMessengerSettings() {
        let s = MessengerSettings.from([
            "name": "Acme", "brand_color": "#ff0000", "idempotent_sends": true, "ai_agent": ["name": "Ana"],
            "team": ["online": true, "reply_time": "minutes", "expected_reply": "Usually replies in a few minutes",
                     "avatars": [["name": "A"], ["name": "B"], ["name": "C"], ["name": "D"]]],
            "messenger": ["greeting": "Hi", "intro": "We usually reply within a few hours.", "position": "left"],
            "help_center": ["name": "Help", "url": "https://h", "ai_answers": true],
        ])
        XCTAssertTrue(s.idempotentSends)
        XCTAssertEqual(s.team.count, 3)
        XCTAssertEqual(s.position, .left)
        XCTAssertEqual(s.replyTime, .minutes)
        XCTAssertEqual(s.aiAgentName, "Ana")
        XCTAssertEqual(s.helpCenter?.searchPlaceholder, "Search for help")
        XCTAssertTrue(s.introMentionsReplyTime)
        XCTAssertFalse(MessengerSettings(name: "x", intro: "Ask us anything").introMentionsReplyTime)
        XCTAssertTrue(s.showUpdates, "true when the server doesn't say")
        XCTAssertFalse(MessengerSettings.from(["name": "x", "messenger": ["show_updates": false]]).showUpdates)
    }

    func testInAppMessages() {
        let media = MediaResolver.none
        let force = InAppMessage.from(["id": "f", "kind": "force_update", "primary": ["label": "Update", "action": "open_store"]], media: media)!
        XCTAssertFalse(force.dismissible)
        XCTAssertEqual(force.primary.action, .openStore)
        XCTAssertEqual(force.style, .modal)
        let banner = InAppMessage.from(["id": "b", "kind": "announcement", "style": "banner", "frequency": "until_clicked", "secondary": [:]], media: media)!
        XCTAssertTrue(banner.dismissible)
        XCTAssertEqual(banner.frequency, .untilClicked)
        XCTAssertEqual(banner.secondary?.label, "Not now")
        XCTAssertNil(InAppMessage.from(["id": "x", "kind": "survey"], media: media))
        let whatsNew = InAppMessage.from(["id": "w", "kind": "whats_new", "entry": ["id": "e1", "title": "2.0", "labels": ["new"], "doc": ["type": "doc", "content": []]]], media: media)!
        XCTAssertEqual(whatsNew.entry?.labels, ["new"])
    }

    func testEligibility() {
        func m(_ id: String, _ kind: String, _ freq: String) -> InAppMessage {
            InAppMessage.from(["id": .string(id), "kind": .string(kind), "frequency": .string(freq)], media: .none)!
        }
        let list = [m("f", "force_update", "once"), m("o", "announcement", "once"), m("u", "announcement", "until_clicked"), m("e", "announcement", "every_launch")]
        let eligible = InAppMessageCoordinator.eligible(list, seen: ["f", "o", "u", "e"], clicked: ["e"])
        XCTAssertEqual(eligible.map(\.id), ["f", "u", "e"])
        XCTAssertEqual(InAppMessageCoordinator.eligible(list, seen: ["u"], clicked: ["u"]).map(\.id), ["f", "o", "e"])
    }

    func testArticleIds() {
        XCTAssertEqual(publicArticleId("https://acme.agent44.ai/help-center/articles/abc123def4-refunds"), "abc123def4")
        XCTAssertEqual(publicArticleId("/help-center/articles/abc123def4?x=1"), "abc123def4")
        XCTAssertNil(publicArticleId("/help-center/articles/short"))
        let hosts: Set<String> = ["help.acme.com"]
        XCTAssertEqual(articleId(in: URL(string: "https://help.acme.com/articles/abc123def4-x"), hosts: hosts), "abc123def4")
        XCTAssertEqual(articleId(in: URL(string: "https://help.acme.com/help-center/articles/abc123def4"), hosts: hosts), "abc123def4")
        XCTAssertNil(articleId(in: URL(string: "https://evil.com/help-center/articles/abc123def4"), hosts: hosts))
        XCTAssertNil(articleId(in: URL(string: "https://help.acme.com/blog/articles/abc123def4"), hosts: hosts))
    }

    func testPushPayload() {
        let data: [AnyHashable: Any] = ["a44_type": "reply", "a44_conversation_id": "c1", "aps": ["alert": "x"]]
        XCTAssertEqual(Agent44PushPayload.type(data), .reply)
        XCTAssertEqual(Agent44PushPayload.conversationId(data), "c1")
        XCTAssertEqual(Agent44PushPayload.strings(data), ["a44_type": "reply", "a44_conversation_id": "c1"])
        XCTAssertNil(Agent44PushPayload.type(["a44_type": "other"]))
        XCTAssertEqual(Agent44PushPayload.hex(Data([0xAB, 0x01])), "ab01")
        XCTAssertEqual(Agent44PushPayload.normalize(" ABCD "), "abcd")
    }
}

final class AskTests: XCTestCase {
    func testParsesTheStreamSkippingUnknownLines() async throws {
        let transport = FakeTransport { _, _ in json(200, [:]) }
        transport.streams["/v1/help/ask"] = (200, [
            "{\"status\":\"thinking\"}\n{\"sources\":[{\"n\":1,\"title\":\"Refunds\",\"href\":\"https://a.agent44.ai/help-center/articles/abc123def4-r\"}]}\n",
            "{\"delta\":\"You can \"}\n{\"del", "ta\":\"get one [1].\"}\nnot json\n",
            "{\"done\":true,\"answered\":true,\"answerId\":\"a1\"}\n",
        ])
        let store = IdentityStore(storage: MemoryStorage())
        try await store.load()
        let help = HelpAPI(http: makeHTTP(transport), device: { DeviceContext(appVersion: "2.0") }, identity: store)
        var events: [AskEvent] = []
        for await e in help.ask("How do refunds work?") { events.append(e) }
        XCTAssertEqual(events.count, 4)
        guard case .sources(let sources) = events[0] else { return XCTFail() }
        XCTAssertEqual(sources.first?.articleId, "abc123def4")
        XCTAssertEqual(events[1], .delta("You can "))
        XCTAssertEqual(events[2], .delta("get one [1]."))
        XCTAssertEqual(events[3], .done(answered: true, answerId: "a1"))
        let r = transport.requests[0]
        XCTAssertEqual(r.value(forHTTPHeaderField: "Accept"), "application/x-ndjson")
        XCTAssertTrue(r.url!.query!.contains("platform=ios"))
        XCTAssertEqual(transport.body(0)["question"]?.string, "How do refunds work?")
    }

    func testCutOffAnswersAndShortQuestions() async throws {
        let transport = FakeTransport { _, _ in json(200, [:]) }
        transport.streams["/v1/help/ask"] = (200, ["{\"delta\":\"Half\"}\n"])
        let store = IdentityStore(storage: MemoryStorage())
        try await store.load()
        let help = HelpAPI(http: makeHTTP(transport), device: { DeviceContext() }, identity: store)
        var last: AskEvent?
        for await e in help.ask("Why though?") { last = e }
        XCTAssertEqual(last, .failed(AskFailed(limited: false, message: "The answer was cut off", reason: .interrupted)))
        var short: [AskEvent] = []
        for await e in help.ask("hi") { short.append(e) }
        XCTAssertEqual(short.count, 1)
    }

    func testRateLimitAndErrors() async throws {
        let transport = FakeTransport { _, _ in json(200, [:]) }
        transport.streams["/v1/help/ask"] = (429, ["{\"error\":\"Too many questions\"}"])
        let store = IdentityStore(storage: MemoryStorage())
        try await store.load()
        let help = HelpAPI(http: makeHTTP(transport), device: { DeviceContext() }, identity: store)
        var last: AskEvent?
        for await e in help.ask("Why though?") { last = e }
        XCTAssertEqual(last, .failed(AskFailed(limited: true, message: "Too many questions", reason: .rejected)))
        XCTAssertEqual(HelpAPI.parseAskEvent(["error": "limit"]), .failed(AskFailed(limited: true, message: "AI answers are unavailable right now")))
    }

    func testIdleTimeoutEndsAStalledStream() async throws {
        let stalled = AsyncThrowingStream<Data, Error> { c in c.yield(Data("x".utf8)) }
        var error: Error?
        do {
            for try await _ in IdleTimeout.wrap(stalled, idle: 0.2) {}
        } catch let e { error = e }
        XCTAssertTrue((error as? Agent44Error)?.isNetworkError ?? false)
    }

    func testSplitter() {
        var s = NDJSONSplitter()
        XCTAssertEqual(s.push(Data("{\"a\":1}\n{\"b\"".utf8)), ["{\"a\":1}"])
        XCTAssertEqual(s.push(Data(":2}\n".utf8)), ["{\"b\":2}"])
        XCTAssertEqual(s.push(Data("{\"c\":3}".utf8)), [])
        XCTAssertEqual(s.finish(), ["{\"c\":3}"])
        XCTAssertNil(NDJSONSplitter.parse("[1,2]"))
    }
}
