#if canImport(UIKit)
    import Combine
    import SwiftUI
    import UIKit
    import UserNotifications
    import Agent44Core

    /// What SwiftUI views observe: the unread count and the workspace's settings.
    @MainActor
    public final class Agent44State: ObservableObject {
        public static let shared = Agent44State()

        /// Conversations with replies the user hasn't read.
        @Published public internal(set) var unreadCount = 0
        /// The messenger's settings (name, brand colour, launcher position), once loaded.
        @Published public internal(set) var settings: MessengerSettings? {
            didSet {
                if let color = settings?.brandColor, !color.isEmpty { UserDefaults.standard.set(color, forKey: Self.brandColorKey) }
            }
        }

        /// The brand colour to draw with: the loaded settings', else the one from the last launch,
        /// so the launcher doesn't flash the default blue while the settings load.
        var brandColor: String? { settings?.brandColor ?? UserDefaults.standard.string(forKey: Self.brandColorKey) }
        private static let brandColorKey = "agent44.lastBrandColor"
        /// Whether the SDK is on.
        @Published public internal(set) var isConfigured = false
        /// What's wrong with the public SDK key given to `configure`, or nil. The SDK's
        /// screens show it, with how to get a key.
        @Published public internal(set) var keyProblem: String?
    }

    /// agent44 for iOS.
    ///
    /// ```swift
    /// Agent44.configure(publicKey: "a44_pub_…")
    /// try await Agent44.identify(userId: user.id, email: user.email, signature: user.agent44Hash)
    ///
    /// Agent44.openChat()
    /// Agent44.showMessenger()
    /// Agent44.showHelpCenter()
    /// ```
    ///
    /// ## When configure fails
    ///
    /// `configure` never stops an app from starting over its key: a missing, malformed or
    /// refused key is logged, and the SDK's screens show "agent44 isn't set up" with, in
    /// debug builds, how to get a key. In debug builds a bad deep-link scheme stops at an
    /// assertion, so you notice. In release builds it's
    /// logged and the SDK stays off for the launch: `isConfigured` is false, screens don't
    /// open, and the other calls do nothing (the throwing ones throw `Agent44NotConfiguredError`).
    ///
    /// ## Errors
    ///
    /// Only `identify`, `setAttributes`, `setSegments` and `runWorkflow` throw
    /// `Agent44Error` (agent44 can't be reached, or refused the call). `logout`,
    /// `trackEvent`, `setPushToken`, `checkInAppMessages`, `refreshUnreadCount`, the push
    /// handlers and the screens never throw for network errors. Bad arguments throw
    /// `Agent44ArgumentError`.
    ///
    /// ## Links
    ///
    /// The SDK's screens open a link from a message, an attachment, a help article or an
    /// update only when it's `https://`, `http://`, `mailto:` or `tel:`, or a deep link with
    /// one of the `deepLinkSchemes` given to `configure`. Push campaign links are stricter:
    /// `https://` or your deep links.
    @MainActor
    public enum Agent44 {
        private static var runtime: Agent44Runtime { .shared }
        private static var configuring: Task<Void, Never>?
        private static var theme = Agent44Theme()
        private static var strings = Agent44Strings()
        private static var context: SDKContext?
        private static var presenter: UIKitInAppPresenter?
        private static var observers: [NSObjectProtocol] = []
        private static var subscriptions: [EventSubscription] = []
        private static let eventSubject = PassthroughSubject<Agent44Event, Never>()

        /// Whether `configure` finished and the SDK is on.
        public static var isConfigured: Bool { runtime.isConfigured }

        /// The headless client, for building your own screens. Nil while the SDK is off.
        public static var client: Agent44Client? { runtime.client }

        /// Conversations with replies the user hasn't read. Updated when the app comes to
        /// the foreground, after a push, when the messenger closes and whenever it loads.
        public static var unreadCount: Int { runtime.unreadCount }

        /// `unreadCount` as it changes, for UIKit badges. SwiftUI views can observe
        /// `Agent44State.shared` instead.
        public static var unreadCountPublisher: AnyPublisher<Int, Never> { Agent44State.shared.$unreadCount.removeDuplicates().eraseToAnyPublisher() }

        /// What happens in the SDK: sessions loading, chats opening and closing, messages
        /// sent and received, pushes, answers to pickers and fields. Each call is a new
        /// stream; listen any time, even before `configure`.
        public static var events: AsyncStream<Agent44Event> { runtime.events.stream() }

        /// `events` as a Combine publisher.
        public static var eventsPublisher: AnyPublisher<Agent44Event, Never> { eventSubject.eraseToAnyPublisher() }

        /// This device's session id (its anonymous id). It changes on `logout`. Empty while the SDK is off.
        public static func sessionId() async -> String { await runtime.client?.identity.anonymousId ?? "" }

        // MARK: Setup

        /// Sets the SDK up. Call once, early (in `application(_:didFinishLaunchingWithOptions:)`
        /// or your `App`'s `init`). Never waits on the network: launch work runs in the
        /// background, and calls made meanwhile wait for it.
        ///
        /// - Parameters:
        ///   - publicKey: the app's public SDK key from Settings › Apps (`a44_pub_…`).
        ///   - theme, strings: the screens' look and text.
        ///   - showInAppMessages: fetch and show this launch's in-app message (force update,
        ///     What's New…) right away. Turn off to call `checkInAppMessages()` yourself.
        ///   - onInAppMessage: return true to draw a message yourself instead.
        ///   - welcomeMessages: messages from the team that open every new conversation, on
        ///     this device only.
        ///   - deepLinkSchemes: your app's own URL schemes (`myapp` for `myapp://…`).
        ///   - onError: called for each failure the SDK recovers from and otherwise only logs,
        ///     in release builds too, never with message contents, tokens or signatures.
        ///   - onTokenExpired: for a workspace that proves users with a sign-in provider
        ///     (`Agent44User.token`), returns a fresh token when agent44 says the stored one has
        ///     expired (Firebase: `try await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true).token`),
        ///     or nil when there's none. The refused request is then sent again, once.
        ///     Concurrent refusals share one call.
        ///   - storage: where the SDK keeps its values. Default: the Keychain for the signed-in
        ///     user, signature and sign-in token, UserDefaults for the rest.
        @discardableResult
        public static func configure(
            publicKey: String,
            theme: Agent44Theme = Agent44Theme(),
            strings: Agent44Strings = Agent44Strings(),
            showInAppMessages: Bool = true,
            onInAppMessage: InAppMessageHandler? = nil,
            welcomeMessages: [MessageContent] = [],
            deepLinkSchemes: [String] = [],
            onError: Agent44ErrorHandler? = nil,
            onTokenExpired: (@Sendable () async throws -> String?)? = nil,
            baseURL: URL? = nil,
            storage: Agent44Storage? = nil,
            transport: HTTPTransport? = nil,
            device: DeviceContext? = nil
        ) -> Task<Void, Never> {
            Agent44Log.setErrorHandler(onError)
            self.theme = theme
            self.strings = strings
            let previous = configuring
            let task = Task { @MainActor in
                await previous?.value
                teardown()
                let presenter = UIKitInAppPresenter(context: { Agent44.context })
                self.presenter = presenter
                Agent44State.shared.keyProblem = nil
                runtime.onKeyRefused = { error in
                    Task { @MainActor in
                        Agent44State.shared.keyProblem =
                            "agent44 refused the public SDK key: \(error.message). Check it was copied whole, and is for this workspace."
                    }
                }
                do {
                    try await runtime.configure(
                        publicKey: publicKey, baseURL: baseURL, storage: storage, transport: transport, device: device,
                        welcomeMessages: welcomeMessages, deepLinkSchemes: deepLinkSchemes,
                        // What these screens can show: agent44 sends nothing that needs more.
                        capabilities: ["survey", "triggers", "push_prompt", "open_chat"],
                        // The chat draws the AI agent's confirm cards.
                        chatCapabilities: ["confirm_card"], onTokenExpired: onTokenExpired, showInAppMessages: false,
                        presenter: presenter, onInAppMessage: onInAppMessage)
                } catch {
                    Agent44Log.error(.configure, error, "agent44: configure failed, so the SDK is off for this launch: \(error)")
                    // A bad key doesn't stop the app, even in debug builds: the SDK's screens
                    // show it, with how to get a key (KeySetupView).
                    if let argument = error as? Agent44ArgumentError, argument.name == "publicKey" {
                        Agent44State.shared.keyProblem = argument.message
                    }
                    Agent44State.shared.isConfigured = false
                    #if DEBUG
                        if let argument = error as? Agent44ArgumentError, argument.name != "publicKey" { assertionFailure("agent44: \(error)") }
                    #endif
                    return
                }
                guard let client = runtime.client else { return }
                let context = SDKContext(client: client, theme: theme, strings: strings, settings: nil, deepLinkSchemes: runtime.deepLinkSchemes)
                context.onContactTeam = { Agent44.openChat() }
                context.onOpenConversation = { Agent44.showConversation($0) }
                self.context = context
                runtime.openConversation = { id in
                    guard Presenter.topViewController() != nil else { return false }
                    return Agent44.showConversation(id)
                }
                subscribe()
                Agent44State.shared.isConfigured = true
                if showInAppMessages {
                    // After the first frame, once the app's window is up.
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    await runtime.inAppMessages?.check()
                }
            }
            configuring = task
            return task
        }

        /// Waits for `configure` to finish (successfully or not).
        public static func ready() async { await configuring?.value }

        private static func subscribe() {
            let state = Agent44State.shared
            subscriptions = [
                runtime.unreadCountChanged.observe { count in Task { @MainActor in state.unreadCount = count } },
                runtime.settingsChanged.observe { _ in
                    Task { @MainActor in
                        state.settings = runtime.settings
                        if let settings = runtime.settings { context?.settings = settings }
                    }
                },
                runtime.events.observe { event in Task { @MainActor in eventSubject.send(event) } },
            ]
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                    Task { @MainActor in runtime.appDidBecomeActive() }
                }
            ]
        }

        private static func teardown() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            subscriptions.forEach { $0.cancel() }
            subscriptions = []
            context = nil
            runtime.teardown()
            Agent44State.shared.isConfigured = false
            Agent44State.shared.settings = nil
        }

        /// The SDK is on (after waiting for `configure`), else logs `what` was skipped.
        private static func ready(_ what: String) async -> Bool {
            await configuring?.value
            if runtime.isConfigured { return true }
            Agent44Log.log("agent44: \(what) skipped: the SDK is off (\(runtime.disabled ? "configure failed at launch" : "configure has not been called")).")
            return false
        }

        // MARK: Identity

        /// Signs the user in with your app's own user id and profile. Anything they did
        /// anonymously on this device moves to them. Pass `signature` (new workspaces enforce
        /// identity verification).
        ///
        /// Throws `Agent44ArgumentError` for a malformed profile and `Agent44Error` when
        /// agent44 can't be reached or refuses the sign-in (a 401 when the workspace enforces
        /// verification and the signature is missing or wrong). The previous identity then
        /// stays in place, so call it again later.
        public static func identify(_ user: Agent44User) async throws {
            guard await ready("identify") else { throw Agent44NotConfiguredError() }
            try await runtime.identify(user)
        }

        /// `identify` with the profile's fields.
        public static func identify(
            userId: String, email: String? = nil, name: String? = nil, phone: String? = nil, avatarUrl: String? = nil,
            company: Agent44Company? = nil, signature: String? = nil, token: String? = nil, attributes: JSONObject = [:]
        ) async throws {
            try await identify(
                Agent44User(
                    userId: userId, email: email, name: name, phone: phone, avatarUrl: avatarUrl, company: company, signature: signature, token: token,
                    attributes: attributes))
        }

        /// Replaces the signed-in user's sign-in token (`Agent44User.token`). Call it whenever
        /// your sign-in provider refreshes the token (Firebase `addIDTokenDidChangeListener`,
        /// Supabase `authStateChanges`), so requests rarely meet an expired one. Does nothing
        /// while nobody is signed in, or when the SDK is off.
        public static func updateUserToken(_ token: String?) async {
            guard await ready("updateUserToken"), let client = runtime.client else { return }
            do {
                try await client.updateUserToken(token)
            } catch {
                Agent44Log.error(.storage, error, "agent44: saving the sign-in token failed: \(error)")
            }
        }

        /// Signs the user out (call it when they sign out of your app). Push notifications
        /// for them stop on this device. Never throws for network errors.
        public static func logout() async {
            guard await ready("logout") else {
                Agent44State.shared.unreadCount = 0
                return
            }
            do {
                try await runtime.logout()
            } catch {
                Agent44Log.error(.storage, error, "agent44: signing out on the device failed: \(error)")
            }
        }

        /// Sets custom attributes on the current user. A `.null` value removes one.
        public static func setAttributes(_ attributes: JSONObject) async throws {
            guard await ready("setAttributes"), let client = runtime.client else { throw Agent44NotConfiguredError() }
            try await client.setAttributes(attributes)
        }

        /// Tags the user with segments (`vip`, `beta`…), shown in agent44 as SDK segments.
        /// Added, or with `overwrite` replacing them. A user can have at most 50.
        public static func setSegments(_ segments: [String], overwrite: Bool = false) async throws {
            guard await ready("setSegments"), let client = runtime.client else { throw Agent44NotConfiguredError() }
            try await client.users.setSegments(segments, overwrite: overwrite)
        }

        /// Adds an event to the user's timeline ("Checkout failed"). Best effort: never
        /// throws for network errors. An invalid name throws `Agent44ArgumentError`.
        public static func trackEvent(_ name: String, data: JSONObject = [:], color: Agent44EventColor = .blue) async throws {
            _ = try UsersAPI.validEventName(name)
            guard await ready("trackEvent"), let client = runtime.client else { return }
            // An in-app message waiting for this event shows now, without waiting on the network.
            runtime.eventTracked(name)
            try await client.users.trackEvent(name, data: data, color: color)
        }

        /// Shows `content` in the chat as a message from the team, on this device only. A
        /// picker's choice or a field's answer is sent as the user's reply.
        public static func showMessage(_ content: MessageContent) {
            guard let client = runtime.client else { return Agent44Log.log("agent44: showMessage skipped: the SDK is off.") }
            client.showMessage(content)
        }

        /// Starts a workflow built in agent44 (AI agent › Workflows) whose trigger is
        /// "started by your app", by its id, in the user's open conversation or a new one,
        /// and opens the chat on it. Throws `Agent44Error` 404 for an unknown or turned-off
        /// workflow (or one the plan doesn't run), 409 when the conversation is already in one.
        @discardableResult
        public static func runWorkflow(_ slug: String, open: Bool = true) async throws -> ConversationThread {
            guard await ready("runWorkflow"), let client = runtime.client else { throw Agent44Error("agent44 isn't configured") }
            let thread = try await client.runWorkflow(slug)
            if open, !ConversationController.isOpen(thread.conversation.id) { showConversation(thread.conversation.id) }
            return thread
        }

        // MARK: Screens

        // Every screen opens at once (it shows its own loading state). Asking for the same
        // screen again while it's on top does nothing. `from` is the view controller to
        // present from; default: the app's top one.

        /// The chat: the user's latest open conversation, or a new one. `message` prefills the box.
        public static func openChat(message: String? = nil, from: UIViewController? = nil) {
            present(request: "chat", from: from) { ConversationScreen(context: $0, resumeLatest: true, initialMessage: message) }
        }

        /// The messenger: home, messages, help and updates tabs.
        public static func showMessenger(tab: MessengerTab = .home, from: UIViewController? = nil) {
            present(request: "messenger", from: from) { _ in MessengerScreen(initialTab: tab) }
        }

        /// A new conversation, optionally with a prefilled message.
        public static func showNewConversation(message: String? = nil, from: UIViewController? = nil) {
            present(request: "new-conversation", from: from) { ConversationScreen(context: $0, initialMessage: message) }
        }

        /// One conversation.
        @discardableResult
        public static func showConversation(_ conversationId: String, from: UIViewController? = nil) -> Bool {
            present(request: "conversation:\(conversationId)", from: from) { ConversationScreen(context: $0, conversationId: conversationId) }
        }

        /// The user's conversations.
        public static func showConversations(from: UIViewController? = nil) {
            present(request: "conversations", from: from) { _ in ConversationListView(revision: 0) { Agent44.showNewConversation() } }
        }

        /// The help center. `tabId` opens one of its tabs.
        public static func showHelpCenter(tabId: String? = nil, from: UIViewController? = nil) {
            present(request: "help:\(tabId ?? "")", from: from) { _ in HelpCenterView(tabId: tabId) }
        }

        /// One help article by its public id (the 10 characters after `/articles/` in its address).
        public static func showArticle(_ articleId: String, from: UIViewController? = nil) {
            present(request: "article:\(articleId)", from: from) { _ in ArticleScreen(articleId: articleId, title: nil, url: nil) }
        }

        /// Search help.
        public static func showHelpSearch(query: String = "", from: UIViewController? = nil) {
            present(request: "help-search", from: from) { _ in HelpSearchScreen(query: query) }
        }

        /// Ask AI a question.
        public static func showAskAi(question: String? = nil, from: UIViewController? = nil) {
            present(request: "ask-ai", from: from) { _ in AskAiScreen(question: question) }
        }

        /// What's new: every update for this app version and platform.
        public static func showChangelog(from: UIViewController? = nil) {
            present(request: "changelog", from: from) { _ in ChangelogView() }
        }

        /// One post from the messenger's news.
        public static func showPost(_ postId: String, from: UIViewController? = nil) {
            present(request: "post:\(postId)", from: from) { _ in PostScreen(postId: postId, title: nil, showsBack: false) }
        }

        static func present<V: View>(_ view: V, request: String) {
            present(request: request, from: nil) { _ in view }
        }

        @discardableResult
        private static func present<V: View>(request: String, from: UIViewController?, _ make: @escaping (SDKContext) -> V) -> Bool {
            guard let context, Agent44State.shared.keyProblem == nil else {
                if let problem = Agent44State.shared.keyProblem, let host = from ?? Presenter.topViewController() {
                    Agent44Log.log("agent44: showing the key problem in place of a screen: \(problem)")
                    let box = WeakBox<UIViewController>()
                    let hosting = UIHostingController(rootView: KeySetupView(problem: problem) { box.value?.dismiss(animated: true) })
                    box.value = hosting
                    hosting.modalPresentationStyle = .fullScreen
                    host.present(hosting, animated: !UIAccessibility.isReduceMotionEnabled)
                    return true
                }
                Agent44Log.log("agent44: Opening a screen skipped: the SDK is \(runtime.disabled ? "off" : "not configured yet").")
                return false
            }
            if runtime.settings == nil { Task { @MainActor in await runtime.loadSettings() } }
            return Presenter.show(make(context), context: context, request: request, from: from) {
                Task { @MainActor in await runtime.refreshUnreadCount() }
            }
        }

        /// An SDK screen inside your own layout (a tab, say): the messenger, the help center or
        /// the changelog, with the SDK's look. Draws nothing while the SDK is off.
        public static func embedded(_ screen: EmbeddedScreen) -> some View { Agent44EmbeddedView(screen: screen) }

        public enum EmbeddedScreen: Sendable {
            case messenger, conversations, helpCenter, changelog
        }

        static var currentContext: SDKContext? { context }

        // MARK: In-app messages

        /// Fetches this launch's in-app message and shows it. Runs once per launch unless
        /// `force`. Returns the message shown, or nil. Never throws.
        @discardableResult
        public static func checkInAppMessages(force: Bool = false) async -> InAppMessage? {
            guard await ready("checkInAppMessages") else { return nil }
            return await runtime.inAppMessages?.check(force: force)
        }

        // MARK: Unread

        /// Reloads `unreadCount`. Never throws: offline, the last count stays.
        public static func refreshUnreadCount() async { await runtime.refreshUnreadCount() }

        // MARK: Push notifications

        /// Hands the SDK this device's APNs token (from
        /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`), so replies
        /// and push campaigns reach the user. `sandbox` is true for development-signed builds
        /// (default: debug builds). Pass `enabled` false when the user turned notifications off.
        public static func setPushToken(_ deviceToken: Data, sandbox: Bool? = nil, enabled: Bool = true) async {
            await setPushToken(Agent44PushPayload.hex(deviceToken), sandbox: sandbox, enabled: enabled)
        }

        /// `setPushToken` with the token as hex.
        public static func setPushToken(_ hexToken: String, sandbox: Bool? = nil, enabled: Bool = true) async {
            guard await ready("setPushToken") else { return }
            await runtime.setPushToken(hexToken, sandbox: sandbox, enabled: enabled)
        }

        /// Whether a notification came from agent44 (its payload has `a44_type`).
        public static func isAgent44Push(_ userInfo: [AnyHashable: Any]) -> Bool { Agent44PushPayload.type(userInfo) != nil }

        /// Call when the user taps a notification (`userNotificationCenter(_:didReceive:…)`).
        ///
        /// A reply opens its conversation, now or as soon as the SDK and a window are ready
        /// (within 30 seconds), so it's safe to call at launch. A campaign counts as opened and
        /// opens its link when it's `https://` or one of your deep links; pass `openURL` to
        /// handle the link yourself. Returns whether the notification was agent44's.
        @discardableResult
        public static func handlePushTap(_ userInfo: [AnyHashable: Any], openURL: ((URL) -> Void)? = nil) -> Bool {
            let result = runtime.handlePushTap(userInfo)
            if let link = result.link {
                if let openURL { openURL(link) } else { UIApplication.shared.open(link) }
            }
            return result.handled
        }

        /// `handlePushTap` with the notification's response.
        @discardableResult
        public static func handle(_ response: UNNotificationResponse, openURL: ((URL) -> Void)? = nil) -> Bool {
            handlePushTap(response.notification.request.content.userInfo, openURL: openURL)
        }

        /// Call when a notification arrives while the app is open
        /// (`userNotificationCenter(_:willPresent:…)`). Refreshes the unread count and, for a
        /// reply, its conversation. Returns whether to show it: false for anything not from
        /// agent44, and for a reply whose conversation is already on screen.
        public static func handleForegroundPush(_ userInfo: [AnyHashable: Any]) -> Bool { runtime.handleForegroundPush(userInfo) }

        /// What to pass to `willPresent`'s completion handler for `notification`: banner,
        /// sound and badge for an agent44 notification worth showing, nothing otherwise
        /// (call your own logic for notifications that aren't agent44's).
        public static func presentationOptions(for notification: UNNotification) -> UNNotificationPresentationOptions {
            handleForegroundPush(notification.request.content.userInfo) ? [.banner, .list, .sound, .badge] : []
        }
    }

    /// An SDK screen inside the app's own layout.
    struct Agent44EmbeddedView: View {
        let screen: Agent44.EmbeddedScreen
        @ObservedObject private var state = Agent44State.shared

        var body: some View {
            if state.isConfigured, let context = Agent44.currentContext {
                SDKScreen(context: context) {
                    NavigationView {
                        Group {
                            switch screen {
                            case .messenger: MessengerScreen(showsClose: false)
                            case .conversations: ConversationListView(revision: 0, showsClose: false) { Agent44.showNewConversation() }
                            case .helpCenter: HelpCenterView(showsClose: false)
                            case .changelog: ChangelogView(showsClose: false)
                            }
                        }
                        .navigationBarHidden(true)
                    }
                    .navigationViewStyle(.stack)
                }
            } else if let problem = state.keyProblem {
                KeySetupView(problem: problem)
            }
        }
    }
#endif
