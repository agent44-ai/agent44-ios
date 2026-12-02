#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// What every SDK screen needs: the client, the look, the text, the workspace's
    /// settings and the actions that leave a screen (open the chat, a link).
    @MainActor
    final class SDKContext: ObservableObject {
        init(client: Agent44Client, theme: Agent44Theme, strings: Agent44Strings, settings: MessengerSettings?, deepLinkSchemes: Set<String>) {
            self.client = client
            self.theme = theme
            self.strings = strings
            self.settings = settings
            self.deepLinkSchemes = deepLinkSchemes
        }

        let client: Agent44Client
        let theme: Agent44Theme
        let strings: Agent44Strings
        @Published var settings: MessengerSettings?
        let deepLinkSchemes: Set<String>

        /// "Talk to the team" under an article, Ask AI's contact button and a force
        /// update's "Contact support" open the chat.
        var onContactTeam: (() -> Void)?
        /// Opens a conversation (a tapped reply, a workflow).
        var onOpenConversation: ((String) -> Void)?

        var fonts: Fonts { Fonts(name: theme.fontName) }

        func palette(_ scheme: ColorScheme) -> Palette {
            Palette(raw: MessengerPalette.make(brand: theme.brand(workspace: settings?.brandColor), dark: scheme == .dark))
        }

        /// Opens `link` from what the SDK shows when `Agent44Links.isAllowedContentLink`
        /// lets it: web links outside the app, the rest with the system.
        @discardableResult
        func openLink(_ link: String) -> Bool {
            guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
                Agent44Links.isAllowedContentLink(url, schemes: deepLinkSchemes)
            else {
                let list = deepLinkSchemes.isEmpty ? "none" : deepLinkSchemes.sorted().joined(separator: ", ")
                Agent44Log.log("agent44: ignored the link \(link): only https://, http://, mailto: and tel: links and the deepLinkSchemes given to configure (\(list)) are opened.")
                return false
            }
            UIApplication.shared.open(url, options: [:]) { opened in
                if !opened { Agent44Log.log("agent44: no app opens \(url)") }
            }
            return true
        }

        func describe(_ error: Error) -> String { strings.describe(error) }
    }

    /// Puts the context, theme and colour scheme around an SDK screen.
    struct SDKScreen<Content: View>: View {
        @ObservedObject var context: SDKContext
        let content: Content

        init(context: SDKContext, @ViewBuilder content: () -> Content) {
            self.context = context
            self.content = content()
        }

        @ObservedObject private var state = Agent44State.shared
        @Environment(\.agent44Dismiss) private var dismiss

        var body: some View {
            // agent44 refusing the key, even while the screen is up, turns it into the key screen.
            if let problem = state.keyProblem {
                KeySetupView(problem: problem, onClose: dismiss)
            } else {
                screen
            }
        }

        private var screen: some View {
            content
                .environmentObject(context)
                .modifier(PinnedScheme(scheme: context.theme.colorScheme))
                .tint(context.palette(.light).brand)
                .environment(\.openURL, OpenURLAction { url in
                    // A help center article opens in the SDK; anything else by the link rules.
                    if let id = publicArticleId(url.absoluteString) {
                        Agent44.showArticle(id)
                    } else {
                        context.openLink(url.absoluteString)
                    }
                    return .handled
                })
        }
    }

    private struct PinnedScheme: ViewModifier {
        let scheme: ColorScheme?
        func body(content: Content) -> some View {
            if let scheme { content.environment(\.colorScheme, scheme) } else { content }
        }
    }

    /// The palette for the current colour scheme.
    struct PaletteReader<Content: View>: View {
        @EnvironmentObject var context: SDKContext
        @Environment(\.colorScheme) private var scheme
        let content: (Palette, Fonts) -> Content

        init(@ViewBuilder content: @escaping (Palette, Fonts) -> Content) { self.content = content }

        var body: some View { content(context.palette(scheme), context.fonts) }
    }
#endif
