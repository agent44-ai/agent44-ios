import Foundation

/// Draws an in-app message. The SDK's UI module has one; a headless app can pass its own.
@MainActor
public protocol InAppMessagePresenter: AnyObject {
    /// Whether there's somewhere to show a message right now (a window with a view
    /// controller). When false, the check doesn't finish and runs again later.
    var canPresent: Bool { get }

    /// Shows `message` and returns when it's closed. Report what the viewer did with
    /// `onEvent`. A force update is passed its store page and never closes.
    func present(_ message: InAppMessage, storeLink: URL?, onEvent: @escaping (InAppMessageEvent) -> Void) async
}

/// Decides whether to handle an in-app message yourself. Return true to take it over: the
/// SDK then won't draw it, and you report events with `client.engagement.track`.
public typealias InAppMessageHandler = @MainActor (InAppMessage) -> Bool

/// Fetches the in-app messages for this launch, shows the most important one, and reports
/// what the viewer did.
///
/// * Runs once per launch (the server compares `previous_version` with `app_version` for
///   What's New). A check that didn't finish (offline, nowhere to show it yet) runs again at
///   the next `check` or `retryIfIncomplete` (when the app comes back to the foreground).
/// * A force update is shown only with a store page to send the user to; without one it's
///   skipped, and the next message shows instead.
/// * Shows only the first message: the server orders them force update, recommended
///   update, What's New, modal, chat, banner.
/// * Keeps its own record of what was seen and clicked, as a fallback for the server's
///   per-viewer history.
/// * A message with a `triggerEvent` isn't for launch: it's held, and `onEvent` shows it
///   when the app tracks that event (once per launch each). An event tracked before the
///   launch check has its messages, or while another message is on screen, waits (the last
///   `maxPendingEvents`, for up to `pendingEventAge` seconds) and is matched once the check
///   lands or the message on screen closes, so an event early in a session isn't lost.
@MainActor
public final class InAppMessageCoordinator {
    public init(client: Agent44Client, presenter: InAppMessagePresenter?, handler: InAppMessageHandler? = nil, prepare: (@MainActor @Sendable () async -> Void)? = nil) {
        self.client = client
        self.presenter = presenter
        self.handler = handler
        self.prepare = prepare
    }

    let client: Agent44Client
    public weak var presenter: InAppMessagePresenter?
    public var handler: InAppMessageHandler?
    /// Runs before a message is drawn, for up to 3 seconds: loads the workspace's settings,
    /// so the message has its brand colour and name.
    let prepare: (@MainActor @Sendable () async -> Void)?

    static let seenKey = "in_app.seen"
    /// How long a tracked event waits for its message (the launch check, or the message on screen).
    public static let pendingEventAge: TimeInterval = 60
    public static let maxPendingEvents = 10
    /// The clock events are timed with; tests replace it.
    var now: () -> Date = { Date() }
    static let clickedKey = "in_app.clicked"

    private var attempted = false
    private var checked = false
    private var running = false
    private var showing = false
    /// Messages waiting for their event, as the last check returned them.
    private var held: [InAppMessage] = []
    /// Whether a check has returned the messages (`held` is real, not just empty).
    private var loaded = false
    /// Events tracked before the check landed or while a message was on screen, oldest first.
    private var pending: [(event: String, at: Date)] = []
    private var triggered: Set<String> = []

    /// Fetches and shows the message for this launch. Returns the message shown (or handed
    /// to `handler`), or nil. Pass `force` to check again in the same launch.
    @discardableResult
    public func check(force: Bool = false) async -> InAppMessage? {
        if showing || running || (checked && !force) { return nil }
        attempted = true
        running = true
        defer { running = false }
        return await runCheck()
    }

    /// Runs the launch check again if one started but didn't finish.
    @discardableResult
    public func retryIfIncomplete() async -> InAppMessage? {
        attempted && !checked ? await check() : nil
    }

    private func runCheck() async -> InAppMessage? {
        let messages: [InAppMessage]
        do {
            messages = try await client.engagement.inAppMessages()
        } catch {
            Agent44Log.error(.inAppMessages, error, "agent44: checking in-app messages failed, retrying when the app resumes: \(error)")
            return nil
        }
        held = messages.filter { $0.triggerEvent != nil }
        loaded = true
        let shown = await showFirst(messages.filter { $0.triggerEvent == nil })
        if shown.finished { checked = true }
        // Events tracked while the check ran: shown now, or once the launch message closes.
        if let message = shown.message { return message }
        return await showPending()
    }

    /// The app tracked `name`: shows the first held message waiting for it, if nothing else
    /// is showing. Returns it (or the one handed to `handler`), or nil.
    @discardableResult
    public func onEvent(_ name: String) async -> InAppMessage? {
        let event = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if event.isEmpty { return nil }
        if !loaded || showing {
            // No messages to match yet, or one is on screen: try again when that changes.
            pending.removeAll { $0.event == event }
            pending.append((event, now()))
            if pending.count > Self.maxPendingEvents { pending.removeFirst(pending.count - Self.maxPendingEvents) }
            return nil
        }
        return await showForEvent(event)
    }

    private func showForEvent(_ event: String) async -> InAppMessage? {
        let waiting = held.filter { m in
            m.triggerEvent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == event && !triggered.contains(m.id)
        }
        if waiting.isEmpty { return nil }
        let shown = await showFirst(waiting)
        if let message = shown.message { triggered.insert(message.id) }
        return shown.message
    }

    /// Matches the events that waited, oldest first, and shows the first message one of them is for.
    private func showPending() async -> InAppMessage? {
        if !loaded || showing || pending.isEmpty { return nil }
        let at = now()
        let events = pending.filter { at.timeIntervalSince($0.at) <= Self.pendingEventAge }
        pending = []
        for (i, waiting) in events.enumerated() {
            if let message = await showForEvent(waiting.event) {
                // The rest wait for this one to close.
                pending = Array(events[(i + 1)...]) + pending
                return message
            }
        }
        return nil
    }

    /// Shows the first of `messages` this device may show. `finished` is false when it
    /// should be tried again (nowhere to show it yet, a store page that couldn't be looked up).
    private func showFirst(_ messages: [InAppMessage]) async -> (message: InAppMessage?, finished: Bool) {
        let seen = await client.identity.readSet(Self.seenKey)
        let clicked = await client.identity.readSet(Self.clickedKey)
        for message in Self.eligible(messages, seen: seen, clicked: clicked) {
            if handler?(message) ?? false { return (message, true) }
            guard presenter?.canPresent ?? false else { return (nil, false) }  // shown at the next try
            var storeLink: URL?
            if message.kind == .forceUpdate {
                do {
                    storeLink = try await StoreLink.resolve(client: client, storeUrl: message.storeUrl)
                } catch {
                    Agent44Log.error(.inAppMessages, error, "agent44: finding the store page for force update \(message.id) failed, retrying when the app resumes: \(error)")
                    return (nil, false)
                }
                if storeLink == nil {
                    Agent44Log.log(
                        "agent44: skipped force update \(message.id): there is no store page to send users to. "
                            + "Give it a store link in agent44, or connect the app's store account.")
                    continue
                }
            }
            if let prepare { await Self.withTimeout(3) { await prepare() } }
            guard let presenter, presenter.canPresent else { return (nil, false) }
            if showing { return (nil, true) }  // another one got there while this prepared
            if message.triggerEvent == nil { checked = true }
            showing = true
            let kind = message.kind
            Task { @MainActor in
                await presenter.present(message, storeLink: storeLink) { [weak self] event in self?.record(message, event) }
                self.showing = false
                // A force update only ends when its window goes away: show it again next time.
                if kind == .forceUpdate { self.checked = false } else { _ = await self.showPending() }
            }
            return (message, true)
        }
        return (nil, true)
    }

    /// The messages this device may show, most important first.
    public nonisolated static func eligible(_ messages: [InAppMessage], seen: Set<String>, clicked: Set<String>) -> [InAppMessage] {
        messages.filter { m in
            if m.kind == .forceUpdate { return true }
            switch m.frequency {
            case .once: return !seen.contains(m.id)
            case .untilClicked: return !clicked.contains(m.id)
            case .everyLaunch: return true
            }
        }
    }

    func record(_ message: InAppMessage, _ event: InAppMessageEvent) {
        let client = self.client
        Task {
            // agent44 counts a survey's answer as its click itself.
            if !(message.kind == .survey && event == .clicked) { await client.engagement.track(message.id, event) }
            await client.identity.addToSet(Self.seenKey, message.id)
            if event == .clicked { await client.identity.addToSet(Self.clickedKey, message.id) }
        }
    }

    /// Runs `work`, waiting for it at most `seconds`; it keeps running past that.
    static func withTimeout(_ seconds: TimeInterval, _ work: @escaping @MainActor @Sendable () async -> Void) async {
        let finished = Locked(false)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resume: @Sendable () -> Void = {
                if finished.update({ done in defer { done = true }; return !done }) { continuation.resume() }
            }
            Task { @MainActor in
                await work()
                resume()
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                resume()
            }
        }
    }
}

/// Where an update's "Update now" sends the user:
///
/// 1. the store link the message carries (`store_url`: set in the dashboard, or worked out
///    from the app's connected store account);
/// 2. the App Store page Apple's public lookup API finds for the bundle id.
///
/// Every link it returns is `https://`. A `store_url` that isn't is logged and ignored.
/// Returns nil when there's no store page; throws when Apple's lookup can't be reached, so
/// the caller can try again later.
public enum StoreLink {
    /// The store page with the review form open, where the store has one: the App Store's
    /// `action=write-review`. Other links are returned as they are.
    public static func reviewLink(_ store: URL) -> URL {
        guard let host = store.host?.lowercased(), host == "apps.apple.com" || host == "itunes.apple.com",
            var components = URLComponents(url: store, resolvingAgainstBaseURL: false)
        else { return store }
        var items = (components.queryItems ?? []).filter { $0.name != "action" }
        items.append(URLQueryItem(name: "action", value: "write-review"))
        components.queryItems = items
        return components.url ?? store
    }

    @MainActor
    public static func resolve(client: Agent44Client, storeUrl: String?) async throws -> URL? {
        let link = storeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !link.isEmpty {
            if let given = URL(string: link), Agent44Links.isAllowedStoreLink(given) { return given }
            Agent44Log.log("agent44: ignored the store link \(link): only https:// links are opened. Looking for the app's store page instead.")
        }
        let device = client.device
        guard let bundleId = device.bundleId?.trimmingCharacters(in: .whitespaces), !bundleId.isEmpty else { return nil }
        if device.platform == "android" {
            var c = URLComponents(string: "https://play.google.com/store/apps/details")!
            c.queryItems = [URLQueryItem(name: "id", value: bundleId)]
            return c.url
        }
        guard device.isIOS else { return nil }
        // The user's storefront first (an app can be missing from the US store), then the default.
        let country = Agent44Links.region(device.locale)
        let storefronts: [String?] = country == nil ? [nil] : [country, nil]
        for c in storefronts {
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [URLQueryItem(name: "bundleId", value: bundleId)] + (c.map { [URLQueryItem(name: "country", value: $0)] } ?? [])
            let json = try await client.http.getPublicJSON(components.url!)
            guard let app = json["results"]?.array?.first?.object else { continue }
            // apps.apple.com/app/id… opens the App Store in whatever storefront the user has.
            if let id = app["trackId"]?.int { return URL(string: "https://apps.apple.com/app/id\(id)") }
            if let page = app["trackViewUrl"]?.string.flatMap(URL.init(string:)), Agent44Links.isAllowedStoreLink(page) { return page }
        }
        return nil
    }
}
