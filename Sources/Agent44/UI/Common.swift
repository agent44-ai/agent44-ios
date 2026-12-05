#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// Loads a value for a screen: the last one stays on screen while the next loads.
    @MainActor
    final class Loader<Value>: ObservableObject {
        @Published private(set) var value: Value?
        @Published private(set) var error: Error?
        @Published private(set) var loading = false
        private var generation = 0

        func load(_ work: @escaping @MainActor () async throws -> Value) async {
            generation += 1
            let mine = generation
            loading = true
            error = nil
            do {
                let result = try await work()
                guard mine == generation else { return }
                value = result
            } catch {
                guard mine == generation else { return }
                self.error = error
            }
            loading = false
        }

        func set(_ newValue: Value) { value = newValue }
    }

    /// A first load (M12): rows shaped like a list, shown after 300 ms and pulsing, never a spinner.
    struct LoadingView: View {
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            SkeletonList(color: (scheme == .dark ? Color.white : Color.black).opacity(0.08))
        }
    }

    /// What went wrong, with "Try again".
    struct ErrorStateView: View {
        @EnvironmentObject var context: SDKContext
        let error: Error
        let retry: () -> Void

        var body: some View {
            if let error = error as? Agent44Error, error.isInvalidKey {
                KeySetupView(problem: "agent44 refused the public SDK key: \(error.message).")
            } else {
                standard
            }
        }

        private var standard: some View {
            PaletteReader { palette, fonts in
                VStack(spacing: 14) {
                    Image(systemName: (error as? Agent44Error)?.isNetworkError == true ? "wifi.slash" : "exclamationmark.circle")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundColor(palette.muted)
                        .accessibilityHidden(true)
                    Text(context.describe(error))
                        .font(fonts.body)
                        .foregroundColor(palette.text)
                        .multilineTextAlignment(.center)
                    Button(context.strings.retry, action: retry)
                        .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts, compact: true))
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// In place of a screen when the app's public SDK key is missing, malformed or refused:
    /// what's wrong and, in debug builds, how to get a key. Release builds say only that
    /// support isn't available, since the steps are for the app's developers.
    ///
    /// Needs no `SDKContext`: it shows when the SDK couldn't start. The same as the Flutter
    /// SDK's `KeySetupView`: change both.
    struct KeySetupView: View {
        /// What's wrong with the key, for developers (English, like the SDK's logs).
        let problem: String
        var onClose: (() -> Void)?

        /// The app's strings when the SDK got as far as configuring, else English.
        @MainActor private var strings: Agent44Strings { Agent44.currentContext?.strings ?? Agent44Strings() }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if let onClose {
                    HStack {
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundColor(.primary)
                                .frame(width: 40, height: 40).background(Circle().fill(Color(.secondarySystemBackground)))
                                .tapTarget()
                        }
                        .accessibilityLabel(Text(strings.close))
                    }
                    .padding(16)
                }
                ScrollView {
                    content.padding(28).frame(maxWidth: 480, alignment: .leading).frame(maxWidth: .infinity)
                }
            }
            .background(Color(.systemBackground).ignoresSafeArea())
        }

        @MainActor @ViewBuilder private var content: some View {
            #if DEBUG
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "key.slash").font(.system(size: 34)).foregroundColor(.red).accessibilityHidden(true)
                    Text(strings.keySetupTitle).font(.title2.bold()).padding(.top, 16).accessibilityAddTraits(.isHeader)
                    Text(problem).font(.subheadline).foregroundColor(.red).padding(.top, 8)
                    Text(strings.keySetupStepsTitle).font(.headline).padding(.top, 20).padding(.bottom, 8)
                    ForEach(Array(strings.keySetupSteps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(i + 1).").foregroundColor(.secondary).frame(width: 20, alignment: .leading)
                            Text(step)
                        }
                        .font(.subheadline)
                        .padding(.bottom, 8)
                    }
                    Text(strings.keySetupDebugOnly).font(.caption).foregroundColor(.secondary).padding(.top, 8)
                }
            #else
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 32)).foregroundColor(.secondary).accessibilityHidden(true)
                    Text(strings.supportUnavailable).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 120)
            #endif
        }
    }

    /// The workspace's greeting as `Agent44Strings.plainGreeting`, with the SDK's own waving
    /// hand after it when `greetingWaves` (no emoji font needed). The same as Flutter's
    /// `GreetingText`.
    struct GreetingText: View {
        @EnvironmentObject var context: SDKContext
        let greeting: String
        let font: Font
        /// The hand's size: about the font's cap height plus a little.
        let size: CGFloat
        let color: Color

        var body: some View {
            let text = Text(context.strings.plainGreeting(greeting)).font(font).foregroundColor(color)
            if Agent44Strings.greetingWaves(greeting), let hand = WavingHand.image(size: size) {
                (text + Text(" ") + Text(Image(uiImage: hand)).baselineOffset(-size * 0.12)).accessibilityLabel(Text(context.strings.plainGreeting(greeting)))
            } else {
                text
            }
        }
    }

    /// The SDK's waving hand (Images/wave.svg, drawn to PNGs), from its own bundle.
    enum WavingHand {
        private static var cache: [CGFloat: UIImage] = [:]

        static func image(size: CGFloat) -> UIImage? {
            if let cached = cache[size] { return cached }
            guard let source = UIImage(named: "wave", in: SDKResources.bundle, compatibleWith: nil) else { return nil }
            let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                source.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }
            cache[size] = image
            return image
        }
    }

    /// Where the SDK's images are: SwiftPM's resource bundle, or the pod's Agent44Assets.
    enum SDKResources {
        static let bundle: Bundle = {
            #if SWIFT_PACKAGE
                return .module
            #else
                let host = Bundle(for: BundleToken.self)
                if let url = host.url(forResource: "Agent44Assets", withExtension: "bundle"), let bundle = Bundle(url: url) { return bundle }
                return host
            #endif
        }()

        private final class BundleToken {}
    }

    /// The round close button at the top of the SDK's screens.
    struct CloseButton: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.agent44Dismiss) private var dismiss

        var body: some View {
            PaletteReader { palette, _ in
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(palette.chip))
                        .tapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(context.strings.close)
            }
        }
    }

    /// The round back button.
    struct BackButton: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.presentationMode) private var presentation
        @Environment(\.layoutDirection) private var direction

        var body: some View {
            PaletteReader { palette, _ in
                Button {
                    presentation.wrappedValue.dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(palette.chip))
                        .tapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(context.strings.back))
            }
        }
    }

    /// How the SDK closes the screen it opened (set by the presenter).
    struct Agent44DismissKey: EnvironmentKey {
        static let defaultValue: () -> Void = {}
    }

    extension EnvironmentValues {
        var agent44Dismiss: () -> Void {
            get { self[Agent44DismissKey.self] }
            set { self[Agent44DismissKey.self] = newValue }
        }
    }

    /// The near-black main button ("Send us a message", "Try again").
    struct StrongButtonStyle: ButtonStyle {
        let palette: Palette
        let fonts: Fonts
        var compact = false
        var fill: Color?
        var foreground: Color?

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(fonts.font(16, .semibold, relativeTo: .headline))
                .foregroundColor(foreground ?? palette.onStrong)
                .padding(.horizontal, compact ? 20 : 18)
                .frame(minHeight: compact ? 44 : 52)
                .frame(maxWidth: compact ? nil : .infinity)
                .background(Capsule().fill(fill ?? palette.strong))
                .opacity(configuration.isPressed ? 0.85 : 1)
                .contentShape(Capsule())
        }
    }

    /// The outlined secondary button ("Not now").
    struct SoftButtonStyle: ButtonStyle {
        let palette: Palette
        let fonts: Fonts

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(fonts.font(16, .semibold, relativeTo: .headline))
                .foregroundColor(palette.text)
                .padding(.horizontal, 18)
                .frame(minHeight: 52)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(palette.chip))
                .opacity(configuration.isPressed ? 0.8 : 1)
        }
    }

    /// A white card with a hairline border.
    struct Card<Content: View>: View {
        let palette: Palette
        var padding: CGFloat = 0
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(palette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// A row in a card: an optional icon, a title and subtitle, and a chevron.
    struct CardRow: View {
        let palette: Palette
        let fonts: Fonts
        var icon: String?
        let title: String
        var subtitle: String?
        var trailing: String?
        var showDivider = true
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(alignment: .center, spacing: 12) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(palette.muted)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(fonts.bodyMedium).foregroundColor(palette.text).multilineTextAlignment(.leading)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle).font(fonts.footnote).foregroundColor(palette.muted).lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 8)
                    if let trailing { Text(trailing).font(fonts.footnote).foregroundColor(palette.muted) }
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.muted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottom) {
                if showDivider { Rectangle().fill(palette.divider).frame(height: 1).padding(.leading, 16) }
            }
        }
    }

    /// A label above a section ("Recent message").
    struct SectionLabel: View {
        let palette: Palette
        let fonts: Fonts
        let text: String

        var body: some View {
            Text(text)
                .font(fonts.font(13, .semibold, relativeTo: .footnote))
                .foregroundColor(palette.muted)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// An image from the network, with a placeholder while it loads.
    struct RemoteImage: View {
        let url: String?
        var contentMode: ContentMode = .fill
        var placeholder: Color = Color.gray.opacity(0.15)

        var body: some View {
            if let url, let parsed = URL(string: url) {
                AsyncImage(url: parsed, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    switch phase {
                    case .success(let image): image.resizable().aspectRatio(contentMode: contentMode)
                    case .failure: placeholder
                    default: placeholder
                    }
                }
            } else {
                placeholder
            }
        }
    }

    /// A round face: the photo, else initials.
    struct Avatar: View {
        let palette: Palette
        let name: String?
        let url: String?
        var size: CGFloat = 32
        /// Grows with the text size (up to half as big again), so faces keep up with names.
        @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

        var body: some View {
            let size = self.size * min(max(scale, 1), 1.5)
            ZStack {
                Circle().fill(palette.brandTint)
                Text(initial).font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(palette.onBrandTint)
                if url != nil { RemoteImage(url: url, placeholder: .clear).clipShape(Circle()) }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }

        private var initial: String { name?.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "•" }
    }

    /// The workspace's logo, else the first letter of its name on the brand colour.
    struct LogoTile: View {
        let palette: Palette
        let settings: MessengerSettings?
        var size: CGFloat = 36
        @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

        var body: some View {
            let size = self.size * min(max(scale, 1), 1.5)
            ZStack {
                if settings?.logoUrl == nil {
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(palette.brand)
                    Text(settings?.name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "•")
                        .font(.system(size: size * 0.45, weight: .bold))
                        .foregroundColor(palette.onBrand)
                } else {
                    // A logo is on its way: a neutral tile, not the initial flashing before it.
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(palette.chip)
                }
                if let logo = settings?.logoUrl {
                    RemoteImage(url: logo, placeholder: .clear).clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }

    /// A soft wash of the brand colour spreading from the top trailing corner (the right,
    /// or the left in right-to-left languages) and fading out within `reach` of it. Fills
    /// its frame.
    ///
    /// The same as the Flutter SDK's `BrandGradient` (lib/src/ui/messenger/messenger_style.dart):
    /// change both.
    struct BrandGradient: View {
        let palette: Palette
        var reach: CGFloat = 420
        @Environment(\.colorScheme) private var scheme
        @Environment(\.layoutDirection) private var direction

        var body: some View {
            let color = palette.brand
            let alpha = scheme == .dark ? 0.24 : 0.2
            let rtl = direction == .rightToLeft
            Canvas { canvas, size in
                guard size.width > 0, size.height > 0 else { return }
                let radius = min(max(size.width, size.height), reach)
                // Strong in the corner, then a long, soft tail.
                let gradient = Gradient(stops: [
                    .init(color: color.opacity(alpha), location: 0),
                    .init(color: color.opacity(alpha * 0.55), location: 0.3),
                    .init(color: color.opacity(alpha * 0.18), location: 0.65),
                    .init(color: color.opacity(0), location: 1),
                ])
                canvas.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(gradient, center: CGPoint(x: rtl ? 0 : size.width, y: 0), startRadius: 0, endRadius: radius)
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Dots of the brand colour scattered on a 12pt grid, fading out from the top trailing
    /// corner, and twinkling: each grid of the scatter fades to a quarter of itself and
    /// back on its own beat, so it shimmers without moving. Still with Reduce Motion.
    ///
    /// The same pattern and beats as the Flutter SDK's `BrandDots` and the dashboard's
    /// `brandDotLayers()` (agent44-nextjs, lib/engagement/sdk-look.ts): change them all.
    struct BrandDots: View {
        let palette: Palette
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.layoutDirection) private var direction

        var body: some View {
            let rtl = direction == .rightToLeft
            Group {
                if reduceMotion {
                    ZStack { ForEach(0..<BrandDotLayer.all.count, id: \.self) { i in BrandDotLayerView(color: palette.brand, layer: BrandDotLayer.all[i], rtl: rtl) } }
                } else {
                    TimelineView(.animation) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        ZStack {
                            ForEach(0..<BrandDotLayer.all.count, id: \.self) { i in
                                let layer = BrandDotLayer.all[i]
                                // The layer is drawn once; only its opacity changes per frame.
                                BrandDotLayerView(color: palette.brand, layer: layer, rtl: rtl)
                                    .equatable()
                                    .opacity(layer.opacity(at: t))
                            }
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// A layer of `BrandDots`: where its grid starts, the size of a cell, its dots'
    /// opacity and its twinkle (seconds per fade, and how far into its first fade it starts).
    struct BrandDotLayer: Equatable {
        let dx: CGFloat, dy: CGFloat, width: CGFloat, height: CGFloat, alpha: Double
        let twinkle: (seconds: Double, delay: Double)?

        static func == (a: BrandDotLayer, b: BrandDotLayer) -> Bool {
            a.dx == b.dx && a.dy == b.dy && a.width == b.width && a.height == b.height && a.alpha == b.alpha
        }

        /// How faint a twinkling layer gets, as a share of its own opacity.
        static let twinkleLow = 0.25

        /// Overlapping grids of different sizes make an uneven scatter, over a faint even
        /// grid that stays still.
        static let all: [BrandDotLayer] = [
            .init(dx: 0, dy: 0, width: 24, height: 36, alpha: 0.3, twinkle: (3.2, 0.4)),
            .init(dx: 12, dy: 12, width: 36, height: 24, alpha: 0.3, twinkle: (4.1, 2.3)),
            .init(dx: 24, dy: 24, width: 36, height: 60, alpha: 0.3, twinkle: (3.6, 1.2)),
            .init(dx: 12, dy: 0, width: 60, height: 36, alpha: 0.3, twinkle: (4.6, 3.1)),
            .init(dx: 36, dy: 12, width: 48, height: 84, alpha: 0.3, twinkle: (3.9, 0.9)),
            .init(dx: 0, dy: 36, width: 84, height: 60, alpha: 0.3, twinkle: (5.0, 2.7)),
            .init(dx: 48, dy: 48, width: 60, height: 84, alpha: 0.3, twinkle: (4.3, 1.8)),
            .init(dx: 0, dy: 0, width: 12, height: 12, alpha: 0.16, twinkle: nil),
        ]

        /// The layer's opacity at `time`: from full to `twinkleLow` and back, easing in and
        /// out, `delay` seconds into its first fade at time zero.
        func opacity(at time: TimeInterval) -> Double {
            guard let twinkle else { return 1 }
            let phase = (time + twinkle.delay).truncatingRemainder(dividingBy: twinkle.seconds * 2) / twinkle.seconds
            let progress = phase < 1 ? phase : 2 - phase
            let eased = 0.5 - 0.5 * cos(.pi * progress)
            return 1 + (Self.twinkleLow - 1) * eased
        }
    }

    struct BrandDotLayerView: View, Equatable {
        let color: Color
        let layer: BrandDotLayer
        let rtl: Bool

        /// A dot sits 6pt into its cell.
        private static let inset: CGFloat = 6
        private static let radius: CGFloat = 1.4

        var body: some View {
            Canvas { canvas, size in
                guard size.width > 0, size.height > 0 else { return }
                // Fully drawn in the corner, gone at 80% of the way to the opposite one.
                let fade = 0.8 * (size.width * size.width + size.height * size.height).squareRoot()
                let r = Self.radius
                var y = layer.dy + Self.inset
                while y < size.height + r {
                    var x = layer.dx + Self.inset
                    while x < size.width + r {
                        let fromEnd = size.width - x
                        let strength = 1 - (fromEnd * fromEnd + y * y).squareRoot() / fade
                        if strength > 0 {
                            let cx = rtl ? size.width - x : x
                            canvas.fill(
                                Path(ellipseIn: CGRect(x: cx - r, y: y - r, width: r * 2, height: r * 2)),
                                with: .color(color.opacity(layer.alpha * Double(strength)))
                            )
                        }
                        x += layer.width
                    }
                    y += layer.height
                }
            }
        }
    }

    /// The backdrop every SDK screen sits on, as on the messenger's home: the page colour,
    /// then `BrandGradient` and `BrandDots` in the top trailing corner. Use it as a
    /// screen's background, under the safe area.
    ///
    /// The same as the Flutter SDK's `BrandBackdrop`: change both.
    struct BrandBackdrop: View {
        let palette: Palette
        /// Whether to paint the page colour under the gradient and dots.
        var fill = true

        /// How tall the gradient and dots are: taller than the gradient's reach, so it
        /// fades out before their bottom edge.
        static let height: CGFloat = 440

        var body: some View {
            ZStack(alignment: .top) {
                if fill { palette.page }
                BrandGradient(palette: palette).frame(height: Self.height)
                BrandDots(palette: palette).frame(height: Self.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// "Powered by agent44", at the bottom of the messenger's home: a link to agent44.ai
    /// (`Agent44Links.poweredByURL`), opened in the browser.
    struct PoweredBy: View {
        let palette: Palette
        let fonts: Fonts
        let strings: Agent44Strings
        let open: (String) -> Void

        var body: some View {
            Button {
                open(Agent44Links.poweredByURL.absoluteString)
            } label: {
                HStack(spacing: 4) {
                    Text(strings.poweredBy).font(fonts.caption).foregroundColor(palette.muted)
                    Text("agent44").font(fonts.font(12, .bold, relativeTo: .caption)).foregroundColor(palette.text)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isLink)
            .accessibilityRemoveTraits(.isButton)
        }
    }

    /// A small coloured label ("New", "Improved").
    struct Pill: View {
        let text: String
        let background: Color
        let foreground: Color
        let fonts: Fonts

        var body: some View {
            Text(text)
                .font(fonts.font(12, .semibold, relativeTo: .caption))
                .foregroundColor(foreground)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(background))
        }
    }

    /// The page behind an SDK screen, with its title bar.
    struct ScreenScaffold<Content: View>: View {
        let title: String
        var showsBack = false
        var showsClose = true
        var trailing: AnyView?
        /// Leaves out the title bar: while a tab loads its first content, only its spinner
        /// shows, since a title over a lone spinner looks broken.
        var hidesHeader = false
        @ViewBuilder let content: Content

        @Environment(\.messengerLayout) private var layout
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            PaletteReader { palette, fonts in
                VStack(spacing: 0) {
                    if !hidesHeader { header(palette: palette, fonts: fonts) }
                    VStack(spacing: 0) { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(BrandBackdrop(palette: palette).ignoresSafeArea())
                .navigationBarHidden(true)
            }
        }

        private func header(palette: Palette, fonts: Fonts) -> some View {
            HStack(spacing: 10) {
                if showsBack { BackButton() }
                // A tab or a screen opened on its own has a large title, as in the other
                // SDKs; a screen pushed over another keeps the small one beside its back button.
                Text(title)
                    .font(showsBack ? fonts.font(17, .medium, relativeTo: .headline) : fonts.font(28, .medium, relativeTo: .largeTitle))
                    .foregroundColor(palette.text)
                    // Two lines at the accessibility text sizes rather than shrinking out of reach.
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let trailing { trailing }
                if showsClose { CloseButton() }
            }
            // The same inset as the screens' content (`MessengerLayout.gutter`).
            .padding(.horizontal, layout.gutter)
            .padding(.vertical, 10)
            // In the same centred column as the content, so on an iPad they line up.
            .readableWidth()
        }
    }

    /// How wide the messenger is laid out: phones and narrow windows, or beside the side
    /// rail on tablets (from `railWidth`), with the home in two columns. The same as the
    /// Flutter SDK's `MessengerLayout`: change both.
    struct MessengerLayout: Equatable {
        let wide: Bool
        /// The widest the content gets: wider screens centre it.
        let maxWidth: CGFloat
        /// The space at each side of the content, the same for titles and what's under them.
        let gutter: CGFloat

        static let compact = MessengerLayout(wide: false, maxWidth: 600, gutter: 20)
        static let expanded = MessengerLayout(wide: true, maxWidth: 960, gutter: 32)

        /// From this width the messenger has a side rail instead of the bottom tab bar.
        static let railWidth: CGFloat = 600
    }

    private struct MessengerLayoutKey: EnvironmentKey {
        static let defaultValue = MessengerLayout.compact
    }

    extension EnvironmentValues {
        var messengerLayout: MessengerLayout {
            get { self[MessengerLayoutKey.self] }
            set { self[MessengerLayoutKey.self] = newValue }
        }
    }

    private struct ReadableWidth: ViewModifier {
        let max: CGFloat?
        @Environment(\.messengerLayout) private var layout

        func body(content: Content) -> some View {
            content.frame(maxWidth: max ?? layout.maxWidth).frame(maxWidth: .infinity)
        }
    }

    extension View {
        /// A 44-point hit area around a smaller control, without changing how big it looks.
        func tapTarget(_ size: CGFloat = 44) -> some View {
            frame(minWidth: size, minHeight: size).contentShape(Rectangle())
        }

        /// Limits content to a readable width, centred, on tablets: `max`, else the
        /// `MessengerLayout`'s, so titles and what's under them line up.
        func readableWidth(_ max: CGFloat? = nil) -> some View {
            modifier(ReadableWidth(max: max))
        }
    }
#endif
