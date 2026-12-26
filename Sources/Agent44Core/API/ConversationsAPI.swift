import Foundation

/// The messenger: settings, conversations, messages and attachments.
public struct ConversationsAPI: Sendable {
    init(http: Agent44HTTP, onSettings: (@Sendable (MessengerSettings) async -> Void)? = nil) {
        self.http = http
        self.onSettings = onSettings
    }

    private let capabilitiesBox = Locked<Set<String>>([])

    /// What the app's chat can draw, sent with every message the user writes so agent44
    /// knows what it may send back: `confirm_card` (`ConfirmContent`) lets the AI agent ask
    /// the user to confirm an action. Empty by default; `Agent44.configure` declares what
    /// the SDK's own screens draw. A custom chat that draws confirm cards adds it.
    public var capabilities: Set<String> {
        get { capabilitiesBox.get() }
        nonmutating set { capabilitiesBox.set(newValue) }
    }

    let http: Agent44HTTP
    /// Told each time `settings` loads (the client's outbox learns whether retries are safe).
    let onSettings: (@Sendable (MessengerSettings) async -> Void)?

    /// Attachment types the server accepts (10 MB each, up to 10 per message).
    public static let allowedTypes: Set<String> = ["image/png", "image/jpeg", "image/webp", "image/gif", "application/pdf", "text/plain"]
    public static let maxAttachmentBytes = 10 * 1024 * 1024
    public static let maxAttachments = 10

    /// The header agent44 sends with a conversation: how many seconds to wait before
    /// polling it again.
    public static let pollAfterHeaderName = "x-a44-poll-after"

    /// The workspace's name, look and availability.
    public func settings() async throws -> MessengerSettings {
        let settings = MessengerSettings.from(try await http.getJSON("/v1/messenger"))
        await onSettings?(settings)
        return settings
    }

    /// The user's 50 most recent conversations, newest first.
    public func list() async throws -> [Conversation] {
        let json = try await http.getJSON("/v1/conversations", cache: false)
        return Agent44Core.list(json["conversations"], Conversation.from)
    }

    /// A new id for a message about to be sent: a random UUID, lowercase. Make one per
    /// message, and keep it for every retry of it.
    public static func newClientId() -> String { UUID().uuidString.lowercased() }

    /// Opens a conversation with the user's first message. `answer` marks it as the answer
    /// to a picker or field. With a `clientId` the call is safe to make again when no answer
    /// came: agent44 opens one conversation per id.
    ///
    /// `starter` says the chat showed the messenger's `WorkflowStarter`
    /// (`MessengerSettings.starter`) and how the user answered it: the response then also
    /// has the starter's greeting and question, and what the workflow said next. A starter
    /// that's no longer the published one is ignored.
    public func create(
        body: String, subject: String? = nil, attachmentIds: [String] = [], answer: ContentAnswer? = nil, clientId: String? = nil,
        starter: StarterAnswer? = nil
    ) async throws -> ConversationThread {
        var payload: JSONObject = ["body": .string(body)]
        if let subject { payload["subject"] = .string(subject) }
        if !attachmentIds.isEmpty { payload["attachments"] = .array(attachmentIds.map(JSONValue.string)) }
        payload.merge(Self.answerFields(answer)) { _, new in new }
        if let clientId { payload["client_id"] = .string(clientId) }
        if let starter { payload["starter"] = starter.toJSON() }
        addCapabilities(&payload)
        return try Self.thread(try await http.postJSON("/v1/conversations", body: .object(payload)))
    }

    /// A conversation and its latest `limit` messages (200 by default, at most 200), oldest
    /// first, with `hasMore` when older ones exist. With `since` (a message's
    /// `createdAtRaw`), only newer messages: that's how the messenger polls. With `before`
    /// and `beforeId` (the oldest message you have), the page before it.
    ///
    /// Throws `Agent44ArgumentError` for `since` with `before`, `beforeId` without
    /// `before`, or a `limit` outside 1–200.
    public func get(_ id: String, since: String? = nil, before: String? = nil, beforeId: String? = nil, limit: Int? = nil) async throws
        -> ConversationThread
    {
        if since != nil, before != nil { throw Agent44ArgumentError("since", "Pass since or before, not both") }
        if beforeId != nil, before == nil { throw Agent44ArgumentError("beforeId", "needs before") }
        if let limit, !(1...200).contains(limit) { throw Agent44ArgumentError("limit", "must be 1 to 200") }
        let response = try await http.getJSONWithHeaders(
            "/v1/conversations/\(Self.encode(id))",
            query: ["since": since, "before": before, "before_id": beforeId, "limit": limit.map(String.init)])
        return try Self.thread(response.body, pollAfter: Self.pollAfter(response.headers[Self.pollAfterHeaderName]))
    }

    /// The `X-A44-Poll-After` value as seconds: whole seconds from 1 to 3600, else nil.
    public static func pollAfter(_ value: String?) -> TimeInterval? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces), let seconds = Int(raw), (1...3600).contains(seconds) else { return nil }
        return TimeInterval(seconds)
    }

    /// Sends a message. Never retried by itself. With a `clientId` it is safe to call again
    /// when no answer came: agent44 stores one message per id.
    public func send(_ conversationId: String, body: String, attachmentIds: [String] = [], answer: ContentAnswer? = nil, clientId: String? = nil)
        async throws -> Message
    {
        var payload: JSONObject = ["body": .string(body)]
        if !attachmentIds.isEmpty { payload["attachments"] = .array(attachmentIds.map(JSONValue.string)) }
        payload.merge(Self.answerFields(answer)) { _, new in new }
        if let clientId { payload["client_id"] = .string(clientId) }
        addCapabilities(&payload)
        return try Self.message(try await http.postJSON("/v1/conversations/\(Self.encode(conversationId))/messages", body: .object(payload)))
    }

    /// Answers a `ConfirmContent` card: `confirm` true runs the action it names, false
    /// cancels it. Returns the card's message as it now stands. Never retried, and never
    /// call it again by itself: it's the user's tap that counts.
    ///
    /// Throws `Agent44Error` when agent44 can't be reached or refuses: status 409 when the
    /// card was already answered, expired, or a teammate took over, with the card as it now
    /// stands in `Agent44Error.body` (read it with `confirmRefusal`); 404 when there is no
    /// such card in this user's conversations.
    public func confirm(_ conversationId: String, messageId: String, confirm: Bool) async throws -> Message {
        let json = try await http.postJSON(
            "/v1/conversations/\(Self.encode(conversationId))/messages/\(Self.encode(messageId))/confirm",
            body: ["decision": .string(confirm ? "confirm" : "cancel")])
        return try Self.message(json)
    }

    /// The card as it now stands, from a 409 that `confirm` threw; nil for any other error.
    public static func confirmRefusal(_ error: Error) -> Message? {
        guard let error = error as? Agent44Error, error.statusCode == 409 else { return nil }
        return obj(error.body?["message"]).flatMap(Message.from)
    }

    static func message(_ json: JSONObject?) throws -> Message {
        guard let message = obj(json?["message"]).flatMap(Message.from) else { throw Agent44Error.unexpected }
        return message
    }

    private func addCapabilities(_ payload: inout JSONObject) {
        let caps = capabilities
        if !caps.isEmpty { payload["capabilities"] = .array(caps.sorted().map(JSONValue.string)) }
    }

    /// Marks everything in the conversation read.
    public func markRead(_ conversationId: String) async throws {
        try await http.postJSON("/v1/conversations/\(Self.encode(conversationId))/read")
    }

    /// Rates a closed conversation 1–5. A later rating replaces the earlier one.
    public func rate(_ conversationId: String, rating: Int, comment: String? = nil) async throws {
        guard (1...5).contains(rating) else { throw Agent44ArgumentError("rating", "must be 1 to 5") }
        var payload: JSONObject = ["rating": .number(Double(rating))]
        if let c = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { payload["comment"] = .string(c) }
        try await http.postJSON("/v1/conversations/\(Self.encode(conversationId))/rating", body: .object(payload))
    }

    /// Saves the user's email address on this conversation's contact, so the team's replies
    /// reach them by email (`Conversation.askEmail`). agent44 emails the address a link to
    /// confirm it. Returns the address kept: a contact with a confirmed one keeps it. Throws
    /// `Agent44Error` with 422 for an address that isn't one and 409 before anyone has written.
    public func saveEmail(_ conversationId: String, email: String) async throws -> SavedEmail {
        let sent = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let json = try await http.postJSON("/v1/conversations/\(Self.encode(conversationId))/email", body: .object(["email": .string(sent)]))
        return SavedEmail(email: str(json?["email"]) ?? sent, confirmed: boolean(json?["confirmed"]))
    }

    /// Uploads a file to attach to the next message. Throws `Agent44Error` with 415 for a
    /// type outside `allowedTypes`, 413 for a file over 10 MB (checked before uploading).
    public func upload(data: Data, filename: String, contentType: String) async throws -> UploadedAttachment {
        guard Self.allowedTypes.contains(contentType) else { throw Agent44Error("Attach an image, a PDF or a text file", statusCode: 415) }
        guard data.count <= Self.maxAttachmentBytes else { throw Agent44Error("Files can be up to 10 MB", statusCode: 413) }
        return UploadedAttachment.from(try await http.upload("/v1/attachments", field: "file", data: data, filename: filename, contentType: contentType))
    }

    /// The content type for a file name, or nil when it can't be attached.
    public static func contentType(for filename: String) -> String? {
        switch (filename.split(separator: ".").last.map(String.init) ?? "").lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "pdf": return "application/pdf"
        case "txt", "log": return "text/plain"
        default: return nil
        }
    }

    static func answerFields(_ answer: ContentAnswer?) -> JSONObject {
        guard let answer else { return [:] }
        var out: JSONObject = ["choice": ["id": .string(answer.id), "value": .string(answer.value)]]
        if let messageId = answer.messageId { out["reply_to"] = .string(messageId) }
        return out
    }

    static func thread(_ json: JSONObject?, pollAfter: TimeInterval? = nil) throws -> ConversationThread {
        guard let json, let thread = ConversationThread.from(json, pollAfter: pollAfter) else { throw Agent44Error.unexpected }
        return thread
    }

    /// A path segment, percent-encoded like Dart's `Uri.encodeComponent`.
    static func encode(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))
        allowed.insert(charactersIn: "-_.!~*'()")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}
