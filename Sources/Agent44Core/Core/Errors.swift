import Foundation

/// An error from the agent44 API, or from talking to it.
///
/// `message` is the server's own sentence (`{"error": "…"}`), safe to show to the user
/// (for example "You're sending messages too fast. Wait a moment."). Calls that need an
/// answer from agent44 throw it for every network and HTTP error: `isNetworkError` when no
/// answer came (offline, a timeout), `statusCode` otherwise, including a reply that isn't
/// agent44's JSON (a captive portal's page), which is "Unexpected response" with its status.
public struct Agent44Error: Error, Sendable, Equatable, CustomStringConvertible {
    public init(_ message: String, statusCode: Int? = nil, cause: String? = nil, code: String? = nil, body: JSONObject? = nil) {
        self.message = message
        self.statusCode = statusCode
        self.cause = cause
        self.code = code
        self.body = body
    }

    public let message: String

    /// The HTTP status, or nil when the request never got an answer.
    public let statusCode: Int?

    /// A description of the underlying error for network failures. Never shown to users.
    public let cause: String?

    /// The server's machine-readable reason (`{"code": "identity_token_expired"}`), when it gave one.
    public let code: String?

    /// The error response's whole JSON object, when it was one (a 409 from a confirm card
    /// carries the card as it now stands under `message`).
    public let body: JSONObject?

    /// The signed-in user's sign-in token has expired (401 `identity_token_expired`).
    public var isTokenExpired: Bool { statusCode == 401 && code == "identity_token_expired" }

    /// The server rate-limited the request (429).
    public var isRateLimited: Bool { statusCode == 429 }

    /// The resource doesn't exist for this user (404).
    public var isNotFound: Bool { statusCode == 404 }

    /// The request never reached the server or timed out.
    public var isNetworkError: Bool { statusCode == nil }

    /// The user's identity couldn't be verified (401): the workspace enforces identity
    /// verification and the signature is missing or wrong, or it has no secret yet.
    public var isUnauthorized: Bool { statusCode == 401 }

    /// agent44 refused the app's public SDK key (401): a key that was mistyped, deleted,
    /// or belongs to another environment.
    public var isInvalidKey: Bool { statusCode == 401 && message.contains("public SDK key") }

    public var description: String {
        statusCode.map { "Agent44Error(\($0)): \(message)" } ?? "Agent44Error: \(message)"
    }

    static let unexpected = Agent44Error("Unexpected response")
    static func network(_ cause: Error) -> Agent44Error {
        Agent44Error("Couldn't reach agent44", cause: String(describing: cause))
    }
}

/// A mistake in a call (a malformed profile, a bad segment, an empty id): retrying can't
/// fix it, so it's a different error from `Agent44Error`. Nothing was sent.
public struct Agent44ArgumentError: Error, Sendable, Equatable, CustomStringConvertible {
    public init(_ name: String, _ message: String) {
        self.name = name
        self.message = message
    }

    /// The argument that's wrong.
    public let name: String
    public let message: String
    public var description: String { "Invalid argument \(name): \(message)" }
}

/// Thrown when the SDK is used while it's off: before `Agent44.configure`, or after it
/// failed. In debug builds the SDK's calls fail with it (an assertion); in release builds
/// they're logged and skipped.
public struct Agent44NotConfiguredError: Error, Sendable, CustomStringConvertible {
    public init() {}
    public var description: String { "Call Agent44.configure() before using the agent44 SDK." }
}
