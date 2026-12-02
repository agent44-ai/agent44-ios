import Foundation

/// Who the SDK is talking for.
///
/// Every device gets a random anonymous id the first time the SDK runs, sent as
/// `X-A44-Anonymous-Id` with every request. After `identify`, the app's own user id is
/// sent as `X-A44-User-Id` too; the server then moves anything the user did anonymously
/// to the identified user. With identity verification, the user's signature (an HMAC of
/// their id, made by the app's server) goes with every request as `X-A44-User-Hash`.
/// A workspace with a sign-in provider (Firebase Auth, Supabase Auth, OpenID Connect)
/// takes the user's sign-in token instead, as `X-A44-User-Token`: either proof is enough.
public actor IdentityStore {
    public init(storage: Agent44Storage) { self.storage = storage }

    let storage: Agent44Storage

    static let anonymousKey = "anonymous_id"
    static let userKey = "user_id"
    static let hashKey = "user_hash"
    static let tokenKey = "user_token"
    static let versionKey = "last_app_version"

    private var _anonymousId: String?
    public private(set) var userId: String?

    /// The identity-verification signature for `userId`, if the app gave one.
    public private(set) var userHash: String?

    /// The sign-in provider's token for `userId`, if the app gave one.
    public private(set) var userToken: String?

    /// The app version of the previous launch, or nil on a fresh install. Fixed for the
    /// life of the process (see `recordLaunch`).
    public private(set) var previousVersion: String?
    private var loaded = false

    public var anonymousId: String { _anonymousId ?? "" }
    public var isIdentified: Bool { userId != nil }

    public func load() async throws {
        if loaded { return }
        let stored = try await storage.read(Self.anonymousKey)
        if let stored, Self.isAnonymousId(stored) {
            _anonymousId = stored
        } else {
            let fresh = Self.newAnonymousId()
            _anonymousId = fresh
            try await storage.write(Self.anonymousKey, fresh)
        }
        userId = try await storage.read(Self.userKey)
        userHash = userId == nil ? nil : try await storage.read(Self.hashKey)
        userToken = userId == nil ? nil : try await storage.read(Self.tokenKey)
        loaded = true
    }

    /// Reads the version stored by the last launch, then stores `appVersion` for the next.
    /// Call once per process.
    public func recordLaunch(appVersion: String?) async throws {
        previousVersion = try await storage.read(Self.versionKey)
        if let appVersion { try await storage.write(Self.versionKey, appVersion) }
    }

    /// A user id, its signature and its sign-in token, checked and tidied without storing
    /// anything: what `setUser` would keep. Throws `Agent44ArgumentError` for an empty id.
    public static func normalizeUser(_ userId: String, signature: String?, token: String? = nil) throws -> NormalizedUser {
        let trimmed = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw Agent44ArgumentError("userId", "must not be empty") }
        let hash = signature?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return NormalizedUser(
            userId: trimmed.count > 256 ? String(trimmed.prefix(256)) : trimmed,
            userHash: hash?.isEmpty == false ? hash : nil,
            userToken: normalizeToken(token))
    }

    /// A sign-in token trimmed, or nil when blank.
    public static func normalizeToken(_ token: String?) -> String? {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Stores the user id, its signature and its sign-in token (nil for none).
    public func setUser(_ userId: String, signature: String?, token: String? = nil) async throws {
        let user = try Self.normalizeUser(userId, signature: signature, token: token)
        self.userId = user.userId
        self.userHash = user.userHash
        self.userToken = user.userToken
        try await storage.write(Self.userKey, user.userId)
        try await storage.write(Self.hashKey, user.userHash)
        try await storage.write(Self.tokenKey, user.userToken)
    }

    /// Replaces the signed-in user's sign-in token (the provider refreshed it). Ignored
    /// while nobody is signed in.
    public func setUserToken(_ token: String?) async throws {
        guard userId != nil else { return }
        userToken = Self.normalizeToken(token)
        try await storage.write(Self.tokenKey, userToken)
    }

    /// Signs the user out: forgets the user id and starts a new anonymous id, so the next
    /// person on this device doesn't see the previous one's conversations.
    public func reset() async throws {
        userId = nil
        userHash = nil
        userToken = nil
        let fresh = Self.newAnonymousId()
        _anonymousId = fresh
        try await storage.write(Self.userKey, nil)
        try await storage.write(Self.hashKey, nil)
        try await storage.write(Self.tokenKey, nil)
        try await storage.write(Self.anonymousKey, fresh)
    }

    public func headers() -> [String: String] { headers(userId: userId, userHash: userHash, userToken: userToken) }

    /// The headers for this device signed in as `userId` (anonymous when nil), whether or
    /// not that's the stored user: a sign-in sends them before it's kept.
    public func headers(userId: String?, userHash: String?, userToken: String? = nil) -> [String: String] {
        var headers = ["X-A44-Anonymous-Id": anonymousId]
        if let userId {
            headers["X-A44-User-Id"] = userId
            if let userHash { headers["X-A44-User-Hash"] = userHash }
            if let userToken { headers["X-A44-User-Token"] = userToken }
        }
        return headers
    }

    static func isAnonymousId(_ value: String) -> Bool {
        (8...64).contains(value.count)
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-" }
    }

    /// 32 random hex characters.
    public static func newAnonymousId() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }

    // MARK: Small per-device sets (seen in-app messages, opened posts)

    public func readSet(_ key: String) async -> Set<String> { Set(await readList(key)) }

    private func readList(_ key: String) async -> [String] {
        guard let raw = try? await storage.read(key), let decoded = JSONCoding.decode(Data(raw.utf8)) else { return [] }
        return decoded.strings
    }

    /// Adds `value` to the set stored under `key`, keeping the newest `limit` entries.
    public func addToSet(_ key: String, _ value: String, limit: Int = 200) async {
        var values = await readList(key).filter { $0 != value }
        values.append(value)
        if values.count > limit { values = Array(values.suffix(limit)) }
        try? await storage.write(key, JSONCoding.encodeString(.array(values.map(JSONValue.string))))
    }

    public func read(_ key: String) async throws -> String? { try await storage.read(key) }
    public func write(_ key: String, _ value: String?) async throws { try await storage.write(key, value) }
}

/// A user id with its signature and sign-in token, tidied (`IdentityStore.normalizeUser`).
public struct NormalizedUser: Sendable, Equatable {
    public let userId: String
    public let userHash: String?
    public let userToken: String?
}
