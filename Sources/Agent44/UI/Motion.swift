#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// The motion contract's curves and moves as SwiftUI and UIKit values (`Agent44Motion` in
    /// the core holds the numbers; agent44-nextjs `docs/sdk/motion.md` is the contract).
    enum Motion {
        static func curve(_ c: (Double, Double, Double, Double), _ duration: TimeInterval) -> Animation {
            .timingCurve(c.0, c.1, c.2, c.3, duration: duration)
        }

        /// Anything arriving, over `duration` (default `short`).
        static func enter(_ duration: TimeInterval = Agent44Motion.short) -> Animation { curve(Agent44Motion.enter, duration) }
        static func leave(_ duration: TimeInterval = Agent44Motion.exit) -> Animation { curve(Agent44Motion.leave, duration) }
        static func move(_ duration: TimeInterval) -> Animation { curve(Agent44Motion.move, duration) }

        /// A press coming back: stiffness 380, damping ratio 0.8.
        static let settle = Animation.interpolatingSpring(mass: 1, stiffness: Agent44Motion.springStiffness, damping: Agent44Motion.springDamping)

        /// Whether to still everything: Reduce Motion, or the SDK's switch for tests.
        static func reduced(_ reduceMotion: Bool) -> Bool { reduceMotion || !Agent44Motion.animate }

        static func timing(_ c: (Double, Double, Double, Double)) -> CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
        }
    }

    /// How something comes in.
    enum EnterKind {
        /// A message from the team or Ana: fades in, rises 8 pt, scales from 0.98.
        case message
        /// The user's own message: rises 12 pt.
        case sent
        /// A quick-reply chip: rises 6 pt.
        case chip
        /// A typing row, a dialog or a card: fades in, scales from 0.96.
        case pop
        /// A tab's page: fades in, rises 4 pt.
        case tab

        var rise: CGFloat {
            switch self {
            case .message: 8
            case .sent: 12
            case .chip: 6
            case .pop: 0
            case .tab: 4
            }
        }

        var scale: CGFloat {
            switch self {
            case .message: 0.98
            case .pop: 0.96
            default: 1
            }
        }
    }

    /// Plays an entrance once when the view first appears with `animate` (never again for the
    /// same view), and again whenever `replay` changes. A `micro` fade with Reduce Motion.
    struct EnterEffect<Replay: Equatable>: ViewModifier {
        let kind: EnterKind
        let animate: Bool
        let delay: TimeInterval
        let anchor: UnitPoint
        let replay: Replay
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var shown: Bool?

        func body(content: Content) -> some View {
            let reduced = Motion.reduced(reduceMotion)
            let on = shown ?? !animate
            content
                .opacity(on ? 1 : 0)
                .offset(y: on || reduced ? 0 : kind.rise)
                .scaleEffect(on || reduced ? 1 : kind.scale, anchor: anchor)
                .onAppear {
                    guard shown == nil else { return }
                    if !animate || !Agent44Motion.animate {
                        shown = true
                        return
                    }
                    shown = false
                    play(reduced: reduced)
                }
                .onChange(of: replay) { _ in
                    guard Agent44Motion.animate else { return }
                    shown = false
                    DispatchQueue.main.async { play(reduced: Motion.reduced(reduceMotion)) }
                }
        }

        private func play(reduced: Bool) {
            let animation = reduced ? Animation.linear(duration: Agent44Motion.micro) : Motion.enter().delay(delay)
            DispatchQueue.main.async { withAnimation(animation) { shown = true } }
        }
    }

    extension View {
        /// See `EnterEffect`.
        func enter(_ kind: EnterKind, animate: Bool = true, delay: TimeInterval = 0, anchor: UnitPoint = .bottomLeading) -> some View {
            modifier(EnterEffect(kind: kind, animate: animate, delay: delay, anchor: anchor, replay: 0))
        }

        /// See `EnterEffect`: plays again each time `replay` changes.
        func enter<R: Equatable>(_ kind: EnterKind, replay: R) -> some View {
            modifier(EnterEffect(kind: kind, animate: false, delay: 0, anchor: .center, replay: replay))
        }
    }

    /// A button style that presses to `scale` under the finger and springs back on the settle
    /// spring. Still with Reduce Motion.
    struct PressScaleStyle: ButtonStyle {
        var scale: CGFloat = 0.94
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            let reduced = Motion.reduced(reduceMotion)
            configuration.label
                .scaleEffect(configuration.isPressed && !reduced ? scale : 1)
                .animation(reduced ? nil : configuration.isPressed ? Motion.enter(Agent44Motion.micro) : Motion.settle, value: configuration.isPressed)
        }
    }

    /// A loading block: nothing for 300 ms, so a quick load never flashes it, then a block that
    /// pulses between full and half opacity every 1.2 s (still with Reduce Motion).
    struct SkeletonBlock: View {
        let color: Color
        var width: CGFloat?
        var height: CGFloat = 12
        var radius: CGFloat = 6
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var shown = false
        @State private var dim = false

        var body: some View {
            RoundedRectangle(cornerRadius: radius)
                .fill(color)
                .frame(width: width, height: height)
                .opacity(shown ? (dim ? 0.5 : 1) : 0)
                .onAppear {
                    guard Agent44Motion.animate else {
                        shown = true
                        return
                    }
                    withAnimation(.linear(duration: Agent44Motion.short).delay(Agent44Motion.skeletonDelay)) { shown = true }
                    if !Motion.reduced(reduceMotion) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + Agent44Motion.skeletonDelay + Agent44Motion.short) {
                            withAnimation(Motion.move(Agent44Motion.skeletonLoop / 2).repeatForever(autoreverses: true)) { dim = true }
                        }
                    }
                }
                .accessibilityHidden(true)
        }
    }

    /// A first load (M12): rows shaped like a list, shown after 300 ms and pulsing, never a spinner.
    struct SkeletonList: View {
        let color: Color
        var rows = 3

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                SkeletonBlock(color: color, width: 160, height: 24, radius: 8)
                ForEach(0..<rows, id: \.self) { _ in
                    HStack(spacing: 12) {
                        SkeletonBlock(color: color, width: 36, height: 36, radius: 12)
                        VStack(alignment: .leading, spacing: 8) {
                            GeometryReader { g in
                                VStack(alignment: .leading, spacing: 8) {
                                    SkeletonBlock(color: color, width: g.size.width * 0.6)
                                    SkeletonBlock(color: color, width: g.size.width * 0.85)
                                }
                            }
                            .frame(height: 32)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// How the SDK's screens come up over the app (M1): up from the bottom edge over 340 ms on the
    /// enter curve, back down over 240 ms on the leave curve; a fade with Reduce Motion. Replaces
    /// the system's cover-vertical, whose timing doesn't match the other SDKs.
    final class SlideUpTransition: NSObject, UIViewControllerTransitioningDelegate {
        func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController)
            -> UIViewControllerAnimatedTransitioning?
        {
            Animator(presenting: true)
        }

        func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
            Animator(presenting: false)
        }

        private final class Animator: NSObject, UIViewControllerAnimatedTransitioning {
            let presenting: Bool
            init(presenting: Bool) { self.presenting = presenting }

            private var reduced: Bool { UIAccessibility.isReduceMotionEnabled || !Agent44Motion.animate }

            func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
                reduced ? Agent44Motion.micro : presenting ? Agent44Motion.long : Agent44Motion.exit
            }

            func animateTransition(using context: UIViewControllerContextTransitioning) {
                let key: UITransitionContextViewKey = presenting ? .to : .from
                guard let view = context.view(forKey: key) else {
                    context.completeTransition(!context.transitionWasCancelled)
                    return
                }
                let container = context.containerView
                if presenting {
                    if let to = context.viewController(forKey: .to) { view.frame = context.finalFrame(for: to) }
                    container.addSubview(view)
                } else if let below = context.view(forKey: .to) {
                    // A full-screen presentation took the app's own view away: put it back behind.
                    if let to = context.viewController(forKey: .to) { below.frame = context.finalFrame(for: to) }
                    container.insertSubview(below, belowSubview: view)
                }
                let height = container.bounds.height
                let off: CGAffineTransform = reduced ? .identity : CGAffineTransform(translationX: 0, y: height)
                if presenting {
                    view.transform = off
                    if reduced { view.alpha = 0 }
                }
                let timing = UICubicTimingParameters(
                    controlPoint1: CGPoint(x: (presenting ? Agent44Motion.enter : Agent44Motion.leave).0, y: (presenting ? Agent44Motion.enter : Agent44Motion.leave).1),
                    controlPoint2: CGPoint(x: (presenting ? Agent44Motion.enter : Agent44Motion.leave).2, y: (presenting ? Agent44Motion.enter : Agent44Motion.leave).3))
                let animator = UIViewPropertyAnimator(duration: transitionDuration(using: context), timingParameters: reduced ? UICubicTimingParameters(animationCurve: .linear) : timing)
                animator.addAnimations {
                    if self.presenting {
                        view.transform = .identity
                        view.alpha = 1
                    } else {
                        view.transform = off
                        if self.reduced { view.alpha = 0 }
                    }
                }
                animator.addCompletion { _ in
                    let done = !context.transitionWasCancelled
                    if !self.presenting && done { view.removeFromSuperview() }
                    context.completeTransition(done)
                }
                animator.startAnimation()
            }
        }
    }
#endif
