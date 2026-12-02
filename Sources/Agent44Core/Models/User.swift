import Foundation

/// The signed-in user, for `Agent44.identify`.
///
/// ```swift
/// try await Agent44.identify(Agent44User(
///     userId: user.id,
///     email: user.email,
///     name: user.name,
///     company: Agent44Company(name: "Acme", url: "https://acme.com"),
///     signature: user.agent44Hash // from your server, see identity verification
/// ))
/// ```
public struct Agent44User: Sendable, Equatable {
    public init(
        userId: String, email: String? = nil, name: String? = nil, phone: String? = nil, avatarUrl: String? = nil,
        company: Agent44Company? = nil, signature: String? = nil, token: String? = nil, attributes: JSONObject = [:]
    ) {
        self.userId = userId
        self.email = email
        self.name = name
        self.phone = phone
        self.avatarUrl = avatarUrl
        self.company = company
        self.signature = signature
        self.token = token
        self.attributes = attributes
    }

    /// Your app's own user id. Use one that can't be guessed (a database id or UUID).
    public var userId: String
    public var email: String?
    public var name: String?
    /// In any format; shown to your team as written.
    public var phone: String?
    /// An `https://` image the team sees next to the user.
    public var avatarUrl: String?
    public var company: Agent44Company?
    /// Identity verification: the HMAC-SHA256 of `userId` keyed with your workspace's whole
    /// identity secret (`a44_idv_…`), as lowercase hex. Compute it on your server, never in
    /// the app. While the workspace's Enforce is on (new workspaces start so), requests
    /// without the right signature are refused with a 401.
    public var signature: String?
    /// Identity verification with a sign-in provider (Firebase Auth's ID token, Supabase
    /// Auth's access token, or an OpenID Connect provider's token), for a workspace that
    /// connected one in Settings › Identity verification. Its `sub` must be `userId`.
    /// Either this or `signature` proves the user. When it expires, the SDK asks
    /// `onTokenExpired` (see `Agent44.configure`) for a fresh one; pass refreshed tokens
    /// with `Agent44.updateUserToken`.
    public var token: String?
    /// Custom attributes, merged into what's stored (a `.null` value removes one).
    public var attributes: JSONObject

    /// Throws `Agent44ArgumentError` for an empty id, a malformed email, avatar, company
    /// URL or signature.
    public func validate() throws {
        if userId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Agent44ArgumentError("userId", "must not be empty") }
        if let mail = email?.trimmingCharacters(in: .whitespacesAndNewlines), !mail.isEmpty,
            mail.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) == nil
        {
            throw Agent44ArgumentError("email", "is not an email address")
        }
        if let avatarUrl, !isHTTPURL(avatarUrl) { throw Agent44ArgumentError("avatarUrl", "must be an http(s) URL") }
        if let sig = signature?.trimmingCharacters(in: .whitespacesAndNewlines), !sig.isEmpty,
            sig.range(of: #"^[0-9a-fA-F]{64}$"#, options: .regularExpression) == nil
        {
            throw Agent44ArgumentError("signature", "must be a 64-character hex HMAC-SHA256")
        }
        try company?.validate()
    }

    /// The `/v1/identify` fields for this user (without ids and attributes).
    public func profileJSON() -> JSONObject {
        var out: JSONObject = [:]
        if let v = present(email) { out["email"] = .string(v) }
        if let v = present(name) { out["name"] = .string(v) }
        if let v = present(phone) { out["phone"] = .string(v) }
        if let v = present(avatarUrl) { out["avatar_url"] = .string(v) }
        if let company { out["company"] = .object(company.json()) }
        return out
    }
}

public struct Agent44Company: Sendable, Equatable {
    public init(name: String? = nil, url: String? = nil, description: String? = nil, employment: Agent44Employment? = nil, geolocation: Agent44Geolocation? = nil) {
        self.name = name
        self.url = url
        self.description = description
        self.employment = employment
        self.geolocation = geolocation
    }

    public var name: String?
    /// The company's website.
    public var url: String?
    public var description: String?
    /// The user's job at the company.
    public var employment: Agent44Employment?
    /// Where the company is.
    public var geolocation: Agent44Geolocation?

    func validate() throws {
        if let url, !isHTTPURL(url) { throw Agent44ArgumentError("company.url", "must be an http(s) URL") }
    }

    func json() -> JSONObject {
        var out: JSONObject = [:]
        if let v = present(name) { out["name"] = .string(v) }
        if let v = present(url) { out["url"] = .string(v) }
        if let v = present(description) { out["description"] = .string(v) }
        if let employment { out["employment"] = .object(employment.json()) }
        if let geolocation { out["geolocation"] = .object(geolocation.json()) }
        return out
    }
}

public struct Agent44Employment: Sendable, Equatable {
    public init(title: String? = nil, role: String? = nil) {
        self.title = title
        self.role = role
    }

    /// Their job title, e.g. "CTO".
    public var title: String?
    /// Their role, e.g. "Engineering".
    public var role: String?

    func json() -> JSONObject {
        var out: JSONObject = [:]
        if let v = present(title) { out["title"] = .string(v) }
        if let v = present(role) { out["role"] = .string(v) }
        return out
    }
}

public struct Agent44Geolocation: Sendable, Equatable {
    public init(city: String? = nil, country: String? = nil) {
        self.city = city
        self.country = country
    }

    public var city: String?
    /// An ISO 3166-1 alpha-2 code ("FR") or a name.
    public var country: String?

    func json() -> JSONObject {
        var out: JSONObject = [:]
        if let v = present(city) { out["city"] = .string(v) }
        if let v = present(country) { out["country"] = .string(v) }
        return out
    }
}

/// Colours for `Agent44.trackEvent`, as they appear on the user's timeline.
public enum Agent44EventColor: String, Sendable, CaseIterable { case black, blue, brown, green, grey, orange, pink, purple, red, yellow }

private func present(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
}

func isHTTPURL(_ value: String) -> Bool {
    guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = url.scheme?.lowercased() else { return false }
    return (scheme == "http" || scheme == "https") && !(url.host ?? "").isEmpty
}
