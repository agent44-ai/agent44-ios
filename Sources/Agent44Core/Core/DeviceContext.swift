import Foundation

/// What the SDK knows about the device and app, sent as contact attributes (shown under
/// "Device and app" in the inbox) and as `platform` / `app_version` for help articles,
/// in-app messages and changelog targeting.
public struct DeviceContext: Sendable, Equatable {
    public init(
        platform: String = "ios",
        appVersion: String? = nil,
        build: String? = nil,
        osVersion: String? = nil,
        osApiLevel: Int? = nil,
        deviceModel: String? = nil,
        locale: String? = nil,
        bundleId: String? = nil
    ) {
        self.platform = platform
        self.appVersion = appVersion
        self.build = build
        self.osVersion = osVersion
        self.osApiLevel = osApiLevel
        self.deviceModel = deviceModel
        self.locale = locale
        self.bundleId = bundleId
    }

    /// `ios`: the server's targeting and AI agent read this.
    public var platform: String

    /// The marketing version (`CFBundleShortVersionString`), e.g. `4.2.1`.
    public var appVersion: String?
    /// `CFBundleVersion`.
    public var build: String?
    /// The system version (`17.4.1`).
    public var osVersion: String?
    /// Android's API level; always nil on iOS.
    public var osApiLevel: Int?
    /// The hardware model (`iPhone15,2`).
    public var deviceModel: String?
    /// The user's language, as a BCP 47 tag (`en-GB`).
    public var locale: String?
    public var bundleId: String?

    public var isIOS: Bool { platform == "ios" }

    /// The attribute names the dashboard already labels (lib/contacts/segments.ts).
    public func attributes() -> JSONObject {
        var out: JSONObject = ["platform": .string(platform)]
        if let appVersion { out["app_version"] = .string(appVersion) }
        if let build { out["build"] = .string(build) }
        if let osVersion { out["os_version"] = .string(osVersion) }
        if let deviceModel { out["device_model"] = .string(deviceModel) }
        if let locale { out["locale"] = .string(locale) }
        out["sdk"] = "ios"
        out["sdk_version"] = .string(agent44SDKVersion)
        return out
    }

    /// Query parameters for targeted content.
    public func targeting() -> [String: String?] { ["platform": platform, "app_version": appVersion] }

    /// Reads the running app and device. Never fails: what can't be read is left out.
    public static func current(bundle: Bundle = .main) -> DeviceContext {
        let info = bundle.infoDictionary ?? [:]
        func nonEmpty(_ value: Any?) -> String? {
            guard let text = value as? String, !text.isEmpty else { return nil }
            return text
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = os.patchVersion > 0
            ? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)" : "\(os.majorVersion).\(os.minorVersion)"
        return DeviceContext(
            platform: "ios",
            appVersion: nonEmpty(info["CFBundleShortVersionString"]),
            build: nonEmpty(info["CFBundleVersion"]),
            osVersion: osVersion,
            deviceModel: hardwareModel(),
            locale: currentLocaleTag(),
            bundleId: nonEmpty(bundle.bundleIdentifier)
        )
    }

    static func currentLocaleTag() -> String? {
        guard let preferred = Locale.preferredLanguages.first ?? Optional(Locale.current.identifier) else { return nil }
        return preferred.replacingOccurrences(of: "_", with: "-")
    }

    /// `iPhone15,2`; the simulated model in the simulator.
    static func hardwareModel() -> String? {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty { return simulated }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return machine.isEmpty ? nil : machine
    }
}

/// Compares app versions the way the server does: numeric parts left to right, missing
/// parts are 0 (`4.2` == `4.2.0`). Anything after the numbers is ignored.
public func compareVersions(_ a: String, _ b: String) -> Int {
    func parts(_ v: String) -> [Int] {
        var result: [Int] = []
        var current = ""
        var sawDigit = false
        for ch in v.trimmingCharacters(in: .whitespaces) {
            if ch.isASCII, ch.isNumber {
                current.append(ch)
                sawDigit = true
            } else if ch == ".", sawDigit, !current.isEmpty, result.count < 3 {
                result.append(Int(current) ?? 0)
                current = ""
            } else {
                break
            }
        }
        if !current.isEmpty { result.append(Int(current) ?? 0) }
        return result.isEmpty ? [0] : result
    }
    let x = parts(a), y = parts(b)
    for i in 0..<4 {
        let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
        if l != r { return l < r ? -1 : 1 }
    }
    return 0
}
