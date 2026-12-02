import Foundation

/// Which links the SDK opens. Everything it shows (messages from teammates, the AI agent
/// and bots, help articles, updates, push campaigns) is written by someone else, so a link
/// must never make the device open whatever it names.
public enum Agent44Links {
    /// The schemes given to `configure(deepLinkSchemes:)`, cleaned up: trimmed,
    /// lowercased, without a trailing `:` or `://` (`MyApp://` → `myapp`), blanks dropped.
    /// Throws `Agent44ArgumentError` for one that isn't a URL scheme.
    public static func parseDeepLinkSchemes(_ schemes: [String]) throws -> Set<String> {
        var result = Set<String>()
        for given in schemes {
            var scheme = given.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if scheme.hasSuffix("://") {
                scheme.removeLast(3)
            } else if scheme.hasSuffix(":") {
                scheme.removeLast()
            }
            if scheme.isEmpty { continue }
            guard isScheme(scheme) else {
                throw Agent44ArgumentError("deepLinkSchemes", "Not a URL scheme: pass the part before \"://\", like \"myapp\".")
            }
            result.insert(scheme)
        }
        return result
    }

    static func isScheme(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, first.isASCII, CharacterSet.lowercaseLetters.contains(first) else { return false }
        return s.unicodeScalars.allSatisfy { c in
            c.isASCII && (CharacterSet.lowercaseLetters.contains(c) || CharacterSet.decimalDigits.contains(c) || "+.-".unicodeScalars.contains(c))
        }
    }

    private static func scheme(_ url: URL) -> String? { url.scheme?.lowercased() }
    private static func hasHost(_ url: URL) -> Bool { !(url.host ?? "").isEmpty }

    /// A push campaign's link: `https://` with a host, or one of the app's own deep links.
    public static func isAllowedCampaignLink(_ url: URL, schemes: Set<String>) -> Bool {
        guard let s = scheme(url) else { return false }
        if s == "https" { return hasHost(url) }
        return schemes.contains(s)
    }

    /// A link in what the SDK shows: `https://` and `http://` with a host, `mailto:` and
    /// `tel:` with an address or number, and the app's own deep links. Anything else
    /// (`intent:`, `javascript:`, `file:`, `data:`, `sms:`, another app's scheme) is refused.
    public static func isAllowedContentLink(_ url: URL, schemes: Set<String>) -> Bool {
        guard let s = scheme(url) else { return false }
        if s == "https" || s == "http" { return hasHost(url) }
        if s == "mailto" || s == "tel" {
            let rest = url.absoluteString.drop(while: { $0 != ":" }).dropFirst()
            return !rest.isEmpty
        }
        return schemes.contains(s)
    }

    /// Where "Powered by agent44" leads, opened in the browser: agent44.ai, tagged with the
    /// surface that sent the visit. Every SDK and the web messenger link the same way, each
    /// with its own `utm_source` (agent44-nextjs `lib/powered-by.ts`).
    public static let poweredByURL = URL(string: "https://agent44.ai/?utm_source=ios_sdk&utm_medium=referral&utm_campaign=powered_by")!

    /// An update's store page ("Update now"): `https://` with a host, nothing else.
    public static func isAllowedStoreLink(_ url: URL) -> Bool { scheme(url) == "https" && hasHost(url) }

    /// `gb` from `en-GB` (or `tw` from `zh-Hant-TW`); nil without a region.
    static func region(_ locale: String?) -> String? {
        guard let locale else { return nil }
        let parts = locale.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard parts.count >= 2, let last = parts.last, last.count == 2, last.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return last.lowercased()
    }
}
