#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// The AI agent's avatar (the Horizon character, `HorizonPlanet` in the core): the planet
    /// from `brand` and two white eyes. `scan` slides the eyes side to side every 1.8 s on the
    /// move curve while the AI agent is answering; still with Reduce Motion, and still otherwise.
    struct HorizonAvatar: View {
        let brand: RGBColor
        var size: CGFloat = 22
        var scan = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var swing = false

        var body: some View {
            let planet = HorizonPlanet(brand: brand)
            let eyes = HorizonEyeLayout(size: Double(size))
            let small = size < 32
            ZStack {
                Circle().fill(
                    RadialGradient(
                        gradient: Gradient(stops: planet.stops.map { .init(color: $0.color.color, location: CGFloat($0.location)) }),
                        center: UnitPoint(x: 0.5, y: 0.04), startRadius: 0, endRadius: size))
                Circle().strokeBorder(Color.white.opacity(small ? 0.45 : 0.85), lineWidth: max(1, size * (small ? 0.035 : 0.018)))
                HStack(spacing: CGFloat(eyes.offset * 2 - eyes.width)) {
                    Capsule().fill(Color.white).frame(width: CGFloat(eyes.width), height: CGFloat(eyes.height))
                    Capsule().fill(Color.white).frame(width: CGFloat(eyes.width), height: CGFloat(eyes.height))
                }
                .offset(x: scanning ? (swing ? size * 0.05 : -size * 0.05) : 0, y: CGFloat(eyes.centreY) - size / 2)
                .animation(scanning ? Motion.move(Agent44Motion.scanLoop / 2).repeatForever(autoreverses: true) : nil, value: swing)
            }
            .frame(width: size, height: size)
            .onAppear { if scan { swing = true } }
            .accessibilityHidden(true)
        }

        private var scanning: Bool { scan && !Motion.reduced(reduceMotion) }
    }

    /// The launcher's eyes, `color` on the brand colour: each a fifth of `size` wide. With
    /// `blink` they shut to 10% at the end of each 5.5 s cycle, three times after they appear,
    /// then stay open (M8), so a launcher always on screen never keeps the app drawing. Still
    /// with Reduce Motion.
    struct HorizonEyes: View {
        let color: Color
        let size: CGFloat
        var blink = true
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var open: CGFloat = 1
        @State private var started = false

        var body: some View {
            let w = size * 0.19
            HStack(spacing: w * 1.9) {
                Capsule().fill(color).frame(width: w, height: w * 1.85).scaleEffect(x: 1, y: open)
                Capsule().fill(color).frame(width: w, height: w * 1.85).scaleEffect(x: 1, y: open)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .onAppear {
                guard blink, !started, !Motion.reduced(reduceMotion) else { return }
                started = true
                let shut = Agent44Motion.blinkLoop * 0.025
                for i in 0..<Agent44Motion.launcherBlinks {
                    let at = Double(i) * Agent44Motion.blinkLoop + Agent44Motion.blinkLoop * 0.95 - shut
                    DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                        withAnimation(.linear(duration: shut)) { open = 0.1 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + shut) { withAnimation(.linear(duration: shut)) { open = 1 } }
                    }
                }
            }
        }
    }

    /// `HorizonEyes` as a template image, for the UIKit launcher.
    func horizonEyesImage(size: CGFloat) -> UIImage {
        let w = size * 0.19
        let h = w * 1.85
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            UIColor.black.setFill()
            for side in [-1.0, 1.0] {
                let x = size / 2 + CGFloat(side) * w * 1.45 - w / 2
                UIBezierPath(roundedRect: CGRect(x: x, y: (size - h) / 2, width: w, height: h), cornerRadius: w / 2).fill()
            }
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
#endif
