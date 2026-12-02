import Foundation

/// Something that happened in the SDK, from `Agent44.events`.
///
/// ```swift
/// for await event in Agent44.events {
///     switch event {
///     case .messageReceived(_, let message): analytics.log("support_reply", message.id)
///     case .chatClosed: Agent44.refreshUnreadCount()
///     default: break
///     }
/// }
/// ```
public enum Agent44Event: Sendable, Equatable {
    /// The SDK reached agent44 for this session: after the launch ping, and after
    /// `identify` or `logout`. `sessionId` is this device's anonymous id.
    case sessionLoaded(sessionId: String, userId: String?)
    /// A chat screen opened. The id is nil for a new conversation.
    case chatOpened(conversationId: String?)
    case chatClosed(conversationId: String?)
    /// The user sent a message (agent44 has it).
    case messageSent(conversationId: String, message: Message)
    /// A reply from the team or the AI agent arrived while a chat was open.
    case messageReceived(conversationId: String, message: Message)
    /// An agent44 notification arrived while the app was open.
    case pushReceived(data: [String: String])
    /// The user chose an answer in a picker.
    case pickerAnswered(pickerId: String, value: String, label: String)
    /// The user answered a field.
    case fieldSubmitted(fieldId: String, value: String)
}

/// A multicast stream: every subscriber gets every value sent after it subscribed.
public final class EventHub<Value: Sendable>: @unchecked Sendable {
    public init() {}

    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]
    private var observers: [UUID: @Sendable (Value) -> Void] = [:]

    /// A new stream of what's sent from now on. It ends when the task iterating it is cancelled.
    public func stream() -> AsyncStream<Value> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            continuations[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.continuations[id] = nil
                self.lock.unlock()
            }
        }
    }

    /// Calls `handler` with each value sent, until the returned token is cancelled or released.
    public func observe(_ handler: @escaping @Sendable (Value) -> Void) -> EventSubscription {
        let id = UUID()
        lock.lock()
        observers[id] = handler
        lock.unlock()
        return EventSubscription { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.observers[id] = nil
            self.lock.unlock()
        }
    }

    public func send(_ value: Value) {
        lock.lock()
        let targets = Array(continuations.values)
        let handlers = Array(observers.values)
        lock.unlock()
        for c in targets { c.yield(value) }
        for h in handlers { h(value) }
    }
}

/// Stops an `EventHub.observe` when cancelled or released.
public final class EventSubscription: @unchecked Sendable {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }

    public func cancel() {
        lock.lock()
        let run = onCancel
        onCancel = nil
        lock.unlock()
        run?()
    }

    deinit { cancel() }
}
