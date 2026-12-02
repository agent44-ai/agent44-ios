import Foundation

/// How often an open chat checks for new messages.
///
/// Every `interval` (4 s) by default, or as agent44 suggests (`X-A44-Poll-After`: a couple
/// of seconds while a reply is likely, longer while it's quiet or closed), within
/// `minimum`…`maximum`. After failures, twice as long for each one in a row, up to
/// `maximum`. A second after a message goes in, so the typing indicator shows right away.
public struct PollPolicy: Sendable, Equatable {
    public init(interval: TimeInterval = 4) { self.interval = interval }

    public var interval: TimeInterval
    public static let minimum: TimeInterval = 2
    public static let maximum: TimeInterval = 60

    public func next(failures: Int, suggested: TimeInterval?) -> TimeInterval {
        if failures > 0 { return min(interval * Double(1 << min(failures, 6)), Self.maximum) }
        guard let suggested else { return interval }
        return min(max(suggested, Self.minimum), Self.maximum)
    }

    /// How long after a message went in to check again.
    public var soonAfterSend: TimeInterval { interval > Self.maximum ? interval : 1 }
}

/// The messages of an open chat as one list, merged the way the chat shows them.
public enum ThreadMerge {
    /// Thread order: when it was stored, then its id (as agent44 orders a page).
    public static func ordered(_ a: Message, _ b: Message) -> Bool {
        a.createdAt != b.createdAt ? a.createdAt < b.createdAt : a.id < b.id
    }

    /// The messages above `page` (the latest page) that are already loaded: everything
    /// before the first one it shares with `messages`. None when it shares none, as there
    /// could be a gap between them.
    public static func olderThan(_ page: [Message], in messages: [Message]) -> [Message] {
        let ids = Set(page.map(\.id))
        guard let first = messages.firstIndex(where: { ids.contains($0.id) }), first > 0 else { return [] }
        return Array(messages[..<first])
    }

    /// `messages` after a poll brought `fresh` (newer than the cursor): the new ones added,
    /// in thread order.
    public static func addingPoll(_ fresh: [Message], to messages: [Message]) -> [Message] {
        let known = Set(messages.map(\.id))
        return (messages + fresh.filter { !known.contains($0.id) }).sorted(by: ordered)
    }

    /// `messages` after a full reload brought `page` (the latest page): older pages already
    /// loaded stay above it, and messages just sent from here that are newer than the page
    /// (it was read before they were stored) stay below it.
    public static func replacingLatest(_ page: [Message], in messages: [Message], sentHere: Set<String>) -> [Message] {
        let kept = olderThan(page, in: messages)
        let pageIds = Set(page.map(\.id))
        let newest = page.last?.createdAt
        let justSent = messages.filter { sentHere.contains($0.id) && !pageIds.contains($0.id) && (newest == nil || $0.createdAt > newest!) }
        return kept + page + justSent
    }
}
