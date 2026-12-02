#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    struct HelpHome {
        let info: HelpCenterInfo?
        let collections: [HelpCollection]
        let articles: [HelpArticleSummary]
        let featured: [HelpArticleSummary]
    }

    /// The help center: search, tabs, collections and articles, with "Talk to the team".
    struct HelpCenterView: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @StateObject private var loader = Loader<HelpHome>()
        @State private var tabId: String?
        var showsClose = true
        var showFeatured = true

        init(tabId: String? = nil, showsClose: Bool = true, showFeatured: Bool = true) {
            _tabId = State(initialValue: tabId)
            self.showsClose = showsClose
            self.showFeatured = showFeatured
        }

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: context.strings.helpTitle, showsClose: showsClose, hidesHeader: loader.value == nil && loader.error == nil) {
                    if let home = loader.value {
                        if home.info == nil {
                            EmptyHelp(palette: palette, fonts: fonts)
                        } else {
                            content(home, palette: palette, fonts: fonts)
                        }
                    } else if let error = loader.error {
                        ErrorStateView(error: error) { Task { @MainActor in await load() } }
                    } else {
                        LoadingView()
                    }
                }
            }
            .task { await load() }
        }

        private func content(_ home: HelpHome, palette: Palette, fonts: Fonts) -> some View {
            let tabs = home.info?.tabs ?? []
            let top = home.collections.filter { $0.parentId == nil }
            let loose = home.articles.filter { $0.collectionId == nil }
            return ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NavigationLink {
                        HelpSearchScreen(showsBack: true)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundColor(palette.muted).accessibilityHidden(true)
                            Text(home.info?.searchPlaceholder ?? context.strings.searchHelp).font(fonts.body).foregroundColor(palette.muted)
                            Spacer()
                        }
                        .padding(.horizontal, 20)
                        .frame(minHeight: 52)
                        .background(Capsule().fill(palette.card))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(context.strings.searchHelp)

                    if tabs.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(tabs) { t in
                                    let selected = (tabId ?? tabs.first?.id) == t.id
                                    Button {
                                        tabId = t.id
                                        Task { @MainActor in await load() }
                                    } label: {
                                        Text(t.name)
                                            .font(fonts.font(14, .medium, relativeTo: .subheadline))
                                            .foregroundColor(selected ? palette.onStrong : palette.muted)
                                            .padding(.horizontal, 14)
                                            .frame(minHeight: 36)
                                            .background(Capsule().fill(selected ? palette.strong : palette.card))
                                            // 36 points on screen, 44 to tap.
                                            .padding(.vertical, 4)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                                }
                            }
                        }
                    }

                    if showFeatured, !home.featured.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            SectionLabel(palette: palette, fonts: fonts, text: context.strings.featured)
                            ArticleList(articles: Array(home.featured.prefix(5)), palette: palette, fonts: fonts)
                        }
                    }

                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(top) { c in
                                NavigationLink {
                                    CollectionScreen(collection: c, all: home.collections)
                                } label: {
                                    CollectionRow(collection: c, palette: palette, fonts: fonts)
                                }
                                .buttonStyle(PressedRowStyle(palette: palette, radius: 14, outset: (10, 0)))
                            }
                        }
                    }

                    if !loose.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            SectionLabel(palette: palette, fonts: fonts, text: context.strings.articles)
                            ArticleList(articles: loose, palette: palette, fonts: fonts)
                        }
                    }

                    // A help center (or a tab of it) with nothing published yet.
                    if top.isEmpty, loose.isEmpty, !showFeatured || home.featured.isEmpty {
                        EmptyHelp(palette: palette, fonts: fonts).padding(.vertical, 24)
                    }

                    if context.onContactTeam != nil {
                        ContactTeamCard(palette: palette, fonts: fonts, articleId: nil)
                    }

                    PoweredBy(palette: palette, fonts: fonts, strings: context.strings) { _ = context.openLink($0) }
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, layout.gutter)
                .padding(.vertical, 16)
                .readableWidth()
            }
            .refreshable { await load() }
        }

        private func load() async {
            let help = context.client.help
            let tab = tabId
            let featured = showFeatured
            await loader.load {
                guard let info = try await help.info() else { return HelpHome(info: nil, collections: [], articles: [], featured: []) }
                let current = tab ?? info.tabs.first?.id
                async let collections: [HelpCollection] = try help.collections(tabId: current)
                async let articles: [HelpArticleSummary] = try help.articles(tabId: current)
                async let top: [HelpArticleSummary] = featured ? ((try? await help.articles(featured: true)) ?? []) : []
                return HelpHome(info: info, collections: try await collections, articles: try await articles, featured: await top)
            }
        }
    }

    /// A collection: its sub-collections and articles.
    struct CollectionScreen: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @StateObject private var loader = Loader<[HelpArticleSummary]>()
        let collection: HelpCollection
        let all: [HelpCollection]

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: collection.name, showsBack: true, showsClose: false) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if let description = collection.description, !description.isEmpty {
                                Text(description).font(fonts.body).foregroundColor(palette.muted)
                            }
                            let children = all.filter { $0.parentId == collection.id }
                            if !children.isEmpty {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(children) { c in
                                        NavigationLink {
                                            CollectionScreen(collection: c, all: all)
                                        } label: {
                                            CollectionRow(collection: c, palette: palette, fonts: fonts)
                                        }
                                        .buttonStyle(PressedRowStyle(palette: palette, radius: 14, outset: (10, 0)))
                                    }
                                }
                            }
                            if let articles = loader.value {
                                if !articles.isEmpty {
                                    ArticleList(articles: articles, palette: palette, fonts: fonts)
                                } else if children.isEmpty {
                                    EmptyHelp(palette: palette, fonts: fonts).padding(.vertical, 24)
                                }
                            } else if let error = loader.error {
                                ErrorStateView(error: error) { Task { @MainActor in await load() } }
                            } else {
                                ProgressView().frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.horizontal, layout.gutter)
                        .padding(.vertical, 16)
                        .readableWidth()
                    }
                }
            }
            .task { await load() }
        }

        private func load() async {
            let help = context.client.help
            let id = collection.id
            await loader.load { try await help.articles(collectionId: id) }
        }
    }

    /// No articles here: an icon and `noArticles`.
    struct EmptyHelp: View {
        @EnvironmentObject var context: SDKContext
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 32)).foregroundColor(palette.muted).accessibilityHidden(true)
                Text(context.strings.noArticles).font(fonts.body).foregroundColor(palette.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    /// A collection on the page, with no card around it: its name, description and article
    /// count, and a chevron.
    struct CollectionRow: View {
        @EnvironmentObject var context: SDKContext
        let collection: HelpCollection
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(collection.name).font(fonts.font(16, .semibold, relativeTo: .headline)).foregroundColor(palette.text)
                    if let description = collection.description, !description.isEmpty {
                        Text(description).font(fonts.callout).foregroundColor(palette.muted).lineLimit(3).padding(.top, 4)
                    }
                    Text(context.strings.articleCountLabel(collection.articleCount)).font(fonts.footnote).foregroundColor(palette.muted).padding(.top, 6)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold)).foregroundColor(palette.muted).accessibilityHidden(true)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    /// Articles as rows on the page, with no card around them, each opening its page.
    struct ArticleList: View {
        let articles: [HelpArticleSummary]
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(articles) { a in
                    NavigationLink {
                        ArticleScreen(articleId: a.id, title: a.title, url: a.url, showsBack: true)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text").foregroundColor(palette.muted).accessibilityHidden(true)
                            Text(a.title).font(fonts.font(15, .medium, relativeTo: .callout)).foregroundColor(palette.text).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold)).foregroundColor(palette.muted).accessibilityHidden(true)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedRowStyle(palette: palette, radius: 12, outset: (10, 0)))
                }
            }
        }
    }

    /// "Can't find it?" with "Talk to the team".
    struct ContactTeamCard: View {
        @EnvironmentObject var context: SDKContext
        let palette: Palette
        let fonts: Fonts
        let articleId: String?

        var body: some View {
            Card(palette: palette, padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(context.strings.cantFindIt).font(fonts.headline).foregroundColor(palette.text)
                    Button(context.strings.contactTeam) {
                        let help = context.client.help
                        let id = articleId
                        Task { @MainActor in await help.trackContactClick(id) }
                        context.onContactTeam?()
                    }
                    .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                }
            }
        }
    }

    /// Full-text search of the help center, as you type.
    struct HelpSearchScreen: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @State private var query: String
        @State private var results: [HelpArticleSummary] = []
        @State private var error: Error?
        @State private var searching = false
        @State private var searched = false
        @FocusState private var focused: Bool
        @Environment(\.presentationMode) private var presentation
        var showsBack = false
        /// Opened from a chat's top bar: "Talk to the team" goes back to that chat.
        var returnsToChat = false

        init(query: String = "", showsBack: Bool = false, returnsToChat: Bool = false) {
            _query = State(initialValue: query)
            self.showsBack = showsBack
            self.returnsToChat = returnsToChat
        }

        private var canContact: Bool { returnsToChat || context.onContactTeam != nil }

        private func contactTeam() {
            if returnsToChat { presentation.wrappedValue.dismiss() } else { context.onContactTeam?() }
        }

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: context.strings.searchTitle, showsBack: showsBack, showsClose: !showsBack) {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundColor(palette.muted).accessibilityHidden(true)
                            TextField(context.strings.searchHelp, text: $query)
                                .font(fonts.body)
                                .focused($focused)
                                .submitLabel(.search)
                                .disableAutocorrection(true)
                            if !query.isEmpty {
                                Button {
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(palette.muted)
                                        .padding(12).contentShape(Rectangle()).padding(-12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(context.strings.clearSearch)
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
                        .padding(.horizontal, layout.gutter)
                        .readableWidth()

                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                if let error {
                                    ErrorStateView(error: error) { Task { @MainActor in await search(query) } }
                                } else if searching, results.isEmpty {
                                    ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
                                } else if searched, results.isEmpty, query.trimmingCharacters(in: .whitespaces).count >= 2 {
                                    Text(context.strings.noResults).font(fonts.body).foregroundColor(palette.muted).frame(maxWidth: .infinity).padding(.top, 24)
                                } else if !results.isEmpty {
                                    Card(palette: palette) {
                                        ForEach(Array(results.enumerated()), id: \.element.id) { i, a in
                                            NavigationLink {
                                                ArticleScreen(articleId: a.id, title: a.title, url: a.url, showsBack: true)
                                            } label: {
                                                SearchRow(article: a, palette: palette, fonts: fonts, showDivider: i < results.count - 1)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                if searched, context.settings?.helpCenter?.aiAnswers == true || canContact {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(context.strings.cantFindIt).font(fonts.headline).foregroundColor(palette.text)
                                        if context.settings?.helpCenter?.aiAnswers == true {
                                            NavigationLink {
                                                AskAiScreen(question: query, showsBack: true)
                                            } label: {
                                                Text(context.strings.askAi).frame(maxWidth: .infinity)
                                            }
                                            .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                                        }
                                        if canContact {
                                            Button(context.strings.contactTeam) { contactTeam() }
                                                .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, layout.gutter)
                            .padding(.vertical, 16)
                            .readableWidth()
                        }
                    }
                }
            }
            .onAppear { focused = query.isEmpty }
            .task(id: query) {
                // Waits for typing to pause; a newer query cancels this one.
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                await search(query)
            }
        }

        private func search(_ q: String) async {
            searching = true
            error = nil
            do {
                let found = try await context.client.help.search(q)
                guard q == query else { return }
                results = found
                searched = q.trimmingCharacters(in: .whitespaces).count >= 2
            } catch {
                guard q == query else { return }
                self.error = error
            }
            searching = false
        }
    }

    /// A search result: the title and the text around the match, the match in bold.
    struct SearchRow: View {
        let article: HelpArticleSummary
        let palette: Palette
        let fonts: Fonts
        var showDivider = true

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(article.title).font(fonts.bodyMedium).foregroundColor(palette.text)
                if let snippet = article.snippet ?? article.excerpt {
                    Text(Self.highlighted(snippet, palette: palette)).font(fonts.footnote).foregroundColor(palette.muted).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showDivider { Rectangle().fill(palette.divider).frame(height: 1).padding(.leading, 14) }
            }
        }

        /// Matches between « and » in bold.
        static func highlighted(_ snippet: String, palette: Palette) -> AttributedString {
            var out = AttributedString()
            var inMatch = false
            var current = ""
            func flush() {
                guard !current.isEmpty else { return }
                var piece = AttributedString(current)
                if inMatch {
                    piece.inlinePresentationIntent = .stronglyEmphasized
                    piece.foregroundColor = palette.text
                }
                out += piece
                current = ""
            }
            for ch in snippet {
                if ch == "«" { flush(); inMatch = true } else if ch == "»" { flush(); inMatch = false } else { current.append(ch) }
            }
            flush()
            return out
        }
    }

    /// Ask AI: an answer written from the help articles, streamed, with its sources.
    struct AskAiScreen: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @State private var question: String
        @State private var asked: String?
        @State private var answer = ""
        @State private var sources: [AskSource] = []
        @State private var state: AskState = .idle
        @State private var task: Task<Void, Never>?
        var showsBack = false

        enum AskState: Equatable { case idle, asking, done(answered: Bool), failed(AskFailed) }

        init(question: String?, showsBack: Bool = false) {
            _question = State(initialValue: question ?? "")
            self.showsBack = showsBack
        }

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: context.strings.askAi, showsBack: showsBack, showsClose: !showsBack) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if let asked {
                                Text(asked).font(fonts.headline).foregroundColor(palette.text)
                                answerView(palette: palette, fonts: fonts)
                            } else {
                                Text(context.strings.askQuestion).font(fonts.title).foregroundColor(palette.text)
                            }
                        }
                        .padding(.horizontal, layout.gutter)
                        .padding(.vertical, 16)
                        .readableWidth()
                    }
                    HStack(spacing: 8) {
                        TextField(context.strings.askAiHint, text: $question)
                            .font(fonts.body)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 20).fill(palette.page))
                            .submitLabel(.send)
                            .onSubmit(ask)
                        Button(action: ask) {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).foregroundColor(palette.strong)
                                .tapTarget()
                        }
                        .disabled(question.trimmingCharacters(in: .whitespaces).count < 3 || state == .asking)
                        .accessibilityLabel(context.strings.send)
                    }
                    .padding(12)
                    .background(palette.card.ignoresSafeArea(edges: .bottom))
                }
            }
            .onAppear { if !question.isEmpty, asked == nil { ask() } }
            .onDisappear { task?.cancel() }
        }

        @ViewBuilder
        private func answerView(palette: Palette, fonts: Fonts) -> some View {
            if !answer.isEmpty {
                Text(Self.cited(answer, sources: sources, strings: context.strings, palette: palette))
                    .font(fonts.body).foregroundColor(palette.text).textSelection(.enabled)
            } else if state == .asking {
                HStack(spacing: 8) { ProgressView(); Text("…").foregroundColor(palette.muted) }
            }
            if !sources.isEmpty, state != .asking || !answer.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(context.strings.sources).font(fonts.caption).foregroundColor(palette.muted)
                    // An article cited under two numbers (two of its sections) is listed once.
                    ForEach(AskSource.unique(sources), id: \.n) { s in
                        Button {
                            if let id = s.articleId { Agent44.showArticle(id) } else { context.openLink(s.href) }
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(s.n)").font(fonts.caption).foregroundColor(palette.onBrandTint).frame(width: 18, height: 18).background(Circle().fill(palette.brandTint))
                                Text(s.title).font(fonts.footnote).foregroundColor(palette.brandText).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(context.strings.citationLabel(s.n, title: s.title))
                    }
                }
            }
            switch state {
            case .done(let answered) where !answered:
                Text(context.strings.askAiNoAnswer).font(fonts.body).foregroundColor(palette.muted)
                contact(palette: palette, fonts: fonts)
            case .failed(let failure):
                Text(failure.reason == .interrupted ? context.strings.askAiInterrupted : failure.reason == .network ? context.strings.offline : failure.message)
                    .font(fonts.body).foregroundColor(palette.muted)
                Button(context.strings.retry) {
                    question = asked ?? question
                    ask()
                }
                .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                contact(palette: palette, fonts: fonts)
            default:
                EmptyView()
            }
        }

        @ViewBuilder
        private func contact(palette: Palette, fonts: Fonts) -> some View {
            if context.onContactTeam != nil {
                Button(context.strings.contactTeam) {
                    let help = context.client.help
                    Task { @MainActor in await help.trackContactClick(nil) }
                    context.onContactTeam?()
                }
                .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
            }
        }

        private func ask() {
            let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 3 else { return }
            task?.cancel()
            asked = q
            answer = ""
            sources = []
            state = .asking
            question = ""
            let stream = context.client.help.ask(q)
            task = Task { @MainActor in
                for await event in stream {
                    switch event {
                    case .sources(let list):
                        // A second, empty list after text means the model declined: clear it.
                        if list.isEmpty, !answer.isEmpty { answer = "" }
                        sources = list
                    case .delta(let text): answer += text
                    case .done(let answered, _):
                        state = .done(answered: answered)
                        if !answered { answer = "" }
                    case .failed(let failure): state = .failed(failure)
                    }
                }
                if state == .asking { state = .failed(AskFailed(limited: false, message: "", reason: .interrupted)) }
                UIAccessibility.post(notification: .announcement, argument: answer.isEmpty ? nil : AnswerText.plain(answer))
            }
        }

        /// The answer in the Markdown subset `AnswerText` reads (bold, inline code, bullets,
        /// headings), with its `[n]` citations as links to their sources. Never raw markup.
        static func cited(_ text: String, sources: [AskSource], strings: Agent44Strings, palette: Palette) -> AttributedString {
            var out = AttributedString()
            for span in AnswerText.spans(text) {
                switch span {
                case .text(let t):
                    out += AttributedString(t)
                case .bold(let t):
                    var piece = AttributedString(t)
                    piece.inlinePresentationIntent = .stronglyEmphasized
                    out += piece
                case .code(let t):
                    var piece = AttributedString(t)
                    piece.font = .system(.callout, design: .monospaced)
                    piece.backgroundColor = palette.chip
                    out += piece
                case .citation(let n):
                    var piece = AttributedString("[\(n)]")
                    if let source = sources.first(where: { $0.n == n }), let url = URL(string: source.href) {
                        piece.link = url
                        piece.foregroundColor = palette.brandText
                    }
                    out += piece
                }
            }
            return out
        }
    }
#endif
