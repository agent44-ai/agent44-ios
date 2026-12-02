import Foundation

/// Rich content from agent44: help articles, changelog updates, posts and What's New.
///
/// ProseMirror (Tiptap) JSON limited to a fixed set of nodes and marks
/// (`lib/help/content.ts` on the server). Targeting `variant` blocks are resolved by the
/// server. Anything unknown is kept as a `DocNode` and drawn as its text, so newer content
/// never breaks an older SDK.
public struct Doc: Sendable, Equatable {
    public init(_ content: [DocNode]) { self.content = content }

    public let content: [DocNode]
    public static let empty = Doc([])

    public static func from(_ json: JSONValue?) -> Doc {
        guard let map = json?.object else { return .empty }
        return Doc(list(map["content"], DocNode.from))
    }

    public var isEmpty: Bool { content.isEmpty }

    /// All the text, for word counts or previews.
    public var plainText: String { content.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n") }

    /// The first image's `src`, anywhere in the doc.
    public var firstImageSrc: String? {
        func find(_ nodes: [DocNode]) -> String? {
            for node in nodes {
                if node.type == "image", let src = node.attr("src") { return src }
                if let inner = find(node.content) { return inner }
            }
            return nil
        }
        return find(content)
    }
}

public struct DocNode: Sendable, Equatable {
    public init(type: String, attrs: JSONObject = [:], content: [DocNode] = [], text: String? = nil, marks: [DocMark] = []) {
        self.type = type
        self.attrs = attrs
        self.content = content
        self.text = text
        self.marks = marks
    }

    /// `paragraph`, `heading`, `text`, `bulletList`, `image`, `callout`, `table`…
    public let type: String
    public let attrs: JSONObject
    public let content: [DocNode]
    /// For `text` nodes.
    public let text: String?
    public let marks: [DocMark]

    static func from(_ json: JSONObject) -> DocNode? {
        guard let type = str(json["type"]) else { return nil }
        return DocNode(type: type, attrs: obj(json["attrs"]) ?? [:], content: list(json["content"], DocNode.from), text: str(json["text"]), marks: list(json["marks"], DocMark.from))
    }

    public func attr(_ key: String) -> String? { str(attrs[key]) }
    public func intAttr(_ key: String) -> Int? { integer(attrs[key]) }

    public var plainText: String {
        if type == "text" { return text ?? "" }
        if type == "hardBreak" { return "\n" }
        let sep = ["paragraph", "heading", "codeBlock"].contains(type) ? "" : "\n"
        return content.map(\.plainText).joined(separator: sep)
    }
}

public struct DocMark: Sendable, Equatable {
    /// `bold`, `italic`, `underline`, `strike`, `code` or `link` (with `href`).
    public let type: String
    public let attrs: JSONObject
    public var href: String? { str(attrs["href"]) }

    static func from(_ json: JSONObject) -> DocMark? {
        guard let type = str(json["type"]) else { return nil }
        return DocMark(type: type, attrs: obj(json["attrs"]) ?? [:])
    }
}

/// Turns image `src` paths in a `Doc` into URLs.
///
/// The server sends paths such as `/media/help/<center>/<file>` with a `media_prefix` and
/// `media_base` next to the doc: the URL is the path with the prefix replaced by the base.
/// Images can be resized with `?w=` (64, 128, 256, 512, 1024 or 2048).
public struct MediaResolver: Sendable, Equatable {
    public init(base: String? = nil, prefix: String? = nil) {
        self.base = base
        self.prefix = prefix
    }

    public let base: String?
    public let prefix: String?

    public static let none = MediaResolver()
    public static let widths = [64, 128, 256, 512, 1024, 2048]

    static func from(_ json: JSONObject) -> MediaResolver { MediaResolver(base: str(json["media_base"]), prefix: str(json["media_prefix"])) }

    /// The URL for `src`, sized to at least `width` points × `scale`.
    public func resolve(_ src: String?, width: Double? = nil, scale: Double = 1) -> String? {
        guard let src, !src.isEmpty else { return nil }
        let url: String
        if src.hasPrefix("https://") || src.hasPrefix("http://") {
            url = src
        } else if let base, let prefix, src.hasPrefix(prefix) {
            url = base + src.dropFirst(prefix.count)
        } else {
            return nil
        }
        guard let width, let base, url.hasPrefix(base) else { return url }
        let wanted = width * scale
        let w = Self.widths.first(where: { Double($0) >= wanted }) ?? Self.widths.last!
        return url + (url.contains("?") ? "&" : "?") + "w=\(w)"
    }
}
