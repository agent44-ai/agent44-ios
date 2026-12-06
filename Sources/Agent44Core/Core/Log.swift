import Foundation

/// The SDK's version, sent as the `sdk_version` attribute and in the User-Agent.
/// Keep in step with `Agent44.podspec` and CHANGELOG.md.
public let agent44SDKVersion = "1.0.0"

/// Where in the SDK a failure reported to `onError` happened. `name` is short and stable
/// (`push_token`), so it can go into a crash reporter as a tag. Later versions may add
/// contexts: compare with the constants rather than expecting only these.
public struct Agent44ErrorContext: Sendable, Hashable, CustomStringConvertible {
    public let name: String
    init(_ name: String) { self.name = name }

    /// `configure` failed in a release build, so the SDK is off for this launch.
    public static let configure = Agent44ErrorContext("configure")
    /// Telling agent44 about this device and session, at launch and after a logout.
    public static let ping = Agent44ErrorContext("ping")
    /// Registering or removing the push token.
    public static let pushToken = Agent44ErrorContext("push_token")
    /// Loading the messenger's settings (name, brand colour, team).
    public static let settings = Agent44ErrorContext("settings")
    /// Refreshing `Agent44.unreadCount`.
    public static let unreadCount = Agent44ErrorContext("unread_count")
    /// Checking for this launch's in-app message, or finding a force update's store page.
    public static let inAppMessages = Agent44ErrorContext("in_app_messages")
    /// Best-effort events: `trackEvent`, in-app message events, article views, contact taps.
    public static let tracking = Agent44ErrorContext("tracking")
    /// Reading, moving or deleting the signed-in user in the secure store; the outbox.
    public static let storage = Agent44ErrorContext("storage")
    /// An Ask AI answer that failed or was cut off (not one over the help center's limits).
    public static let askAi = Agent44ErrorContext("ask_ai")
    /// The app's `onTokenExpired` failed while the SDK asked it for a fresh sign-in token.
    public static let userToken = Agent44ErrorContext("user_token")

    public static let all: [Agent44ErrorContext] = [
        configure, ping, pushToken, settings, unreadCount, inAppMessages, tracking, storage, askAi, userToken,
    ]
    public var description: String { "Agent44ErrorContext.\(name)" }
}

/// Called for each failure the SDK recovers from: the error and where it happened.
/// Never with message contents, push tokens or signatures.
public typealias Agent44ErrorHandler = @Sendable (_ error: Error, _ context: Agent44ErrorContext) -> Void

/// Every line the SDK logs goes through here. Debug builds print it; release builds
/// print nothing, so nothing the SDK knows reaches the device's log.
public enum Agent44Log {
    private static let handler = Locked<Agent44ErrorHandler?>(nil)
    private static let verbose = Locked<Bool?>(nil)

    /// Whether lines are printed. Default: in debug builds only.
    public static var isEnabled: Bool {
        get { verbose.get() ?? isDebugBuild }
        set { verbose.set(newValue) }
    }

    static var isDebugBuild: Bool {
        #if DEBUG
            return true
        #else
            return false
        #endif
    }

    package static func setErrorHandler(_ newHandler: Agent44ErrorHandler?) { handler.set(newHandler) }

    package static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        print(message())
    }

    /// A failure the SDK recovered from: logs `message` (nothing in release builds) and
    /// hands `error` to the app's `onError`, in every build.
    package static func error(_ context: Agent44ErrorContext, _ error: Error, _ message: @autoclosure () -> String) {
        log(message())
        handler.get()?(error, context)
    }
}
