import Foundation

/// Which side of the screen the launcher sits on (Settings › Messenger).
public enum LauncherPosition: String, Sendable { case left, right }

/// How long the team usually takes to reply, as set in Settings › Inbox.
public enum ReplyTime: String, Sendable { case minutes, hour, hours, day }

/// A teammate shown in the chat's header.
public struct TeamMember: Sendable, Equatable {
    public let name: String
    public let avatarUrl: String?

    static func from(_ json: JSONObject) -> TeamMember? {
        guard let name = str(json["name"]) else { return nil }
        return TeamMember(name: name, avatarUrl: str(json["avatar_url"]))
    }
}

public struct MessengerHelpCenter: Sendable, Equatable {
    public let name: String
    public let url: String
    public let aiAnswers: Bool
    public let searchPlaceholder: String
}

/// The workspace's messenger: name, look and availability (`GET /v1/messenger`).
public struct MessengerSettings: Sendable, Equatable {
    public init(
        name: String, logoUrl: String? = nil, brandColor: String? = nil, teamOnline: Bool = false, replyTime: ReplyTime = .hours,
        expectedReply: String = "", aiAgentName: String? = nil, csat: Bool = false, greeting: String = "", intro: String = "",
        showHelp: Bool = true, showUpdates: Bool = true, helpCenter: MessengerHelpCenter? = nil, team: [TeamMember] = [], position: LauncherPosition = .right,
        idempotentSends: Bool = false, starter: WorkflowStarter? = nil
    ) {
        self.name = name
        self.logoUrl = logoUrl
        self.brandColor = brandColor
        self.teamOnline = teamOnline
        self.replyTime = replyTime
        self.expectedReply = expectedReply
        self.aiAgentName = aiAgentName
        self.csat = csat
        self.greeting = greeting
        self.intro = intro
        self.showHelp = showHelp
        self.showUpdates = showUpdates
        self.helpCenter = helpCenter
        self.team = team
        self.position = position
        self.idempotentSends = idempotentSends
        self.starter = starter
    }

    public let name: String
    public let logoUrl: String?
    /// Lowercase hex such as `#2f6bff`, or nil for the default.
    public let brandColor: String?
    /// Someone is within office hours right now.
    public let teamOnline: Bool
    public let replyTime: ReplyTime
    /// A ready-made sentence such as "Usually replies in a few minutes".
    public let expectedReply: String
    /// The AI agent's name when it answers first, else nil.
    public let aiAgentName: String?
    /// Closed conversations ask for a rating.
    public let csat: Bool
    public let greeting: String
    public let intro: String
    public let showHelp: Bool
    /// Whether the messenger has an Updates tab (Design studio › Messenger). The newest update still shows on
    /// the home either way. True from a server that doesn't send it.
    public let showUpdates: Bool
    public let helpCenter: MessengerHelpCenter?
    /// Up to three teammates to show in the chat's header (the most recently active).
    public let team: [TeamMember]
    public let position: LauncherPosition
    /// Whether agent44 stores a message once per client id, so a send can be made again
    /// when no answer came without sending it twice.
    public let idempotentSends: Bool
    /// What a new chat opens with: a workflow's greeting and a question with quick replies
    /// (AI agent › Workflows). Nil when the workspace has none for this app.
    public let starter: WorkflowStarter?

    /// Whether `intro` already says when the team replies, so a note with
    /// `expectedReply` under it would say it twice.
    public var introMentionsReplyTime: Bool {
        let text = Self.words(intro)
        if text.isEmpty { return false }
        let expected = Self.words(expectedReply)
        if !expected.isEmpty, text.contains(expected) { return true }
        return Self.matches(Self.replyWords, text) && Self.matches(Self.timeWords, text)
    }

    static func words(_ text: String) -> String {
        var out = ""
        var space = false
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                if space, !out.isEmpty { out.append(" ") }
                space = false
                out.unicodeScalars.append(scalar)
            } else {
                space = true
            }
        }
        return out
    }

    static let replyWords = #"\b(repl(y|ies|ied)|respond(s|ed)?|response|answer(s|ed)?|get back)\b"#
    static let timeWords = #"\b(minutes?|mins?|hours?|days?|business day|soon|shortly|moment|instantly|right away|asap|within|same day|today)\b"#

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    public static func from(_ json: JSONObject) -> MessengerSettings {
        let team = obj(json["team"]) ?? [:]
        let messenger = obj(json["messenger"]) ?? [:]
        let help = obj(json["help_center"])
        return MessengerSettings(
            name: strOr(json["name"], ""),
            logoUrl: str(json["logo_url"]),
            brandColor: str(json["brand_color"]),
            teamOnline: boolean(team["online"]),
            replyTime: str(team["reply_time"]).flatMap(ReplyTime.init(rawValue:)) ?? .hours,
            expectedReply: strOr(team["expected_reply"], ""),
            aiAgentName: str(obj(json["ai_agent"])?["name"]),
            csat: boolean(json["csat"]),
            greeting: strOr(messenger["greeting"], ""),
            intro: strOr(messenger["intro"], ""),
            showHelp: boolean(messenger["show_help"], true),
            showUpdates: boolean(messenger["show_updates"], true),
            helpCenter: help.map {
                MessengerHelpCenter(
                    name: strOr($0["name"], ""), url: strOr($0["url"], ""), aiAnswers: boolean($0["ai_answers"]),
                    searchPlaceholder: strOr($0["search_placeholder"], "Search for help"))
            },
            team: Array(list(team["avatars"], TeamMember.from).prefix(3)),
            position: messenger["position"]?.string == "left" ? .left : .right,
            idempotentSends: boolean(json["idempotent_sends"]),
            starter: obj(json["starter"]).flatMap(WorkflowStarter.from)
        )
    }
}

/// What a new chat opens with (`starter` on `GET /v1/messenger`): a workflow's greeting,
/// then a question whose choices are quick replies. It's the same for every user of the
/// app, and nothing is stored until the user answers: send `answer(choice:)` with the
/// chat's first message (`ConversationsAPI.create`'s `starter`), and agent44 writes the
/// greeting, the question and what the workflow says next into the new conversation.
public struct WorkflowStarter: Sendable, Equatable {
    public init(workflow: String, version: Int, senderName: String, senderKind: SenderKind, messages: [MessageContent]) {
        self.workflow = workflow
        self.version = version
        self.senderName = senderName
        self.senderKind = senderKind
        self.messages = messages
    }

    /// The workflow's id (its slug).
    public let workflow: String
    /// The published version shown, sent back so agent44 knows which one the user saw.
    public let version: Int
    /// Who the messages are from: the AI agent's name, or the workspace's.
    public let senderName: String
    public let senderKind: SenderKind
    /// The greeting's contents, then the question (`question`).
    public let messages: [MessageContent]

    /// The last message: the question whose choices the chat offers as quick replies.
    public var question: PickerContent? {
        if case .picker(let picker)? = messages.last { return picker }
        return nil
    }

    /// What to send back with the first message: `choice` is the tapped quick reply's
    /// value, or nil when the user typed (agent44 then matches the text to a choice's label).
    public func answer(choice: String? = nil) -> StarterAnswer {
        StarterAnswer(workflow: workflow, version: version, choice: choice)
    }

    public static func from(_ json: JSONObject) -> WorkflowStarter? {
        let sender = obj(json["sender"]) ?? [:]
        let messages = list(json["messages"], MessageContent.from)
        guard let workflow = str(json["workflow"]), let version = integer(json["version"]), !messages.isEmpty else { return nil }
        return WorkflowStarter(
            workflow: workflow, version: version, senderName: strOr(sender["name"], ""),
            senderKind: str(sender["kind"]).flatMap(SenderKind.init(rawValue:)) ?? .workflow, messages: messages)
    }
}

/// A `WorkflowStarter` the user answered, sent with the chat's first message.
public struct StarterAnswer: Sendable, Equatable {
    public init(workflow: String, version: Int, choice: String? = nil) {
        self.workflow = workflow
        self.version = version
        self.choice = choice
    }

    public let workflow: String
    public let version: Int
    /// The tapped quick reply's value, or nil when the user typed their message.
    public let choice: String?

    func toJSON() -> JSONValue {
        ["workflow": .string(workflow), "version": .number(Double(version)), "choice": choice.map(JSONValue.string) ?? .null]
    }
}
