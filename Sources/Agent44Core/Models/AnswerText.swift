import Foundation

/// A piece of an AI answer as the SDK draws it.
public enum AnswerSpan: Sendable, Equatable {
    case text(String)
    /// `**bold**`, and a `#` heading's line.
    case bold(String)
    /// `` `inline code` ``.
    case code(String)
    /// `[n]`: a citation of the answer's source `n`.
    case citation(Int)
}

/// The small Markdown subset AI answers are written in (Ask AI, the AI agent): `**bold**`,
/// `` `code` ``, `[n]` citations, `-`/`*` list items as bullets and `#` headings as bold
/// lines. Anything else stays as written, so the model's text never turns into markup it
/// didn't mean. The dashboard's help center draws the same subset (bold, lists,
/// citations), and the Flutter SDK bold and citations.
public enum AnswerText {
    /// `text` as spans, in order. An unfinished `**` or `` ` `` (mid-stream) stays as text.
    public static func spans(_ text: String) -> [AnswerSpan] {
        var out: [AnswerSpan] = []
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            if i > 0 { append(.text("\n"), to: &out) }
            var line = raw
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let indent = line.count - trimmed.count
                line = String(repeating: " ", count: indent) + "• " + String(trimmed.dropFirst(2))
            } else if let heading = headingText(String(trimmed)) {
                inline(heading).forEach { span in
                    if case .text(let t) = span { append(.bold(t), to: &out) } else { append(span, to: &out) }
                }
                continue
            }
            inline(line).forEach { append($0, to: &out) }
        }
        return out
    }

    /// The text without its markup: what a screen reader reads, and what's copied.
    public static func plain(_ text: String) -> String {
        spans(text).map { span -> String in
            switch span {
            case .text(let t), .bold(let t), .code(let t): return t
            case .citation(let n): return "[\(n)]"
            }
        }.joined()
    }

    private static func headingText(_ line: String) -> String? {
        var hashes = 0
        for ch in line { if ch == "#" { hashes += 1 } else { break } }
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Made on each use: `NSRegularExpression` isn't `Sendable`.
    private static var pattern: NSRegularExpression { try! NSRegularExpression(pattern: #"\[(\d{1,3})\]|\*\*([^*\n]+)\*\*|`([^`\n]+)`"#) }

    private static func inline(_ line: String) -> [AnswerSpan] {
        var out: [AnswerSpan] = []
        let ns = line as NSString
        var last = 0
        let pattern = Self.pattern
        for match in pattern.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > last { out.append(.text(ns.substring(with: NSRange(location: last, length: match.range.location - last)))) }
            if match.range(at: 1).location != NSNotFound, let n = Int(ns.substring(with: match.range(at: 1))) {
                out.append(.citation(n))
            } else if match.range(at: 2).location != NSNotFound {
                out.append(.bold(ns.substring(with: match.range(at: 2))))
            } else if match.range(at: 3).location != NSNotFound {
                out.append(.code(ns.substring(with: match.range(at: 3))))
            }
            last = match.range.location + match.range.length
        }
        if last < ns.length { out.append(.text(ns.substring(from: last))) }
        return out
    }

    /// Joins text to the text before it, so a screen draws fewer runs.
    private static func append(_ span: AnswerSpan, to out: inout [AnswerSpan]) {
        if case .text(let t) = span, case .text(let before)? = out.last {
            out[out.count - 1] = .text(before + t)
        } else {
            out.append(span)
        }
    }
}

extension AskSource {
    /// `sources` with each article (or page) once, the first time it's listed: the same
    /// article can come back under two numbers when two of its sections matched. Citations
    /// still find their source by number in the full list.
    public static func unique(_ sources: [AskSource]) -> [AskSource] {
        var seen = Set<String>()
        return sources.filter { seen.insert(sourceKey(articleId: $0.articleId, href: $0.href)).inserted }
    }
}

extension MessageSource {
    /// `sources` with each article (or page) once, the first time it's listed.
    public static func unique(_ sources: [MessageSource]) -> [MessageSource] {
        var seen = Set<String>()
        return sources.filter { seen.insert(sourceKey(articleId: publicArticleId($0.url), href: $0.url)).inserted }
    }
}

/// An article by its public id, else the link without its `#section`.
func sourceKey(articleId: String?, href: String) -> String {
    if let articleId { return "article:\(articleId)" }
    let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
    let page = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
    return "url:\(page)"
}
