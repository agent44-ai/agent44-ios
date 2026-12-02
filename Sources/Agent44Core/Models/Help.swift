import Foundation

/// The help center's name and look (`GET /v1/help`).
public struct HelpCenterInfo: Sendable, Equatable {
    public let name: String
    public let locale: String
    public let url: String
    public let brandColor: String?
    public let heroTitle: String
    public let searchPlaceholder: String
    /// Ask AI is on for this help center.
    public let aiAnswers: Bool
    public let aiIntro: String
    public let contactUrl: String?
    public let contactLabel: String
    /// Sections of the help center; the first is home. One tab means no tab bar.
    public let tabs: [HelpTab]

    public static func from(_ json: JSONObject) -> HelpCenterInfo {
        HelpCenterInfo(
            name: strOr(json["name"], "Help"),
            locale: strOr(json["locale"], "en"),
            url: strOr(json["url"], ""),
            brandColor: str(json["brand_color"]),
            heroTitle: strOr(json["hero_title"], "How can we help?"),
            searchPlaceholder: strOr(json["search_placeholder"], "Search for articles"),
            aiAnswers: boolean(json["ai_answers"]),
            aiIntro: strOr(json["ai_intro"], ""),
            contactUrl: str(json["contact_url"]),
            contactLabel: strOr(json["contact_label"], "Contact us"),
            tabs: list(json["tabs"], HelpTab.from)
        )
    }
}

public struct HelpTab: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String

    static func from(_ json: JSONObject) -> HelpTab? {
        guard let id = str(json["id"]) else { return nil }
        return HelpTab(id: id, name: strOr(json["name"], ""))
    }
}

public struct HelpCollection: Sendable, Equatable, Identifiable {
    public let id: String
    public let tabId: String?
    /// The parent collection for a sub-collection (up to three levels).
    public let parentId: String?
    public let name: String
    public let description: String?
    public let icon: String?
    public let articleCount: Int

    static func from(_ json: JSONObject) -> HelpCollection? {
        guard let id = str(json["id"]) else { return nil }
        return HelpCollection(
            id: id, tabId: str(json["tab_id"]), parentId: str(json["parent_id"]), name: strOr(json["name"], ""),
            description: str(json["description"]), icon: str(json["icon"]), articleCount: integer(json["article_count"]) ?? 0)
    }
}

/// An article in a list or search result.
public struct HelpArticleSummary: Sendable, Equatable, Identifiable {
    /// The article's public id (10 characters).
    public let id: String
    public let title: String
    public let excerpt: String?
    public let tabId: String?
    public let collectionId: String?
    public let featured: Bool
    public let updatedAt: Date?
    /// The article's web page.
    public let url: String
    /// Search results only: text around the match, with matches between « and ».
    public let snippet: String?

    static func from(_ json: JSONObject) -> HelpArticleSummary? {
        guard let id = str(json["id"]) else { return nil }
        return HelpArticleSummary(
            id: id, title: strOr(json["title"], ""), excerpt: str(json["excerpt"]), tabId: str(json["tab_id"]),
            collectionId: str(json["collection_id"]), featured: boolean(json["featured"]), updatedAt: date(json["updated_at"]),
            url: strOr(json["url"], ""), snippet: str(json["snippet"]))
    }
}

public struct HelpHeading: Sendable, Equatable {
    public let id: String
    public let text: String
    public let level: Int

    static func from(_ json: JSONObject) -> HelpHeading? {
        guard let id = str(json["id"]) else { return nil }
        return HelpHeading(id: id, text: strOr(json["text"], ""), level: integer(json["level"]) ?? 2)
    }
}

/// A whole article, ready to render natively.
public struct HelpArticle: Sendable, Equatable {
    public let summary: HelpArticleSummary
    public let author: String?
    public let headings: [HelpHeading]
    public let doc: Doc
    public let media: MediaResolver

    public var id: String { summary.id }
    public var title: String { summary.title }

    static func from(_ json: JSONObject) -> HelpArticle? {
        guard let summary = HelpArticleSummary.from(json) else { return nil }
        let author = json["author"]?.string ?? str(obj(json["author"])?["name"])
        return HelpArticle(summary: summary, author: author, headings: list(json["headings"], HelpHeading.from), doc: Doc.from(json["doc"]), media: MediaResolver.from(json))
    }
}

/// One event of an Ask AI answer, as it streams in.
public enum AskEvent: Sendable, Equatable {
    /// The articles the answer is drawn from. A second, empty `sources` after text has
    /// streamed means the model declined: clear what was shown.
    case sources([AskSource])
    /// More answer text. Cites sources as `[n]`.
    case delta(String)
    /// `answered` is false when nothing in the help center answers the question.
    case done(answered: Bool, answerId: String?)
    /// The answer couldn't be given. Ends the stream, like `done`.
    case failed(AskFailed)

    var isFinal: Bool {
        switch self {
        case .done, .failed: return true
        default: return false
        }
    }
}

public struct AskFailed: Sendable, Equatable {
    public init(limited: Bool, message: String, reason: AskFailure = .rejected) {
        self.limited = limited
        self.message = message
        self.reason = reason
    }

    /// The reader asked too many questions (try again later), rather than a failure.
    public let limited: Bool
    /// What went wrong, in English. For `.rejected` it's the server's own sentence.
    public let message: String
    public let reason: AskFailure
}

/// Why an Ask AI answer ended in failure.
public enum AskFailure: Sendable, Equatable {
    /// The server turned the question down or couldn't answer it.
    case rejected
    /// agent44 couldn't be reached, or the connection dropped or stalled mid-answer.
    case network
    /// The server closed the stream without a final event.
    case interrupted
    /// Something unexpected went wrong in the SDK.
    case unexpected
}

public struct AskSource: Sendable, Equatable {
    public let n: Int
    public let title: String
    public let href: String
    public let heading: String?
    /// The article's public id, to open it with `Agent44.showArticle`.
    public let articleId: String?

    static func from(_ json: JSONObject) -> AskSource? {
        guard let n = integer(json["n"]), let href = str(json["href"]) else { return nil }
        return AskSource(n: n, title: strOr(json["title"], ""), href: href, heading: str(json["heading"]), articleId: str(json["publicId"]) ?? publicArticleId(href))
    }
}

/// The public id in a help center article URL (`…/help-center/articles/<id>-<slug>`).
public func publicArticleId(_ href: String) -> String? {
    let pattern = #"/help-center/articles/([0-9a-z]{10})(?:-[^/?#]*)?(?:[?#].*)?$"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
        let match = regex.firstMatch(in: href, range: NSRange(href.startIndex..., in: href)),
        let range = Range(match.range(at: 1), in: href)
    else { return nil }
    return String(href[range])
}

/// The public id of a help center article page at `url` on one of `hosts`
/// (`/help-center/articles/<id>-<slug>`, or `/articles/<id>-<slug>` on a host the first
/// load redirected to), else nil. For the article web view's view tracking.
public func articleId(in url: URL?, hosts: Set<String>) -> String? {
    guard let url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host, hosts.contains(host) else {
        return nil
    }
    let segments = url.path.split(separator: "/").map(String.init)
    guard let at = segments.firstIndex(of: "articles"), at + 1 < segments.count else { return nil }
    if at > 0, segments[at - 1] != "help-center" { return nil }
    let candidate = segments[at + 1]
    guard let regex = try? NSRegularExpression(pattern: #"^([0-9a-z]{10})(?:-[a-z0-9-]*)?$"#),
        let match = regex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)),
        let range = Range(match.range(at: 1), in: candidate)
    else { return nil }
    return String(candidate[range])
}
