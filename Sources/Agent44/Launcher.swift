#if canImport(UIKit)
    import Combine
    import SwiftUI
    import UIKit
    import Agent44Core

    /// The round chat button, the AI agent's eyes on the brand colour: the unread count on it,
    /// and a tap opens the chat. Hidden while the SDK is off.
    ///
    /// ```swift
    /// ContentView()
    ///     .agent44Launcher() // in the corner set in agent44 (left or right)
    /// ```
    public struct Agent44Launcher: View {
        public init(action: (() -> Void)? = nil) { self.action = action }

        let action: (() -> Void)?
        @ObservedObject private var state = Agent44State.shared
        @Environment(\.colorScheme) private var scheme
        /// The badge grows with the text size, a little.
        @ScaledMetric(relativeTo: .caption) private var badgeFont: CGFloat = 12

        public var body: some View {
            if state.isConfigured {
                let brand = (Agent44.currentContext?.theme ?? Agent44Theme()).brand(workspace: state.brandColor)
                Button {
                    if let action { action() } else { Agent44.openChat() }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Circle().fill(brand.color)
                            .frame(width: 60, height: 60)
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        // The AI agent's eyes (Horizon.swift), as on the web and the other SDKs.
                        HorizonEyes(color: onColor(for: brand).color, size: 28)
                            .frame(width: 60, height: 60)
                        if state.unreadCount > 0 {
                            // Pops in from 0.6 on the settle spring (M13).
                            Text(state.unreadCount > 99 ? "99+" : "\(state.unreadCount)")
                                .font(.system(size: min(badgeFont, 18), weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(Capsule().fill(Palette.danger))
                                .overlay(Capsule().stroke(Color.white, lineWidth: 2))
                                .offset(x: 4, y: -4)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .animation(Motion.settle, value: state.unreadCount > 0)
                }
                // Presses to 0.94 and springs back (M14).
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(Text(strings.chatWithUs))
                .accessibilityValue(Text(state.unreadCount > 0 ? strings.unreadConversationsLabel(state.unreadCount) : ""))
            }
        }

        /// The app's strings (`configure(strings:)`), else English.
        @MainActor private var strings: Agent44Strings { Agent44.currentContext?.strings ?? Agent44Strings() }
    }

    extension View {
        /// The chat button over this view, in the bottom corner set in agent44.
        public func agent44Launcher(padding: CGFloat = 20) -> some View { modifier(LauncherOverlay(padding: padding)) }
    }

    private struct LauncherOverlay: ViewModifier {
        let padding: CGFloat
        @ObservedObject private var state = Agent44State.shared

        func body(content: Content) -> some View {
            content.overlay(alignment: state.settings?.position == .left ? .bottomLeading : .bottomTrailing) {
                Agent44Launcher().padding(padding)
            }
        }
    }

    /// The chat button for UIKit screens: add it to a view and pin it to a corner.
    public final class Agent44LauncherButton: UIButton {
        private var cancellables = Set<AnyCancellable>()
        private let badge = UILabel()

        public override init(frame: CGRect) {
            super.init(frame: frame)
            setUp()
        }

        public required init?(coder: NSCoder) {
            super.init(coder: coder)
            setUp()
        }

        public override var intrinsicContentSize: CGSize { CGSize(width: 60, height: 60) }

        private func setUp() {
            setImage(horizonEyesImage(size: 28), for: .normal)
            layer.cornerRadius = 30
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.18
            layer.shadowRadius = 10
            layer.shadowOffset = CGSize(width: 0, height: 4)
            accessibilityLabel = Self.strings.chatWithUs
            // Grows with the text size, a little, like the SwiftUI launcher's badge.
            badge.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .bold), maximumPointSize: 18)
            badge.adjustsFontForContentSizeCategory = true
            badge.textColor = .white
            badge.textAlignment = .center
            badge.backgroundColor = UIColor(red: 0xD9 / 255, green: 0x2D / 255, blue: 0x20 / 255, alpha: 1)
            badge.layer.cornerRadius = 11
            badge.layer.masksToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            addSubview(badge)
            NSLayoutConstraint.activate([
                badge.topAnchor.constraint(equalTo: topAnchor, constant: -4),
                badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),
                badge.heightAnchor.constraint(equalToConstant: 22),
                badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            ])
            addTarget(self, action: #selector(tapped), for: .touchUpInside)
            // Presses to 0.94 and springs back on the settle spring (M14).
            addTarget(self, action: #selector(pressed), for: [.touchDown, .touchDragEnter])
            addTarget(self, action: #selector(released), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            let state = Agent44State.shared
            state.$unreadCount.combineLatest(state.$settings, state.$isConfigured)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] unread, settings, on in self?.update(unread: unread, settings: settings, on: on) }
                .store(in: &cancellables)
        }

        private func update(unread: Int, settings: MessengerSettings?, on: Bool) {
            isHidden = !on
            let brand = (Agent44.currentContext?.theme ?? Agent44Theme()).brand(workspace: settings?.brandColor ?? Agent44State.shared.brandColor)
            backgroundColor = brand.uiColor
            tintColor = onColor(for: brand).uiColor
            let appearing = badge.isHidden && unread > 0
            badge.isHidden = unread == 0
            if appearing && !Self.reduced {
                // Pops in from 0.6 on the settle spring (M13).
                badge.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
                springBack(badge)
            }
            badge.text = unread > 99 ? " 99+ " : " \(unread) "
            // The context's strings arrive with `configure`, which can come after the button is made.
            accessibilityLabel = Self.strings.chatWithUs
            accessibilityValue = unread > 0 ? Self.strings.unreadConversationsLabel(unread) : nil
        }

        /// The app's strings (`configure(strings:)`), else English.
        private static var strings: Agent44Strings { Agent44.currentContext?.strings ?? Agent44Strings() }

        @objc private func tapped() { Agent44.openChat() }

        private static var reduced: Bool { UIAccessibility.isReduceMotionEnabled || !Agent44Motion.animate }

        @objc private func pressed() {
            guard !Self.reduced else { return }
            let c = Agent44Motion.enter
            let animator = UIViewPropertyAnimator(
                duration: Agent44Motion.micro,
                timingParameters: UICubicTimingParameters(controlPoint1: CGPoint(x: c.0, y: c.1), controlPoint2: CGPoint(x: c.2, y: c.3)))
            animator.addAnimations { self.transform = CGAffineTransform(scaleX: 0.94, y: 0.94) }
            animator.startAnimation()
        }

        @objc private func released() {
            guard !Self.reduced else { return }
            springBack(self)
        }

        private func springBack(_ view: UIView) {
            let spring = UISpringTimingParameters(
                mass: 1, stiffness: CGFloat(Agent44Motion.springStiffness), damping: CGFloat(Agent44Motion.springDamping), initialVelocity: .zero)
            let animator = UIViewPropertyAnimator(duration: 0.4, timingParameters: spring)
            animator.addAnimations { view.transform = .identity }
            animator.startAnimation()
        }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !blinked, !Self.reduced, let eyes = imageView else { return }
            blinked = true
            // The eyes shut to 10% at the end of each 5.5 s cycle, three times, then stay open (M8).
            let shut = Agent44Motion.blinkLoop * 0.025
            for i in 0..<Agent44Motion.launcherBlinks {
                let at = Double(i) * Agent44Motion.blinkLoop + Agent44Motion.blinkLoop * 0.95 - shut
                DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak eyes] in
                    UIView.animate(withDuration: shut, delay: 0, options: [.curveLinear, .allowUserInteraction]) {
                        eyes?.transform = CGAffineTransform(scaleX: 1, y: 0.1)
                    } completion: { _ in
                        UIView.animate(withDuration: shut, delay: 0, options: [.curveLinear, .allowUserInteraction]) { eyes?.transform = .identity }
                    }
                }
            }
        }

        private var blinked = false
    }
#endif
