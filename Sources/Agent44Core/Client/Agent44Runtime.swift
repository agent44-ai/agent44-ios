import Foundation

/// What an agent44 notification is about (its `a44_type`).
public enum Agent44PushType: String, Sendable {
    /// A reply in a conversation: `a44_conversation_id`, `a44_message_id`.
    case reply
    /// A push campaign: `a44_message_id`, and `a44_url` when it has a link.
    case campaign
}

/// Reading agent44's notification payloads (`docs/sdk/push-notifications.md`).
public enum Agent44PushPayload {
    /// The notification's agent44 type, or nil when it isn't from agent44.
    public static func type(_ data: [AnyHashable: Any]) -> Agent44PushType? {
        (data["a44_type"] as? String).flatMap(Agent44PushType.init(rawValue:))
    }

    public static func conversationId(_ data: [AnyHashable: Any]) -> String? {
        guard let id = data["a44_conversation_id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    public static func messageId(_ data: [AnyHashable: Any]) -> String? {
        guard let id = data["a44_message_id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    /// A campaign's image (`a44_image`), when it has one: always `https://`.
    public static func imageURL(_ data: [AnyHashable: Any]) -> URL? {
        guard let text = data["a44_image"] as? String, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme?.lowercased() == "https", !(url.host ?? "").isEmpty
        else { return nil }
        return url
    }

    public static func url(_ data: [AnyHashable: Any]) -> URL? {
        (data["a44_url"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// The agent44 keys as strings, for `Agent44Event.pushReceived`.
    public static func strings(_ data: [AnyHashable: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in data {
            guard let k = key as? String, k.hasPrefix("a44_"), let v = value as? String else { continue }
            out[k] = v
        }
        return out
    }

    /// An APNs device token as lowercase hex.
    public static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

    /// A token given as text: trimmed, lowercased when it's hex.
    public static func normalize(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHex = !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
        return isHex ? trimmed.lowercased() : trimmed
    }
}

/// Everything the `Agent44` facade does that isn't drawing: the client, the launch work,
/// identity, push tokens, the unread count and settings. One per app, `Agent44Runtime.shared`.
@MainActor
public final class Agent44Runtime {
    public static let shared = Agent44Runtime()

    public init() {}

    public private(set) var client: Agent44Client?
    /// The messenger's settings from the dashboard, once loaded.
    public private(set) var settings: MessengerSettings? {
        didSet { if settings != oldValue { settingsChanged.send(()) } }
    }
    /// Conversations with replies the user hasn't read.
    public private(set) var unreadCount = 0 {
        didSet { if unreadCount != oldValue { unreadCountChanged.send(unreadCount) } }
    }
    /// Whether `configure` failed in a release build, leaving the SDK off.
    public private(set) var disabled = false
    public private(set) var deepLinkSchemes: Set<String> = []
    public private(set) var inAppMessages: InAppMessageCoordinator?

    public let settingsChanged = EventHub<Void>()
    public let unreadCountChanged = EventHub<Int>()
    /// Every client's events, also across a new `configure`.
    public let events = EventHub<Agent44Event>()

    /// Called when a tapped reply should open (the UI shows the conversation). Returns
    /// false when there's nowhere to show it yet, so it's tried again shortly.
    public var openConversation: ((String) -> Bool)?

    private var eventsSubscription: EventSubscription?
    private var identitySubscription: EventSubscription?
    private var pushToken: String?
    private var pushEnabled = true
    private var pushEnvironment: String?
    private var loadingSettings: Task<Void, Never>?
    private var pendingPushTap: (conversationId: String, tappedAt: Date)?
    private var pendingTimer: Task<Void, Never>?

    static let pushTokenKey = "push.token"
    static let pushEnabledKey = "push.enabled"
    static let pushEnvironmentKey = "push.environment"
    static let pushRegisteredKey = "push.registered"
    static let pushTapPatience: TimeInterval = 30

    public var isConfigured: Bool { client != nil }

    /// Starts the SDK. Throws `Agent44ArgumentError` for a bad key or scheme, and storage
    /// errors as they are; never waits on the network (launch work runs in the background).
    public func configure(
        publicKey: String,
        baseURL: URL? = nil,
        storage: Agent44Storage? = nil,
        transport: HTTPTransport? = nil,
        device: DeviceContext? = nil,
        welcomeMessages: [MessageContent] = [],
        deepLinkSchemes: [String] = [],
        capabilities: Set<String> = [],
        chatCapabilities: Set<String> = [],
        onTokenExpired: (@Sendable () async throws -> String?)? = nil,
        showInAppMessages: Bool = true,
        presenter: InAppMessagePresenter? = nil,
        onInAppMessage: InAppMessageHandler? = nil
    ) async throws {
        teardown()
        do {
            self.deepLinkSchemes = try Agent44Links.parseDeepLinkSchemes(deepLinkSchemes)
            let key = publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if let problem = publicKeyProblem(key) { throw Agent44ArgumentError("publicKey", problem) }
            let client = try await Agent44Client.create(publicKey: key, baseURL: baseURL, storage: storage, transport: transport, device: device)
            disabled = false
            self.client = client
            let events = self.events
            eventsSubscription = client.events.observe { events.send($0) }
            if !welcomeMessages.isEmpty { client.setWelcomeMessages(welcomeMessages) }
            client.onTokenExpired = onTokenExpired
            // What the app's chat can draw (the AI agent's confirm cards).
            client.conversations.capabilities = chatCapabilities
            inAppMessages = InAppMessageCoordinator(
                client: client, presenter: presenter, handler: onInAppMessage,
                prepare: { [weak self] in
                    guard let self, self.settings == nil else { return }
                    await self.loadSettings()
                })
            identitySubscription = client.identityChanges.observe { [weak self] _ in Task { @MainActor in await self?.refreshUnreadCount() } }
            pushToken = try await client.identity.read(Self.pushTokenKey)
            pushEnabled = try await client.identity.read(Self.pushEnabledKey) != "false"
            pushEnvironment = try await client.identity.read(Self.pushEnvironmentKey)
            // What the app's screens can show: agent44 sends nothing that needs more.
            client.engagement.capabilities = capabilities.union(self.deepLinkSchemes.isEmpty ? [] : ["deep_link"])
            client.engagement.pushGranted = pushToken != nil && pushEnabled

            // Launch work runs in the background: configure never waits on the network.
            // The push token is registered again at every launch, as the push API asks.
            Task {
                do {
                    try await client.ping()
                } catch {
                    keyRefused(error)
                    Agent44Log.error(.ping, error, "agent44: launch ping failed: \(error)")
                }
                await syncPushToken(force: true)
            }
            // Messages the last run left unsent go now, if agent44 says a repeat is safe:
            // loading its settings tells the outbox, which then sends.
            if !client.outbox.isEmpty { Task { _ = try? await client.conversations.settings() } }
            Task { await loadSettings() }
            Task { await refreshUnreadCount() }
            if showInAppMessages { Task { await inAppMessages?.check() } }
            if pendingPushTap != nil { openPendingPushTap() }
        } catch {
            teardown()
            pushToken = nil
            pendingPushTap = nil
            disabled = true
            throw error
        }
    }

    /// Marks the SDK off after a failed configure (release builds).
    public func markDisabled() {
        disabled = true
        pendingPushTap = nil
    }

    // MARK: Identity

    public func identify(_ user: Agent44User) async throws {
        guard let client else { throw Agent44NotConfiguredError() }
        let previous = await client.identity.userId
        try await client.identify(user)
        // A reply tapped for the previous user doesn't open for the next one.
        let current = await client.identity.userId
        if previous != nil, current != previous { pendingPushTap = nil }
        await syncPushToken(force: true)
    }

    public func logout() async throws {
        pendingPushTap = nil
        guard let client else {
            unreadCount = 0
            return
        }
        if let token = pushToken {
            do {
                try await client.devices.unregister(token)
            } catch {
                Agent44Log.error(.pushToken, Self.withoutCause(error), "agent44: unregistering the push token failed: \(error)")
            }
        }
        try await client.identity.write(Self.pushRegisteredKey, nil)
        try await client.logout()
        unreadCount = 0
        await syncPushToken(force: true)
    }

    /// The app tracked an event: an in-app message waiting for it shows now.
    public func eventTracked(_ name: String) {
        guard let coordinator = inAppMessages else { return }
        Task { await coordinator.onEvent(name) }
    }

    // MARK: Unread and settings

    /// Reloads `unreadCount`. Never throws: offline, the last count stays.
    public func refreshUnreadCount() async {
        guard let client else { return }
        do {
            unreadCount = try await client.conversations.list().filter(\.unread).count
        } catch {
            Agent44Log.error(.unreadCount, error, "agent44: refreshing the unread count failed: \(error)")
        }
    }

    /// Sets `unreadCount` from conversations a screen loaded.
    public func updateUnread(from conversations: [Conversation]) { unreadCount = conversations.filter(\.unread).count }

    /// Loads `settings`. Calls while a load is under way share it.
    /// Called when agent44 refuses the public SDK key (a 401 at launch): the UI shows how
    /// to get a key in place of its screens.
    public var onKeyRefused: ((Agent44Error) -> Void)?

    private func keyRefused(_ error: Error) {
        if let error = error as? Agent44Error, error.isInvalidKey { onKeyRefused?(error) }
    }

    public func loadSettings() async {
        if let loadingSettings { return await loadingSettings.value }
        guard let client else { return }
        let task = Task { @MainActor in
            do {
                self.settings = try await client.conversations.settings()
            } catch {
                self.keyRefused(error)
                Agent44Log.error(.settings, error, "agent44: loading the messenger's settings failed: \(error)")
            }
        }
        loadingSettings = task
        await task.value
        loadingSettings = nil
    }

    /// The app came back to the foreground.
    public func appDidBecomeActive() {
        guard let client else { return }
        Task { await refreshUnreadCount() }
        // A launch check that didn't finish (offline) runs again; a finished one doesn't.
        Task { await inAppMessages?.retryIfIncomplete() }
        // Messages that couldn't be sent for want of a connection go out again.
        client.outbox.retryFailed()
        openPendingPushTap()
    }

    // MARK: Push

    /// Hands the SDK this device's APNs token. `sandbox` is true for development-signed
    /// builds (default: debug builds). Never throws: registering is best effort.
    public func setPushToken(_ token: String, sandbox: Bool? = nil, enabled: Bool = true) async {
        guard let client else { return }
        let cleaned = Agent44PushPayload.normalize(token)
        let environment = client.device.isIOS ? ((sandbox ?? Agent44Log.isDebugBuild) ? "sandbox" : "production") : nil
        do {
            if cleaned != pushToken {
                pushToken = cleaned
                try await client.identity.write(Self.pushTokenKey, cleaned)
            }
            pushEnabled = enabled
            pushEnvironment = environment
            client.engagement.pushGranted = enabled
            try await client.identity.write(Self.pushEnabledKey, enabled ? "true" : "false")
            try await client.identity.write(Self.pushEnvironmentKey, environment)
        } catch {
            Agent44Log.error(.storage, error, "agent44: saving the push token failed: \(error)")
        }
        await syncPushToken()
    }

    func syncPushToken(force: Bool = false) async {
        guard let client, let token = pushToken else { return }
        let userId = await client.identity.userId
        let anonymousId = await client.identity.anonymousId
        let who = userId ?? anonymousId
        let registeredFor = "\(who):\(token):\(pushEnabled):\(pushEnvironment ?? "null")"
        if !force, (try? await client.identity.read(Self.pushRegisteredKey)) == registeredFor { return }
        do {
            try await client.devices.register(token, environment: pushEnvironment, enabled: pushEnabled)
            try await client.identity.write(Self.pushRegisteredKey, registeredFor)
        } catch {
            Agent44Log.error(.pushToken, Self.withoutCause(error), "agent44: registering the push token failed: \(error)")
        }
    }

    /// The user tapped a notification. A reply opens its conversation (now, or once the SDK
    /// and a window are ready, within 30 seconds); a campaign counts as opened and returns
    /// its link when the SDK may open it. Returns whether `data` is agent44's.
    public func handlePushTap(_ data: [AnyHashable: Any]) -> (handled: Bool, link: URL?) {
        switch Agent44PushPayload.type(data) {
        case .reply:
            guard let id = Agent44PushPayload.conversationId(data), !disabled else { return (false, nil) }
            pendingPushTap = (id, Date())
            openPendingPushTap()
            return (true, nil)
        case .campaign:
            if let messageId = Agent44PushPayload.messageId(data), let client {
                Task { await client.engagement.track(messageId, .clicked) }
            }
            guard let url = Agent44PushPayload.url(data), url.scheme != nil else { return (true, nil) }
            guard Agent44Links.isAllowedCampaignLink(url, schemes: deepLinkSchemes) else {
                let list = deepLinkSchemes.isEmpty ? "none" : deepLinkSchemes.sorted().joined(separator: ", ")
                Agent44Log.log("agent44: ignored the campaign link \(url): only https:// links and the deepLinkSchemes given to configure (\(list)) are opened.")
                return (true, nil)
            }
            return (true, url)
        case nil:
            return (false, nil)
        }
    }

    /// A notification arrived while the app is open. Returns whether to show it: false for
    /// anything not from agent44, and for a reply whose conversation is already on screen.
    public func handleForegroundPush(_ data: [AnyHashable: Any]) -> Bool {
        guard let type = Agent44PushPayload.type(data) else { return false }
        client?.emit(.pushReceived(data: Agent44PushPayload.strings(data)))
        if type == .campaign { return true }
        Task { await refreshUnreadCount() }
        if let id = Agent44PushPayload.conversationId(data) {
            client?.notifyConversationActivity(id)
            return !ConversationController.isOpen(id)
        }
        return true
    }

    /// Opens the conversation of a reply tapped earlier when the SDK is on and there's a
    /// window; until then, checks again shortly.
    func openPendingPushTap() {
        guard let pending = pendingPushTap else { return }
        if disabled {
            pendingPushTap = nil
            return
        }
        if Date().timeIntervalSince(pending.tappedAt) > Self.pushTapPatience {
            Agent44Log.log("agent44: a tapped reply wasn't opened: configure or the app's window wasn't ready within 30 seconds.")
            pendingPushTap = nil
            return
        }
        if client != nil, openConversation?(pending.conversationId) == true {
            pendingPushTap = nil
            return
        }
        pendingTimer?.cancel()
        pendingTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.openPendingPushTap()
        }
    }

    /// `error` without its cause, for push token failures: a network error's cause can
    /// name the request's URL.
    static func withoutCause(_ error: Error) -> Error {
        guard let e = error as? Agent44Error, e.cause != nil else { return error }
        return Agent44Error(e.message, statusCode: e.statusCode)
    }

    public func teardown() {
        eventsSubscription?.cancel()
        eventsSubscription = nil
        identitySubscription?.cancel()
        identitySubscription = nil
        client?.close()
        client = nil
        settings = nil
        loadingSettings = nil
        inAppMessages = nil
    }
}
