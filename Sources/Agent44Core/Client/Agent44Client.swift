import Foundation

/// A message the app showed in the chat with `showMessage`. It lives in memory on this
/// device and is never sent to agent44.
public struct LocalMessage: Sendable, Equatable, Identifiable {
    public let id: String
    public let content: MessageContent
    public let createdAt: Date
}

/// The headless agent44 client: every API, no UI.
///
/// `Agent44.configure` makes one for you (`Agent44.client`). Create your own only to build
/// every screen yourself, or in tests.
@MainActor
public final class Agent44Client {
    /// Production API host.
    public nonisolated static let defaultBaseURL = URL(string: "https://api.agent44.ai")!

    public nonisolated let http: Agent44HTTP
    public nonisolated let identity: IdentityStore
    public nonisolated let conversations: ConversationsAPI
    public nonisolated let help: HelpAPI
    public nonisolated let engagement: EngagementAPI
    public nonisolated let devices: DevicesAPI
    public nonisolated let users: UsersAPI

    /// The user's messages that agent44 doesn't have yet. The chat puts a message here the
    /// moment Send is pressed and sends it in the background.
    public private(set) var outbox: MessageOutbox!

    private nonisolated let deviceBox: Locked<DeviceContext>
    public nonisolated var device: DeviceContext { deviceBox.get() }

    /// What happens in the SDK: chats opening and closing, messages, pushes, answers.
    public nonisolated let events = EventHub<Agent44Event>()
    /// Fires after `identify` or `logout`, so screens can reload.
    public nonisolated let identityChanges = EventHub<Void>()
    /// Conversation ids with news (a push arrived): open screens reload right away.
    public nonisolated let conversationActivity = EventHub<String>()
    /// Fires when `localMessages` or `welcomeMessages` change.
    public nonisolated let localMessagesChanged = EventHub<Void>()

    public private(set) var localMessages: [LocalMessage] = []
    /// Messages that open every new conversation (a greeting, a first question).
    public private(set) var welcomeMessages: [LocalMessage] = []
    private var localSeq = 0
    private let plainIdentityStorage: Bool
    private var warnedPlainSignature = false

    /// Loads the identity and device, then returns a ready client. Throws
    /// `Agent44ArgumentError` when `publicKey` can't be a public SDK key. Never uses the
    /// network; errors reading or writing `storage` are thrown as they are.
    public static func create(
        publicKey: String,
        baseURL: URL? = nil,
        storage: Agent44Storage? = nil,
        transport: HTTPTransport? = nil,
        device: DeviceContext? = nil
    ) async throws -> Agent44Client {
        if let problem = publicKeyProblem(publicKey) { throw Agent44ArgumentError("publicKey", problem) }
        let store = storage ?? defaultStorage()
        let identity = IdentityStore(storage: store)
        try await identity.load()
        let resolved = device ?? DeviceContext.current()
        try await identity.recordLaunch(appVersion: resolved.appVersion)
        let http = Agent44HTTP(baseURL: baseURL ?? defaultBaseURL, publicKey: publicKey, identityHeaders: { await identity.headers() }, transport: transport)
        let client = Agent44Client(http: http, identity: identity, device: resolved, plainIdentityStorage: store is UserDefaultsStorage)
        await http.setTokenRefresher { [weak client] in await client?.refreshToken() ?? false }
        // Messages a previous run left unsent, read from the device; nothing is sent here.
        await client.outbox.restore()
        return client
    }

    static func defaultStorage() -> Agent44Storage {
        #if canImport(Security)
            return SecureIdentityStorage.default
        #else
            return UserDefaultsStorage()
        #endif
    }

    init(http: Agent44HTTP, identity: IdentityStore, device: DeviceContext, plainIdentityStorage: Bool) {
        self.http = http
        self.identity = identity
        self.plainIdentityStorage = plainIdentityStorage
        let box = Locked(device)
        deviceBox = box
        let deviceFn: @Sendable () -> DeviceContext = { box.get() }
        let outboxRef = Locked<MessageOutbox?>(nil)
        conversations = ConversationsAPI(http: http) { settings in
            // What agent44 says about itself decides whether unsent messages may be retried unasked.
            await MainActor.run { outboxRef.get()?.serverDedupes = settings.idempotentSends }
        }
        help = HelpAPI(http: http, device: deviceFn, identity: identity)
        engagement = EngagementAPI(http: http, device: deviceFn, identity: identity)
        devices = DevicesAPI(http: http, device: deviceFn)
        users = UsersAPI(http: http)
        let events = self.events
        outbox = MessageOutbox(
            sender: conversations,
            read: { key in try? await identity.read(key) },
            write: { key, value in
                do {
                    try await identity.write(key, value)
                } catch {
                    Agent44Log.error(.storage, error, "agent44: saving unsent messages failed: \(error)")
                }
            },
            onSent: { sent in
                if let message = sent.message { events.send(.messageSent(conversationId: sent.thread, message: message)) }
            })
        outboxRef.set(outbox)
    }

    /// Reports `event` on `events`. The SDK's screens call this; apps rarely need to.
    public func emit(_ event: Agent44Event) { events.send(event) }

    // MARK: Local messages

    /// Shows `content` in the chat as a message from the team, on this device only.
    @discardableResult
    public func showMessage(_ content: MessageContent) -> LocalMessage {
        localSeq += 1
        let message = LocalMessage(id: "local_\(localSeq)", content: content, createdAt: Date())
        localMessages.append(message)
        localMessagesChanged.send(())
        return message
    }

    /// Sets `welcomeMessages` from content, dated now.
    public func setWelcomeMessages(_ contents: [MessageContent]) {
        let now = Date()
        welcomeMessages = contents.enumerated().map { i, content in
            LocalMessage(id: "welcome_\(i)", content: content, createdAt: now.addingTimeInterval(Double(i) / 1_000_000))
        }
        localMessagesChanged.send(())
    }

    /// Replaces a local or welcome message's content (to record a picker's choice or a
    /// field's answer).
    public func updateLocalMessage(_ id: String, content: MessageContent) {
        if let i = localMessages.firstIndex(where: { $0.id == id }) {
            localMessages[i] = LocalMessage(id: id, content: content, createdAt: localMessages[i].createdAt)
        } else if let w = welcomeMessages.firstIndex(where: { $0.id == id }) {
            welcomeMessages[w] = LocalMessage(id: id, content: content, createdAt: welcomeMessages[w].createdAt)
        } else {
            return
        }
        localMessagesChanged.send(())
    }

    public func clearLocalMessages() {
        localMessages.removeAll()
        localMessagesChanged.send(())
    }

    // MARK: Identity

    /// Starts a workflow built in agent44 (AI agent › Workflows) whose trigger is "started
    /// by your app", by its id (`slug`): in `conversationId`, else the user's newest open
    /// conversation, else a new one. Returns that conversation with the workflow's first
    /// messages. Throws `Agent44ArgumentError` for a blank slug; `Agent44Error` 404 for an
    /// unknown or turned-off workflow (or one the plan doesn't run), 409 when the
    /// conversation is already in a workflow, 429 when asked too often.
    public func runWorkflow(_ slug: String, conversationId: String? = nil) async throws -> ConversationThread {
        let id = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty { throw Agent44ArgumentError("slug", "must not be empty") }
        var body: JSONObject = [:]
        if let conversationId { body["conversation_id"] = .string(conversationId) }
        let thread = try ConversationsAPI.thread(try await http.postJSON("/v1/workflows/\(ConversationsAPI.encode(id))/run", body: .object(body)))
        conversationActivity.send(thread.conversation.id)
        return thread
    }

    /// Reports news for `conversationId` on `conversationActivity`.
    public func notifyConversationActivity(_ conversationId: String) { conversationActivity.send(conversationId) }

    /// Tells agent44 the app launched, with the device attributes. Marks the SDK as
    /// installed in the dashboard and keeps the user's "last seen" current.
    public func ping(attributes: JSONObject = [:]) async throws {
        try await postIdentify(attributes: attributes)
        emit(.sessionLoaded(sessionId: await identity.anonymousId, userId: await identity.userId))
    }

    /// Signs the user in with your app's own user id and profile. Anything they did
    /// anonymously on this device moves to them.
    ///
    /// Throws `Agent44ArgumentError` for a malformed profile, and `Agent44Error` when
    /// agent44 can't be reached or refuses the sign-in. The previous identity then stays in
    /// place, so calling `identify` again later is safe.
    public func identify(_ user: Agent44User) async throws {
        try user.validate()
        warnIfSignatureInPlainStorage(user)
        let next = try IdentityStore.normalizeUser(user.userId, signature: user.signature, token: user.token)
        let anonymousId = await identity.anonymousId
        // Sent as the new user, but kept only once agent44 has it.
        try await postIdentify(user: next, profile: user.profileJSON(), attributes: user.attributes)
        // A logout() while the call was in flight wins: don't sign back in.
        if await identity.anonymousId != anonymousId { return }
        try await identity.setUser(next.userId, signature: next.userHash, token: next.userToken)
        identityChanges.send(())
        emit(.sessionLoaded(sessionId: await identity.anonymousId, userId: await identity.userId))
    }

    /// Asked for a fresh sign-in token when agent44 answers 401 `identity_token_expired`
    /// (`Agent44.configure`'s `onTokenExpired`). Return nil when there's none (the user
    /// signed out of the provider): the request then stays refused.
    public var onTokenExpired: (@Sendable () async throws -> String?)?

    private var refreshing: Task<Bool, Never>?

    /// Replaces the signed-in user's sign-in token, when the app's provider refreshes it, so
    /// requests rarely meet an expired one. Ignored while nobody is signed in; a blank token
    /// clears the stored one.
    public func updateUserToken(_ token: String?) async throws {
        try await identity.setUserToken(token)
    }

    /// One refresh for every request refused at the same time.
    func refreshToken() async -> Bool {
        if let refreshing { return await refreshing.value }
        let task = Task { await self.askForToken() }
        refreshing = task
        let fresh = await task.value
        refreshing = nil
        return fresh
    }

    private func askForToken() async -> Bool {
        guard let ask = onTokenExpired, await identity.isIdentified else { return false }
        let userId = await identity.userId
        let token: String?
        do {
            token = IdentityStore.normalizeToken(try await ask())
        } catch {
            Agent44Log.error(.userToken, error, "agent44: onTokenExpired failed: \(error)")
            return false
        }
        // A sign-out or another user while the app was asked: that token isn't theirs.
        guard let token, await identity.userId == userId else { return false }
        do {
            try await identity.setUserToken(token)
        } catch {
            Agent44Log.error(.storage, error, "agent44: saving the sign-in token failed: \(error)")
            return false
        }
        return true
    }

    private func warnIfSignatureInPlainStorage(_ user: Agent44User) {
        guard !warnedPlainSignature, plainIdentityStorage, user.signature != nil else { return }
        warnedPlainSignature = true
        Agent44Log.log(
            "agent44: identify() got an identity signature, but the SDK keeps it in UserDefaults, which device backups copy. "
                + "Use the default storage (the Keychain) or pass storage: SecureIdentityStorage(...).")
    }

    /// Sets custom attributes on the current user (merged; `.null` removes a key).
    public func setAttributes(_ attributes: JSONObject) async throws {
        try await postIdentify(attributes: attributes, includeDevice: false)
    }

    /// Signs out: the device gets a new anonymous id, so the next person doesn't see this
    /// user's conversations. Never throws for network errors (telling agent44 afterwards is
    /// best effort); storage errors are thrown as they are.
    public func logout() async throws {
        try await identity.reset()
        clearLocalMessages()
        // The next person on this device mustn't send what this one left unsent.
        await outbox.clear()
        identityChanges.send(())
        do {
            try await ping()
        } catch {
            Agent44Log.error(.ping, error, "agent44: ping after sign-out failed: \(error)")
        }
    }

    /// Overrides what the SDK read about the device (for example a custom app version).
    public func overrideDevice(_ device: DeviceContext) { deviceBox.set(device) }

    private func postIdentify(user: NormalizedUser? = nil, profile: JSONObject = [:], attributes: JSONObject = [:], includeDevice: Bool = true)
        async throws
    {
        let storedUser = await identity.userId
        let storedHash = await identity.userHash
        let userId = user?.userId ?? storedUser
        let userHash = user == nil ? storedHash : user?.userHash
        let storedToken = await identity.userToken
        let userToken = user == nil ? storedToken : user?.userToken
        var payload: JSONObject = ["anonymous_id": .string(await identity.anonymousId)]
        if let userId { payload["external_user_id"] = .string(userId) }
        if let userHash { payload["user_hash"] = .string(userHash) }
        // Only for a sign-in not kept yet: the stored token goes in the X-A44-User-Token header,
        // which a retry after an expired token rebuilds with the fresh one. In the body (encoded
        // once, and read first by the server) it would stay the expired one.
        if user != nil, userId != nil, let userToken { payload["user_token"] = .string(userToken) }
        payload.merge(profile) { _, new in new }
        var attrs: JSONObject = includeDevice ? device.attributes() : [:]
        attrs.merge(attributes) { _, new in new }
        payload["attributes"] = .object(attrs)
        let headers: [String: String]? = user == nil ? nil : await identity.headers(userId: userId, userHash: userHash, userToken: userToken)
        try await http.postJSON("/v1/identify", body: .object(payload), identity: headers)
    }

    public func close() { outbox.close() }
}

/// Why `publicKey` can't be a public SDK key, or nil when it looks like one. Catches
/// mistakes only (empty, a secret key, a stray character); the server decides whether the
/// key is valid. Never includes the key itself.
public func publicKeyProblem(_ publicKey: String) -> String? {
    if publicKey.isEmpty { return "publicKey is empty: pass the public SDK key (a44_pub_…) from Settings › Apps" }
    if publicKey.hasPrefix("a44_sec_") {
        return "publicKey is a secret key (a44_sec_…), which must never ship in an app: pass the public SDK key (a44_pub_…) from Settings › Apps"
    }
    if publicKey.range(of: #"^a44_pub_[A-Za-z0-9_-]{16,256}$"#, options: .regularExpression) == nil {
        return "publicKey is not a public SDK key (a44_pub_…); find it in Settings › Apps"
    }
    return nil
}
