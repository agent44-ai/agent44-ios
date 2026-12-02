import Foundation

/// An sRGB colour with components from 0 to 1, for the SDK's colour math (contrast,
/// readable brand colours). The UI turns it into a SwiftUI `Color`.
public struct RGBColor: Sendable, Hashable {
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    /// `0xFF2F6BFF`-style ARGB, or `0x2F6BFF` (opaque).
    public init(hex: UInt32) {
        let a = hex > 0xFFFFFF ? Double((hex >> 24) & 0xFF) / 255 : 1
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: a)
    }

    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public static let white = RGBColor(red: 1, green: 1, blue: 1)
    public static let black = RGBColor(red: 0, green: 0, blue: 0)

    /// agent44's cobalt, the brand colour when neither the app nor the dashboard sets one.
    public static let defaultBrand = RGBColor(hex: 0x2F6BFF)

    /// `#2f6bff` (or `2f6bff`) → a colour, or nil.
    public static func parse(_ hex: String?) -> RGBColor? {
        guard var s = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        return RGBColor(hex: value)
    }

    public func withAlpha(_ a: Double) -> RGBColor { RGBColor(red: red, green: green, blue: blue, alpha: a) }

    /// WCAG relative luminance.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// `self` drawn at its alpha over an opaque `background`.
    public func over(_ background: RGBColor) -> RGBColor {
        RGBColor(
            red: red * alpha + background.red * (1 - alpha), green: green * alpha + background.green * (1 - alpha),
            blue: blue * alpha + background.blue * (1 - alpha))
    }

    /// The colour `t` of the way from `self` to `other`.
    public func lerp(_ other: RGBColor, _ t: Double) -> RGBColor {
        RGBColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t, blue: blue + (other.blue - blue) * t, alpha: alpha + (other.alpha - alpha) * t)
    }

    // MARK: HSL

    var hsl: (h: Double, s: Double, l: Double) {
        let maxC = max(red, green, blue), minC = min(red, green, blue)
        let l = (maxC + minC) / 2
        let delta = maxC - minC
        guard delta > 0 else { return (0, 0, l) }
        let s = l > 0.5 ? delta / (2 - maxC - minC) : delta / (maxC + minC)
        var h: Double
        if maxC == red {
            h = (green - blue) / delta + (green < blue ? 6 : 0)
        } else if maxC == green {
            h = (blue - red) / delta + 2
        } else {
            h = (red - green) / delta + 4
        }
        h *= 60
        return (h, s, l)
    }

    static func fromHSL(_ h: Double, _ s: Double, _ l: Double, alpha: Double = 1) -> RGBColor {
        guard s > 0 else { return RGBColor(red: l, green: l, blue: l, alpha: alpha) }
        let c = (1 - abs(2 * l - 1)) * s
        let hp = h / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case ..<1: (r1, g1, b1) = (c, x, 0)
        case ..<2: (r1, g1, b1) = (x, c, 0)
        case ..<3: (r1, g1, b1) = (0, c, x)
        case ..<4: (r1, g1, b1) = (0, x, c)
        case ..<5: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        let m = l - c / 2
        return RGBColor(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: alpha)
    }

    func withLightness(_ l: Double) -> RGBColor {
        let (h, s, _) = hsl
        return Self.fromHSL(h, s, l, alpha: alpha)
    }
}

/// WCAG's minimum contrast for body text (AA).
public let textContrast = 4.5

/// WCAG's minimum contrast for large or bold text and for icons (AA).
public let labelContrast = 3.0

/// The WCAG contrast ratio of two opaque colours, from 1 (the same) to 21.
public func contrastRatio(_ a: RGBColor, _ b: RGBColor) -> Double {
    let la = a.luminance, lb = b.luminance
    let (light, dark) = la > lb ? (la, lb) : (lb, la)
    return (light + 0.05) / (dark + 0.05)
}

/// `color`, darkened on a light `background` or lightened on a dark one, keeping its hue
/// and saturation, just enough to reach `minRatio`. Already readable colours come back
/// unchanged. For a brand colour drawn as text: a yellow is unreadable as text on white.
public func readableOn(_ color: RGBColor, _ background: RGBColor, minRatio: Double = textContrast) -> RGBColor {
    let opaque = color.withAlpha(1)
    if contrastRatio(opaque, background) >= minRatio { return color }
    let darken = contrastRatio(.black, background) >= contrastRatio(.white, background)
    var near = opaque.hsl.l
    var far = darken ? 0.0 : 1.0
    var best = opaque.withLightness(far)
    if contrastRatio(best, background) < minRatio { return best.withAlpha(color.alpha) }
    for _ in 0..<24 {
        let mid = (near + far) / 2
        let candidate = opaque.withLightness(mid)
        if contrastRatio(candidate, background) >= minRatio {
            best = candidate
            far = mid
        } else {
            near = mid
        }
    }
    return best.withAlpha(color.alpha)
}

/// Black or white, for text and icons on a `fill` (a brand-coloured button). White while it
/// reaches `labelContrast` (3:1), otherwise black: black on yellow, orange or light cyan.
/// The bar is 3:1 because what sits on a fill is a bold label or an icon, and because
/// WCAG's ratio undersells white on saturated colours: on pure red black scores 5.25:1
/// against white's 4:1, yet white is the one that reads.
public func onColor(for fill: RGBColor) -> RGBColor {
    contrastRatio(.white, fill) >= labelContrast ? .white : .black
}

/// The messenger's colours: neutral greys around white cards, near-black text and buttons,
/// and the brand colour for accents (as text, darkened or lightened until it reads at 4.5:1).
public struct MessengerPalette: Sendable, Equatable {
    public let page: RGBColor
    public let card: RGBColor
    public let border: RGBColor
    public let divider: RGBColor
    public let text: RGBColor
    /// Section labels, times, descriptions and icons.
    public let muted: RGBColor
    /// The main button ("Send us a message").
    public let strong: RGBColor
    public let onStrong: RGBColor
    /// The close button and neutral labels.
    public let chip: RGBColor
    /// The brand colour for fills and accents.
    public let brand: RGBColor
    /// The brand colour for text and icons on the page or a card.
    public let brandText: RGBColor
    /// The brand colour, faint: behind the conversations' icon, the user's bubbles.
    public let brandTint: RGBColor
    /// Text and icons on `brandTint`, at 4.5:1 or more.
    public let onBrandTint: RGBColor
    /// Black or white on `brand`.
    public let onBrand: RGBColor

    public static func make(brand: RGBColor, dark: Bool) -> MessengerPalette {
        if dark {
            let card = RGBColor(hex: 0x1A1D22)
            let lifted = brand.hsl.l < 0.45 ? brand.withLightness(0.55) : brand
            let tint = brand.withAlpha(0.24).over(card)
            return MessengerPalette(
                page: RGBColor(hex: 0x0F1114), card: card, border: RGBColor(hex: 0x2A2E35), divider: RGBColor(hex: 0x24282E),
                text: RGBColor(hex: 0xF3F4F6), muted: RGBColor(hex: 0x9AA1AD), strong: RGBColor(hex: 0xF3F4F6), onStrong: RGBColor(hex: 0x14161A),
                chip: RGBColor(hex: 0x2A2E35), brand: lifted, brandText: readableOn(lifted, card), brandTint: tint,
                onBrandTint: readableOn(brand.lerp(.white, 0.55), tint), onBrand: onColor(for: lifted))
        }
        let page = RGBColor(hex: 0xF3F4F6)
        let tint = brand.withAlpha(0.14).over(.white)
        return MessengerPalette(
            page: page, card: .white, border: RGBColor(hex: 0xE4E6EA), divider: RGBColor(hex: 0xEEF0F3), text: RGBColor(hex: 0x14161A),
            muted: RGBColor(hex: 0x5B6270), strong: RGBColor(hex: 0x14161A), onStrong: .white, chip: RGBColor(hex: 0xE6E8EC), brand: brand,
            brandText: readableOn(brand, page), brandTint: tint, onBrandTint: readableOn(brand.lerp(.black, 0.25), tint), onBrand: onColor(for: brand))
    }
}
