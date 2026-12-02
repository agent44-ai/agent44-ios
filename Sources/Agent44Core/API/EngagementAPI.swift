import Foundation

/// Changelog, posts and in-app messages (force updates, What's New, announcements, chats).
public struct EngagementAPI: Sendable {
    let http: Agent44HTTP
    let device: @Sendable () -> DeviceContext
    let identity: IdentityStore
    /// What this session has already reported for analytics.
    let reported = ReportedViews()
    let caps = Locked<Set<String>>([])
    let pushAllowed = Locked(false)

    /// What this app can show beyond the basics, sent to `/v1/prompts` as `caps`: agent44
    /// leaves out a message that needs one that isn't here. `Agent44.configure` sets the
    /// ones its screens handle (`survey`, `triggers`, `push_prompt`, `open_chat`, and `deep_link` with
    /// deep link schemes). Drawing messages yourself? Add what you handle.
    public var capabilities: Set<String> {
        get { caps.get() }
        nonmutating set { caps.set(newValue) }
    }

    /// Whether this device already allows notifications: messages whose button asks for
    /// that permission are then left out.
    public var pushGranted: Bool {
        get { pushAllowed.get() }
        nonmutating set { pushAllowed.set(newValue) }
    }

    /// Newest first. Pass `nextBefore` as `before` for the next page.
    public func changelog(before: String? = nil, limit: Int = 10, withDoc: Bool = true) async throws -> ChangelogPage {
        var query = device().targeting()
        query["before"] = before
        query["limit"] = String(min(max(limit, 1), 30))
        query["doc"] = withDoc ? nil : "0"
        return ChangelogPage.from(try await http.getJSON("/v1/changelog", query: query))
    }

    /// One changelog entry; a 404 when it isn't for this device.
    public func changelogEntry(_ id: String) async throws -> (ChangelogEntry, MediaResolver) {
        let json = try await http.getJSON("/v1/changelog/\(ConversationsAPI.encode(id))", query: device().targeting())
        guard let entry = ChangelogEntry.from(json) else { throw Agent44Error("Entry not found", statusCode: 404) }
        return (entry, MediaResolver.from(json))
    }

    /// The posts for this device.
    public func posts(withDoc: Bool = false) async throws -> ([Post], MediaResolver) {
        var query = device().targeting()
        query["doc"] = withDoc ? nil : "0"
        let json = try await http.getJSON("/v1/posts", query: query)
        return (list(json["posts"], Post.from), MediaResolver.from(json))
    }

    /// One post; a 404 when it isn't for this device.
    public func post(_ id: String) async throws -> (Post, MediaResolver) {
        let json = try await http.getJSON("/v1/posts/\(ConversationsAPI.encode(id))", query: device().targeting())
        guard let post = Post.from(json) else { throw Agent44Error("Post not found", statusCode: 404) }
        return (post, MediaResolver.from(json))
    }

    /// The in-app messages to show now, most important first (show only the first).
    ///
    /// Sends the device's system (`os_version`), so the server leaves out an update whose
    /// new build this device can't install: a force update would otherwise lock the user out.
    public func inAppMessages() async throws -> [InAppMessage] {
        let d = device()
        let json = try await http.getJSON(
            "/v1/prompts",
            query: [
                "platform": d.platform,
                "app_version": d.appVersion,
                "previous_version": await identity.previousVersion,
                "os_version": d.osVersion,
                "os_api_level": d.osApiLevel.map(String.init),
                "caps": capabilities.isEmpty ? nil : capabilities.sorted().joined(separator: ","),
                "push": pushGranted ? "granted" : nil,
            ])
        let media = MediaResolver.from(json)
        return list(json["prompts"]) { InAppMessage.from($0, media: media) }
    }

    /// Records what the viewer did. Never throws: events are best effort.
    public func track(_ messageId: String, _ event: InAppMessageEvent) async {
        var payload: JSONObject = ["type": .string(event.rawValue)]
        if let version = device().appVersion { payload["app_version"] = .string(version) }
        do {
            try await http.postJSON("/v1/prompts/\(ConversationsAPI.encode(messageId))/events", body: .object(payload))
        } catch {
            Agent44Log.error(.tracking, error, "agent44: recording \(event.rawValue) for in-app message \(messageId) failed: \(error)")
        }
    }

    /// Sends the viewer's answer to a survey message: `score` for an NPS (0–10) or a rating
    /// (1–5), `choice` the index of the option picked, `comment` what they wrote. At least
    /// one of them. agent44 counts it as the message's click, so don't `track` one too.
    ///
    /// Throws `Agent44ArgumentError` with nothing to send, and `Agent44Error` when agent44
    /// can't be reached or refuses the answer (422 when it doesn't fit the survey).
    public func respondToSurvey(_ messageId: String, score: Int? = nil, choice: Int? = nil, comment: String? = nil) async throws {
        let text = comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if score == nil, choice == nil, text.isEmpty { throw Agent44ArgumentError("answer", "give a score, a choice or a comment") }
        var payload: JSONObject = [:]
        if let score { payload["score"] = .number(Double(score)) }
        if let choice { payload["choice"] = .number(Double(choice)) }
        if !text.isEmpty { payload["comment"] = .string(text) }
        if let version = device().appVersion { payload["app_version"] = .string(version) }
        try await http.postJSON("/v1/prompts/\(ConversationsAPI.encode(messageId))/response", body: .object(payload))
    }

    /// Counts a changelog update for the dashboard's analytics: `.shown` when it's on screen
    /// (in the list, or as the home's card), `.clicked` when the user opens it. Each is sent
    /// once per update and session. Never throws.
    public func trackChangelog(_ entryId: String, _ event: InAppMessageEvent) async {
        guard event != .dismissed, reported.insert("changelog:\(entryId):\(event.rawValue)") else { return }
        var payload: JSONObject = ["type": .string(event.rawValue)]
        if let version = device().appVersion { payload["app_version"] = .string(version) }
        do {
            try await http.postJSON("/v1/changelog/\(ConversationsAPI.encode(entryId))/events", body: .object(payload))
        } catch {
            // A workspace whose server doesn't count changelog views yet: not a failure.
            if let e = error as? Agent44Error, e.isNotFound { return }
            Agent44Log.error(.tracking, error, "agent44: recording \(event.rawValue) for changelog update \(entryId) failed: \(error)")
        }
    }

    /// Counts a post the same way: shown when its card is on screen, clicked when it's
    /// opened. Once per post and session.
    public func trackPost(_ postId: String, _ event: InAppMessageEvent) async {
        if reported.insert("post:\(postId):\(event.rawValue)") { await track(postId, event) }
    }

    /// Replies to a chat message: opens a conversation (the teammate's message, then this).
    public func replyToChat(_ messageId: String, body: String) async throws -> ConversationThread {
        try ConversationsAPI.thread(try await http.postJSON("/v1/prompts/\(ConversationsAPI.encode(messageId))/reply", body: ["body": .string(body)]))
    }
}

/// The views already reported in this session (`<kind>:<id>:<event>`), so each is sent once.
final class ReportedViews: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: Set<String> = []

    /// True the first time `key` is seen.
    func insert(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return seen.insert(key).inserted
    }
}

/// Push tokens for the current user (`/v1/push/devices`). An iOS app's key sends through
/// APNs, so the token is the raw APNs device token as lowercase hex.
public struct DevicesAPI: Sendable {
    let http: Agent44HTTP
    let device: @Sendable () -> DeviceContext
    var timeZone: @Sendable () -> TimeZone = { TimeZone.current }

    /// Registers (or moves) `token` to the current user. `environment` is `sandbox` for
    /// development builds, `production` for TestFlight and the App Store; nil keeps what's
    /// stored. `enabled` is false when the user turned notifications off.
    public func register(_ token: String, environment: String?, enabled: Bool = true) async throws {
        let d = device()
        var payload: JSONObject = ["token": .string(token), "enabled": .bool(enabled)]
        if let environment { payload["environment"] = .string(environment) }
        if let v = d.appVersion { payload["app_version"] = .string(v) }
        if let l = d.locale { payload["locale"] = .string(l) }
        // Where the device's clock is, so a campaign sent "at 9:00 in each person's time
        // zone" reaches it at its 9:00.
        let zone = timeZone()
        if zone.identifier.contains("/") { payload["timezone"] = .string(zone.identifier) }
        payload["utc_offset_minutes"] = .number(Double(zone.secondsFromGMT() / 60))
        try await http.postJSON("/v1/push/devices", body: .object(payload))
    }

    /// Removes `token` (on sign-out, before the user id is cleared). The token goes in the
    /// JSON body, not the path, so it never lands in access logs.
    public func unregister(_ token: String) async throws {
        try await http.delete("/v1/push/devices", body: ["token": .string(token)])
    }
}

/// The current user's segments and timeline events.
public struct UsersAPI: Sendable {
    let http: Agent44HTTP

    /// Adds segments (`vip`, `beta`…) to the user, or with `overwrite` replaces them all.
    /// Throws `Agent44ArgumentError` for a segment that isn't 1–64 of `a-z`, `0-9`, `-`
    /// and `_` starting with a letter or digit (after trimming and lowercasing), and
    /// `Agent44Error` when agent44 can't be reached or refuses them (a 422 past 50).
    public func setSegments(_ segments: [String], overwrite: Bool = false) async throws {
        var cleaned: [String] = []
        for raw in segments {
            let segment = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard Self.isSegment(segment) else { throw Agent44ArgumentError("segments", "use 1–64 lowercase letters, digits, - or _") }
            if !cleaned.contains(segment) { cleaned.append(segment) }
        }
        if cleaned.isEmpty, !overwrite { return }
        try await http.postJSON("/v1/segments", body: ["segments": .array(cleaned.map(JSONValue.string)), "overwrite": .bool(overwrite)])
    }

    static func isSegment(_ s: String) -> Bool {
        s.range(of: #"^[a-z0-9][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil
    }

    static func isEventName(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9][A-Za-z0-9 _.:-]{0,99}$"#, options: .regularExpression) != nil
    }

    /// Checks an event name: after trimming, 1–100 ASCII letters, digits, spaces, `_`,
    /// `.`, `:` or `-`, starting with a letter or digit.
    public static func validEventName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEventName(trimmed) else { throw Agent44ArgumentError("name", "use 1–100 letters, digits, spaces or _ . : -") }
        return trimmed
    }

    /// Adds an event to the user's timeline. Best effort: network and server errors are
    /// logged, never thrown. An invalid `name` throws `Agent44ArgumentError`.
    public func trackEvent(_ name: String, data: JSONObject = [:], color: Agent44EventColor = .blue) async throws {
        let trimmed = try Self.validEventName(name)
        var payload: JSONObject = ["name": .string(trimmed), "color": .string(color.rawValue), "occurred_at": .string(ISODate.format(Date()))]
        if !data.isEmpty { payload["data"] = .object(data) }
        do {
            try await http.postJSON("/v1/events", body: .object(payload))
        } catch {
            Agent44Log.error(.tracking, error, "agent44: tracking \"\(trimmed)\" failed: \(error)")
        }
    }
}
