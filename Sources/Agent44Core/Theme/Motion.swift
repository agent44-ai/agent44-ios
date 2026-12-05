import Foundation

/// The SDK's motion: the same tokens as every agent44 messenger (agent44-nextjs
/// `docs/sdk/motion.md`). Only opacity and transform move. With Reduce Motion nothing moves
/// or scales: entrances become a `micro` fade and loops stand still.
public enum Agent44Motion {
    /// Set to false to still every animation the SDK runs by itself (entrances, the typing
    /// dots, Ana's eyes, skeletons), for UI tests and snapshots.
    public static var animate: Bool {
        get { animating.get() }
        set { animating.set(newValue) }
    }

    private static let animating = Locked<Bool>(true)

    public static let micro: TimeInterval = 0.12
    public static let short: TimeInterval = 0.2
    public static let medium: TimeInterval = 0.28
    public static let long: TimeInterval = 0.34
    public static let exit: TimeInterval = 0.24

    /// Cubic Bézier control points (x1, y1, x2, y2).
    public static let enter = (0.33, 1.0, 0.68, 1.0)
    public static let leave = (0.32, 0.0, 0.67, 0.0)
    public static let move = (0.65, 0.0, 0.35, 1.0)

    /// The settle spring: stiffness 380, damping ratio 0.8, mass 1.
    public static let springStiffness = 380.0
    public static let springDampingRatio = 0.8
    /// The spring's damping coefficient, 2 · ratio · √(stiffness · mass).
    public static var springDamping: Double { 2 * springDampingRatio * springStiffness.squareRoot() }

    public static let chipStagger: TimeInterval = 0.03
    public static let messageStagger: TimeInterval = 0.04
    public static let maxStaggerSteps = 3
    public static let skeletonDelay: TimeInterval = 0.3

    public static let typingLoop: TimeInterval = 1.2
    public static let scanLoop: TimeInterval = 1.8
    public static let blinkLoop: TimeInterval = 5.5
    public static let skeletonLoop: TimeInterval = 1.2

    /// How many times the launcher's eyes blink after it appears, then stay open.
    public static let launcherBlinks = 3

    /// How open the eyes are at `t` (0…1) of a blink cycle: open, shut to 10% at 95%.
    public static func blink(_ t: Double) -> Double {
        let d = abs(t - 0.95)
        return d >= 0.025 ? 1 : 0.1 + 0.9 * (d / 0.025)
    }

    /// How far into its beat typing dot `index` is at `t` (0…1) of the loop: 0 resting, 1
    /// brightest and 2 pt up. Each dot peaks at 40% of its turn, 200 ms after the one before.
    public static func typingDot(_ index: Int, at t: Double) -> Double {
        var u = (t - Double(index) / 6).truncatingRemainder(dividingBy: 1)
        if u < 0 { u += 1 }
        let wave = u < 0.4 ? u / 0.4 : (1 - u) / 0.6
        return cubicBezier(move, min(max(wave, 0), 1))
    }

    /// The value of the cubic Bézier `curve` at progress `x` (0…1).
    public static func cubicBezier(_ curve: (Double, Double, Double, Double), _ x: Double) -> Double {
        let (x1, y1, x2, y2) = curve
        func at(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 {
            t = (lo + hi) / 2
            if at(t, x1, x2) < x { lo = t } else { hi = t }
        }
        return at(t, y1, y2)
    }

    /// The first entry of a thread animates nothing; later ones come in, the team's 40 ms apart
    /// in a burst of at most three steps. Returns each new id's delay, given the ids already known
    /// (nil before the first load: those are all known).
    public static func entrances(ids: [String], mine: [String: Bool], known: Set<String>?) -> (known: Set<String>, delays: [String: TimeInterval]) {
        guard let known else { return (Set(ids), [:]) }
        var next = known
        var delays: [String: TimeInterval] = [:]
        var burst = 0
        for id in ids where !next.contains(id) {
            next.insert(id)
            if mine[id] == true {
                delays[id] = 0
            } else {
                delays[id] = Double(min(burst, maxStaggerSteps)) * messageStagger
                burst += 1
            }
        }
        return (next, delays)
    }
}
