import Foundation
import XCTest

@testable import Agent44Core

@MainActor
final class EmailCaptureTests: XCTestCase {
    func testAConversationReadsAskEmail() async {
        func read(_ extra: JSONObject) -> Conversation {
            var o = conversation("c1").object!
            for (k, v) in extra { o[k] = v }
            return Conversation.from(o)!
        }
        XCTAssertFalse(read([:]).askEmail, "a server that doesn't say")
        XCTAssertTrue(read(["ask_email": true]).askEmail)
        XCTAssertFalse(read(["ask_email": "yes"]).askEmail)
    }

    func testAFieldKeepsFormatEmailOnly() async {
        guard case .field(let email) = MessageContent.from(["type": "field", "id": "email", "text": "Your email?", "format": "email"]) else {
            return XCTFail()
        }
        XCTAssertTrue(email.isEmail)
        XCTAssertEqual(email.toJSON().object?["format"]?.string, "email")
        guard case .field(let other) = MessageContent.from(["type": "field", "id": "x", "text": "Order?", "format": "phone"]) else { return XCTFail() }
        XCTAssertFalse(other.isEmail)
        XCTAssertNil(other.toJSON().object?["format"])
    }

    func testAnAddressIsCheckedRoughlyBeforeSending() async {
        XCTAssertTrue(ConversationController.looksLikeEmail("sam@example.com"))
        for bad in ["sam", "sam@", "sam@example", "a b@example.com", "@example.com"] {
            XCTAssertFalse(ConversationController.looksLikeEmail(bad), bad)
        }
    }

    func testTheSavedLineSaysWhereRepliesGo() async {
        let strings = Agent44Strings()
        XCTAssertEqual(
            strings.emailCaptureSavedLabel("sam@example.com", confirmed: false), "We'll email replies to sam@example.com. Check your inbox to confirm it's yours.")
        XCTAssertEqual(strings.emailCaptureSavedLabel("sam@example.com", confirmed: true), "We'll email replies to sam@example.com too.")
    }

    func testTheCardSavesTheAddressAndNoThanksHidesIt() async throws {
        let transport = FakeTransport { request, _ in
            let path = request.url!.path
            if path == "/v1/messenger" { return json(200, ["name": "Acme"]) }
            if path == "/v1/conversations/c9/email" { return json(200, ["email": "kept@example.com", "confirmed": true]) }
            if path == "/v1/conversations/c8" || path == "/v1/conversations/c9" {
                var c = conversation(String(path.split(separator: "/").last!)).object!
                c["ask_email"] = true
                return json(200, ["conversation": .object(c), "messages": [message("m1", "user", at: "2026-11-25T10:00:01.000000Z")]])
            }
            return HTTPResponse(statusCode: 204)
        }
        let client = try await makeClient(transport)

        let chat = ConversationController(client: client, conversationId: "c9")
        chat.start()
        await eventually { chat.conversation != nil }
        XCTAssertTrue(chat.showsEmailCard)
        let saved = try await chat.saveEmail(" sam@example.com ")
        XCTAssertEqual(saved, SavedEmail(email: "kept@example.com", confirmed: true))
        let i = transport.paths().firstIndex(of: "POST /v1/conversations/c9/email")!
        XCTAssertEqual(transport.body(i)["email"]?.string, "sam@example.com")
        XCTAssertEqual(chat.savedEmail, saved)
        XCTAssertTrue(chat.showsEmailCard, "the line saying where replies go stays")
        chat.stop()

        let other = ConversationController(client: client, conversationId: "c8")
        other.start()
        await eventually { other.conversation != nil }
        XCTAssertTrue(other.showsEmailCard)
        other.dismissEmailCard()
        XCTAssertFalse(other.showsEmailCard)
        other.stop()
    }
}
