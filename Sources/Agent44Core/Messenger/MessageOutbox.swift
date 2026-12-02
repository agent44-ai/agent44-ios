import Foundation

/// Where a message the user sent stands until agent44 has it.
public enum OutgoingStatus: Sendable, Equatable {
    /// On its way (or waiting its turn behind an earlier message).
    case sending
    /// Not sent: see `OutgoingMessage.error`. It stays until it's tried again or deleted.
    case failed
}

/// A file already uploaded for an `OutgoingMessage`.
public struct OutgoingAttachment: Sendable, Equatable {
    public init(id: String, name: String, type: String, size: Int, data: Data? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.size = size
        self.data = data
    }

    /// The upload's id.
    public let id: String
    public let name: String
    public let type: String
    public let size: Int
    /// The picture itself, to show in the bubble before the server's copy is fetched.
    /// Kept in memory only: a message restored after a restart has none.
    public let data: Data?

    public var isImage: Bool { type.hasPrefix("image/") }
}

/// A message the user sent that agent44 doesn't have yet.
public struct OutgoingMessage: Sendable, Equatable, Identifiable {
    public init(
        clientId: String, body: String, attachments: [OutgoingAttachment] = [], createdAt: Date, status: OutgoingStatus = .sending, error: Agent44Error? = nil,
        hasError: Bool = false, starter: StarterAnswer? = nil
    ) {
        self.starter = starter
        self.clientId = clientId
        self.body = body
        self.attachments = attachments
        self.createdAt = createdAt
        self.status = status
        self.error = error
        self.hasError = hasError
    }

    /// Its id here, and the message's `clientId` once it's sent.
    public let clientId: String
    public let body: String
    public let attachments: [OutgoingAttachment]
    /// When the user pressed Send, on this device's clock.
    public let createdAt: Date
    public let status: OutgoingStatus
    /// Why it failed. Nil while sending, and for a message restored after a restart.
    public let error: Agent44Error?
    /// Whether it failed with an error this run (false for one restored after a restart).
    public let hasError: Bool
    /// The messenger's starter the user answered with this message, when it's the first
    /// message of a new chat that showed one. Sent with it when it opens the conversation.
    public let starter: StarterAnswer?

    public var id: String { clientId }
    public var isFailed: Bool { status == .failed }

    /// Whether sending it again unchanged can work: no answer came, or the server broke (5xx).
    public var retryable: Bool { MessageOutbox.isRetryable(error) }

    func with(status: OutgoingStatus, error: Agent44Error? = nil) -> OutgoingMessage {
        OutgoingMessage(
            clientId: clientId, body: body, attachments: attachments, createdAt: createdAt, status: status, error: error, hasError: error != nil, starter: starter)
    }
}

/// A message went in.
public struct OutboxSent: Sendable {
    /// The conversation's id.
    public let thread: String
    /// The thread's name when the message was written: `thread`, or a made-up one when
    /// this send opened the conversation (`started`).
    public let from: String
    public let started: Bool
    public let item: OutgoingMessage
    /// The stored message, under the item's client id. Nil only when the conversation was
    /// opened and the server's answer left its messages out.
    public let message: Message?
    /// The conversation as it was opened, when `started`.
    public let opened: ConversationThread?
}

/// What the outbox needs from the API. `ConversationsAPI` in the SDK; tests pass their own.
public protocol OutboxSender: Sendable {
    func create(body: String, attachmentIds: [String], clientId: String, starter: StarterAnswer?) async throws -> ConversationThread
    func send(_ conversationId: String, body: String, attachmentIds: [String], clientId: String) async throws -> Message
}

extension ConversationsAPI: OutboxSender {
    public func create(body: String, attachmentIds: [String], clientId: String, starter: StarterAnswer?) async throws -> ConversationThread {
        try await create(body: body, subject: nil, attachmentIds: attachmentIds, answer: nil, clientId: clientId, starter: starter)
    }

    public func send(_ conversationId: String, body: String, attachmentIds: [String], clientId: String) async throws -> Message {
        try await send(conversationId, body: body, attachmentIds: attachmentIds, answer: nil, clientId: clientId)
    }
}

/// The messages the user has sent that aren't in yet.
///
/// The chat puts a message here the moment Send is pressed and shows it at once; the outbox
/// posts it in the background:
///
/// * **One at a time per thread, in the order written.** In a new chat the first message
///   opens the conversation and the rest go into it.
/// * **Every message has a client id**, made before the first attempt and kept for every
///   retry. agent44 stores a message once per id, which is what makes trying again safe. It
///   only retries unasked once agent44 has said it stores client ids (`serverDedupes`).
/// * **A failure is kept, never dropped**, and unsent messages are saved on the device, so
///   they survive the chat closing and the app restarting.
/// * **The server's copy wins.** When the message comes back by any road, `settle` drops
///   the local one.
///
/// A thread is named by its conversation's id. A chat with no conversation yet goes by
/// `newThread`; when its first message opens the conversation the thread takes its id, and
/// the old name keeps leading to it (`resolve`).
@MainActor
public final class MessageOutbox {
    public init(
        sender: OutboxSender,
        read: (@Sendable (String) async -> String?)? = nil,
        write: (@Sendable (String, String?) async -> Void)? = nil,
        retryDelays: [TimeInterval] = [1, 3],
        onSent: ((OutboxSent) -> Void)? = nil
    ) {
        self.sender = sender
        self.read = read
        self.writeValue = write
        self.retryDelays = retryDelays
        self.onSent = onSent
    }

    private let sender: OutboxSender
    private let read: (@Sendable (String) async -> String?)?
    private let writeValue: (@Sendable (String, String?) async -> Void)?
    private let onSent: ((OutboxSent) -> Void)?

    /// How long to wait before each automatic retry of a message that got no answer.
    public let retryDelays: [TimeInterval]

    /// Where unsent messages are kept on the device.
    public nonisolated static let storageKey = "outbox"
    nonisolated static let newPrefix = "new:"

    private var lists: [String: [OutgoingMessage]] = [:]
    private var aliases: [String: String] = [:]
    private var running = Set<String>()
    private var held = Set<String>()
    private var newSeq = 1
    private var saving: Task<Void, Never>?
    private var closed = false
    private var dedupes = false

    /// Fires after every change to any thread's messages.
    public let changes = EventHub<Void>()
    /// Fires when a message went in, just before it leaves its thread's list.
    public let sent = EventHub<OutboxSent>()
    private var sentHandlers: [UUID: (OutboxSent) -> Void] = [:]

    /// Calls `handler` on the main actor, in the same turn, when a message went in.
    public func onSent(_ handler: @escaping (OutboxSent) -> Void) -> UUID {
        let id = UUID()
        sentHandlers[id] = handler
        return id
    }

    public func removeSentHandler(_ id: UUID) { sentHandlers[id] = nil }

    /// Whether agent44 stores a message once per client id. While false, nothing is sent
    /// again without the user asking. Turning true sends what was waiting for it.
    public var serverDedupes: Bool {
        get { dedupes }
        set {
            guard dedupes != newValue else { return }
            dedupes = newValue
            if newValue { retryFailed() }
        }
    }

    /// The name of a chat that has no conversation yet.
    public var newThread: String { "\(Self.newPrefix)\(newSeq)" }

    /// Whether `thread` names a chat with no conversation yet.
    public nonisolated static func isNewThread(_ thread: String) -> Bool { thread.hasPrefix(newPrefix) }

    /// Whether a send that failed with `error` can work if tried again as it is.
    public nonisolated static func isRetryable(_ error: Agent44Error?) -> Bool {
        guard let error else { return true }
        return error.isNetworkError || (error.statusCode ?? 0) >= 500
    }

    /// A thread's current name: the conversation's id once a made-up name's chat has one.
    public func resolve(_ thread: String) -> String { aliases[thread] ?? thread }

    /// The thread's unsent messages, oldest first.
    public func items(_ thread: String) -> [OutgoingMessage] { lists[resolve(thread)] ?? [] }

    /// Whether anything is unsent, in any thread.
    public var isEmpty: Bool { lists.isEmpty }

    /// Queues a message and starts sending it. Returns it, as it shows in `items`.
    /// `starter` goes with it when it opens the thread's conversation (a new chat that
    /// showed the messenger's starter).
    @discardableResult
    public func add(_ thread: String, body: String, attachments: [OutgoingAttachment] = [], starter: StarterAnswer? = nil) -> OutgoingMessage {
        let key = resolve(thread)
        let item = OutgoingMessage(clientId: ConversationsAPI.newClientId(), body: body, attachments: attachments, createdAt: Date(), starter: starter)
        set(key, (lists[key] ?? []) + [item])
        run(key)
        return item
    }

    /// "Try again" on a failed message: the same message, under the same id.
    public func retry(_ thread: String, clientId: String) {
        let key = resolve(thread)
        guard let list = lists[key], list.contains(where: { $0.clientId == clientId && $0.isFailed }) else { return }
        set(key, list.map { $0.clientId == clientId ? $0.with(status: .sending) : $0 })
        run(key)
    }

    /// Tries again every message that failed for a reason that may have passed, in
    /// `thread` or everywhere. Does nothing until `serverDedupes`.
    public func retryFailed(_ thread: String? = nil) {
        guard dedupes else { return }
        let only = thread.map(resolve)
        for key in Array(lists.keys) {
            if let only, key != only { continue }
            guard let list = lists[key], list.contains(where: { $0.isFailed && $0.retryable }) else { continue }
            set(key, list.map { $0.isFailed && $0.retryable ? $0.with(status: .sending) : $0 })
            run(key)
        }
    }

    /// Deletes an unsent message. One whose request is already on its way may still arrive.
    public func discard(_ thread: String, clientId: String) { remove(resolve(thread), [clientId]) }

    /// agent44 has these messages (they came back in a poll): drops the local copies.
    public func settle(_ thread: String, clientIds: [String]) { remove(resolve(thread), Set(clientIds)) }

    /// Keeps `thread`'s messages waiting (still shown as sending) until `release`.
    public func hold(_ thread: String) { held.insert(resolve(thread)) }

    /// Lets `thread`'s messages go. With `into`, the chat turned out to be that conversation.
    public func release(_ thread: String, into: String? = nil) {
        var key = resolve(thread)
        guard held.remove(key) != nil else { return }
        if let into, into != key { key = rename(key, to: into) }
        run(key)
    }

    /// Forgets every unsent message, on the device too: the user signed out.
    public func clear() async {
        lists.removeAll()
        aliases.removeAll()
        held.removeAll()
        newSeq += 1
        notify()
        await save().value
    }

    /// Loads the messages a previous run left unsent. They come back as failed and are
    /// tried again by `retryFailed`. Never throws.
    public func restore() async {
        guard let read, let raw = await read(Self.storageKey) else { return }
        guard let decoded = JSONCoding.decode(Data(raw.utf8)), decoded["v"]?.int == 1, let threads = decoded["threads"]?.object else { return }
        for (thread, value) in threads.sorted(by: { $0.key < $1.key }) {
            guard let entries = value.array else { continue }
            // A chat that never got its conversation is the next new chat's.
            let key = Self.isNewThread(thread) ? newThread : thread
            let items = entries.compactMap(Self.fromJSON)
            if !items.isEmpty { lists[key] = (lists[key] ?? []) + items }
        }
        if !lists.isEmpty { notify() }
    }

    /// Stops sending. For the client's `close`.
    public func close() { closed = true }

    /// Completes once everything so far is written.
    public func saved() async { await saving?.value }

    // MARK: Sending

    private func run(_ thread: String) {
        let key = resolve(thread)
        guard !running.contains(key), !held.contains(key), !closed else { return }
        running.insert(key)
        Task { await runLoop(key) }
    }

    private func runLoop(_ start: String) async {
        var key = start
        defer { running.remove(key) }
        while !closed, !held.contains(key) {
            guard let item = lists[key]?.first(where: { $0.status == .sending }) else { return }
            let outcome: (message: Message?, opened: ConversationThread?)?
            do {
                outcome = try await deliver(key, item)
            } catch {
                let failure = error as? Agent44Error ?? Agent44Error.network(error)
                let failed = (lists[key] ?? []).map { $0.clientId == item.clientId ? $0.with(status: .failed, error: failure) : $0 }
                if !failed.isEmpty { set(key, failed) }
                continue
            }
            // Dropped while it waited to be retried (deleted, or the server already had it).
            guard let outcome else { continue }
            let from = key
            let opened = outcome.opened
            let started = opened != nil && opened!.conversation.id != key
            if let opened, started {
                running.remove(key)
                key = rename(key, to: opened.conversation.id)
                running.insert(key)
            }
            // Listeners first, so whoever shows the thread has the stored message before the local one goes.
            let event = OutboxSent(thread: key, from: from, started: started, item: item, message: outcome.message, opened: opened)
            onSent?(event)
            for handler in sentHandlers.values { handler(event) }
            sent.send(event)
            set(key, (lists[key] ?? []).filter { $0.clientId != item.clientId })
        }
    }

    /// One message, tried again after each failure that got no answer. Nil when it left the list meanwhile.
    private func deliver(_ key: String, _ item: OutgoingMessage) async throws -> (message: Message?, opened: ConversationThread?)? {
        var attempt = 0
        while true {
            do {
                let ids = item.attachments.map(\.id)
                if Self.isNewThread(key) {
                    let opened = try await sender.create(body: item.body, attachmentIds: ids, clientId: item.clientId, starter: item.starter)
                    let mine = opened.messages.last(where: \.isFromUser) ?? opened.messages.last
                    return (mine?.withClientId(item.clientId), opened)
                }
                let message = try await sender.send(key, body: item.body, attachmentIds: ids, clientId: item.clientId)
                return (message.withClientId(item.clientId), nil)
            } catch {
                let failure = error as? Agent44Error
                if !dedupes || attempt >= retryDelays.count || !(failure == nil || Self.isRetryable(failure)) || closed { throw error }
                try? await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1_000_000_000))
                attempt += 1
                let still = lists[key]?.contains(where: { $0.clientId == item.clientId && $0.status == .sending }) ?? false
                if !still { return nil }
            }
        }
    }

    /// The thread `from` becomes `to` (a conversation's id), and `from` leads there from now on.
    private func rename(_ from: String, to: String) -> String {
        let list = lists.removeValue(forKey: from)
        for (alias, target) in aliases where target == from { aliases[alias] = to }
        aliases[from] = to
        if held.remove(from) != nil { held.insert(to) }
        if from == newThread { newSeq += 1 }
        if let list, !list.isEmpty { lists[to] = (lists[to] ?? []) + list }
        notify()
        save()
        return to
    }

    private func remove(_ key: String, _ clientIds: Set<String>) {
        guard let list = lists[key], !clientIds.isEmpty, list.contains(where: { clientIds.contains($0.clientId) }) else { return }
        set(key, list.filter { !clientIds.contains($0.clientId) })
    }

    private func set(_ key: String, _ list: [OutgoingMessage]) {
        if list.isEmpty { lists[key] = nil } else { lists[key] = list }
        notify()
        save()
    }

    private func notify() { changes.send(()) }

    // MARK: On the device

    /// Writes what's unsent, one write after another so an older one never lands last.
    @discardableResult
    private func save() -> Task<Void, Never> {
        let previous = saving
        let snapshot: String? = lists.isEmpty
            ? nil
            : JSONCoding.encodeString(["v": 1, "threads": .object(lists.mapValues { .array($0.map(Self.toJSON)) })])
        let write = writeValue
        let task = Task {
            await previous?.value
            await write?(Self.storageKey, snapshot)
        }
        saving = task
        return task
    }

    nonisolated static func toJSON(_ i: OutgoingMessage) -> JSONValue {
        var o: JSONObject = ["client_id": .string(i.clientId), "body": .string(i.body), "created_at": .string(ISODate.format(i.createdAt))]
        if let starter = i.starter { o["starter"] = starter.toJSON() }
        if !i.attachments.isEmpty {
            o["attachments"] = .array(i.attachments.map { ["id": .string($0.id), "name": .string($0.name), "type": .string($0.type), "size": .number(Double($0.size))] })
        }
        return .object(o)
    }

    nonisolated static func fromJSON(_ value: JSONValue) -> OutgoingMessage? {
        guard let o = value.object, let clientId = o["client_id"]?.string, !clientId.isEmpty, let body = o["body"]?.string else { return nil }
        let attachments: [OutgoingAttachment] = (o["attachments"]?.array ?? []).compactMap { a in
            guard let a = a.object, let id = a["id"]?.string else { return nil }
            return OutgoingAttachment(id: id, name: a["name"]?.string ?? "file", type: a["type"]?.string ?? "application/octet-stream", size: a["size"]?.int ?? 0)
        }
        var starter: StarterAnswer?
        if let s = o["starter"]?.object, let workflow = s["workflow"]?.string, let version = s["version"]?.int {
            starter = StarterAnswer(workflow: workflow, version: version, choice: s["choice"]?.string)
        }
        return OutgoingMessage(clientId: clientId, body: body, attachments: attachments, createdAt: date(o["created_at"]) ?? Date(), status: .failed, starter: starter)
    }
}
