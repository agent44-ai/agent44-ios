#if canImport(UIKit)
    import SwiftUI
    import Agent44Core

    /// A question's choices as chips over the message box (a picker with
    /// `PickerStyle.quickReplies`): shown for the newest message only, until it's answered.
    /// A tap sends the choice's label as the user's message; typing works too. While that
    /// answer is on its way the tapped chip keeps its look and the others fade out (M9).
    struct QuickReplies: View {
        let picker: PickerContent
        /// False while an answer is on its way: the chips can't be tapped.
        let enabled: Bool
        let palette: Palette
        let fonts: Fonts
        let onChoose: (PickerChoice) -> Void
        /// A chip's height, growing with the text size.
        @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = 44
        /// The tapped chip's value, until its answer is sent (or comes back refused).
        @State private var chosen: String?

        var body: some View {
            GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // The chips rise in one after another, 30 ms apart, and press in under the finger (M9).
                    ForEach(Array(picker.choices.enumerated()), id: \.element.value) { i, choice in
                        let leaving = chosen != nil && chosen != choice.value
                        Button {
                            chosen = choice.value
                            onChoose(choice)
                        } label: {
                            Text([choice.icon, choice.label].compactMap { $0 }.joined(separator: " "))
                                .font(fonts.font(14, .semibold, relativeTo: .subheadline))
                                .foregroundColor(enabled || chosen == choice.value ? palette.brandText : palette.muted)
                                .padding(.horizontal, 14)
                                // 44 points to tap, whatever the label's size.
                                .frame(height: chipHeight)
                                .background(Capsule().fill(palette.card))
                                .overlay(Capsule().strokeBorder(palette.brand.opacity(0.45)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .disabled(!enabled || chosen != nil)
                        .opacity(leaving ? 0 : 1)
                        .animation(Motion.leave(Agent44Motion.micro), value: leaving)
                        .accessibilityHidden(leaving)
                        .enter(.chip, delay: Double(i) * Agent44Motion.chipStagger)
                    }
                }
                .padding(.horizontal, 16)
                // Few chips sit at the end side, as the user's own messages do; many scroll.
                .frame(minWidth: geo.size.width, alignment: .trailing)
            }
            }
            .frame(height: chipHeight)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(picker.text)
            // The chips come back if the answer couldn't be sent.
            .onChange(of: enabled) { now in
                if now { chosen = nil }
            }
        }
    }
#endif
