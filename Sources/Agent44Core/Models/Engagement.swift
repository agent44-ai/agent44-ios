import Foundation

/// A changelog update (`/v1/changelog`).
public struct ChangelogEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let excerpt: String?
    /// `new`, `improved` and/or `fixed`.
    public let labels: [String]
    public let version: String?
    public let publishedAt: Date
    /// The web page, when the public changelog is on.
    public let url: String?
    /// The body; nil when listed without docs.
    public let doc: Doc?
    /// The update's main image, shown above its title: an absolute URL, or nil.
    public let image: String?

    /// The picture for a card: the main image, else the first image in the text.
    public var cardImageSrc: String? { image ?? doc?.firstImageSrc }

    /// The excerpt, else the body's text, for a card.
    public var summary: String {
        if let excerpt, !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return excerpt }
        return doc?.plainText ?? ""
    }

    static func from(_ json: JSONObject) -> ChangelogEntry? {
        guard let id = str(json["id"]) else { return nil }
        return ChangelogEntry(
            id: id, title: strOr(json["title"], ""), excerpt: str(json["excerpt"]), labels: json["labels"]?.strings ?? [],
            version: str(json["version"]), publishedAt: date(json["published_at"]) ?? Date(), url: str(json["url"]),
            doc: json["doc"].flatMap { $0.isNull ? nil : Doc.from($0) }, image: str(json["image"]))
    }
}

public struct ChangelogPage: Sendable, Equatable {
    public let entries: [ChangelogEntry]
    /// Pass as `before` for the next page; nil when there's no more.
    public let nextBefore: String?
    public let media: MediaResolver

    static func from(_ json: JSONObject) -> ChangelogPage {
        ChangelogPage(entries: list(json["entries"], ChangelogEntry.from), nextBefore: str(json["next_before"]), media: MediaResolver.from(json))
    }
}

public enum PostDisplay: String, Sendable { case snippet, full }

/// News shown on the messenger's home (`/v1/posts`).
public struct Post: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let excerpt: String?
    /// `full` opens the post by itself once.
    public let display: PostDisplay
    public let publishedAt: Date
    public let doc: Doc?
    /// The post's main image, shown above its title: an absolute URL, or nil.
    public let image: String?

    static func from(_ json: JSONObject) -> Post? {
        guard let id = str(json["id"]) else { return nil }
        return Post(
            id: id, title: strOr(json["title"], ""), excerpt: str(json["excerpt"]), display: json["display"]?.string == "full" ? .full : .snippet,
            publishedAt: date(json["published_at"]) ?? Date(), doc: json["doc"].flatMap { $0.isNull ? nil : Doc.from($0) }, image: str(json["image"]))
    }
}

/// What an in-app message is. On the wire these come from `/v1/prompts`.
public enum InAppMessageKind: String, Sendable { case forceUpdate, recommendedUpdate, whatsNew, announcement, chat, survey }

/// How it's drawn.
public enum InAppMessageStyle: String, Sendable { case modal, sheet, banner }

/// How often it may show: the server already filters by the viewer's history.
public enum InAppMessageFrequency: String, Sendable { case once, everyLaunch, untilClicked }

/// What the primary button does. `deepLink` opens `url` with the app's own scheme;
/// `requestPush` asks the system for notification permission; `openChat` opens a new chat, where
/// the workspace's AI agent answers first when it's on.
public enum InAppMessageAction: String, Sendable { case dismiss, openStore, url, openChangelog, deepLink, requestPush, openChat }

/// What a survey asks for: a 0–10 score, 1–5 stars, one of its options, or words.
public enum InAppSurveyKind: String, Sendable { case nps, rating, choice, text }

/// The question a survey message asks (its `title` is the question).
public struct InAppSurvey: Sendable, Equatable {
    public let kind: InAppSurveyKind
    /// The choices of a `.choice` survey; an answer is the index of one.
    public let options: [String]
    /// Whether to offer an optional written follow-up.
    public let comment: Bool
    /// A `.rating` at or above this (4 or 5) is offered the store page afterwards.
    public let storeThreshold: Int?

    public init(kind: InAppSurveyKind, options: [String] = [], comment: Bool = false, storeThreshold: Int? = nil) {
        self.kind = kind
        self.options = options
        self.comment = comment
        self.storeThreshold = storeThreshold
    }

    /// The lowest and highest score, or nil when the survey takes none.
    public var scoreRange: ClosedRange<Int>? {
        switch kind {
        case .nps: return 0...10
        case .rating: return 1...5
        case .choice, .text: return nil
        }
    }

    static func from(_ value: JSONValue?) -> InAppSurvey? {
        guard let json = obj(value), let kind = json["kind"]?.string.flatMap(InAppSurveyKind.init(rawValue:)) else { return nil }
        let options = json["options"]?.strings ?? []
        // A choice with nothing to choose from can't be answered.
        if kind == .choice, options.isEmpty { return nil }
        let threshold = json["store_threshold"]?.int
        return InAppSurvey(
            kind: kind, options: options, comment: boolean(json["comment"], false),
            storeThreshold: kind == .rating && (threshold == 4 || threshold == 5) ? threshold : nil)
    }
}

public struct InAppMessageButton: Sendable, Equatable {
    public let label: String
    public let action: InAppMessageAction
    public let url: String?
}

public struct InAppMessageSender: Sendable, Equatable {
    public let name: String
    public let avatarUrl: String?
}

/// The changelog update a What's New message shows.
public struct InAppMessageEntry: Sendable, Equatable {
    public let id: String
    public let title: String
    public let version: String?
    public let labels: [String]
    public let doc: Doc
    public let url: String?
}

/// An in-app message: a force or recommended update, What's New, an announcement (modal,
/// sheet or banner) or a chat from a teammate. Text is plain, never HTML.
public struct InAppMessage: Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: InAppMessageKind
    public let style: InAppMessageStyle
    public let title: String
    public let body: String
    public let imageUrl: String?
    public let primary: InAppMessageButton
    public let secondary: InAppMessageButton?
    /// False only for force updates: no close button, no swipe to close.
    public let dismissible: Bool
    public let frequency: InAppMessageFrequency
    public let latestVersion: String?
    public let storeUrl: String?
    public let sender: InAppMessageSender?
    public let entry: InAppMessageEntry?
    /// When set, the message isn't for launch: it shows when the app tracks an event with
    /// this name (`Agent44.trackEvent`), compared without case.
    public let triggerEvent: String?
    /// The question, for a `.survey`.
    public let survey: InAppSurvey?
    public let media: MediaResolver

    static func from(_ json: JSONObject, media: MediaResolver) -> InAppMessage? {
        let kind: InAppMessageKind?
        switch json["kind"]?.string {
        case "force_update": kind = .forceUpdate
        case "recommended_update": kind = .recommendedUpdate
        case "whats_new": kind = .whatsNew
        case "announcement": kind = .announcement
        case "chat": kind = .chat
        case "survey": kind = .survey
        default: kind = nil
        }
        // A kind this SDK version doesn't know is skipped rather than drawn wrong.
        guard let id = str(json["id"]), let kind else { return nil }
        let survey = kind == .survey ? InAppSurvey.from(json["survey"]) : nil
        // A survey whose question this SDK version can't ask is skipped too.
        if kind == .survey, survey == nil { return nil }
        let primary = obj(json["primary"]) ?? [:]
        let secondary = obj(json["secondary"])
        let sender = obj(json["sender"])
        let entry = obj(json["entry"])
        let action: InAppMessageAction
        switch primary["action"]?.string {
        case "open_store": action = .openStore
        case "url": action = .url
        case "open_changelog": action = .openChangelog
        case "deep_link": action = .deepLink
        case "request_push": action = .requestPush
        case "open_chat": action = .openChat
        default: action = .dismiss
        }
        let style: InAppMessageStyle
        switch json["style"]?.string {
        case "sheet": style = .sheet
        case "banner": style = .banner
        default: style = .modal
        }
        let frequency: InAppMessageFrequency
        switch json["frequency"]?.string {
        case "every_launch": frequency = .everyLaunch
        case "until_clicked": frequency = .untilClicked
        default: frequency = .once
        }
        return InAppMessage(
            id: id, kind: kind, style: style, title: strOr(json["title"], ""), body: strOr(json["body"], ""), imageUrl: str(json["image_url"]),
            primary: InAppMessageButton(label: strOr(primary["label"], "OK"), action: action, url: str(primary["url"])),
            secondary: secondary.map { InAppMessageButton(label: strOr($0["label"], "Not now"), action: .dismiss, url: nil) },
            dismissible: boolean(json["dismissible"], kind != .forceUpdate), frequency: frequency, latestVersion: str(json["latest_version"]),
            storeUrl: str(json["store_url"]), sender: sender.map { InAppMessageSender(name: strOr($0["name"], ""), avatarUrl: str($0["avatar_url"])) },
            entry: entry.flatMap { e in
                str(e["id"]).map {
                    InAppMessageEntry(id: $0, title: strOr(e["title"], ""), version: str(e["version"]), labels: e["labels"]?.strings ?? [], doc: Doc.from(e["doc"]), url: str(e["url"]))
                }
            },
            triggerEvent: str(obj(json["trigger"])?["event"]), survey: survey, media: media)
    }
}

/// What a viewer did with an in-app message or post.
public enum InAppMessageEvent: String, Sendable { case shown, clicked, dismissed }
