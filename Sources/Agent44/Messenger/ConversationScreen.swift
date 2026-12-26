#if canImport(UIKit)
    import Combine
    import SwiftUI
    import UIKit
    import Agent44Core

    /// Draws a `ConversationController`.
    @MainActor
    final class ConversationModel: ObservableObject {
        init(client: Agent44Client, conversationId: String?, resumeLatest: Bool, strings: Agent44Strings) {
            controller = ConversationController(client: client, conversationId: conversationId, resumeLatest: resumeLatest)
            controller.strings = strings
            controller.onChange = { [weak self] in self?.objectWillChange.send() }
        }

        let controller: ConversationController
        @Published var draft = ""
        @Published var pending: [OutgoingAttachment] = []
        @Published var uploading = 0
        @Published var notice: String?
        private var lifecycle: [NSObjectProtocol] = []

        func start() {
            controller.start()
            let center = NotificationCenter.default
            lifecycle = [
                center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.controller.setVisible(true)
                        self?.controller.resume()
                    }
                },
                center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.controller.setVisible(false) }
                },
            ]
        }

        func stop() {
            lifecycle.forEach(NotificationCenter.default.removeObserver)
            lifecycle = []
            controller.stop()
        }

        var canSend: Bool {
            uploading == 0 && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty)
        }

        func send() {
            guard canSend else { return }
            let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            controller.send(body, attachments: pending)
            draft = ""
            pending = []
        }

        /// Uploads a picked file and keeps it for the next message.
        func attach(data: Data, filename: String, strings: Agent44Strings) {
            guard pending.count + uploading < ConversationsAPI.maxAttachments else {
                notice = strings.attachmentLimit
                return
            }
            guard let type = ConversationsAPI.contentType(for: filename) else {
                notice = strings.attachmentUnsupported
                return
            }
            guard data.count <= ConversationsAPI.maxAttachmentBytes else {
                notice = strings.attachmentTooLarge
                return
            }
            uploading += 1
            let conversations = controller.client.conversations
            Task { @MainActor in
                defer { uploading -= 1 }
                do {
                    let uploaded = try await conversations.upload(data: data, filename: filename, contentType: type)
                    pending.append(OutgoingAttachment(id: uploaded.id, name: uploaded.name, type: uploaded.type, size: uploaded.size, data: type.hasPrefix("image/") ? data : nil))
                } catch {
                    notice = strings.describe(error)
                }
            }
        }
    }

    /// The chat: the team's card, the thread, and the message box. Polls while it's on
    /// screen; messages are shown the moment Send is pressed and go in the background.
    struct ConversationScreen: View {
        @EnvironmentObject var context: SDKContext
        @StateObject private var model: ConversationModel
        let initialMessage: String?
        let showsClose: Bool

        init(context: SDKContext, conversationId: String? = nil, resumeLatest: Bool = false, initialMessage: String? = nil, showsClose: Bool = true) {
            _model = StateObject(wrappedValue: ConversationModel(client: context.client, conversationId: conversationId, resumeLatest: resumeLatest, strings: context.strings))
            self.initialMessage = initialMessage
            self.showsClose = showsClose
        }

        var body: some View {
            PaletteReader { palette, fonts in
                VStack(spacing: 0) {
                    ChatTopBar(settings: context.settings ?? model.controller.settings, showsClose: showsClose)
                    content(palette, fonts)
                    if let notice = model.notice {
                        NoticeBar(text: notice, palette: palette, fonts: fonts) { model.notice = nil }
                    }
                    quickReplies(palette, fonts)
                    // In the chat's column on an iPad, lined up with the messages above it.
                    Composer(model: model, palette: palette, fonts: fonts).readableWidth(ThreadView.columnWidth)
                }
                .background(BrandBackdrop(palette: palette).ignoresSafeArea())
                .navigationBarHidden(true)
            }
            .onAppear {
                if let initialMessage, model.draft.isEmpty { model.draft = initialMessage }
                model.start()
                model.controller.setVisible(true)
            }
            .onDisappear {
                model.controller.setVisible(false)
            }
            .agent44OnDeinit { model.stop() }
        }

        /// The newest message's question as chips over the message box, until it's answered.
        @ViewBuilder
        private func quickReplies(_ palette: Palette, _ fonts: Fonts) -> some View {
            let c = model.controller
            let entries = c.entries()
            if let picker = c.quickReplies(entries), let entry = entries.last {
                QuickReplies(picker: picker, enabled: c.busyEntry == nil, palette: palette, fonts: fonts) { choice in
                    Task { @MainActor in await c.choose(entry, picker: picker, choice: choice) }
                }
            }
        }

        @ViewBuilder
        private func content(_ palette: Palette, _ fonts: Fonts) -> some View {
            let c = model.controller
            if c.loading, c.messages.isEmpty, c.loadError == nil {
                TeamCard(settings: context.settings ?? c.settings).padding(.horizontal, 12).readableWidth(ThreadView.columnWidth)
                LoadingView()
            } else if let error = c.loadError, c.messages.isEmpty {
                TeamCard(settings: context.settings ?? c.settings).padding(.horizontal, 12).readableWidth(ThreadView.columnWidth)
                ErrorStateView(error: error) { c.retryLoad() }
            } else {
                ThreadView(model: model, palette: palette, fonts: fonts)
            }
        }
    }

    /// Runs `action` when the view leaves the hierarchy for good (its state object is freed).
    private struct DeinitWatcher: ViewModifier {
        final class Box: ObservableObject {
            var action: (() -> Void)?
            deinit {
                let run = action
                Task { @MainActor in run?() }
            }
        }
        @StateObject private var box = Box()
        let action: () -> Void
        func body(content: Content) -> some View {
            content.onAppear { box.action = action }
        }
    }

    extension View {
        func agent44OnDeinit(_ action: @escaping () -> Void) -> some View { modifier(DeinitWatcher(action: action)) }
    }

    /// The chat's top bar: back (pushed inside the messenger), then searching the help
    /// center and the user's other conversations, and close. The same as the Flutter SDK's
    /// `ChatTopBar` with its actions.
    struct ChatTopBar: View {
        @EnvironmentObject var context: SDKContext
        let settings: MessengerSettings?
        var showsClose = true
        @State private var searching = false
        @State private var history = false

        var body: some View {
            PaletteReader { palette, _ in
                HStack(spacing: 8) {
                    // Pushed inside the messenger: back to where it came from.
                    if !showsClose { BackButton() }
                    Spacer(minLength: 0)
                    if let s = settings, s.showHelp, s.helpCenter != nil {
                        RoundIconButton(systemName: "magnifyingglass", label: context.strings.searchHelpTooltip, palette: palette) { searching = true }
                    }
                    RoundIconButton(systemName: "bubble.left.and.bubble.right", label: context.strings.history, palette: palette) { history = true }
                    if showsClose { CloseButton() }
                }
                .padding(.horizontal, 12)
                .readableWidth(ThreadView.columnWidth)
                // One background each: two links in one container confuse iOS 15's navigation.
                .background(
                    // "Talk to the team" in the search comes back to this chat.
                    NavigationLink(isActive: $searching) { HelpSearchScreen(showsBack: true, returnsToChat: true) } label: { EmptyView() }.hidden()
                )
                .background(
                    NavigationLink(isActive: $history) {
                        ConversationListView(revision: 0, showsBack: true, showsClose: false, onNew: nil)
                    } label: { EmptyView() }
                    .hidden()
                )
            }
        }
    }

    /// A round button with an icon in the chat's top bar: 36 points on screen, 44 to tap.
    struct RoundIconButton: View {
        let systemName: String
        let label: String
        let palette: Palette
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.text)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(palette.chip))
                    .tapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(label))
        }
    }

    /// The card at the top of the thread: logo, name, when the team replies, and "Online"
    /// while the team (or the AI agent) answers now. The same as Flutter's `TeamCard`.
    struct TeamCard: View {
        @EnvironmentObject var context: SDKContext
        let settings: MessengerSettings?
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            PaletteReader { palette, fonts in
                HStack(spacing: 12) {
                    LogoTile(palette: palette, settings: settings, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.strings.conversationWithLabel(settings?.name ?? ""))
                            .font(fonts.headline).foregroundColor(palette.text)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .accessibilityAddTraits(.isHeader)
                        if let status { Text(status).font(fonts.footnote).foregroundColor(palette.muted).lineLimit(typeSize.isAccessibilitySize ? 4 : 2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if available {
                        HStack(spacing: 5) {
                            Circle().fill(Palette.online).frame(width: 7, height: 7)
                            Text(context.strings.online).font(fonts.caption).foregroundColor(palette.onBrandTint).lineLimit(1)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(palette.brandTint))
                        // One line, never squeezed into a column of letters.
                        .fixedSize()
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(palette.border))
                .padding(.top, 4)
                .accessibilityElement(children: .contain)
            }
        }

        private var available: Bool { settings.map { $0.teamOnline || $0.aiAgentName != nil } ?? false }

        private var status: String? {
            guard let s = settings else { return nil }
            if let ai = s.aiAgentName, !s.teamOnline { return context.strings.aiAnswersNow(ai) }
            return s.expectedReply.isEmpty ? nil : s.expectedReply
        }
    }

    /// A short grey line in the thread with an icon ("We'll get back to you…").
    struct SystemNote: View {
        let text: String
        var systemImage: String?
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(fonts.caption).foregroundColor(palette.muted).accessibilityHidden(true) }
                Text(text).font(fonts.caption).foregroundColor(palette.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 24)
        }
    }

    struct NoticeBar: View {
        @EnvironmentObject var context: SDKContext
        let text: String
        let palette: Palette
        let fonts: Fonts
        let dismiss: () -> Void

        var body: some View {
            HStack {
                Text(text).font(fonts.footnote).foregroundColor(palette.text)
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").foregroundColor(palette.muted).tapTarget() }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(context.strings.dismiss))
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 2)
            .background(palette.chip)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }

    /// The messages, newest at the bottom, with older pages loading at the top. It follows
    /// new messages while the user is at the end; scrolled up, a "New message" pill takes
    /// them there instead of the thread jumping away from what they're reading.
    struct ThreadView: View {
        @EnvironmentObject var context: SDKContext
        @ObservedObject var model: ConversationModel
        let palette: Palette
        let fonts: Fonts
        /// Messages already on screen, so VoiceOver reads out only replies that arrive while the chat is open.
        @State private var seen: Set<String>?
        /// The end of the thread is on screen.
        @State private var atBottom = true
        /// A message arrived while the user was scrolled up.
        @State private var showsNewMessage = false
        /// Ids on screen when the thread first drew (they never animate), and how long each
        /// later one waits before coming in (M4, M5).
        @State private var known: Set<String>?
        @State private var entering: [String: TimeInterval] = [:]

        var body: some View {
            let c = model.controller
            let entries = c.entries()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        TeamCard(settings: context.settings ?? c.settings)
                        if c.hasOlder || c.loadingOlder || c.olderError != nil {
                            olderRow(c).onAppear { Task { @MainActor in await c.loadOlder() } }
                        }
                        // Until the first message: once the chat has messages they take its place, as in the other SDKs.
                        if entries.isEmpty {
                            Greeting(settings: context.settings ?? c.settings, palette: palette, fonts: fonts)
                        }
                        ForEach(Array(entries.enumerated()), id: \.element.stableKey) { i, entry in
                            let previous = i > 0 ? entries[i - 1] : nil
                            let next = i + 1 < entries.count ? entries[i + 1] : nil
                            if previous == nil || !Calendar.current.isDate(previous!.createdAt, inSameDayAs: entry.createdAt) {
                                DaySeparator(date: entry.createdAt, palette: palette, fonts: fonts)
                            }
                            MessageBubble(
                                entry: entry,
                                firstInGroup: previous.map { !ChatEntry.sameGroup($0, entry) } ?? true,
                                lastInGroup: next.map { !ChatEntry.sameGroup(entry, $0) } ?? true,
                                showSent: next == nil && entry.isFromUser,
                                busy: c.busyEntry == entry.id,
                                palette: palette, fonts: fonts,
                                onChoose: { picker, choice in Task { @MainActor in await c.choose(entry, picker: picker, choice: choice) } },
                                onSubmit: { field, value in Task { @MainActor in await c.submit(entry, field: field, value: value) } },
                                onConfirm: { card, yes in Task { @MainActor in await c.confirm(entry, card: card, confirm: yes) } },
                                onRetry: { c.retry(entry) },
                                onDiscard: { c.discard(entry) }
                            )
                            .enter(
                                entry.isFromUser ? .sent : .message,
                                animate: entering[entry.stableKey] != nil,
                                delay: entering[entry.stableKey] ?? 0,
                                anchor: entry.isFromUser ? .bottomTrailing : .bottomLeading
                            )
                            .id(entry.stableKey)
                        }
                        if let typing = c.typing {
                            // The row pops in (fade, scale from 0.96: M6, M7).
                            TypingBubble(name: typing.name, isAgent: typing.isAgent, palette: palette, fonts: fonts)
                                .enter(.pop)
                                .id("typing")
                        }
                        if c.waitingForTeam {
                            let expected = (context.settings ?? c.settings)?.expectedReply ?? ""
                            SystemNote(text: expected.isEmpty ? context.strings.firstReplyNote : expected, systemImage: "clock", palette: palette, fonts: fonts)
                        }
                        if let answerError = c.answerError {
                            Text(answerError).font(fonts.footnote).foregroundColor(Palette.danger).padding(.horizontal, 16).padding(.top, 6)
                        }
                        if c.showsEmailCard, let id = c.conversation?.id {
                            EmailCard(controller: c, palette: palette, fonts: fonts).id("email-\(id)")
                        }
                        if c.isClosed {
                            ClosedFooter(controller: c, palette: palette, fonts: fonts)
                        }
                        Color.clear.frame(height: 8).id("bottom")
                            // A lazy stack shows the end only when it's scrolled to.
                            .onAppear {
                                atBottom = true
                                showsNewMessage = false
                            }
                            .onDisappear { atBottom = false }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    // A readable column on iPad and in landscape; phones use the whole width as before.
                    .frame(maxWidth: Self.columnWidth)
                    .frame(maxWidth: .infinity)
                }
                .overlay(alignment: .bottom) {
                    if showsNewMessage {
                        Button {
                            showsNewMessage = false
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                                Text(context.strings.newMessage).font(fonts.font(13, .semibold, relativeTo: .footnote)).lineLimit(1)
                            }
                            .foregroundColor(palette.onStrong)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(palette.strong))
                            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                            .tapTarget()
                        }
                        .buttonStyle(PressScaleStyle())
                        .padding(.bottom, 6)
                        // Pops in from 0.6 on the settle spring (M13).
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    }
                }
                .onAppear {
                    proxy.scrollTo("bottom", anchor: .bottom)
                    if !c.loading {
                        seen = Set(entries.map(\.id))
                        known = Set(entries.map(\.stableKey))
                    }
                }
                .onChange(of: entries.map(\.stableKey)) { ids in
                    if c.loading && entries.isEmpty { return }
                    let next = Agent44Motion.entrances(
                        ids: ids, mine: Dictionary(entries.map { ($0.stableKey, $0.isFromUser) }, uniquingKeysWith: { a, _ in a }), known: known)
                    known = next.known
                    entering.merge(next.delays) { a, _ in a }
                }
                .onChange(of: entries.last?.id) { _ in
                    // The user's own message, or they're at the end already: follow it.
                    if atBottom || entries.last?.isFromUser == true {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    } else if seen != nil {
                        withAnimation(Motion.settle) { showsNewMessage = true }
                    }
                    announceIncoming(entries, loading: c.loading)
                }
                .onChange(of: c.typing?.name) { _ in
                    if atBottom { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
                // The keyboard coming up keeps the newest message in sight above the message box.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
        }

        /// The widest the thread gets.
        static let columnWidth: CGFloat = 680

        /// Reads out the newest reply that arrived since the thread was shown (never the first load
        /// or the user's own messages).
        private func announceIncoming(_ entries: [ChatEntry], loading: Bool) {
            if loading { return }
            guard let known = seen else {
                seen = Set(entries.map(\.id))
                return
            }
            let fresh = entries.filter { !known.contains($0.id) }
            seen = known.union(fresh.map(\.id))
            guard let m = fresh.last(where: { !$0.isFromUser && !$0.isOutgoing && !$0.isLocal }) else { return }
            let strings = context.strings
            let name = m.authorName ?? strings.support
            let who = m.isAiAgent ? "\(name) (\(strings.aiLabel))" : name
            let body = m.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = body.isEmpty ? (m.attachments.isEmpty ? "" : strings.sentAFile) : body
            if text.isEmpty { return }
            UIAccessibility.post(notification: .announcement, argument: strings.incomingMessageLabel(name: who, message: text))
        }

        @ViewBuilder
        private func olderRow(_ c: ConversationController) -> some View {
            HStack {
                Spacer()
                if c.olderError != nil {
                    Button(context.strings.retry) { Task { @MainActor in await c.retryOlder() } }.font(fonts.footnote)
                } else {
                    ProgressView()
                }
                Spacer()
            }
            .padding(.vertical, 10)
        }
    }

    /// The greeting at the top of a new conversation, with the team's faces.
    struct Greeting: View {
        @EnvironmentObject var context: SDKContext
        let settings: MessengerSettings?
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(spacing: 10) {
                if context.theme.chatStyle.showTeamAvatars, let team = settings?.team, !team.isEmpty {
                    HStack(spacing: -10) {
                        ForEach(Array(team.enumerated()), id: \.offset) { _, member in
                            Avatar(palette: palette, name: member.name, url: member.avatarUrl, size: 40)
                                .overlay(Circle().stroke(palette.page, lineWidth: 2))
                        }
                    }
                }
                if let greeting = settings?.greeting, !greeting.isEmpty {
                    GreetingText(greeting: greeting, font: fonts.font(17, .medium, relativeTo: .headline), size: 20, color: palette.text)
                        .multilineTextAlignment(.center)
                } else {
                    Text(context.strings.startCardTitle).font(fonts.font(17, .medium, relativeTo: .headline)).foregroundColor(palette.text)
                        .multilineTextAlignment(.center)
                }
                if let intro = settings?.intro, !intro.isEmpty {
                    Text(intro).font(fonts.callout).foregroundColor(palette.muted).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 24)
        }
    }

    struct DaySeparator: View {
        @EnvironmentObject var context: SDKContext
        let date: Date
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            let calendar = Calendar.current
            let label: String = {
                if calendar.isDateInToday(date) { return context.strings.today }
                if calendar.isDateInYesterday(date) { return context.strings.yesterday }
                return context.strings.dayDate(date)
            }()
            Text(label)
                .font(fonts.caption)
                .foregroundColor(palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// One message, grouped with its neighbours: the user's on the faint brand colour at
    /// the end side, the team's on cards under the speaker's name at the start side.
    struct MessageBubble: View {
        @EnvironmentObject var context: SDKContext
        let entry: ChatEntry
        let firstInGroup: Bool
        let lastInGroup: Bool
        /// "Sent" under it: the user's own message, when it's the last in the chat.
        var showSent = false
        let busy: Bool
        let palette: Palette
        let fonts: Fonts
        let onChoose: (PickerContent, PickerChoice) -> Void
        let onSubmit: (FieldContent, String) -> Void
        var onConfirm: (ConfirmContent, Bool) -> Void = { _, _ in }
        let onRetry: () -> Void
        let onDiscard: () -> Void
        @Environment(\.layoutDirection) private var direction

        /// The time a message was sent, as the device writes times ("14:05", "2:05 PM").
        private var time: String { entry.createdAt.formatted(date: .omitted, time: .shortened) }

        var body: some View {
            let mine = entry.isFromUser
            let style = context.theme.chatStyle
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if !mine, firstInGroup {
                    HStack(spacing: 6) {
                        if entry.isAiAgent {
                            HorizonAvatar(brand: palette.raw.brand, size: 22)
                        } else {
                            Avatar(palette: palette, name: entry.authorName, url: entry.authorAvatarUrl, size: 22)
                        }
                        Text(entry.authorName ?? context.settings?.name ?? context.strings.support)
                            .font(fonts.caption).foregroundColor(palette.muted)
                        if entry.isAiAgent {
                            Text(context.strings.aiLabel)
                                .font(fonts.font(10, .bold, relativeTo: .caption2))
                                .foregroundColor(palette.onBrandTint)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(palette.brandTint))
                        }
                        // When the group started, beside who wrote it (as in the Flutter SDK).
                        if !entry.isOutgoing { Text(time).font(fonts.caption).foregroundColor(palette.muted) }
                    }
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                }
                if !entry.body.isEmpty || !entry.attachments.isEmpty || !entry.outgoingAttachments.isEmpty {
                    bubble(mine: mine, style: style)
                }
                if let content = entry.content, !content.isQuickReplies {
                    RichContentView(content: content, entry: entry, busy: busy, palette: palette, fonts: fonts, onChoose: onChoose, onSubmit: onSubmit, onConfirm: onConfirm)
                        // A row of cards scrolls across the chat's whole column (on an iPad, 320 showed
                        // one card and a sliver); the other kinds keep a card's width.
                        .frame(maxWidth: Self.isCarousel(content) ? .infinity : 320, alignment: .leading)
                }
                if !entry.sources.isEmpty {
                    SourcesView(sources: entry.sources, palette: palette, fonts: fonts)
                }
                if case .outgoing(let status, _) = entry.origin {
                    if status == .failed {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundColor(Palette.danger).accessibilityHidden(true)
                            Text(context.strings.notSent).font(fonts.caption).foregroundColor(Palette.danger)
                            Button(context.strings.retry, action: onRetry).font(fonts.caption)
                            Button(context.strings.deleteUnsent, action: onDiscard).font(fonts.caption).foregroundColor(palette.muted)
                        }
                    } else if lastInGroup {
                        Text(context.strings.sending).font(fonts.caption).foregroundColor(palette.muted)
                    }
                } else if mine, showSent || lastInGroup {
                    // The time under the user's group, with "Sent" under their latest message.
                    Text(showSent ? "\(context.strings.sent) · \(time)" : time).font(fonts.caption).foregroundColor(palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            .padding(.top, firstInGroup ? 6 : 2)
        }

        private static func isCarousel(_ content: MessageContent) -> Bool {
            if case .carousel = content { return true }
            return false
        }

        private func bubble(mine: Bool, style: Agent44ChatStyle) -> some View {
            let r = style.bubbleRadius, t = style.tailRadius
            let shape = BubbleShape(
                topLeading: !mine && !firstInGroup ? t : r, topTrailing: mine && !firstInGroup ? t : r,
                bottomLeading: !mine && lastInGroup ? t : r, bottomTrailing: mine && lastInGroup ? t : r,
                rightToLeft: direction == .rightToLeft)
            let fill = mine ? (style.userBubbleColor?.color ?? palette.brandTint) : (style.teamBubbleColor?.color ?? palette.card)
            let textColor = palette.text
            return VStack(alignment: .leading, spacing: 8) {
                ForEach(entry.attachments) { a in AttachmentView(attachment: a, palette: palette, fonts: fonts) }
                ForEach(entry.outgoingAttachments, id: \.id) { a in OutgoingAttachmentView(attachment: a, palette: palette, fonts: fonts) }
                if !entry.body.isEmpty {
                    Text(Self.linked(entry.body, palette: palette))
                        .font(fonts.body)
                        .foregroundColor(textColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(shape.fill(fill))
            .overlay(shape.stroke(palette.border, lineWidth: mine ? 0 : 1))
            .frame(maxWidth: min(UIScreen.main.bounds.width, ThreadView.columnWidth) * 0.78, alignment: mine ? .trailing : .leading)
            // While it's on its way it sits at 70%, then settles to full (M5).
            .opacity(entry.isOutgoing && !entry.isFailed ? 0.7 : 1)
            .animation(Motion.enter(Agent44Motion.micro), value: entry.isOutgoing)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("\(mine ? context.strings.you : (entry.authorName ?? context.strings.support)), \(time): \(entry.body)"))
        }

        /// The text with its web addresses as links (opened through the SDK's link rules).
        static func linked(_ text: String, palette: Palette) -> AttributedString {
            var out = AttributedString(text)
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
            let ns = text as NSString
            for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let url = match.url, let range = Range(match.range, in: text), let attributed = Range(range, in: out) else { continue }
                out[attributed].link = url
                out[attributed].underlineStyle = Text.LineStyle.single
                out[attributed].foregroundColor = palette.brandText
            }
            return out
        }
    }

    /// A bubble's outline, each corner its own radius (the tail is the small one).
    struct BubbleShape: Shape {
        let topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat
        /// SwiftUI doesn't mirror a shape's path in right-to-left layouts: the leading
        /// corners are then on the right, so the tail stays on the speaker's side.
        var rightToLeft = false

        func path(in rect: CGRect) -> Path {
            let left = rightToLeft ? (topTrailing, bottomTrailing) : (topLeading, bottomLeading)
            let right = rightToLeft ? (topLeading, bottomLeading) : (topTrailing, bottomTrailing)
            let tl = min(left.0, rect.height / 2), tr = min(right.0, rect.height / 2)
            let bl = min(left.1, rect.height / 2), br = min(right.1, rect.height / 2)
            var p = Path()
            p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
            p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
            p.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
            p.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()
            return p
        }
    }

    /// Someone is writing a reply: under their name, the AI agent's eyes scanning (Horizon.swift),
    /// or three dots for a person.
    struct TypingBubble: View {
        @EnvironmentObject var context: SDKContext
        let name: String
        let isAgent: Bool
        let palette: Palette
        let fonts: Fonts
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(context.strings.typingLabel(name)).font(fonts.caption).foregroundColor(palette.muted)
                if isAgent {
                    HorizonAvatar(brand: palette.raw.brand, size: 26, scan: true)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
                } else {
                    // Each dot brightens and lifts 2 pt in turn, 200 ms apart, every 1.2 s (M6).
                    TimelineView(.animation(minimumInterval: nil, paused: Motion.reduced(reduceMotion))) { timeline in
                        let t = Motion.reduced(reduceMotion)
                            ? nil : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Agent44Motion.typingLoop) / Agent44Motion.typingLoop
                        HStack(spacing: 4) {
                            ForEach(0..<3) { i in
                                let lift = t.map { Agent44Motion.typingDot(i, at: $0) }
                                Circle().fill(palette.muted).frame(width: 7, height: 7)
                                    .opacity(lift.map { 0.35 + 0.65 * $0 } ?? 0.6)
                                    .offset(y: -2 * (lift ?? 0))
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
                }
            }
            .padding(.top, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(context.strings.typingLabel(name)))
        }
    }

    /// The articles the AI agent cited.
    struct SourcesView: View {
        @EnvironmentObject var context: SDKContext
        let sources: [MessageSource]
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(context.strings.sources).font(fonts.caption).foregroundColor(palette.muted)
                // An article cited twice (two of its sections) is listed once.
                ForEach(MessageSource.unique(sources), id: \.n) { source in
                    Button {
                        if let id = publicArticleId(source.url) {
                            Agent44.showArticle(id)
                        } else {
                            context.openLink(source.url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(source.n)").font(fonts.caption).foregroundColor(palette.onBrandTint)
                                .frame(width: 18, height: 18).background(Circle().fill(palette.brandTint))
                            Text(source.title.isEmpty ? source.url : source.title).font(fonts.footnote).foregroundColor(palette.brandText).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(context.strings.citationLabel(source.n, title: source.title))
                }
            }
            .padding(.top, 2)
        }
    }

    /// "Get the reply by email" (`Conversation.askEmail`): while the conversation waits on the
    /// team and the user left no address, a card asks for one. Saved, it says where replies go
    /// and that a confirmation email is on its way; closed, it stays away in this conversation
    /// while the app runs.
    struct EmailCard: View {
        @EnvironmentObject var context: SDKContext
        let controller: ConversationController
        let palette: Palette
        let fonts: Fonts
        @State private var email = ""
        @State private var saving = false
        @State private var error: String?

        var body: some View {
            if let saved = controller.savedEmail {
                SystemNote(
                    text: context.strings.emailCaptureSavedLabel(saved.email, confirmed: saved.confirmed), systemImage: "envelope", palette: palette,
                    fonts: fonts)
            } else {
                Card(palette: palette, padding: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            Text(context.strings.emailCaptureTitle).font(fonts.headline).foregroundColor(palette.text)
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 8)
                            Button {
                                controller.dismissEmailCard()
                            } label: {
                                Image(systemName: "xmark").font(fonts.font(13, .semibold, relativeTo: .footnote)).foregroundColor(palette.muted)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .padding(.top, -12)
                            .padding(.trailing, -12)
                            .accessibilityLabel(context.strings.emailCaptureDismiss)
                        }
                        Text(context.strings.emailCaptureBody).font(fonts.footnote).foregroundColor(palette.muted)
                        HStack(spacing: 8) {
                            TextField(context.strings.emailCaptureHint, text: $email)
                                .font(fonts.callout)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .submitLabel(.done)
                                .onSubmit(save)
                                .disabled(saving)
                                .accessibilityLabel(context.strings.emailCaptureLabel)
                                .padding(10)
                                .frame(minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 10).fill(palette.page))
                            Button(action: save) {
                                if saving { ProgressView() } else { Text(context.strings.emailCaptureSave) }
                            }
                            .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                            .fixedSize()
                            .disabled(saving)
                        }
                        if let error {
                            Text(error).font(fonts.footnote).foregroundColor(Palette.danger)
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }

        private func save() {
            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ConversationController.looksLikeEmail(address) else {
                error = context.strings.emailCaptureInvalid
                return
            }
            saving = true
            error = nil
            Task { @MainActor in
                do {
                    try await controller.saveEmail(address)
                } catch {
                    self.error = context.describe(error)
                }
                saving = false
            }
        }
    }

    /// Under a closed conversation: the note, and the rating when it's asked for.
    struct ClosedFooter: View {
        @EnvironmentObject var context: SDKContext
        let controller: ConversationController
        let palette: Palette
        let fonts: Fonts
        @State private var rating = 0
        @State private var comment = ""
        @State private var sending = false
        @State private var error: String?

        var body: some View {
            VStack(spacing: 12) {
                Text(context.strings.closedConversation).font(fonts.footnote).foregroundColor(palette.muted).multilineTextAlignment(.center)
                if let given = controller.conversation?.rating {
                    stars(selected: given, interactive: false)
                    Text(context.strings.rateThanks).font(fonts.footnote).foregroundColor(palette.muted)
                } else if controller.conversation?.ratingRequested == true {
                    Card(palette: palette, padding: 16) {
                        VStack(spacing: 12) {
                            Text(context.strings.rateTitle).font(fonts.headline).foregroundColor(palette.text)
                            stars(selected: rating, interactive: true)
                            if rating > 0 {
                                TextField(context.strings.rateCommentHint, text: $comment)
                                    .font(fonts.callout)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(palette.page))
                                Button(context.strings.rateSubmit) {
                                    sending = true
                                    Task { @MainActor in
                                        do {
                                            try await controller.rate(rating, comment: comment)
                                        } catch {
                                            self.error = context.describe(error)
                                        }
                                        sending = false
                                    }
                                }
                                .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                                .disabled(sending)
                            }
                            if let error { Text(error).font(fonts.footnote).foregroundColor(Palette.danger) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }

        private func stars(selected: Int, interactive: Bool) -> some View {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { n in
                    Button {
                        if interactive { rating = n }
                    } label: {
                        Image(systemName: n <= selected ? "star.fill" : "star")
                            .font(.system(size: 26))
                            .foregroundColor(n <= selected ? Palette.away : palette.muted)
                            .tapTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(!interactive)
                    .accessibilityLabel(context.strings.ratingStarLabel(n))
                    .accessibilityAddTraits(n == selected ? .isSelected : [])
                }
            }
        }
    }

    /// The message box: attach, type, send.
    struct Composer: View {
        @EnvironmentObject var context: SDKContext
        @ObservedObject var model: ConversationModel
        let palette: Palette
        let fonts: Fonts
        @State private var picking: AttachmentSource?
        @FocusState private var focused: Bool

        var body: some View {
            VStack(spacing: 8) {
                if !model.pending.isEmpty || model.uploading > 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.pending, id: \.id) { a in
                                HStack(spacing: 6) {
                                    Image(systemName: a.isImage ? "photo" : "doc").accessibilityHidden(true)
                                    Text(a.name).lineLimit(1).font(fonts.caption)
                                    Button {
                                        model.pending.removeAll { $0.id == a.id }
                                    } label: {
                                        // 44 to tap, without making the chip taller.
                                        Image(systemName: "xmark.circle.fill")
                                            .padding(12).contentShape(Rectangle()).padding(-12)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text(context.strings.removeAttachmentLabel(a.name)))
                                }
                                .foregroundColor(palette.text)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(palette.chip))
                            }
                            if model.uploading > 0 { ProgressView() }
                        }
                        .padding(.horizontal, 4)
                    }
                }
                // As in the Flutter SDK: the field across the whole box, then a file and a photo
                // button and Send under it, so the placeholder has the full width.
                VStack(alignment: .leading, spacing: 2) {
                    field
                    HStack(spacing: 0) {
                        Button {
                            picking = .file
                        } label: {
                            Image(systemName: "paperclip").font(.system(size: 18, weight: .medium)).foregroundColor(palette.muted).frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(context.strings.attach)
                        Button {
                            picking = .photo
                        } label: {
                            Image(systemName: "photo").font(.system(size: 17, weight: .medium)).foregroundColor(palette.muted).frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(context.strings.attachPhotoTooltip)
                        Spacer(minLength: 8)
                        Button(action: model.send) {
                            // The label and an icon, as in the Flutter SDK.
                            HStack(spacing: 8) {
                                Text(context.strings.send).lineLimit(1)
                                Image(systemName: "paperplane.fill").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                            }
                            .font(fonts.font(14, .semibold, relativeTo: .headline))
                            .foregroundColor(palette.onStrong)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(palette.strong))
                            // Lights up as there's something to send; presses to 0.94 and springs back (M11).
                            .opacity(model.canSend ? 1 : 0.4)
                            .animation(Motion.enter(Agent44Motion.micro), value: model.canSend)
                            .fixedSize()
                        }
                        .buttonStyle(PressScaleStyle())
                        .disabled(!model.canSend)
                        .accessibilityLabel(Text(context.strings.send))
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .sheet(item: $picking) { source in
                AttachmentPicker(source: source) { picked in
                    picking = nil
                    if let picked { model.attach(data: picked.data, filename: picked.filename, strings: context.strings) }
                } failed: {
                    picking = nil
                    model.notice = context.strings.attachmentPickFailed
                }
                .ignoresSafeArea()
            }
        }

        @ViewBuilder private var field: some View {
            let prompt = Text(context.strings.composerHint).foregroundColor(palette.muted)
            Group {
                if #available(iOS 16.0, *) {
                    TextField("", text: $model.draft, prompt: prompt, axis: .vertical).lineLimit(1...5)
                } else {
                    TextField("", text: $model.draft, prompt: prompt)
                }
            }
            .font(fonts.body)
            .foregroundColor(palette.text)
            .focused($focused)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .submitLabel(.send)
            .onSubmit { model.send() }
            .accessibilityLabel(context.strings.composerHint)
        }
    }
#endif

#if canImport(UIKit)
    extension ChatEntry {
        /// The user's own message keeps its client id from "sending" to stored, so its bubble stays put.
        var stableKey: String { isFromUser ? (clientId ?? id) : id }
    }
#endif
