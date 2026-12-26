import Foundation

public enum ConversationStatus: String, Sendable { case open, closed }

/// Who wrote a message: the app's user, the AI agent, or a teammate.
public enum MessageAuthor: String, Sendable { case user, agent, teammate }

func readAuthor(_ value: JSONValue?) -> MessageAuthor? { value?.string.flatMap(MessageAuthor.init(rawValue:)) }

/// Who is writing a reply right now (`Conversation.typing`).
public struct ConversationTyping: Sendable, Equatable {
    public init(author: MessageAuthor, name: String) {
        self.author = author
        self.name = name
    }

    /// `.agent` for the AI agent (label it as AI, like its messages), else a person.
    public let author: MessageAuthor
    /// The AI agent's name, or the teammate's.
    public let name: String
    public var isAgent: Bool { author == .agent }

    /// Nil unless `value` names someone. An author this SDK doesn't know is shown as a person.
    static func from(_ value: JSONValue?) -> ConversationTyping? {
        guard let json = value?.object, let name = str(json["name"])?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        return ConversationTyping(author: readAuthor(json["author"]) == .agent ? .agent : .teammate, name: name)
    }
}

public struct Conversation: Sendable, Equatable, Identifiable {
    public let id: String
    public let subject: String?
    public let status: ConversationStatus
    /// `sdk`, `web` or `email`.
    public let channel: String
    public let createdAt: Date
    public let lastMessageAt: Date
    public let lastMessagePreview: String?
    public let lastMessageAuthor: MessageAuthor?
    /// The last message is from the team and the user hasn't read it.
    public let unread: Bool
    /// The user's 1–5 rating, once given.
    public let rating: Int?
    /// Closed, the workspace asks for ratings, and there's none yet.
    public let ratingRequested: Bool
    /// Who is writing a reply right now, as of the last time the conversation was loaded.
    public let typing: ConversationTyping?
    /// agent44 asks for the user's email address here, so the team's reply reaches them after
    /// they've left: no address on file, open, waiting on the team, and the workspace asks.
    /// Save one with `ConversationsAPI.saveEmail`.
    public let askEmail: Bool

    public var isClosed: Bool { status == .closed }

    public static func from(_ json: JSONObject) -> Conversation? {
        guard let id = str(json["id"]) else { return nil }
        let created = date(json["created_at"]) ?? Date()
        return Conversation(
            id: id,
            subject: str(json["subject"]),
            status: json["status"]?.string == "closed" ? .closed : .open,
            channel: strOr(json["channel"], "sdk"),
            createdAt: created,
            lastMessageAt: date(json["last_message_at"]) ?? created,
            lastMessagePreview: str(json["last_message_preview"]),
            lastMessageAuthor: readAuthor(json["last_message_author"]),
            unread: boolean(json["unread"]),
            rating: integer(json["rating"]),
            ratingRequested: boolean(json["rating_requested"]),
            typing: ConversationTyping.from(json["typing"]),
            askEmail: boolean(json["ask_email"])
        )
    }
}

/// An address saved with `ConversationsAPI.saveEmail`.
public struct SavedEmail: Sendable, Equatable {
    public init(email: String, confirmed: Bool) {
        self.email = email
        self.confirmed = confirmed
    }

    /// Where the team's replies go: the address sent, or one the contact already had confirmed.
    public let email: String
    /// The user has already clicked the link agent44 emails to confirm it.
    public let confirmed: Bool
}

/// Who a message from `.agent` is: the AI agent, or the workspace speaking through a
/// scripted workflow (`sender_kind`). People's messages have none.
public enum SenderKind: String, Sendable, Equatable {
    /// The AI agent: its own answers, and a workflow set to speak as it. Drawn with the AI
    /// agent's face and the AI label.
    case aiAgent = "ai_agent"
    /// A workflow speaking under the workspace's name: an initials tile, never the AI
    /// agent's face or the AI label.
    case workflow
}

public struct Message: Sendable, Equatable, Identifiable {
    public init(
        id: String, author: MessageAuthor, authorName: String? = nil, authorAvatarUrl: String? = nil, senderKind: SenderKind? = nil, body: String,
        attachments: [Attachment] = [], sources: [MessageSource] = [], content: MessageContent? = nil, clientId: String? = nil,
        createdAt: Date, createdAtRaw: String
    ) {
        self.id = id
        self.author = author
        self.authorName = authorName
        self.authorAvatarUrl = authorAvatarUrl
        self.senderKind = senderKind
        self.body = body
        self.attachments = attachments
        self.sources = sources
        self.content = content
        self.clientId = clientId
        self.createdAt = createdAt
        self.createdAtRaw = createdAtRaw
    }

    public let id: String
    public let author: MessageAuthor
    /// The AI agent's name, a teammate's first name, or nil for the user.
    public let authorName: String?
    public let authorAvatarUrl: String?
    /// For `.agent`: the AI agent or a workflow (`sender_kind`). Nil for people, and from a
    /// server that doesn't say (then an agent message is the AI agent).
    public let senderKind: SenderKind?
    /// Plain text, may contain newlines.
    public let body: String
    public let attachments: [Attachment]
    /// Help articles the AI agent cited as `[n]`.
    public let sources: [MessageSource]
    /// Rich content (a picker, a field, a carousel…), from a workflow.
    public let content: MessageContent?
    /// For the user's own messages, the id the app sent it with, in lowercase. Nil for
    /// everyone else's messages and from a server that doesn't return it.
    public let clientId: String?
    public let createdAt: Date
    /// `created_at` exactly as the server sent it (microseconds), for `since` and `before`.
    public let createdAtRaw: String

    public var isFromUser: Bool { author == .user }

    /// Written by the AI agent: label it as AI and give it the AI agent's face. False for a
    /// workflow's messages (`.workflow`), which speak as the workspace.
    public var isFromAiAgent: Bool { author == .agent && senderKind != .workflow }

    public static func from(_ json: JSONObject) -> Message? {
        guard let id = str(json["id"]), let author = readAuthor(json["author"]), let created = str(json["created_at"]) else { return nil }
        return Message(
            id: id,
            author: author,
            authorName: str(json["author_name"]),
            authorAvatarUrl: str(json["author_avatar_url"]),
            senderKind: author == .agent ? str(json["sender_kind"]).flatMap(SenderKind.init(rawValue:)) : nil,
            body: strOr(json["body"], ""),
            attachments: list(json["attachments"], Attachment.from),
            sources: list(json["sources"], MessageSource.from),
            content: obj(json["content"]).flatMap(MessageContent.from),
            clientId: str(json["client_id"])?.lowercased(),
            createdAt: ISODate.parse(created) ?? Date(),
            createdAtRaw: created
        )
    }

    /// This message under `clientId`, when the server didn't say which send it was.
    public func withClientId(_ clientId: String) -> Message {
        if self.clientId != nil { return self }
        return Message(
            id: id, author: author, authorName: authorName, authorAvatarUrl: authorAvatarUrl, senderKind: senderKind, body: body, attachments: attachments,
            sources: sources, content: content, clientId: clientId, createdAt: createdAt, createdAtRaw: createdAtRaw)
    }
}

public struct Attachment: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// The content type, e.g. `image/png`.
    public let type: String
    public let size: Int
    /// A signed link that expires within two hours; reload the conversation for a fresh one.
    public let url: String

    public var isImage: Bool { type.hasPrefix("image/") }

    static func from(_ json: JSONObject) -> Attachment? {
        guard let id = str(json["id"]), let url = str(json["url"]) else { return nil }
        return Attachment(id: id, name: strOr(json["name"], "file"), type: strOr(json["type"], "application/octet-stream"), size: integer(json["size"]) ?? 0, url: url)
    }
}

public struct MessageSource: Sendable, Equatable {
    public let n: Int
    public let title: String
    public let url: String

    static func from(_ json: JSONObject) -> MessageSource? {
        guard let n = integer(json["n"]), let url = str(json["url"]) else { return nil }
        return MessageSource(n: n, title: strOr(json["title"], ""), url: url)
    }
}

/// A file uploaded with `POST /v1/attachments`, to send with a message.
public struct UploadedAttachment: Sendable, Equatable {
    public let id: String
    public let name: String
    public let type: String
    public let size: Int

    static func from(_ json: JSONObject) -> UploadedAttachment {
        UploadedAttachment(id: strOr(json["id"], ""), name: strOr(json["name"], "file"), type: strOr(json["type"], "application/octet-stream"), size: integer(json["size"]) ?? 0)
    }
}

/// A conversation with a page of its messages (oldest first).
public struct ConversationThread: Sendable, Equatable {
    public let conversation: Conversation
    public let messages: [Message]
    /// The page left messages out: older ones exist (for the latest page and a `before`
    /// page), or more newer ones came than fit (for a `since` poll).
    public let hasMore: Bool
    /// How soon agent44 suggests polling again (its `X-A44-Poll-After` header). Only set
    /// by `ConversationsAPI.get`.
    public let pollAfter: TimeInterval?

    public static func from(_ json: JSONObject, pollAfter: TimeInterval? = nil) -> ConversationThread? {
        guard let conversation = obj(json["conversation"]).flatMap(Conversation.from) else { return nil }
        return ConversationThread(conversation: conversation, messages: list(json["messages"], Message.from), hasMore: boolean(json["has_more"]), pollAfter: pollAfter)
    }
}
