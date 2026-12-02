#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// How the SDK's screens look. They follow the app's light or dark mode and the
    /// user's text size, take the brand colour from your agent44 settings (or
    /// `brandColor`), and never use the rest of your app's styling, so nothing in it can
    /// break their layout.
    public struct Agent44Theme: Sendable {
        public init(
            brandColor: UIColor? = nil,
            fontName: String? = nil,
            useWorkspaceBrandColor: Bool = true,
            colorScheme: ColorScheme? = nil,
            chatStyle: Agent44ChatStyle = Agent44ChatStyle()
        ) {
            self.brandColor = brandColor.map(RGBColor.init(uiColor:))
            self.fontName = fontName
            self.useWorkspaceBrandColor = useWorkspaceBrandColor
            self.colorScheme = colorScheme
            self.chatStyle = chatStyle
        }

        /// Overrides the workspace's brand colour.
        public var brandColor: RGBColor?
        /// A font in your app's bundle (its PostScript name) for every screen. Default: the
        /// system font. It scales with Dynamic Type.
        public var fontName: String?
        /// Use the brand colour set in the dashboard when `brandColor` isn't given.
        public var useWorkspaceBrandColor: Bool
        /// Pins light or dark; nil follows the app.
        public var colorScheme: ColorScheme?
        /// The chat's look: bubbles and team avatars.
        public var chatStyle: Agent44ChatStyle

        /// The brand colour the screens use.
        func brand(workspace: String?) -> RGBColor {
            brandColor ?? (useWorkspaceBrandColor ? RGBColor.parse(workspace) : nil) ?? .defaultBrand
        }
    }

    /// The chat's look. The defaults draw it like the messenger: the user's bubbles on the
    /// faint brand colour, the team's on white cards under the speaker's name, with a tail
    /// on the speaker's side.
    public struct Agent44ChatStyle: Sendable {
        public init(bubbleRadius: CGFloat = 20, tailRadius: CGFloat = 6, showTeamAvatars: Bool = true, userBubbleColor: UIColor? = nil, teamBubbleColor: UIColor? = nil) {
            self.bubbleRadius = bubbleRadius
            self.tailRadius = tailRadius
            self.showTeamAvatars = showTeamAvatars
            self.userBubbleColor = userBubbleColor.map(RGBColor.init(uiColor:))
            self.teamBubbleColor = teamBubbleColor.map(RGBColor.init(uiColor:))
        }

        public var bubbleRadius: CGFloat
        public var tailRadius: CGFloat
        /// Show up to three teammates' faces over the greeting of a new conversation.
        public var showTeamAvatars: Bool
        /// The user's bubbles. Default: the brand colour, faint, with dark text.
        public var userBubbleColor: RGBColor?
        /// The team's and AI agent's bubbles. Default: the card colour, with a hairline border.
        public var teamBubbleColor: RGBColor?
    }

    extension RGBColor {
        init(uiColor: UIColor) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            let resolved = uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            if !resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
                var white: CGFloat = 0
                resolved.getWhite(&white, alpha: &a)
                (r, g, b) = (white, white, white)
            }
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        }

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
        var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
    }

    /// The palette as SwiftUI colours.
    struct Palette {
        let raw: MessengerPalette
        var page: Color { raw.page.color }
        var card: Color { raw.card.color }
        var border: Color { raw.border.color }
        var divider: Color { raw.divider.color }
        var text: Color { raw.text.color }
        var muted: Color { raw.muted.color }
        var strong: Color { raw.strong.color }
        var onStrong: Color { raw.onStrong.color }
        var chip: Color { raw.chip.color }
        var brand: Color { raw.brand.color }
        var brandText: Color { raw.brandText.color }
        var brandTint: Color { raw.brandTint.color }
        var onBrandTint: Color { raw.onBrandTint.color }
        var onBrand: Color { raw.onBrand.color }
        static let online = Color(red: 0x2F / 255, green: 0xD0 / 255, blue: 0x72 / 255)
        static let away = Color(red: 0xF5 / 255, green: 0xB8 / 255, blue: 0x2E / 255)
        static let danger = Color(red: 0xD9 / 255, green: 0x2D / 255, blue: 0x20 / 255)
    }

    /// Fonts: the theme's, scaled with Dynamic Type, else the system's.
    struct Fonts {
        let name: String?

        func font(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
            if let name { return Font.custom(name, size: size, relativeTo: style).weight(weight) }
            return Font.sdk(size, weight, relativeTo: style)
        }

        var largeTitle: Font { font(28, .bold, relativeTo: .largeTitle) }
        var title: Font { font(22, .semibold, relativeTo: .title2) }
        var headline: Font { font(17, .semibold, relativeTo: .headline) }
        var body: Font { font(16, .regular, relativeTo: .body) }
        var bodyMedium: Font { font(16, .medium, relativeTo: .body) }
        var callout: Font { font(15, .regular, relativeTo: .callout) }
        var footnote: Font { font(13, .regular, relativeTo: .footnote) }
        var caption: Font { font(12, .medium, relativeTo: .caption) }
    }

    extension Font {
        /// The system font at `size` scaled for the user's text size, like `custom(_:size:relativeTo:)`.
        static func sdk(_ size: CGFloat, _ weight: Font.Weight, relativeTo style: Font.TextStyle) -> Font {
            let metrics = UIFontMetrics(forTextStyle: style.uiKit)
            return .system(size: metrics.scaledValue(for: size), weight: weight)
        }
    }

    extension Font.TextStyle {
        var uiKit: UIFont.TextStyle {
            switch self {
            case .largeTitle: return .largeTitle
            case .title: return .title1
            case .title2: return .title2
            case .title3: return .title3
            case .headline: return .headline
            case .subheadline: return .subheadline
            case .callout: return .callout
            case .footnote: return .footnote
            case .caption: return .caption1
            case .caption2: return .caption2
            default: return .body
            }
        }
    }
#endif
