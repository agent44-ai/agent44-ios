import Foundation

#if canImport(Security)
    import Security
#endif

/// Where the SDK keeps its few on-device values (the anonymous id, the signed-in user id
/// and signature, the last app version, seen in-app messages, the push token, unsent
/// messages). A nil value deletes the key.
public protocol Agent44Storage: Sendable {
    func read(_ key: String) async throws -> String?
    func write(_ key: String, _ value: String?) async throws
}

/// `UserDefaults`, under keys prefixed `agent44.`.
public final class UserDefaultsStorage: Agent44Storage, @unchecked Sendable {
    // UserDefaults is thread-safe; it isn't marked Sendable on every platform.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func read(_ key: String) async throws -> String? { defaults.string(forKey: "agent44.\(key)") }

    public func write(_ key: String, _ value: String?) async throws {
        if let value { defaults.set(value, forKey: "agent44.\(key)") } else { defaults.removeObject(forKey: "agent44.\(key)") }
    }
}

/// Keeps values in memory only. For tests, or apps that don't want anything stored.
public actor MemoryStorage: Agent44Storage {
    public private(set) var values: [String: String]

    public init(_ initial: [String: String] = [:]) { values = initial }

    public func read(_ key: String) async throws -> String? { values[key] }

    public func write(_ key: String, _ value: String?) async throws {
        if let value { values[key] = value } else { values[key] = nil }
    }
}

#if canImport(Security)
    /// The Keychain, readable after the first unlock (so a launch from a push works in the
    /// background) and never copied to another device by a backup
    /// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
    public final class KeychainStorage: Agent44Storage, @unchecked Sendable {
        public init(service: String = "ai.agent44.sdk") { self.service = service }

        public let service: String

        private func query(_ key: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "agent44.\(key)",
            ]
        }

        public func read(_ key: String) async throws -> String? {
            var q = query(key)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(q as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
            return String(data: data, encoding: .utf8)
        }

        public func write(_ key: String, _ value: String?) async throws {
            let q = query(key)
            guard let value else {
                let status = SecItemDelete(q as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
                return
            }
            let data = Data(value.utf8)
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                var add = q
                add.merge(attributes) { _, new in new }
                status = SecItemAdd(add as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
    }

    public struct KeychainError: Error, Sendable, CustomStringConvertible {
        public let status: OSStatus
        public var description: String { "Keychain error \(status)" }
    }
#endif

/// Keeps the signed-in user (their id, identity-verification signature and sign-in token) in `secure`,
/// and everything else in `storage`.
///
/// The signature is enough, with the app's public key, to act as that user, and it doesn't
/// expire, so it belongs in the Keychain rather than in UserDefaults, which device backups
/// copy. `SecureIdentityStorage.default` (the SDK's default storage on Apple platforms)
/// is the Keychain plus UserDefaults.
///
/// * A user id and signature kept in `storage` by an earlier version move to `secure` the
///   first time they're read, so a signed-in user stays signed in.
/// * Values in `secure` count only once this install has written them (it notes that in
///   `storage`). Keychain items outlive the app, so a reinstalled app starts signed out
///   instead of bringing back the last user.
/// * If `secure` can't be read (a Keychain item while the device is locked), the SDK runs
///   signed out for that launch rather than failing to start. If it can't delete, the
///   stored identity is ignored from then on, so a sign-out holds.
public final class SecureIdentityStorage: Agent44Storage, Sendable {
    public init(secure: Agent44Storage, storage: Agent44Storage) {
        self.secure = secure
        self.storage = storage
    }

    #if canImport(Security)
        /// The Keychain for the user, UserDefaults for the rest.
        public static var `default`: SecureIdentityStorage {
            SecureIdentityStorage(secure: KeychainStorage(), storage: UserDefaultsStorage())
        }
    #endif

    public let secure: Agent44Storage
    public let storage: Agent44Storage

    /// The keys kept in `secure`. The id goes with the signature so the two never disagree.
    public static let secureKeys: Set<String> = ["user_id", "user_hash", "user_token"]

    /// Set in `storage` once this install has put something in `secure`.
    static let markerKey = "identity_in_secure_storage"

    public func read(_ key: String) async throws -> String? {
        guard Self.secureKeys.contains(key) else { return try await storage.read(key) }
        if let legacy = try await storage.read(key) {
            await moveToSecure()
            return legacy
        }
        if try await storage.read(Self.markerKey) == nil { return nil }
        do {
            return try await secure.read(key)
        } catch {
            Agent44Log.error(.storage, error, "agent44: reading \"\(key)\" from secure storage failed: \(error)")
            return nil
        }
    }

    /// Moves the identity an earlier version kept in `storage` to `secure`. The first time,
    /// keys with nothing to move are cleared in `secure`, so a value a previous install left
    /// there can't join them. A value that fails to move stays in `storage` and moves later.
    private func moveToSecure() async {
        do {
            let first = try await storage.read(Self.markerKey) == nil
            for key in Self.secureKeys.sorted() {
                let value = try await storage.read(key)
                if value != nil || first { try await write(key, value) }
            }
        } catch {
            Agent44Log.error(.storage, error, "agent44: moving the user to secure storage failed: \(error)")
        }
    }

    public func write(_ key: String, _ value: String?) async throws {
        guard Self.secureKeys.contains(key) else { return try await storage.write(key, value) }
        if let value {
            // Secure value first, then the marker: a failure in between leaves the value unread.
            try await secure.write(key, value)
            try await storage.write(Self.markerKey, "1")
        } else {
            do {
                try await secure.write(key, nil)
            } catch {
                Agent44Log.error(.storage, error, "agent44: deleting \"\(key)\" from secure storage failed: \(error)")
                try await storage.write(Self.markerKey, nil)
            }
        }
        // Drops the copy an earlier version kept in plain storage.
        try await storage.write(key, nil)
    }
}
