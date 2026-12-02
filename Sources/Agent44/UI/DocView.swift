#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// Draws agent44's rich content (changelog updates, posts, What's New) natively.
    /// Unknown nodes from a newer server show their text rather than nothing. Links open
    /// through the SDK's link rules.
    struct DocView: View {
        let doc: Doc
        let media: MediaResolver
        var compact = false

        var body: some View {
            PaletteReader { palette, fonts in
                VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                    ForEach(Array(doc.content.enumerated()), id: \.offset) { _, node in
                        DocBlock(node: node, media: media, palette: palette, fonts: fonts, depth: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    struct DocBlock: View {
        @EnvironmentObject var context: SDKContext
        let node: DocNode
        let media: MediaResolver
        let palette: Palette
        let fonts: Fonts
        let depth: Int
        @State private var viewing = false

        var body: some View {
            switch node.type {
            case "paragraph":
                if node.content.isEmpty {
                    Color.clear.frame(height: 4)
                } else {
                    Text(inline(node.content, base: AttributeContainer())).font(fonts.body).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                }
            case "heading":
                let level = node.intAttr("level") ?? 2
                Text(inline(node.content, base: AttributeContainer()))
                    .font(fonts.font(level <= 1 ? 24 : level == 2 ? 20 : 17, .semibold, relativeTo: level <= 2 ? .title2 : .headline))
                    .foregroundColor(palette.text)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
            case "bulletList", "orderedList":
                list
            case "blockquote":
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 2).fill(palette.border).frame(width: 3)
                    blocks(node.content)
                }
            case "codeBlock":
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(node.plainText).font(.system(.callout, design: .monospaced)).foregroundColor(palette.text).padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.chip))
            case "horizontalRule":
                Rectangle().fill(palette.divider).frame(height: 1).padding(.vertical, 8)
            case "image":
                image
            case "callout":
                callout
            case "embed":
                embed
            case "table":
                table
            case "variant":
                blocks(node.content)
            default:
                let plain = node.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !plain.isEmpty { Text(plain).font(fonts.body).foregroundColor(palette.text) }
            }
        }

        private func blocks(_ nodes: [DocNode]) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(nodes.enumerated()), id: \.offset) { _, child in
                    DocBlock(node: child, media: media, palette: palette, fonts: fonts, depth: depth + 1)
                }
            }
        }

        private var list: some View {
            let ordered = node.type == "orderedList"
            let start = node.intAttr("start") ?? 1
            return VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(node.content.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(start + i)." : (depth % 2 == 0 ? "•" : "◦"))
                            .font(fonts.body)
                            .foregroundColor(palette.muted)
                            .frame(minWidth: 18, alignment: .trailing)
                        blocks(item.content)
                    }
                }
            }
        }

        private var image: some View {
            let src = node.attr("src")
            let alt = node.attr("alt")
            let title = node.attr("title")
            return VStack(alignment: .center, spacing: 6) {
                GeometryReader { proxy in
                    RemoteImage(url: media.resolve(src, width: proxy.size.width, scale: UIScreen.main.scale), contentMode: .fit, placeholder: palette.chip)
                        .frame(width: proxy.size.width, height: proxy.size.width * 9 / 16)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .onTapGesture { viewing = true }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel(Text(alt ?? ""))
                .accessibilityAddTraits(.isImage)
                if let title, !title.isEmpty { Text(title).font(fonts.footnote).foregroundColor(palette.muted).multilineTextAlignment(.center) }
            }
            .fullScreenCover(isPresented: $viewing) {
                ImageViewer(url: media.resolve(src, width: 2048), alt: alt) { viewing = false }
            }
        }

        private var callout: some View {
            let (icon, tone): (String, Color) = {
                switch node.attr("tone") {
                case "tip": return ("lightbulb", .green)
                case "warning": return ("exclamationmark.triangle", .orange)
                case "danger": return ("exclamationmark.octagon", Palette.danger)
                default: return ("info.circle", palette.brandText)
                }
            }()
            return HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).foregroundColor(tone).accessibilityHidden(true)
                blocks(node.content)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(tone.opacity(0.1)))
        }

        @ViewBuilder private var embed: some View {
            let id = node.attr("id")
            let provider = node.attr("provider")
            if let id, let video = Self.video(provider, id) {
                let url = video.0
                let thumb = video.1
                let name = video.2
                Button {
                    context.openLink(url)
                } label: {
                    ZStack {
                        if let thumb { RemoteImage(url: thumb, placeholder: palette.chip) } else { palette.chip }
                        Image(systemName: "play.circle.fill").font(.system(size: 48)).foregroundColor(.white).shadow(radius: 4)
                    }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(context.strings.playVideoLabel(name))
            }
        }

        static func video(_ provider: String?, _ id: String) -> (String, String?, String)? {
            switch provider {
            case "youtube": return ("https://www.youtube.com/watch?v=\(id)", "https://img.youtube.com/vi/\(id)/hqdefault.jpg", "YouTube")
            case "vimeo": return ("https://vimeo.com/\(id)", nil, "Vimeo")
            case "loom": return ("https://www.loom.com/share/\(id)", nil, "Loom")
            default: return nil
            }
        }

        private var table: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(node.content.enumerated()), id: \.offset) { r, row in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(row.content.enumerated()), id: \.offset) { _, cell in
                                let span = CGFloat(max(cell.intAttr("colspan") ?? 1, 1))
                                Text(cell.plainText)
                                    .font(cell.type == "tableHeader" ? fonts.bodyMedium : fonts.callout)
                                    .foregroundColor(palette.text)
                                    .padding(10)
                                    .frame(width: 140 * span, alignment: .leading)
                                    .background(cell.type == "tableHeader" ? palette.chip : Color.clear)
                                    .overlay(Rectangle().stroke(palette.border, lineWidth: 0.5))
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .id(r)
                    }
                }
            }
        }

        // MARK: Inline text

        private func inline(_ nodes: [DocNode], base: AttributeContainer) -> AttributedString {
            var out = AttributedString()
            for n in nodes {
                if n.type == "hardBreak" {
                    out += AttributedString("\n")
                    continue
                }
                guard n.type == "text", let text = n.text else {
                    out += inline(n.content, base: base)
                    continue
                }
                var piece = AttributedString(text)
                var bold = false, italic = false, code = false
                for mark in n.marks {
                    switch mark.type {
                    case "bold": bold = true
                    case "italic": italic = true
                    case "underline": piece.underlineStyle = Text.LineStyle.single
                    case "strike": piece.strikethroughStyle = Text.LineStyle.single
                    case "code": code = true
                    case "link":
                        if let href = mark.href, let url = resolveLink(href) {
                            piece.link = url
                            piece.foregroundColor = palette.brandText
                            piece.underlineStyle = Text.LineStyle.single
                        }
                    default: break
                    }
                }
                var font = code ? Font.system(.callout, design: .monospaced) : fonts.body
                if bold { font = font.bold() }
                if italic { font = font.italic() }
                piece.font = font
                if code { piece.backgroundColor = palette.chip }
                out += piece
            }
            return out
        }

        /// A link in content: whole URLs as they are; a help center path against the help
        /// center (`/help-center/articles/…`); anchors (`#steps`) have nowhere to go natively.
        private func resolveLink(_ href: String) -> URL? {
            if href.hasPrefix("#") { return nil }
            if let url = URL(string: href), url.scheme != nil { return url }
            if href.hasPrefix("/"), let base = context.settings?.helpCenter?.url, let root = URL(string: base) {
                var components = URLComponents()
                components.scheme = root.scheme
                components.host = root.host
                components.port = root.port
                return URL(string: href, relativeTo: components.url)?.absoluteURL
            }
            return nil
        }
    }

    /// An image on its own, pinch to zoom.
    struct ImageViewer: View {
        let url: String?
        let alt: String?
        let close: () -> Void
        @State private var scale: CGFloat = 1

        var body: some View {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                RemoteImage(url: url, contentMode: .fit, placeholder: .clear)
                    .scaleEffect(scale)
                    .gesture(MagnificationGesture().onChanged { scale = max(1, min($0, 4)) }.onEnded { _ in withAnimation { scale = 1 } })
                    .accessibilityLabel(Text(alt ?? ""))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(Circle().fill(Color.white.opacity(0.2)))
                        .tapTarget()
                }
                .buttonStyle(.plain)
                .padding(16)
                .accessibilityLabel(Text((Agent44.currentContext?.strings ?? Agent44Strings()).close))
            }
        }
    }
#endif
