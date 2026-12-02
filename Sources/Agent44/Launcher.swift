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
                let brand = (Agent44.currentContext?.theme ?? Agent44Theme()).brand(workspace: state.settings?.brandColor)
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
                            Text(state.unreadCount > 99 ? "99+" : "\(state.unreadCount)")
                                .font(.system(size: min(badgeFont, 18), weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(Capsule().fill(Palette.danger))
                                .overlay(Capsule().stroke(Color.white, lineWidth: 2))
                                .offset(x: 4, y: -4)
                        }
                    }
                }
                .buttonStyle(.plain)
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
            let state = Agent44State.shared
            state.$unreadCount.combineLatest(state.$settings, state.$isConfigured)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] unread, settings, on in self?.update(unread: unread, settings: settings, on: on) }
                .store(in: &cancellables)
        }

        private func update(unread: Int, settings: MessengerSettings?, on: Bool) {
            isHidden = !on
            let brand = (Agent44.currentContext?.theme ?? Agent44Theme()).brand(workspace: settings?.brandColor)
            backgroundColor = brand.uiColor
            tintColor = onColor(for: brand).uiColor
            badge.isHidden = unread == 0
            badge.text = unread > 99 ? " 99+ " : " \(unread) "
            // The context's strings arrive with `configure`, which can come after the button is made.
            accessibilityLabel = Self.strings.chatWithUs
            accessibilityValue = unread > 0 ? Self.strings.unreadConversationsLabel(unread) : nil
        }

        /// The app's strings (`configure(strings:)`), else English.
        private static var strings: Agent44Strings { Agent44.currentContext?.strings ?? Agent44Strings() }

        @objc private func tapped() { Agent44.openChat() }
    }
#endif
