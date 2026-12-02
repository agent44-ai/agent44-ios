import Foundation

/// agent44's AI agent as drawn everywhere (the Horizon character, agent44-nextjs
/// `components/horizon/`): a dark planet with a lit rim and two white eyes. Eyes always mean
/// the AI agent: teammates keep their photo or initial.
///
/// Proportions match the web and the other SDKs: an eye is 0.10 of the diameter wide (0.12
/// below 32 points), 1.85 times as tall, centres 2.9 eye widths apart, at 0.47 of the height
/// (0.5 below 32).
public struct HorizonPlanet: Sendable, Hashable {
    /// The planet's five stops, rim to core, mixed from `brand` and navy so any brand
    /// colour gives a dark, lit planet.
    public init(brand: RGBColor) {
        rim = brand.lerp(.white, 0.30)
        a = brand.lerp(RGBColor(hex: 0x1B1A3E), 0.45)
        b = brand.lerp(RGBColor(hex: 0x1B1A3E), 0.65)
        c = brand.lerp(RGBColor(hex: 0x121129), 0.80)
        core = brand.lerp(RGBColor(hex: 0x0B0B18), 0.90)
    }

    public let rim: RGBColor
    public let a: RGBColor
    public let b: RGBColor
    public let c: RGBColor
    public let core: RGBColor

    /// The gradient's stops, rim to core.
    public var stops: [(color: RGBColor, location: Double)] { [(rim, 0), (a, 0.2), (b, 0.42), (c, 0.68), (core, 1)] }
}

/// Where the eyes go in a square of side `size`.
public struct HorizonEyeLayout: Sendable, Hashable {
    public init(size: Double) {
        let small = size < 32
        width = size * (small ? 0.12 : 0.10)
        height = width * 1.85
        centreY = size * (small ? 0.5 : 0.47)
        offset = width * 1.45
    }

    public let width: Double
    public let height: Double
    public let centreY: Double

    /// From the middle to each eye's centre.
    public let offset: Double
}
