#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import UserNotifications
    import Agent44Core

    /// Shows in-app messages over the app's window, like the Flutter SDK's:
    ///
    /// * a **force update** is a full-screen page with "Update now" (and "Contact support",
    ///   which opens the chat over it). It never closes: if the app's own navigation takes
    ///   it away, it's put straight back while the window is there;
    /// * a **modal** is a card in the middle, a **sheet** a card from the bottom; one that
    ///   isn't dismissible stays until its button is pressed;
    /// * a **banner** slides down at the top; swipe it up to close;
    /// * a **chat** is a teammate's message with a reply box.
    @MainActor
    final class UIKitInAppPresenter: InAppMessagePresenter {
        init(context: @escaping @MainActor () -> SDKContext?) { self.context = context }

        let context: @MainActor () -> SDKContext?

        var canPresent: Bool { Presenter.topViewController() != nil && context() != nil }

        func present(_ message: InAppMessage, storeLink: URL?, onEvent: @escaping (InAppMessageEvent) -> Void) async {
            guard let context = context() else { return }
            if message.kind == .forceUpdate, storeLink == nil { return }
            onEvent(.shown)
            switch message.kind {
            case .forceUpdate:
                while let host = Presenter.topViewController() {
                    await showModal(context: context, from: host, style: .fullScreen, blocking: true) { close in
                        ForceUpdateView(message: message, storeLink: storeLink!, onEvent: onEvent)
                    }
                    // Taken away by the app's navigation: back on screen at once.
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if Presenter.keyWindow == nil { return }
                }
            case .chat:
                guard let host = Presenter.topViewController() else { return }
                await showModal(context: context, from: host, style: .overFullScreen, blocking: false) { close in
                    ChatMessageDialog(message: message, onEvent: onEvent, close: close)
                }
            case .survey:
                // A question needs room for its answer: a sheet, or a modal when asked for.
                guard let host = Presenter.topViewController() else { return }
                var acted = false
                let sheet = message.style != .modal
                await showModal(context: context, from: host, style: sheet ? .pageSheet : .overFullScreen, blocking: !message.dismissible) { close in
                    SurveyCard(
                        message: message, sheet: sheet,
                        onEvent: { event in
                            acted = true
                            onEvent(event)
                        }, close: close)
                }
                if !acted, message.dismissible { onEvent(.dismissed) }
            case .recommendedUpdate, .whatsNew, .announcement:
                switch message.style {
                case .banner:
                    showBanner(message, context: context, onEvent: onEvent)
                case .sheet, .modal:
                    guard let host = Presenter.topViewController() else { return }
                    var acted = false
                    let sheet = message.style == .sheet
                    await showModal(context: context, from: host, style: sheet ? .pageSheet : .overFullScreen, blocking: !message.dismissible) { close in
                        MessageCard(
                            message: message, sheet: sheet,
                            onEvent: { event in
                                acted = true
                                onEvent(event)
                            }, close: close)
                    }
                    if !acted, message.dismissible { onEvent(.dismissed) }
                }
            }
        }

        /// Presents a hosted view and returns once it's gone.
        private func showModal<V: View>(
            context: SDKContext, from host: UIViewController, style: UIModalPresentationStyle, blocking: Bool,
            @ViewBuilder _ content: @escaping (@escaping () -> Void) -> V
        ) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let box = WeakBox<UIViewController>()
                let close: () -> Void = { box.value?.dismiss(animated: !UIAccessibility.isReduceMotionEnabled) }
                let root = SDKScreen(context: context) {
                    NavigationView { content(close).navigationBarHidden(true) }.navigationViewStyle(.stack)
                }
                .environment(\.agent44Dismiss, close)
                let hosting = SDKHostingController(rootView: AnyView(root))
                box.value = hosting
                hosting.modalPresentationStyle = style
                if style == .overFullScreen {
                    hosting.view.backgroundColor = .clear
                    hosting.modalTransitionStyle = .crossDissolve
                }
                hosting.isModalInPresentation = blocking
                hosting.onGone = { continuation.resume() }
                host.present(hosting, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }

        private func showBanner(_ message: InAppMessage, context: SDKContext, onEvent: @escaping (InAppMessageEvent) -> Void) {
            guard let window = Presenter.keyWindow else { return }
            var hosting: UIHostingController<AnyView>?
            var closed = false
            let close: (InAppMessageEvent?) -> Void = { event in
                guard !closed else { return }
                closed = true
                if let event { onEvent(event) }
                UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25, animations: {
                    hosting?.view.alpha = 0
                    hosting?.view.transform = CGAffineTransform(translationX: 0, y: -40)
                }, completion: { _ in
                    hosting?.view.removeFromSuperview()
                    hosting = nil
                })
            }
            let banner = SDKScreen(context: context) {
                BannerView(message: message, close: close)
            }
            let controller = UIHostingController(rootView: AnyView(banner))
            controller.view.backgroundColor = .clear
            controller.view.translatesAutoresizingMaskIntoConstraints = false
            window.addSubview(controller.view)
            NSLayoutConstraint.activate([
                controller.view.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                controller.view.trailingAnchor.constraint(equalTo: window.trailingAnchor),
                controller.view.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor),
            ])
            hosting = controller
            if !UIAccessibility.isReduceMotionEnabled {
                controller.view.transform = CGAffineTransform(translationX: 0, y: -40)
                controller.view.alpha = 0
                UIView.animate(withDuration: 0.3) {
                    controller.view.transform = .identity
                    controller.view.alpha = 1
                }
            }
            UIAccessibility.post(notification: .announcement, argument: message.title)
        }
    }

    /// What the primary button does. Returns whether the message should close.
    @MainActor
    func runPrimaryAction(_ message: InAppMessage, context: SDKContext) async -> Bool {
        switch message.primary.action {
        case .dismiss:
            return true
        case .url:
            if let link = message.primary.url { context.openLink(link) }
            return true
        case .deepLink:
            // Only the app's own schemes (and https): never whatever a message names.
            if let link = message.primary.url, let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
                Agent44Links.isAllowedCampaignLink(url, schemes: context.deepLinkSchemes)
            {
                await UIApplication.shared.open(url)
            } else {
                Agent44Log.log("agent44: ignored the deep link of in-app message \(message.id): only the deepLinkSchemes given to configure are opened.")
            }
            return true
        case .requestPush:
            await requestPushPermission()
            return true
        case .openStore:
            await openStore(context: context, storeUrl: message.storeUrl)
            return message.kind != .forceUpdate
        case .openChat:
            // A new chat, as the messenger's "New message": the first message opens the conversation.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                Agent44.showNewConversation()
            }
            return true
        case .openChangelog:
            if let entry = message.entry {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    Agent44.present(ChangelogEntryScreen(entryId: entry.id, title: entry.title, showsBack: false), request: "changelog:\(entry.id)")
                }
            }
            return true
        }
    }

    /// Asks the system for notification permission and, when it's given, for the device's
    /// token (which the app hands to `Agent44.setPushToken` from its app delegate).
    @MainActor
    @discardableResult
    func requestPushPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            if granted { UIApplication.shared.registerForRemoteNotifications() }
            return granted
        } catch {
            Agent44Log.error(.inAppMessages, error, "agent44: asking for notification permission failed: \(error)")
            return false
        }
    }

    /// Opens the app's store page. Returns false when there's none.
    @MainActor
    @discardableResult
    func openStore(context: SDKContext, storeUrl: String?) async -> Bool {
        do {
            guard let target = try await StoreLink.resolve(client: context.client, storeUrl: storeUrl) else { return false }
            return await UIApplication.shared.open(target)
        } catch {
            Agent44Log.log("agent44: finding the store page failed: \(error)")
            return false
        }
    }

    private struct CardHeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    /// A modal or sheet: image, title, body, What's New's update, and its buttons.
    struct MessageCard: View {
        @EnvironmentObject var context: SDKContext
        let message: InAppMessage
        let sheet: Bool
        let onEvent: (InAppMessageEvent) -> Void
        let close: () -> Void
        @State private var busy = false
        /// The card's content height, so it hugs short messages and scrolls inside the safe area when long.
        @State private var contentHeight: CGFloat = 0

        var body: some View {
            PaletteReader { palette, fonts in
                ZStack {
                    if !sheet {
                        Color.black.opacity(0.4).ignoresSafeArea()
                            .onTapGesture { if message.dismissible { onEvent(.dismissed); close() } }
                            .accessibilityHidden(true)
                    }
                    // Inside the safe area: a long message or large text scrolls in the card instead of
                    // running under the status bar and home indicator.
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            if !sheet { Spacer(minLength: 0) }
                            card(palette: palette, fonts: fonts, maxHeight: max(geo.size.height - (sheet ? 0 : 40), 120))
                                .frame(maxWidth: sheet ? 640 : 520)
                                .padding(sheet ? 0 : 20)
                            Spacer(minLength: 0)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
        }

        private func card(palette: Palette, fonts: Fonts, maxHeight: CGFloat) -> some View {
            ZStack(alignment: .topTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let image = message.imageUrl {
                            RemoteImage(url: message.media.resolve(image, width: 520, scale: UIScreen.main.scale) ?? image, placeholder: palette.chip)
                                .frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
                        } else {
                            LogoTile(palette: palette, settings: context.settings, size: 48)
                        }
                        Text(message.title).font(fonts.title).foregroundColor(palette.text).accessibilityAddTraits(.isHeader)
                        if !message.body.isEmpty { Text(message.body).font(fonts.body).foregroundColor(palette.muted) }
                        if let entry = message.entry {
                            LabelsRow(labels: entry.labels, palette: palette, fonts: fonts)
                            if let version = entry.version { Text(context.strings.versionLabel(version)).font(fonts.footnote).foregroundColor(palette.muted) }
                            DocView(doc: entry.doc, media: message.media, compact: true)
                        }
                        VStack(spacing: 10) {
                            Button {
                                busy = true
                                onEvent(.clicked)
                                Task { @MainActor in
                                    if await runPrimaryAction(message, context: context) { close() }
                                    busy = false
                                }
                            } label: {
                                if busy { ProgressView().tint(palette.onStrong) } else { Text(message.primary.label) }
                            }
                            .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                            if let secondary = message.secondary, message.dismissible {
                                Button(secondary.label) {
                                    onEvent(.dismissed)
                                    close()
                                }
                                .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                            }
                        }
                        .padding(.top, 6)
                    }
                    .padding(24)
                    .background(GeometryReader { g in Color.clear.preference(key: CardHeightKey.self, value: g.size.height) })
                }
                .frame(height: contentHeight > 0 ? min(contentHeight, maxHeight) : nil)
                .onPreferenceChange(CardHeightKey.self) { contentHeight = $0 }
                if message.dismissible {
                    Button {
                        onEvent(.dismissed)
                        close()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(palette.text)
                            .frame(width: 32, height: 32).background(Circle().fill(palette.chip))
                            .tapTarget()
                    }
                    .buttonStyle(.plain)
                    // 44 to tap: the circle stays where it was.
                    .padding(8)
                    .accessibilityLabel(context.strings.close)
                }
            }
            .background(
                ZStack(alignment: .top) {
                    palette.card
                    BrandGradient(palette: palette, reach: 280)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .fixedSize(horizontal: false, vertical: !sheet)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    /// A survey: the question, its answer (a 0 to 10 scale, stars, options or a text box),
    /// an optional comment, and Send. The answer goes to agent44 before the card closes; a
    /// failure stays on the card to try again. After a rating at or above the survey's
    /// `storeThreshold`, the card offers the app's store page instead of closing.
    struct SurveyCard: View {
        @EnvironmentObject var context: SDKContext
        let message: InAppMessage
        let sheet: Bool
        let onEvent: (InAppMessageEvent) -> Void
        let close: () -> Void
        @State private var score: Int?
        @State private var choice: Int?
        @State private var comment = ""
        @State private var sending = false
        @State private var error: String?
        @State private var storeLink: URL?

        private var survey: InAppSurvey { message.survey ?? InAppSurvey(kind: .text) }

        private var answered: Bool {
            switch survey.kind {
            case .nps, .rating: return score != nil
            case .choice: return choice != nil
            case .text: return !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        var body: some View {
            PaletteReader { palette, fonts in
                ZStack {
                    if !sheet {
                        Color.black.opacity(0.4).ignoresSafeArea()
                            .onTapGesture { dismiss() }
                            .accessibilityHidden(true)
                    }
                    VStack(spacing: 0) {
                        if !sheet { Spacer() }
                        card(palette: palette, fonts: fonts)
                            .frame(maxWidth: sheet ? 640 : 520)
                            .padding(sheet ? 0 : 20)
                        Spacer()
                    }
                }
            }
        }

        private func card(palette: Palette, fonts: Fonts) -> some View {
            ZStack(alignment: .topTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let storeLink {
                            Text(context.strings.surveyStoreTitle).font(fonts.title).foregroundColor(palette.text).accessibilityAddTraits(.isHeader)
                            Text(context.strings.surveyStoreBody).font(fonts.body).foregroundColor(palette.muted)
                            VStack(spacing: 10) {
                                Button(context.strings.surveyRateOnStore) {
                                    UIApplication.shared.open(storeLink)
                                    close()
                                }
                                .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                                Button(context.strings.notNow, action: close)
                                    .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                            }
                            .padding(.top, 6)
                        } else {
                            question(palette: palette, fonts: fonts)
                        }
                    }
                    .padding(24)
                    .padding(.top, 12)
                }
                if message.dismissible || storeLink != nil {
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(palette.text)
                            .frame(width: 32, height: 32).background(Circle().fill(palette.chip))
                            .tapTarget()
                    }
                    .buttonStyle(.plain)
                    // 44 to tap: the circle stays where it was.
                    .padding(8)
                    .accessibilityLabel(context.strings.close)
                }
            }
            .background(
                ZStack(alignment: .top) {
                    palette.card
                    BrandGradient(palette: palette, reach: 280)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .fixedSize(horizontal: false, vertical: !sheet)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }

        @ViewBuilder
        private func question(palette: Palette, fonts: Fonts) -> some View {
            Text(message.title).font(fonts.title).foregroundColor(palette.text).accessibilityAddTraits(.isHeader)
            if !message.body.isEmpty { Text(message.body).font(fonts.body).foregroundColor(palette.muted) }
            switch survey.kind {
            case .nps:
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(0...10, id: \.self) { n in
                            Button {
                                score = n
                            } label: {
                                Text("\(n)").font(fonts.headline)
                                    .foregroundColor(score == n ? palette.onStrong : palette.text)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(score == n ? palette.strong : palette.card))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(score == n ? palette.strong : palette.border))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(context.strings.surveyScoreLabel(n, total: 10))
                            .accessibilityAddTraits(score == n ? .isSelected : [])
                        }
                    }
                    HStack {
                        Text("0: \(context.strings.surveyNotLikely)")
                        Spacer(minLength: 12)
                        Text("10: \(context.strings.surveyVeryLikely)")
                    }
                    .font(fonts.footnote).foregroundColor(palette.muted)
                }
            case .rating:
                HStack(spacing: 0) {
                    ForEach(1...5, id: \.self) { n in
                        let on = (score ?? 0) >= n
                        Button {
                            score = n
                        } label: {
                            Image(systemName: on ? "star.fill" : "star").font(.system(size: 28))
                                .foregroundColor(on ? palette.brand : palette.muted)
                                .frame(width: 48, height: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(context.strings.ratingStarLabel(n))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            case .choice:
                VStack(spacing: 8) {
                    ForEach(Array(survey.options.enumerated()), id: \.offset) { i, option in
                        Button {
                            choice = i
                        } label: {
                            Text(option).font(fonts.headline)
                                .foregroundColor(choice == i ? palette.onStrong : palette.text)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 14).fill(choice == i ? palette.strong : palette.card))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(choice == i ? palette.strong : palette.border))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(choice == i ? .isSelected : [])
                    }
                }
            case .text:
                answerBox(context.strings.surveyAnswerHint, palette: palette, fonts: fonts)
            }
            if survey.comment, survey.kind != .text { answerBox(context.strings.surveyCommentHint, palette: palette, fonts: fonts) }
            if let error { Text(error).font(fonts.footnote).foregroundColor(Palette.danger) }
            VStack(spacing: 10) {
                Button(action: send) {
                    if sending { ProgressView().tint(palette.onStrong) } else { Text(message.primary.label.isEmpty ? context.strings.send : message.primary.label) }
                }
                .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                .disabled(!answered || sending)
                .opacity(answered ? 1 : 0.45)
                if let secondary = message.secondary, message.dismissible {
                    Button(secondary.label, action: dismiss)
                        .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                }
            }
            .padding(.top, 6)
        }

        private func answerBox(_ hint: String, palette: Palette, fonts: Fonts) -> some View {
            TextField(hint, text: $comment)
                .font(fonts.body)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(palette.page))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
                .accessibilityLabel(hint)
        }

        private func dismiss() {
            if storeLink == nil {
                guard message.dismissible else { return }
                onEvent(.dismissed)
            }
            close()
        }

        private func send() {
            guard answered, !sending else { return }
            sending = true
            error = nil
            let client = context.client
            let (score, choice, comment) = (self.score, self.choice, String(self.comment.prefix(1000)))
            Task { @MainActor in
                do {
                    try await client.engagement.respondToSurvey(message.id, score: score, choice: choice, comment: comment)
                } catch {
                    if (error as? Agent44Error)?.isNetworkError != true {
                        Agent44Log.error(.inAppMessages, error, "agent44: sending the answer to survey \(message.id) failed: \(error)")
                    }
                    self.error = context.describe(error)
                    sending = false
                    return
                }
                onEvent(.clicked)
                // A happy rating is offered the store page; anything lower stays with the team.
                var store: URL?
                if let threshold = survey.storeThreshold, let score, score >= threshold {
                    store = try? await StoreLink.resolve(client: client, storeUrl: message.storeUrl)
                }
                sending = false
                if let store { storeLink = StoreLink.reviewLink(store) } else { close() }
            }
        }
    }

    /// A force update: the whole screen, no way to close it. "Contact support" opens the chat over it.
    struct ForceUpdateView: View {
        @EnvironmentObject var context: SDKContext
        let message: InAppMessage
        let storeLink: URL
        let onEvent: (InAppMessageEvent) -> Void
        @State private var showingChat = false

        var body: some View {
            PaletteReader { palette, fonts in
                ZStack(alignment: .top) {
                    palette.page.ignoresSafeArea()
                    BrandGradient(palette: palette)
                    VStack(spacing: 18) {
                        Spacer()
                        LogoTile(palette: palette, settings: context.settings, size: 72)
                        Text(message.title).font(fonts.largeTitle).foregroundColor(palette.text).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                        if !message.body.isEmpty { Text(message.body).font(fonts.body).foregroundColor(palette.muted).multilineTextAlignment(.center) }
                        if let latest = message.latestVersion {
                            Pill(text: context.strings.versionLabel(latest), background: palette.brandTint, foreground: palette.onBrandTint, fonts: fonts)
                        }
                        Spacer()
                        Button(message.primary.label.isEmpty ? context.strings.updateNow : message.primary.label) {
                            onEvent(.clicked)
                            UIApplication.shared.open(storeLink)
                        }
                        .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                        if context.onContactTeam != nil {
                            Button(context.strings.contactSupport) { showingChat = true }
                                .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                        }
                    }
                    .padding(24)
                    .readableWidth(520)
                }
                .fullScreenCover(isPresented: $showingChat) {
                    NavigationView {
                        ConversationScreen(context: context, resumeLatest: true).navigationBarHidden(true)
                    }
                    .navigationViewStyle(.stack)
                    .environmentObject(context)
                    .environment(\.agent44Dismiss, { showingChat = false })
                }
            }
        }
    }

    /// A teammate's message: who it's from, what they wrote, and a reply box.
    struct ChatMessageDialog: View {
        @EnvironmentObject var context: SDKContext
        let message: InAppMessage
        let onEvent: (InAppMessageEvent) -> Void
        let close: () -> Void
        @State private var reply = ""
        @State private var sending = false
        @State private var error: String?

        var body: some View {
            PaletteReader { palette, fonts in
                ZStack {
                    Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { dismiss() }.accessibilityHidden(true)
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                Avatar(palette: palette, name: message.sender?.name, url: message.sender?.avatarUrl, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(message.sender?.name ?? context.strings.support).font(fonts.headline).foregroundColor(palette.text)
                                    if let name = context.settings?.name, !name.isEmpty {
                                        Text(context.strings.fromWorkspaceLabel(name)).font(fonts.footnote).foregroundColor(palette.muted)
                                    }
                                }
                                Spacer()
                                Button(action: dismiss) {
                                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(palette.text)
                                        .frame(width: 32, height: 32).background(Circle().fill(palette.chip))
                                        .tapTarget()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(context.strings.close)
                            }
                            if !message.title.isEmpty { Text(message.title).font(fonts.headline).foregroundColor(palette.text) }
                            Text(message.body).font(fonts.body).foregroundColor(palette.text)
                            HStack(spacing: 8) {
                                TextField(context.strings.replyHint, text: $reply)
                                    .font(fonts.body)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 20).fill(palette.page))
                                    .submitLabel(.send)
                                    .onSubmit(send)
                                Button(action: send) {
                                    if sending { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).foregroundColor(palette.strong) }
                                }
                                .disabled(sending || reply.trimmingCharacters(in: .whitespaces).isEmpty)
                                .accessibilityLabel(context.strings.reply)
                            }
                            if let error { Text(error).font(fonts.footnote).foregroundColor(Palette.danger) }
                        }
                        .padding(20)
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(palette.card))
                        .frame(maxWidth: 480)
                        .padding(16)
                        .accessibilityAddTraits(.isModal)
                    }
                }
            }
        }

        private func dismiss() {
            onEvent(.dismissed)
            close()
        }

        private func send() {
            let body = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, !sending else { return }
            sending = true
            error = nil
            onEvent(.clicked)
            let engagement = context.client.engagement
            Task { @MainActor in
                do {
                    let thread = try await engagement.replyToChat(message.id, body: body)
                    close()
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    context.onOpenConversation?(thread.conversation.id)
                } catch {
                    self.error = context.describe(error)
                }
                sending = false
            }
        }
    }

    /// A banner at the top: tap for its action, swipe up to close.
    struct BannerView: View {
        @EnvironmentObject var context: SDKContext
        let message: InAppMessage
        let close: (InAppMessageEvent?) -> Void
        @State private var offset: CGFloat = 0

        var body: some View {
            PaletteReader { palette, fonts in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.title).font(fonts.headline).foregroundColor(palette.text)
                        if !message.body.isEmpty { Text(message.body).font(fonts.callout).foregroundColor(palette.muted).lineLimit(3) }
                    }
                    Spacer(minLength: 0)
                    if message.dismissible {
                        Button {
                            close(.dismissed)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(palette.text)
                                .frame(width: 30, height: 30).background(Circle().fill(palette.chip))
                                .tapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(context.strings.close)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 14)
                .background(
                    ZStack(alignment: .top) {
                        palette.card
                        BrandGradient(palette: palette, reach: 120)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(palette.border))
                .shadow(color: .black.opacity(0.12), radius: 16, y: 8)
                .frame(maxWidth: 520)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .offset(y: min(offset, 0))
                .contentShape(Rectangle())
                .onTapGesture {
                    close(.clicked)
                    if message.primary.action != .dismiss { Task { @MainActor in _ = await runPrimaryAction(message, context: context) } }
                }
                .gesture(
                    DragGesture().onChanged { offset = $0.translation.height }.onEnded { value in
                        if message.dismissible, value.translation.height < -30 { close(.dismissed) } else { withAnimation { offset = 0 } }
                    }
                )
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: Text(message.primary.label)) {
                    close(.clicked)
                    Task { @MainActor in _ = await runPrimaryAction(message, context: context) }
                }
            }
        }
    }
#endif
