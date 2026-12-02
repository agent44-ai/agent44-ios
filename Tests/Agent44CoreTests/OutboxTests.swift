import Foundation
import XCTest

@testable import Agent44Core

/// Sends that answer from a handler.
final class FakeSender: OutboxSender, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [(String?, String, String)] = []  // (conversation, body, clientId)
    var fail: (Int) -> Agent44Error? = { _ in nil }
    var delay: UInt64 = 0
    var starters: [StarterAnswer?] = []

    func create(body: String, attachmentIds: [String], clientId: String, starter: StarterAnswer?) async throws -> ConversationThread {
        let n = record(nil, body, clientId, starter: starter)
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        if let e = fail(n) { throw e }
        let m = message("m\(n)", "user", at: "2026-11-25T10:00:0\(n)Z", clientId: clientId, body: body)
        return ConversationThread.from(["conversation": conversation("c1"), "messages": [m]])!
    }

    func send(_ conversationId: String, body: String, attachmentIds: [String], clientId: String) async throws -> Message {
        let n = record(conversationId, body, clientId)
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        if let e = fail(n) { throw e }
        return Message.from(message("m\(n)", "user", at: "2026-11-25T10:00:0\(n)Z", body: body).object!)!
    }

    private func record(_ c: String?, _ body: String, _ id: String, starter: StarterAnswer? = nil) -> Int {
        lock.lock()
        defer { lock.unlock() }
        calls.append((c, body, id))
        if c == nil { starters.append(starter) }
        return calls.count
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls.count
    }
}

@MainActor
final class OutboxTests: XCTestCase {
    func testANewChatOpensTheConversationAndTheRestGoInIt() async {
        let sender = FakeSender()
        sender.delay = 20_000_000
        var sent: [OutboxSent] = []
        let outbox = MessageOutbox(sender: sender, onSent: { sent.append($0) })
        let thread = outbox.newThread
        outbox.add(thread, body: "first")
        outbox.add(thread, body: "second")
        XCTAssertEqual(outbox.items(thread).map(\.body), ["first", "second"])
        await eventually { sent.count == 2 }
        XCTAssertNil(sender.calls[0].0)
        XCTAssertEqual(sender.calls[1].0, "c1")
        XCTAssertTrue(sent[0].started)
        XCTAssertEqual(sent[0].message?.clientId, sender.calls[0].2)
        XCTAssertEqual(outbox.resolve(thread), "c1")
        XCTAssertNotEqual(outbox.newThread, thread)
        XCTAssertTrue(outbox.isEmpty)
    }

    func testAFailureIsKeptAndRetriedOnlyWhenAsked() async {
        let sender = FakeSender()
        sender.fail = { n in n == 1 ? Agent44Error("Couldn't reach agent44") : nil }
        let outbox = MessageOutbox(sender: sender, retryDelays: [0])
        outbox.add("c1", body: "hi")
        await eventually { outbox.items("c1").first?.isFailed == true }
        let failed = outbox.items("c1")[0]
        XCTAssertTrue(failed.retryable)
        XCTAssertEqual(sender.count, 1)
        // Without dedupes, nothing is sent again unasked.
        outbox.retryFailed()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sender.count, 1)
        outbox.retry("c1", clientId: failed.clientId)
        await eventually { outbox.isEmpty }
        XCTAssertEqual(sender.calls[1].2, failed.clientId)
    }

    func testRetriesByItselfOnceTheServerDedupes() async {
        let sender = FakeSender()
        sender.fail = { n in n < 3 ? Agent44Error("Couldn't reach agent44") : nil }
        let outbox = MessageOutbox(sender: sender, retryDelays: [0, 0])
        outbox.serverDedupes = true
        outbox.add("c1", body: "hi")
        await eventually { outbox.isEmpty }
        XCTAssertEqual(sender.count, 3)
        XCTAssertEqual(Set(sender.calls.map(\.2)).count, 1)
    }

    func testARefusalIsNotRetried() async {
        let sender = FakeSender()
        sender.fail = { _ in Agent44Error("Too long", statusCode: 422) }
        let outbox = MessageOutbox(sender: sender, retryDelays: [0, 0])
        outbox.serverDedupes = true
        outbox.add("c1", body: "hi")
        await eventually { outbox.items("c1").first?.isFailed == true }
        XCTAssertFalse(outbox.items("c1")[0].retryable)
        XCTAssertEqual(sender.count, 1)
    }

    func testSavesAndRestoresUnsentMessages() async {
        let storage = MemoryStorage()
        let sender = FakeSender()
        sender.fail = { _ in Agent44Error("Couldn't reach agent44") }
        let read: @Sendable (String) async -> String? = { try? await storage.read($0) }
        let write: @Sendable (String, String?) async -> Void = { try? await storage.write($0, $1) }
        let outbox = MessageOutbox(sender: sender, read: read, write: write)
        outbox.add(outbox.newThread, body: "in a new chat", attachments: [OutgoingAttachment(id: "a1", name: "p.png", type: "image/png", size: 3, data: Data([1]))])
        outbox.add("c9", body: "in c9")
        await eventually { outbox.items("c9").first?.isFailed == true && outbox.items(outbox.newThread).first?.isFailed == true }
        await outbox.saved()
        let restored = MessageOutbox(sender: FakeSender(), read: read, write: write)
        await restored.restore()
        XCTAssertEqual(restored.items("c9").map(\.body), ["in c9"])
        let fresh = restored.items(restored.newThread)
        XCTAssertEqual(fresh.map(\.body), ["in a new chat"])
        XCTAssertEqual(fresh[0].attachments.first?.id, "a1")
        XCTAssertNil(fresh[0].attachments.first?.data)
        XCTAssertTrue(fresh[0].isFailed)
        await restored.clear()
        let left = try? await storage.read(MessageOutbox.storageKey)
        XCTAssertNil(left)
    }

    func testHoldAndRelease() async {
        let sender = FakeSender()
        let outbox = MessageOutbox(sender: sender)
        let thread = outbox.newThread
        outbox.hold(thread)
        outbox.add(thread, body: "while looking up")
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(sender.count, 0)
        outbox.release(thread, into: "c7")
        await eventually { sender.count == 1 }
        XCTAssertEqual(sender.calls[0].0, "c7")
    }

    func testSettleDropsWhatTheServerHas() async {
        let sender = FakeSender()
        sender.delay = 1_000_000_000
        let outbox = MessageOutbox(sender: sender)
        let item = outbox.add("c1", body: "hi")
        outbox.settle("c1", clientIds: [item.clientId])
        XCTAssertTrue(outbox.isEmpty)
    }
}
