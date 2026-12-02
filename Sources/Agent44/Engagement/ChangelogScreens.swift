#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// The changelog: every update for this app version and platform, newest first, with
    /// "Load more".
    struct ChangelogView: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @State private var entries: [ChangelogEntry] = []
        @State private var media = MediaResolver.none
        @State private var next: String?
        @State private var loaded = false
        @State private var loadingMore = false
        @State private var error: Error?
        var showsClose = true
        /// The title, when it isn't "What's new": the messenger's tab says "Latest updates".
        var title: String?

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: title ?? context.strings.changelogTitle, showsClose: showsClose, hidesHeader: !loaded && error == nil) {
                    if !loaded, let error {
                        ErrorStateView(error: error) { Task { @MainActor in await load(reset: true) } }
                    } else if !loaded {
                        LoadingView()
                    } else if entries.isEmpty {
                        VStack { Spacer(); Text(context.strings.changelogEmpty).font(fonts.body).foregroundColor(palette.muted); Spacer() }
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if let latest = entries.first {
                                    NavigationLink {
                                        ChangelogEntryScreen(entryId: latest.id, title: latest.title)
                                    } label: {
                                        FeaturedChangelogEntry(entry: latest, media: media, palette: palette, fonts: fonts)
                                    }
                                    .buttonStyle(PressedRowStyle(palette: palette, radius: 16))
                                }
                                if entries.count > 1 {
                                    SectionLabel(palette: palette, fonts: fonts, text: context.strings.earlier)
                                        .padding(.horizontal, -4)
                                        .padding(.top, 28)
                                        .padding(.bottom, -4)
                                    ForEach(entries.dropFirst()) { entry in
                                        NavigationLink {
                                            ChangelogEntryScreen(entryId: entry.id, title: entry.title)
                                        } label: {
                                            EarlierChangelogRow(entry: entry, palette: palette, fonts: fonts)
                                        }
                                        .buttonStyle(PressedRowStyle(palette: palette, radius: 12, outset: (10, 0)))
                                    }
                                }
                                if loaded, let error {
                                    // The next page (or a refresh) failed: why, and a retry for the next page.
                                    VStack(spacing: 12) {
                                        Text(context.describe(error)).font(fonts.footnote).foregroundColor(Palette.danger).multilineTextAlignment(.center)
                                        if next != nil {
                                            Button(context.strings.retry) { Task { @MainActor in await load(reset: false) } }
                                                .buttonStyle(SoftButtonStyle(palette: palette, fonts: fonts))
                                                .disabled(loadingMore)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 16)
                                } else if next != nil {
                                    // No button: the next page loads as this spinner scrolls into view.
                                    ProgressView()
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 20)
                                        .accessibilityLabel(context.strings.loadMore)
                                        .onAppear { if !loadingMore { Task { @MainActor in await load(reset: false) } } }
                                        // A new cursor is a new spinner, so it asks again if it's still on screen.
                                        .id(next)
                                }
                                PoweredBy(palette: palette, fonts: fonts, strings: context.strings) { _ = context.openLink($0) }
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 14)
                            }
                            .padding(.horizontal, layout.gutter)
                            .padding(.vertical, 16)
                            .readableWidth()
                        }
                        .refreshable { await load(reset: true) }
                    }
                }
            }
            .task { if !loaded { await load(reset: true) } }
        }

        private func load(reset: Bool) async {
            if !reset && loadingMore { return }
            let engagement = context.client.engagement
            if !reset { loadingMore = true }
            error = nil
            var shown: [String] = []
            do {
                let page = try await engagement.changelog(before: reset ? nil : next, limit: 10)
                entries = reset ? page.entries : entries + page.entries.filter { e in !entries.contains { $0.id == e.id } }
                media = page.media
                next = page.nextBefore
                loaded = true
                shown = page.entries.map(\.id)
            } catch {
                self.error = error
            }
            loadingMore = false
            for id in shown { await engagement.trackChangelog(id, .shown) }
        }
    }

    /// The newest update, at the top of the changelog: its main image (else its first
    /// image), labels and date, title and a two-line summary, with no card around it.
    struct FeaturedChangelogEntry: View {
        @EnvironmentObject var context: SDKContext
        let entry: ChangelogEntry
        let media: MediaResolver
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if let src = entry.cardImageSrc, let url = media.resolve(src, width: 720, scale: UIScreen.main.scale) {
                    Color.clear
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(RemoteImage(url: url, placeholder: palette.chip))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityHidden(true)
                        .padding(.bottom, 4)
                }
                HStack(spacing: 6) {
                    LabelsRow(labels: entry.labels, palette: palette, fonts: fonts)
                    Text([entry.version.map { context.strings.versionLabel($0) }, context.strings.dayDate(entry.publishedAt)].compactMap { $0 }.joined(separator: " · "))
                        .font(fonts.footnote)
                        .foregroundColor(palette.muted)
                        .padding(.leading, entry.labels.isEmpty ? 0 : 2)
                }
                Text(entry.title)
                    .font(fonts.font(18, .semibold, relativeTo: .headline))
                    .foregroundColor(palette.text)
                    .multilineTextAlignment(.leading)
                let summary = entry.summary
                if !summary.isEmpty {
                    Text(summary).font(fonts.callout).foregroundColor(palette.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    /// An update in the changelog's "Earlier" list: its title on one line and its date at the end.
    struct EarlierChangelogRow: View {
        @EnvironmentObject var context: SDKContext
        let entry: ChangelogEntry
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.title).font(fonts.font(15, .medium, relativeTo: .callout)).foregroundColor(palette.text).lineLimit(1)
                Spacer(minLength: 0)
                Text(context.strings.dayDate(entry.publishedAt)).font(fonts.footnote).foregroundColor(palette.muted)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    /// A row with no card that tints while pressed.
    struct PressedRowStyle: ButtonStyle {
        let palette: Palette
        let radius: CGFloat
        /// How far the tint reaches past the label, sideways and up and down.
        var outset: (h: CGFloat, v: CGFloat) = (6, 6)

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(configuration.isPressed ? palette.chip : Color.clear)
                        .padding(.horizontal, -outset.h)
                        .padding(.vertical, -outset.v)
                )
        }
    }

    /// An update as a card: its image, labels, title, a summary and the date.
    struct ChangelogCard: View {
        @EnvironmentObject var context: SDKContext
        let entry: ChangelogEntry
        let media: MediaResolver
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            Card(palette: palette) {
                if let src = entry.cardImageSrc, let url = media.resolve(src, width: 640, scale: UIScreen.main.scale) {
                    RemoteImage(url: url, placeholder: palette.chip).frame(height: 160).clipped().accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    LabelsRow(labels: entry.labels, palette: palette, fonts: fonts)
                    Text(entry.title).font(fonts.headline).foregroundColor(palette.text).multilineTextAlignment(.leading)
                    let summary = entry.summary
                    if !summary.isEmpty { Text(summary).font(fonts.callout).foregroundColor(palette.muted).lineLimit(3).multilineTextAlignment(.leading) }
                    HStack(spacing: 6) {
                        Text(context.strings.dayDate(entry.publishedAt)).font(fonts.caption).foregroundColor(palette.muted)
                        if let version = entry.version {
                            Text("·").foregroundColor(palette.muted)
                            Text(context.strings.versionLabel(version)).font(fonts.caption).foregroundColor(palette.muted)
                        }
                    }
                }
                .padding(16)
            }
            .accessibilityElement(children: .combine)
        }
    }

    struct LabelsRow: View {
        @EnvironmentObject var context: SDKContext
        let labels: [String]
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            if !labels.isEmpty {
                HStack(spacing: 6) {
                    ForEach(labels, id: \.self) { label in
                        // "New" in the brand colour, the others grey.
                        Pill(
                            text: context.strings.changelogLabel(label),
                            background: label == "new" ? palette.brandTint : palette.chip,
                            foreground: label == "new" ? palette.onBrandTint : palette.text,
                            fonts: fonts
                        )
                    }
                }
            }
        }
    }

    /// One update, its whole body.
    struct ChangelogEntryScreen: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @StateObject private var loader = Loader<(ChangelogEntry, MediaResolver)>()
        let entryId: String
        let title: String?
        var showsBack = true

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: title ?? context.strings.whatsNew, showsBack: showsBack, showsClose: !showsBack) {
                    if let value = loader.value {
                        let entry = value.0
                        let media = value.1
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                MainImage(src: entry.image, media: media, palette: palette)
                                LabelsRow(labels: entry.labels, palette: palette, fonts: fonts)
                                Text(entry.title).font(fonts.title).foregroundColor(palette.text).accessibilityAddTraits(.isHeader)
                                HStack(spacing: 6) {
                                    Text(context.strings.dayDate(entry.publishedAt))
                                    if let v = entry.version { Text("· \(context.strings.versionLabel(v))") }
                                }
                                .font(fonts.footnote).foregroundColor(palette.muted)
                                if let doc = entry.doc { DocView(doc: doc, media: media) }
                            }
                            .padding(.horizontal, layout.gutter)
                            .padding(.vertical, 16)
                            .readableWidth()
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

        private func load() async {
            let engagement = context.client.engagement
            let id = entryId
            await loader.load { try await engagement.changelogEntry(id) }
            guard loader.value != nil else { return }
            await engagement.trackChangelog(id, .shown)
            await engagement.trackChangelog(id, .clicked)
        }
    }

    /// An update's or post's main image above its title: 16:9, rounded. Nothing without one.
    struct MainImage: View {
        let src: String?
        let media: MediaResolver
        let palette: Palette

        var body: some View {
            if let url = media.resolve(src, width: 640, scale: UIScreen.main.scale) {
                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay(RemoteImage(url: url, placeholder: palette.chip))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
    }

    /// One post from the messenger's news.
    struct PostScreen: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.messengerLayout) private var layout
        @StateObject private var loader = Loader<(Post, MediaResolver)>()
        let postId: String
        let title: String?
        var showsBack = true

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: title ?? context.strings.latestNews, showsBack: showsBack, showsClose: !showsBack) {
                    if let value = loader.value {
                        let post = value.0
                        let media = value.1
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                MainImage(src: post.image, media: media, palette: palette)
                                Text(post.title).font(fonts.title).foregroundColor(palette.text).accessibilityAddTraits(.isHeader)
                                Text(context.strings.dayDate(post.publishedAt)).font(fonts.footnote).foregroundColor(palette.muted)
                                if let doc = post.doc { DocView(doc: doc, media: media) }
                            }
                            .padding(.horizontal, layout.gutter)
                            .padding(.vertical, 16)
                            .readableWidth()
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

        private func load() async {
            let engagement = context.client.engagement
            let id = postId
            await loader.load { try await engagement.post(id) }
            guard loader.value != nil else { return }
            await engagement.trackPost(id, .shown)
            await engagement.trackPost(id, .clicked)
        }
    }
#endif
