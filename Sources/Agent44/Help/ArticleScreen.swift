#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import WebKit
    import Agent44Core

    /// One help article: its page on the help center's website, in a web view, with "Talk
    /// to the team" under it.
    ///
    /// The first load follows redirects wherever they go (a custom domain, `www.` to the
    /// apex). After it, links to the help center's other pages (the article's host or the
    /// one the first load ended on) open in the same view over `https://`. The help
    /// center's contact link opens the SDK's chat instead. Links anywhere else open outside
    /// the app when the link rules allow them. The page is loaded with `?a44_embed=sdk`, so
    /// the help center leaves article views and contact taps to the SDK, which records them
    /// against the contact.
    struct ArticleScreen: View {
        @EnvironmentObject var context: SDKContext
        @StateObject private var web = ArticleWebModel()
        let articleId: String
        let title: String?
        let url: String?
        var showsBack = false

        var body: some View {
            PaletteReader { palette, fonts in
                ScreenScaffold(title: web.title ?? title ?? context.strings.helpTitle, showsBack: showsBack, showsClose: !showsBack) {
                    ZStack(alignment: .top) {
                        if let error = web.error {
                            ErrorStateView(error: error) { web.start(context: context, articleId: articleId, url: url) }
                        } else {
                            ArticleWebView(model: web, background: palette.raw.page.uiColor)
                        }
                        if let progress = web.progress, web.error == nil {
                            ProgressView(value: progress).progressViewStyle(.linear).tint(palette.brand)
                        }
                    }
                    if context.onContactTeam != nil {
                        Button(context.strings.contactTeam) { web.contactTeam(context: context) }
                            .buttonStyle(StrongButtonStyle(palette: palette, fonts: fonts))
                            .padding(16)
                            .background(palette.card.ignoresSafeArea(edges: .bottom))
                            .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
                    }
                }
            }
            .onAppear { web.start(context: context, articleId: articleId, url: url) }
        }
    }

    @MainActor
    final class ArticleWebModel: NSObject, ObservableObject, WKNavigationDelegate {
        @Published var title: String?
        @Published var error: Error?
        @Published var progress: Double?

        let webView: WKWebView = {
            let config = WKWebViewConfiguration()
            // Its own storage: nothing the page keeps reaches the app's other web views.
            config.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: .zero, configuration: config)
            view.allowsBackForwardNavigationGestures = true
            return view
        }()

        private weak var context: SDKContext?
        private var articleId = ""
        private var shownArticle = ""
        private var viewed = Set<String>()
        private var home: URL?
        /// The hosts whose pages open in the view: nil while the first load is in progress.
        private var siteHosts: Set<String>?
        private var upgrading: URL?
        private var contactURL: URL?
        private var started = false
        private var progressObservation: NSKeyValueObservation?

        static let embedParam = "a44_embed"

        func start(context: SDKContext, articleId: String, url: String?) {
            self.context = context
            self.articleId = articleId
            if !started {
                started = true
                shownArticle = articleId
                viewed = [articleId]
                webView.navigationDelegate = self
                progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    let value = view.estimatedProgress
                    Task { @MainActor in self?.progress = value < 1 ? value : nil }
                }
                let help = context.client.help
                Task { @MainActor in await help.trackView(articleId) }
                Task { @MainActor in await loadContactURL() }
            }
            error = nil
            progress = 0
            Task { @MainActor in
                do {
                    var page = Self.webPage(url)
                    if page == nil {
                        let article = try await context.client.help.article(articleId)
                        page = Self.webPage(article.summary.url)
                        if title == nil { title = article.title }
                    }
                    guard let page else { throw Agent44Error(context.strings.somethingWentWrong, statusCode: 404) }
                    open(page)
                } catch {
                    self.error = error
                }
            }
        }

        private func loadContactURL() async {
            guard let help = context?.client.help else { return }
            do {
                let info = try await help.info()
                if let raw = info?.contactUrl?.trimmingCharacters(in: .whitespaces), let url = URL(string: raw), url.scheme != nil { contactURL = url }
            } catch {
                Agent44Log.log("agent44: loading the help center's contact link failed: \(error)")
            }
        }

        func contactTeam(context: SDKContext) {
            let help = context.client.help
            let shown = shownArticle
            Task { @MainActor in await help.trackContactClick(shown) }
            context.onContactTeam?()
        }

        /// `url` when it's a whole web address, over `https://`, else nil.
        static func webPage(_ url: String?) -> URL? {
            guard let url, let parsed = URL(string: url.trimmingCharacters(in: .whitespaces)), isWeb(parsed) else { return nil }
            return secure(parsed)
        }

        static func isWeb(_ url: URL) -> Bool {
            let scheme = url.scheme?.lowercased()
            return (scheme == "https" || scheme == "http") && !(url.host ?? "").isEmpty
        }

        static func secure(_ url: URL) -> URL {
            guard url.scheme?.lowercased() != "https", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
            c.scheme = "https"
            if c.port == 80 { c.port = nil }
            return c.url ?? url
        }

        /// `page` with the SDK's embed marker added to its query.
        static func embedded(_ page: URL) -> URL {
            guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return page }
            var items = (c.queryItems ?? []).filter { $0.name != embedParam }
            items.append(URLQueryItem(name: embedParam, value: "sdk"))
            c.queryItems = items
            return c.url ?? page
        }

        private var helpHosts: Set<String> { siteHosts ?? Set([home?.host].compactMap { $0 }) }

        private func open(_ page: URL) {
            let url = Self.embedded(page)
            home = url
            siteHosts = nil
            upgrading = nil
            webView.load(URLRequest(url: url))
        }

        private func shown(_ url: URL?) {
            guard let id = Agent44Core.articleId(in: url, hosts: helpHosts) else { return }
            shownArticle = id
            if viewed.insert(id).inserted, let help = context?.client.help { Task { @MainActor in await help.trackView(id) } }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            decide(navigationAction)
        }

        private func decide(_ action: WKNavigationAction) -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame ?? true else { return .allow }
            guard let url = action.request.url, let context else { return .cancel }
            let scheme = url.scheme?.lowercased()
            if scheme == "about" || scheme == "data" { return .allow }
            if let contact = contactURL, Self.sameLink(url, contact) {
                if context.onContactTeam != nil {
                    contactTeam(context: context)
                    return .cancel
                }
                // No chat to open: the link opens as any other below, and the tap still counts.
                let help = context.client.help
                let shown = shownArticle
                Task { await help.trackContactClick(shown) }
            }
            let firstLoad = siteHosts == nil
            if Self.isWeb(url), firstLoad || siteHosts!.contains(url.host ?? "") {
                if scheme == "https" { return .allow }
                // The SDK loads this page itself, so a help center page gets the embed marker.
                let secure = helpHosts.contains(url.host ?? "") ? Self.embedded(Self.secure(url)) : Self.secure(url)
                if secure != upgrading {
                    upgrading = secure
                    webView.load(URLRequest(url: secure))
                    return .cancel
                }
                // Its https:// page sent it back to http://: not in the view.
                Agent44Log.log("agent44: \(secure) redirects to http://, which the article's web view doesn't load")
                if firstLoad {
                    error = Agent44Error(context.strings.somethingWentWrong, statusCode: 500)
                    return .cancel
                }
            }
            context.openLink(url.absoluteString)
            return .cancel
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { shown(webView.url) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            upgrading = nil
            if siteHosts == nil {
                var hosts = Set([home?.host].compactMap { $0 })
                if let last = webView.url, Self.isWeb(last), let host = last.host { hosts.insert(host) }
                siteHosts = hosts
            }
            progress = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

        private func failed(_ failure: Error) {
            // A cancelled load (a link handled elsewhere) isn't a failure.
            if (failure as NSError).code == NSURLErrorCancelled || (failure as NSError).domain == "WebKitErrorDomain" && (failure as NSError).code == 102 { return }
            error = Agent44Error("Couldn't reach agent44", cause: String(describing: failure))
            progress = nil
        }

        /// Whether `a` and `b` are the same link, ignoring case where URLs do, a trailing
        /// `/` and the `#fragment`.
        static func sameLink(_ a: URL, _ b: URL) -> Bool {
            func path(_ u: URL) -> String {
                var p = URLComponents(url: u, resolvingAgainstBaseURL: false)?.path ?? u.path
                if p.hasSuffix("/") { p.removeLast() }
                return u.scheme?.lowercased() == "mailto" ? p.lowercased() : p
            }
            let ca = URLComponents(url: a, resolvingAgainstBaseURL: false), cb = URLComponents(url: b, resolvingAgainstBaseURL: false)
            return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && ca?.port == cb?.port
                && path(a) == path(b) && ca?.query == cb?.query
        }
    }

    struct ArticleWebView: UIViewRepresentable {
        @ObservedObject var model: ArticleWebModel
        let background: UIColor

        func makeUIView(context: Context) -> WKWebView {
            let view = model.webView
            view.isOpaque = false
            view.backgroundColor = background
            view.scrollView.backgroundColor = background
            return view
        }

        func updateUIView(_ view: WKWebView, context: Context) {
            view.backgroundColor = background
            view.scrollView.backgroundColor = background
        }
    }
#endif
