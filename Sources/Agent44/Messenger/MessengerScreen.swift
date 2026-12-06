#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// The messenger's tabs, along its bottom.
    public enum MessengerTab: String, Sendable, CaseIterable { case home, messages, help, updates }

    struct MessengerHome {
        let settings: MessengerSettings
        let conversations: [Conversation]
        let featured: [HelpArticleSummary]
        let posts: [Post]
        let changelog: [ChangelogEntry]
        let changelogMedia: MediaResolver

        var hasHelp: Bool { settings.showHelp && settings.helpCenter != nil }
        var tabs: [MessengerTab] { [.home, .messages] + (hasHelp ? [.help] : []) + (settings.showUpdates && !changelog.isEmpty ? [.updates] : []) }
    }

    /// The messenger: tabs for the home (greeting, the latest conversation, popular
    /// articles, news and the newest update), the user's conversations, the help center
    /// and the changelog. Help shows when the workspace has a help center, and updates when
    /// the changelog has any.
    struct MessengerScreen: View {
        @EnvironmentObject var context: SDKContext
        @StateObject private var loader = Loader<MessengerHome>()
        @State private var tab: MessengerTab
        @State private var opened: Set<MessengerTab>
        @State private var newConversation = false
        @State private var revision = 0
        @State private var identitySubscription: EventSubscription?
        /// Regular width (iPad, not split narrow): a side rail and a two-column home.
        @Environment(\.horizontalSizeClass) private var sizeClass

        /// Whether its pages have a close button (not when it's embedded in the app's layout).
        let showsClose: Bool

        init(initialTab: MessengerTab = .home, showsClose: Bool = true) {
            _tab = State(initialValue: initialTab)
            _opened = State(initialValue: [initialTab])
            self.showsClose = showsClose
        }

        var body: some View {
            PaletteReader { palette, fonts in
                Group {
                    if let home = loader.value {
                        let tabs = home.tabs
                        let current = tabs.contains(tab) ? tab : .home
                        let pages = ZStack {
                            ForEach(tabs, id: \.self) { t in
                                if opened.contains(t) || t == current {
                                    page(t, home: home, palette: palette, fonts: fonts)
                                        // Each time its tab is picked the page fades in and rises 4 pt (M3).
                                        .enter(.tab, replay: t == current)
                                        .opacity(t == current ? 1 : 0)
                                        .allowsHitTesting(t == current)
                                        .accessibilityHidden(t != current)
                                }
                            }
                        }
                        GeometryReader { geo in
                            // As in the Flutter SDK: from 600 points wide, a rail at the side.
                            if sizeClass == .regular, geo.size.width >= MessengerLayout.railWidth {
                                HStack(spacing: 0) {
                                    NavigationRail(settings: home.settings, tabs: tabs, current: current, palette: palette, fonts: fonts) { select($0) }
                                    pages.environment(\.messengerLayout, .expanded)
                                }
                                .frame(width: geo.size.width, height: geo.size.height)
                            } else {
                                VStack(spacing: 0) {
                                    pages
                                    TabBar(tabs: tabs, current: current, palette: palette, fonts: fonts) { select($0) }
                                }
                                .frame(width: geo.size.width, height: geo.size.height)
                                .environment(\.messengerLayout, .compact)
                            }
                        }
                    } else if let error = loader.error {
                        VStack {
                            HStack { Spacer(); if showsClose { CloseButton() } }.padding(.horizontal, MessengerLayout.compact.gutter).padding(.vertical, 12)
                            ErrorStateView(error: error) { Task { @MainActor in await load() } }
                        }
                    } else {
                        VStack {
                            HStack { Spacer(); if showsClose { CloseButton() } }.padding(.horizontal, MessengerLayout.compact.gutter).padding(.vertical, 12)
                            LoadingView()
                        }
                    }
                }
                .background(BrandBackdrop(palette: palette).ignoresSafeArea())
                .navigationBarHidden(true)
                .background(
                    NavigationLink(isActive: $newConversation) {
                        ConversationScreen(context: context, showsClose: false).modifier(PushedChat())
                    } label: { EmptyView() }
                    .hidden()
                )
            }
            .task { await load() }
            .onAppear {
                identitySubscription = context.client.identityChanges.observe { _ in Task { @MainActor in await reload() } }
            }
        }

        private func select(_ t: MessengerTab) {
            guard t != tab else { return }
            tab = t
            opened.insert(t)
            // Back home, it shows what changed meanwhile.
            if t == .home { Task { @MainActor in await reload() } }
        }

        private func reload() async {
            revision += 1
            await load()
        }

        private func load() async {
            let conversationsAPI = context.client.conversations
            let engagement = context.client.engagement
            let help = context.client.help
            let previous = loader.value
            await loader.load {
                // Help, news and the changelog are extras: the home still opens when they fail.
                async let settings = try conversationsAPI.settings()
                async let conversations = try conversationsAPI.list()
                async let posts = try? engagement.posts()
                async let changelog = try? engagement.changelog(limit: 1)
                let s = try await settings
                let featured = s.showHelp && s.helpCenter != nil ? ((try? await help.articles(featured: true)) ?? []) : []
                let page = await changelog
                return MessengerHome(
                    settings: s, conversations: try await conversations, featured: featured, posts: (await posts)?.0 ?? [],
                    // A changelog that fails to load keeps the last one known, so the updates tab doesn't come and go.
                    changelog: page?.entries ?? previous?.changelog ?? [], changelogMedia: page?.media ?? previous?.changelogMedia ?? .none)
            }
            if let home = loader.value {
                context.settings = home.settings
                Agent44Runtime.shared.updateUnread(from: home.conversations)
                // For the dashboard's analytics: what the home puts on screen (once each per session).
                for post in home.posts.prefix(3) { await engagement.trackPost(post.id, .shown) }
                if let entry = home.changelog.first { await engagement.trackChangelog(entry.id, .shown) }
            }
        }

        @ViewBuilder
        private func page(_ t: MessengerTab, home: MessengerHome, palette: Palette, fonts: Fonts) -> some View {
            switch t {
            case .home:
                HomeTab(home: home, palette: palette, fonts: fonts, showsClose: showsClose, onStart: { newConversation = true }, onReload: { await reload() }, onOpenUpdates: { select(.updates) })
            case .messages:
                ConversationListView(revision: revision, showsClose: showsClose) { newConversation = true }
            case .help:
                HelpCenterView(tabId: nil, showsClose: showsClose, showFeatured: false)
            case .updates:
                ChangelogView(showsClose: showsClose, title: context.strings.latestUpdates)
            }
        }
    }

    /// A chat opened from inside the messenger: the system back swipe returns to it.
    struct PushedChat: ViewModifier {
        func body(content: Content) -> some View { content.navigationBarHidden(true) }
    }

    /// A tab's icon and label.
    func tabLook(_ t: MessengerTab, _ strings: Agent44Strings) -> (icon: String, label: String) {
        switch t {
        case .home: return ("house", strings.homeTab)
        case .messages: return ("bubble.left.and.bubble.right", strings.messengerTitle)
        case .help: return ("questionmark.circle", strings.helpTitle)
        case .updates: return ("megaphone", strings.updatesTab)
        }
    }

    /// A tab's label for VoiceOver, with the unread count on the messages tab.
    func tabAccessibilityLabel(_ t: MessengerTab, label: String, unread: Int, strings: Agent44Strings) -> String {
        t == .messages && unread > 0 ? "\(label), \(strings.unreadConversationsLabel(unread))" : label
    }

    /// A tab's icon, with the unread count on the messages tab. The icon grows with the
    /// text size; the count keeps its size, as on the system's tab bars (screen readers
    /// get it from the tab's label).
    struct TabIcon: View {
        let tab: MessengerTab
        let icon: String
        let selected: Bool
        let unread: Int
        @ScaledMetric(relativeTo: .body) private var size: CGFloat = 20

        var body: some View {
            ZStack(alignment: .topTrailing) {
                Image(systemName: selected ? icon + ".fill" : icon).font(.system(size: min(size, 30), weight: .medium))
                if tab == .messages, unread > 0 {
                    Text(unread > 9 ? "9+" : "\(unread)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(Palette.danger))
                        .fixedSize()
                        .offset(x: 10, y: -6)
                }
            }
            .accessibilityHidden(true)
        }
    }

    struct TabBar: View {
        @EnvironmentObject var context: SDKContext
        @ObservedObject private var unread = Agent44State.shared
        let tabs: [MessengerTab]
        let current: MessengerTab
        let palette: Palette
        let fonts: Fonts
        let select: (MessengerTab) -> Void

        var body: some View {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { t in
                    let look = tabLook(t, context.strings)
                    Button {
                        select(t)
                    } label: {
                        VStack(spacing: 3) {
                            TabIcon(tab: t, icon: look.icon, selected: t == current, unread: unread.unreadCount)
                            // One line: a long word shrinks a little rather than breaking.
                            Text(look.label).font(fonts.font(11, .medium, relativeTo: .caption2))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .foregroundColor(t == current ? palette.brandText : palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(tabAccessibilityLabel(t, label: look.label, unread: unread.unreadCount, strings: context.strings)))
                    .accessibilityAddTraits(t == current ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.horizontal, 12)
            .readableWidth()
            .background(palette.card.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
        }
    }

    /// The messenger's side navigation on tablets: the workspace's logo, then an icon and a
    /// label per tab, the current one on a faint brand-colour block. The same as the
    /// Flutter SDK's `_NavigationRail`.
    struct NavigationRail: View {
        @EnvironmentObject var context: SDKContext
        @ObservedObject private var unread = Agent44State.shared
        let settings: MessengerSettings
        let tabs: [MessengerTab]
        let current: MessengerTab
        let palette: Palette
        let fonts: Fonts
        let select: (MessengerTab) -> Void

        var body: some View {
            ScrollView {
                VStack(spacing: 6) {
                    LogoTile(palette: palette, settings: settings, size: 34).padding(.bottom, 18)
                    ForEach(tabs, id: \.self) { t in
                        let look = tabLook(t, context.strings)
                        let selected = t == current
                        Button {
                            select(t)
                        } label: {
                            VStack(spacing: 4) {
                                TabIcon(tab: t, icon: look.icon, selected: selected, unread: unread.unreadCount)
                                Text(look.label).font(fonts.font(11, .semibold, relativeTo: .caption2))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .foregroundColor(selected ? palette.onBrandTint : palette.muted)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                            .frame(width: 72)
                            .frame(minHeight: 58)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? palette.brandTint : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(tabAccessibilityLabel(t, label: look.label, unread: unread.unreadCount, strings: context.strings)))
                        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 20)
                .padding(.bottom, 16)
            }
            .frame(width: 88)
            .background(palette.card.ignoresSafeArea(edges: [.top, .bottom, .leading]))
            .overlay(alignment: .trailing) { Rectangle().fill(palette.border).frame(width: 1).ignoresSafeArea() }
        }
    }

    /// The home: the logo, the greeting, "Send us a message", then the latest conversation,
    /// popular articles, news and the newest update. Beside the tablet rail it's in two
    /// columns, conversations and news on the start side, help and updates on the end
    /// side, as in the Flutter SDK.
    struct HomeTab: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        let home: MessengerHome
        let palette: Palette
        let fonts: Fonts
        let showsClose: Bool
        let onStart: () -> Void
        let onReload: () async -> Void
        let onOpenUpdates: () -> Void

        /// A section of the home, in the order it's drawn.
        private enum Section: Hashable { case recent, articles, news, update }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if layout.wide { wideTop } else { phoneTop }
                    if layout.wide {
                        let split = columns
                        HStack(alignment: .top, spacing: 20) {
                            column(split.0)
                            column(split.1)
                        }
                        .padding(.top, 8)
                    } else {
                        column(available([.recent, .articles, .news, .update]))
                    }
                    PoweredBy(palette: palette, fonts: fonts, strings: context.strings) { _ = context.openLink($0) }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 18)
                }
                .padding(.horizontal, layout.gutter)
                .padding(.top, layout.wide ? 16 : 0)
                .readableWidth()
            }
            .refreshable { await onReload() }
            // Over the messenger's backdrop, which runs on behind the status bar.
        }

        /// The phone's top: the logo and close, the greeting, the button.
        @ViewBuilder private var phoneTop: some View {
            HStack(spacing: 12) {
                LogoTile(palette: palette, settings: home.settings, size: 40)
                // The name beside the logo, as in the Flutter SDK and on the web.
                Text(home.settings.name.trimmingCharacters(in: .whitespaces))
                    .font(fonts.font(17, .semibold, relativeTo: .headline)).foregroundColor(palette.text).lineLimit(1)
                Spacer()
                if showsClose { CloseButton() }
            }
            .padding(.top, 12)
            greeting.padding(.top, 32)
            start.padding(.top, 24)
            availability
        }

        /// The tablet's top: the name (the logo is on the rail) and close, the greeting,
        /// and the button in the first column.
        @ViewBuilder private var wideTop: some View {
            HStack {
                Text(home.settings.name.trimmingCharacters(in: .whitespaces))
                    .font(fonts.font(15, .semibold, relativeTo: .headline)).foregroundColor(palette.text).lineLimit(1)
                Spacer()
                if showsClose { CloseButton() }
            }
            .frame(minHeight: 44)
            greeting.padding(.top, 16)
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 0) {
                    start
                    availability
                }
                .frame(maxWidth: .infinity)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
            .padding(.top, 24)
        }

        private var greeting: some View {
            VStack(alignment: .leading, spacing: 0) {
                GreetingText(greeting: home.settings.greeting, font: fonts.font(28, .medium, relativeTo: .largeTitle), size: 30, color: palette.text)
                    .accessibilityAddTraits(.isHeader)
                // As in Flutter: the greeting's second line, not the workspace's intro.
                Text(context.strings.startCardTitle)
                    .font(fonts.font(28, .medium, relativeTo: .largeTitle))
                    .foregroundColor(palette.muted)
            }
        }

        private var start: some View {
            Button(action: onStart) {
                HStack(spacing: 12) {
                    Text(context.strings.newConversation)
                    Spacer(minLength: 0)
                    Image(systemName: "paperplane").accessibilityHidden(true)
                }
            }
            .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
        }

        /// Conversations and news first, help and updates second; when one side would be
        /// empty, the sections share the two columns in turn.
        private var columns: ([Section], [Section]) {
            let first = available([.recent, .news]), second = available([.articles, .update])
            if !first.isEmpty, !second.isEmpty { return (first, second) }
            let all = first + second
            return (all.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), all.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
        }

        private func available(_ sections: [Section]) -> [Section] {
            sections.filter { section in
                switch section {
                case .recent: return !home.conversations.isEmpty
                case .articles: return home.hasHelp && !home.featured.isEmpty
                case .news: return !home.posts.isEmpty
                case .update: return !home.changelog.isEmpty
                }
            }
        }

        private func column(_ sections: [Section]) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sections, id: \.self) { section in
                    self.section(section).padding(.top, 24)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }

        @ViewBuilder private var availability: some View {
            let s = home.settings
            let status = s.aiAgentName != nil && !s.teamOnline ? context.strings.aiAnswersNow(s.aiAgentName!) : s.expectedReply
            if !status.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(s.teamOnline || s.aiAgentName != nil ? Palette.online : Palette.away).frame(width: 8, height: 8)
                    Text(status).font(fonts.footnote).foregroundColor(palette.muted)
                }
                .padding(.top, 10)
                .padding(.leading, 4)
                .accessibilityElement(children: .combine)
            }
        }

        @ViewBuilder private func section(_ section: Section) -> some View {
            switch section {
            case .recent:
                if let recent = home.conversations.first(where: \.unread) ?? home.conversations.first {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel(palette: palette, fonts: fonts, text: context.strings.recentMessage)
                        NavigationLink {
                            ConversationScreen(context: context, conversationId: recent.id, showsClose: false).modifier(PushedChat())
                        } label: {
                            Card(palette: palette) { ConversationRow(conversation: recent, palette: palette, fonts: fonts, showDivider: false) }
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .articles:
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(palette: palette, fonts: fonts, text: context.strings.featured)
                    Card(palette: palette) {
                        ForEach(Array(home.featured.prefix(3).enumerated()), id: \.element.id) { i, article in
                            NavigationLink {
                                ArticleScreen(articleId: article.id, title: article.title, url: article.url, showsBack: true)
                            } label: {
                                RowLabel(palette: palette, fonts: fonts, icon: "doc.text", title: article.title, showDivider: i < min(home.featured.count, 3) - 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            case .news:
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(palette: palette, fonts: fonts, text: context.strings.latestNews)
                    Card(palette: palette) {
                        ForEach(Array(home.posts.prefix(3).enumerated()), id: \.element.id) { i, post in
                            NavigationLink {
                                PostScreen(postId: post.id, title: post.title)
                            } label: {
                                RowLabel(palette: palette, fonts: fonts, title: post.title, subtitle: post.excerpt, showDivider: i < min(home.posts.count, 3) - 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            case .update:
                if let entry = home.changelog.first {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel(palette: palette, fonts: fonts, text: context.strings.latestUpdates)
                        NavigationLink {
                            ChangelogEntryScreen(entryId: entry.id, title: entry.title)
                        } label: {
                            ChangelogCard(entry: entry, media: home.changelogMedia, palette: palette, fonts: fonts)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// `CardRow`'s look, for a `NavigationLink` label.
    struct RowLabel: View {
        let palette: Palette
        let fonts: Fonts
        var icon: String?
        let title: String
        var subtitle: String?
        var trailing: String?
        var showDivider = true

        var body: some View {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundColor(palette.muted).frame(width: 22).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(fonts.bodyMedium).foregroundColor(palette.text).multilineTextAlignment(.leading)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(fonts.footnote).foregroundColor(palette.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if let trailing { Text(trailing).font(fonts.footnote).foregroundColor(palette.muted) }
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold)).foregroundColor(palette.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showDivider { Rectangle().fill(palette.divider).frame(height: 1).padding(.leading, 16) }
            }
        }
    }

    /// A conversation in a list: the latest message, when, and whether it's unread.
    struct ConversationRow: View {
        @EnvironmentObject var context: SDKContext
        let conversation: Conversation
        let palette: Palette
        let fonts: Fonts
        var showDivider = true
        /// The icon grows with the text size.
        @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 38

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(palette.brandTint)
                    Image(systemName: "bubble.left.fill").font(.system(size: min(iconSize, 57) * 0.4)).foregroundColor(palette.onBrandTint)
                }
                .frame(width: min(iconSize, 57), height: min(iconSize, 57))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(title).font(conversation.unread ? fonts.headline : fonts.bodyMedium).foregroundColor(palette.text).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(context.strings.ago(conversation.lastMessageAt)).font(fonts.caption).foregroundColor(palette.muted)
                    }
                    HStack {
                        Text(preview).font(fonts.footnote).foregroundColor(conversation.unread ? palette.text : palette.muted).lineLimit(2)
                        Spacer(minLength: 6)
                        if conversation.unread { Circle().fill(palette.brand).frame(width: 9, height: 9).accessibilityLabel(Text(context.strings.unreadReply)) }
                    }
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showDivider { Rectangle().fill(palette.divider).frame(height: 1).padding(.leading, 64) }
            }
            .accessibilityElement(children: .combine)
        }

        private var title: String {
            if let subject = conversation.subject, !subject.isEmpty { return subject }
            return context.strings.conversationWithLabel(context.settings?.name ?? "")
        }

        private var preview: String {
            let text = conversation.lastMessagePreview ?? ""
            return conversation.lastMessageAuthor == .user ? "\(context.strings.you): \(text)" : text
        }
    }

    /// The user's conversations, newest first, with "Send us a message".
    struct ConversationListView: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @StateObject private var loader = Loader<[Conversation]>()
        @State private var startingNew = false
        let revision: Int
        var showsBack = false
        var showsClose = true
        /// "Send us a message". Nil pushes a new chat over the list (the chat's History).
        let onNew: (() -> Void)?

        init(revision: Int, showsBack: Bool = false, showsClose: Bool = true, onNew: (() -> Void)?) {
            self.revision = revision
            self.showsBack = showsBack
            self.showsClose = showsClose
            self.onNew = onNew
        }

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: context.strings.messengerTitle, showsBack: showsBack, showsClose: showsClose, hidesHeader: loader.value == nil && loader.error == nil) {
                    if let list = loader.value {
                        if list.isEmpty {
                            VStack(spacing: 16) {
                                Spacer()
                                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 36)).foregroundColor(palette.muted).accessibilityHidden(true)
                                Text(context.strings.noConversations).font(fonts.body).foregroundColor(palette.muted)
                                Spacer()
                            }
                        } else {
                            ScrollView {
                                Card(palette: palette) {
                                    ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                                        NavigationLink {
                                            ConversationScreen(context: context, conversationId: c.id, showsClose: false).modifier(PushedChat())
                                        } label: {
                                            ConversationRow(conversation: c, palette: palette, fonts: fonts, showDivider: i < list.count - 1)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, layout.gutter)
                                .padding(.vertical, 16)
                                .readableWidth()
                            }
                            .refreshable { await load() }
                        }
                    } else if let error = loader.error {
                        ErrorStateView(error: error) { Task { @MainActor in await load() } }
                    } else {
                        LoadingView()
                    }
                    if loader.value != nil || loader.error != nil {
                        Button(context.strings.newConversation) {
                            if let onNew { onNew() } else { startingNew = true }
                        }
                        .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                        .padding(.horizontal, layout.gutter)
                        .padding(.vertical, 16)
                        .readableWidth()
                    }
                }
                .background(
                    NavigationLink(isActive: $startingNew) {
                        ConversationScreen(context: context, showsClose: false).modifier(PushedChat())
                    } label: { EmptyView() }
                    .hidden()
                )
            }
            .onAppear { Task { @MainActor in await load() } }
            .onChange(of: revision) { _ in Task { @MainActor in await load() } }
        }

        private func load() async {
            let client = context.client
            await loader.load { try await client.conversations.list() }
            if let list = loader.value { Agent44Runtime.shared.updateUnread(from: list) }
        }
    }
#endif
