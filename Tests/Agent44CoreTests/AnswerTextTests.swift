import Foundation
import XCTest

@testable import Agent44Core

final class AnswerTextTests: XCTestCase {
    func testInlineCodeBoldAndCitations() {
        XCTAssertEqual(
            AnswerText.spans("Open `Settings` and tap **Reset** [1]."),
            [.text("Open "), .code("Settings"), .text(" and tap "), .bold("Reset"), .text(" "), .citation(1), .text(".")]
        )
    }

    func testUnfinishedMarkupStaysText() {
        XCTAssertEqual(AnswerText.spans("Tap **Res"), [.text("Tap **Res")])
        XCTAssertEqual(AnswerText.spans("Run `npm"), [.text("Run `npm")])
    }

    func testListItemsAndHeadings() {
        XCTAssertEqual(
            AnswerText.spans("## Steps\n- One\n* Two [2]\n1. Three"),
            [.bold("Steps"), .text("\n• One\n• Two "), .citation(2), .text("\n1. Three")]
        )
        // Not a heading or a list without the space.
        XCTAssertEqual(AnswerText.spans("#tag\n-1"), [.text("#tag\n-1")])
    }

    func testPlainDropsMarkup() {
        XCTAssertEqual(AnswerText.plain("Tap **Reset** in `Settings` [1]"), "Tap Reset in Settings [1]")
    }

    func testAskSourcesUniqueByArticle() {
        let sources = [
            AskSource(n: 1, title: "Reset", href: "https://a.agent44.ai/help-center/articles/abcdefghij-reset", heading: "Steps", articleId: "abcdefghij"),
            AskSource(n: 2, title: "Reset", href: "https://a.agent44.ai/help-center/articles/abcdefghij-reset#faq", heading: "FAQ", articleId: "abcdefghij"),
            AskSource(n: 3, title: "Docs", href: "https://example.com/docs#a", heading: nil, articleId: nil),
            AskSource(n: 4, title: "Docs", href: "https://example.com/docs#b", heading: nil, articleId: nil),
            AskSource(n: 5, title: "Other", href: "https://example.com/other", heading: nil, articleId: nil),
        ]
        XCTAssertEqual(AskSource.unique(sources).map(\.n), [1, 3, 5])
    }

    func testMessageSourcesUnique() {
        let sources = [
            MessageSource(n: 1, title: "A", url: "https://a.agent44.ai/help-center/articles/abcdefghij-a"),
            MessageSource(n: 2, title: "A", url: "https://a.agent44.ai/help-center/articles/abcdefghij-a?x=1"),
            MessageSource(n: 3, title: "B", url: "https://a.agent44.ai/help-center/articles/klmnopqrst-b"),
        ]
        XCTAssertEqual(MessageSource.unique(sources).map(\.n), [1, 3])
    }

    func testWaitingForTeam() {
        func message(_ author: MessageAuthor) -> Message {
            Message(id: UUID().uuidString, author: author, body: "hi", createdAt: Date(), createdAtRaw: "")
        }
        XCTAssertTrue(ConversationController.waitingForTeam(hasConversation: true, messages: [message(.user)], closed: false, typing: false))
        XCTAssertFalse(ConversationController.waitingForTeam(hasConversation: true, messages: [message(.user), message(.agent)], closed: false, typing: false))
        XCTAssertFalse(ConversationController.waitingForTeam(hasConversation: true, messages: [message(.user)], closed: true, typing: false))
        XCTAssertFalse(ConversationController.waitingForTeam(hasConversation: true, messages: [message(.user)], closed: false, typing: true))
        XCTAssertFalse(ConversationController.waitingForTeam(hasConversation: false, messages: [], closed: false, typing: false))
    }
}
