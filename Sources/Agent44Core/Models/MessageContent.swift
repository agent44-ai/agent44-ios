import Foundation

/// Rich content in a chat message: what a workflow sends, or what the app shows
/// locally with `Agent44.showMessage`. On the wire it's the message's `content` object,
/// with a `type` key.
public enum MessageContent: Sendable, Equatable {
    case text(String)
    case file(name: String, url: String, mimeType: String)
    /// A GIF or other animated image.
    case animation(url: String, mimeType: String)
    /// Audio; `duration` in seconds.
    case audio(url: String, mimeType: String, duration: Int)
    /// A question with buttons to choose from. The choice is sent as the user's reply.
    case picker(PickerContent)
    /// A question with a text box. The answer is sent as the user's reply.
    case field(FieldContent)
    /// Cards the user swipes through, each with links.
    case carousel(CarouselContent)
    /// The AI agent asking the user to confirm an action. Answer with
    /// `ConversationsAPI.confirm`.
    case confirm(ConfirmContent)

    public var type: String {
        switch self {
        case .text: return "text"
        case .file: return "file"
        case .animation: return "animation"
        case .audio: return "audio"
        case .picker: return "picker"
        case .field: return "field"
        case .carousel: return "carousel"
        case .confirm: return "confirm"
        }
    }

    /// A plain-text version, for previews and screen readers.
    public var summary: String {
        switch self {
        case .text(let text): return text
        case .file(let name, _, _): return name
        case .animation: return "GIF"
        case .audio: return "Audio"
        case .picker(let p): return p.text
        case .field(let f): return f.text
        case .carousel(let c): return c.text
        case .confirm(let c): return c.summary
        }
    }

    public func toJSON() -> JSONValue {
        switch self {
        case .text(let text): return ["type": "text", "text": .string(text)]
        case .file(let name, let url, let mime): return ["type": "file", "name": .string(name), "url": .string(url), "mime_type": .string(mime)]
        case .animation(let url, let mime): return ["type": "animation", "url": .string(url), "mime_type": .string(mime)]
        case .audio(let url, let mime, let duration):
            return ["type": "audio", "url": .string(url), "mime_type": .string(mime), "duration": .number(Double(duration))]
        case .picker(let p): return p.toJSON()
        case .field(let f): return f.toJSON()
        case .carousel(let c): return c.toJSON()
        case .confirm(let c): return c.toJSON()
        }
    }

    /// Nil for an unknown or malformed type, so newer servers never crash older apps.
    public static func from(_ json: JSONObject) -> MessageContent? {
        switch json["type"]?.string {
        case "text": return str(json["text"]).map(MessageContent.text)
        case "file":
            guard let url = str(json["url"]) else { return nil }
            return .file(name: strOr(json["name"], "file"), url: url, mimeType: strOr(json["mime_type"], "application/octet-stream"))
        case "animation":
            guard let url = str(json["url"]) else { return nil }
            return .animation(url: url, mimeType: strOr(json["mime_type"], "image/gif"))
        case "audio":
            guard let url = str(json["url"]) else { return nil }
            return .audio(url: url, mimeType: strOr(json["mime_type"], "audio/mpeg"), duration: integer(json["duration"]) ?? 0)
        case "picker": return PickerContent.from(json).map(MessageContent.picker)
        case "field": return FieldContent.from(json).map(MessageContent.field)
        case "carousel": return CarouselContent.from(json).map(MessageContent.carousel)
        case "confirm": return ConfirmContent.from(json).map(MessageContent.confirm)
        default: return nil
        }
    }
}

extension MessageContent {
    /// A picker whose choices are drawn as quick replies over the message box, not in the message.
    public var isQuickReplies: Bool {
        if case .picker(let p) = self { return p.isQuickReplies }
        return false
    }
}

/// How a picker is drawn.
public enum PickerStyle: String, Sendable, Equatable {
    /// Buttons inside the message (the default).
    case buttons
    /// Chips over the message box, for the newest message only, gone once answered.
    case quickReplies = "quick_replies"
}

public struct PickerContent: Sendable, Equatable {
    public init(id: String, text: String, choices: [PickerChoice], required: Bool = false, style: PickerStyle = .buttons) {
        self.id = id
        self.text = text
        self.choices = choices
        self.required = required
        self.style = style
    }

    /// Your id for the question, reported back in `PickerAnswered`.
    public var id: String
    public var text: String
    public var choices: [PickerChoice]
    public var required: Bool
    /// Buttons in the message, or quick replies over the message box (`style`).
    public var style: PickerStyle

    public var isQuickReplies: Bool { style == .quickReplies }

    /// The choice already made, if any.
    public var selected: PickerChoice? { choices.first(where: \.selected) }

    /// This picker with `value` chosen.
    public func choosing(_ value: String) -> PickerContent {
        var copy = self
        copy.choices = choices.map { var c = $0; c.selected = c.value == value; return c }
        return copy
    }

    func toJSON() -> JSONValue {
        var o: JSONObject = ["type": "picker", "id": .string(id), "text": .string(text), "required": .bool(required), "choices": .array(choices.map { $0.toJSON() })]
        if isQuickReplies { o["style"] = .string(style.rawValue) }
        return .object(o)
    }

    static func from(_ json: JSONObject) -> PickerContent? {
        let choices = list(json["choices"], PickerChoice.from)
        guard let id = str(json["id"]), !choices.isEmpty else { return nil }
        return PickerContent(
            id: id, text: strOr(json["text"], ""), choices: choices, required: boolean(json["required"]),
            style: str(json["style"]) == PickerStyle.quickReplies.rawValue ? .quickReplies : .buttons)
    }
}

public struct PickerChoice: Sendable, Equatable {
    public init(value: String, label: String, selected: Bool = false, icon: String? = nil) {
        self.value = value
        self.label = label
        self.selected = selected
        self.icon = icon
    }

    public var value: String
    public var label: String
    public var selected: Bool
    /// An emoji shown before the label.
    public var icon: String?

    func toJSON() -> JSONValue {
        var o: JSONObject = ["value": .string(value), "label": .string(label), "selected": .bool(selected)]
        if let icon { o["icon"] = .string(icon) }
        return .object(o)
    }

    static func from(_ json: JSONObject) -> PickerChoice? {
        guard let value = str(json["value"]) else { return nil }
        return PickerChoice(value: value, label: strOr(json["label"], value), selected: boolean(json["selected"]), icon: str(json["icon"]))
    }
}

public struct FieldContent: Sendable, Equatable {
    public init(id: String, text: String, explain: String = "", value: String? = nil, required: Bool = false, format: String? = nil) {
        self.id = id
        self.text = text
        self.explain = explain
        self.value = value
        self.required = required
        self.format = format == "email" ? "email" : nil
    }

    /// Your id for the question, reported back in `FieldSubmitted`.
    public var id: String
    public var text: String
    /// The text box's placeholder.
    public var explain: String
    /// The answer already given, if any.
    public var value: String?
    public var required: Bool
    /// `email` for a workflow's Email question (draw it with an email keyboard), else nil.
    public var format: String?

    public var isEmail: Bool { format == "email" }

    func toJSON() -> JSONValue {
        var o: JSONObject = ["type": "field", "id": .string(id), "text": .string(text), "explain": .string(explain), "required": .bool(required)]
        if let value { o["value"] = .string(value) }
        if let format { o["format"] = .string(format) }
        return .object(o)
    }

    static func from(_ json: JSONObject) -> FieldContent? {
        guard let id = str(json["id"]) else { return nil }
        return FieldContent(
            id: id, text: strOr(json["text"], ""), explain: strOr(json["explain"], ""), value: str(json["value"]), required: boolean(json["required"]),
            format: str(json["format"]))
    }
}

public struct CarouselContent: Sendable, Equatable {
    public init(text: String, targets: [CarouselTarget]) {
        self.text = text
        self.targets = targets
    }

    public var text: String
    public var targets: [CarouselTarget]

    func toJSON() -> JSONValue { ["type": "carousel", "text": .string(text), "targets": .array(targets.map { $0.toJSON() })] }

    static func from(_ json: JSONObject) -> CarouselContent? {
        let targets = list(json["targets"], CarouselTarget.from)
        return targets.isEmpty ? nil : CarouselContent(text: strOr(json["text"], ""), targets: targets)
    }
}

public struct CarouselTarget: Sendable, Equatable {
    public init(title: String, description: String = "", image: String? = nil, actions: [CarouselAction] = []) {
        self.title = title
        self.description = description
        self.image = image
        self.actions = actions
    }

    public var title: String
    public var description: String
    /// An image URL for the top of the card.
    public var image: String?
    public var actions: [CarouselAction]

    func toJSON() -> JSONValue {
        var o: JSONObject = ["title": .string(title), "description": .string(description), "actions": .array(actions.map { $0.toJSON() })]
        if let image { o["image"] = .string(image) }
        return .object(o)
    }

    static func from(_ json: JSONObject) -> CarouselTarget? {
        guard let title = str(json["title"]) else { return nil }
        return CarouselTarget(title: title, description: strOr(json["description"], ""), image: str(json["image"]), actions: list(json["actions"], CarouselAction.from))
    }
}

public struct CarouselAction: Sendable, Equatable {
    public init(label: String, url: String) {
        self.label = label
        self.url = url
    }

    public var label: String
    public var url: String

    func toJSON() -> JSONValue { ["label": .string(label), "url": .string(url)] }

    static func from(_ json: JSONObject) -> CarouselAction? {
        guard let url = str(json["url"]) else { return nil }
        return CarouselAction(label: strOr(json["label"], url), url: url)
    }
}

/// The user's answer to a picker or field, sent with their reply message.
/// Where a `ConfirmContent` card stands.
public enum ConfirmStatus: String, Sendable, Equatable, CaseIterable {
    /// Waiting for the user's tap, until `ConfirmContent.expiresAt`.
    case waiting
    /// The user confirmed; the action is running.
    case confirmed
    /// The action ran.
    case done
    /// The action failed; the team follows up.
    case failed
    /// The user cancelled.
    case cancelled
    /// Nobody answered in time (also any status this version doesn't know).
    case expired
}

/// The AI agent asking the user to confirm an action that changes something for them
/// (cancel a subscription, change a booking). Nothing happens until they tap
/// `confirmLabel`; typing "yes" doesn't count. Answer with `ConversationsAPI.confirm`,
/// which returns the card as it then stands.
public struct ConfirmContent: Sendable, Equatable {
    public init(title: String, body: String = "", confirmLabel: String, cancelLabel: String, expiresAt: Date? = nil, status: ConfirmStatus = .waiting) {
        self.title = title
        self.body = body
        self.confirmLabel = confirmLabel
        self.cancelLabel = cancelLabel
        self.expiresAt = expiresAt
        self.status = status
    }

    public var title: String
    public var body: String
    public var confirmLabel: String
    public var cancelLabel: String
    /// When the card stops taking an answer; nil when agent44 didn't say.
    public var expiresAt: Date?
    public var status: ConfirmStatus

    /// Whether the buttons still do something at `now`.
    public func isOpen(now: Date = Date()) -> Bool {
        status == .waiting && (expiresAt.map { now < $0 } ?? true)
    }

    public var summary: String { body.isEmpty ? title : "\(title)\n\(body)" }

    func toJSON() -> JSONValue {
        var out: JSONObject = [
            "type": "confirm", "title": .string(title), "body": .string(body), "confirm_label": .string(confirmLabel),
            "cancel_label": .string(cancelLabel), "status": .string(status.rawValue),
        ]
        if let expiresAt { out["expires_at"] = .string(ISODate.format(expiresAt)) }
        return .object(out)
    }

    static func from(_ json: JSONObject) -> ConfirmContent? {
        guard let title = str(json["title"]) else { return nil }
        return ConfirmContent(
            title: title, body: strOr(json["body"], ""), confirmLabel: strOr(json["confirm_label"], "Confirm"),
            cancelLabel: strOr(json["cancel_label"], "Cancel"), expiresAt: date(json["expires_at"]),
            status: str(json["status"]).flatMap(ConfirmStatus.init(rawValue:)) ?? .expired)
    }
}

public struct ContentAnswer: Sendable, Equatable {
    public init(id: String, value: String, messageId: String? = nil) {
        self.id = id
        self.value = value
        self.messageId = messageId
    }

    /// The picker's or field's id.
    public var id: String
    /// The choice's value, or the text typed.
    public var value: String
    /// The server message that asked, when it came from the server (a workflow).
    public var messageId: String?
}
