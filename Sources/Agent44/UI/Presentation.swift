#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import Agent44Core

    /// A hosting controller that says when it's gone for good (dismissed, or removed with
    /// whatever presented it).
    final class SDKHostingController<Content: View>: UIHostingController<Content> {
        var onGone: (() -> Void)?
        /// Kept here: a view controller holds its transitioning delegate weakly.
        var transition: UIViewControllerTransitioningDelegate?
        private var reported = false

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // Covered by another screen it isn't; dismissed, or taken away with its presenter, it is.
            if isBeingDismissed || presentingViewController == nil { report() }
        }

        func report() {
            guard !reported else { return }
            reported = true
            onGone?()
        }

        deinit {
            let gone = onGone
            if !reported { DispatchQueue.main.async { gone?() } }
        }
    }

    final class WeakBox<T: AnyObject> {
        weak var value: T?
    }

    /// Finds where to show the SDK's screens and shows them.
    @MainActor
    enum Presenter {
        /// The app's foreground window.
        static var keyWindow: UIWindow? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let active = scenes.filter { $0.activationState == .foregroundActive } + scenes
            for scene in active {
                if let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first(where: { !$0.isHidden && $0.rootViewController != nil }) {
                    return window
                }
            }
            return nil
        }

        /// The view controller on top: what's presented over the root, through navigation
        /// and tab controllers.
        static func topViewController(from base: UIViewController? = nil) -> UIViewController? {
            var top = base ?? keyWindow?.rootViewController
            while true {
                if let presented = top?.presentedViewController, !presented.isBeingDismissed {
                    top = presented
                } else if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
                    if visible === top { break }
                    top = visible
                    if visible.presentedViewController == nil { break }
                } else if let tabs = top as? UITabBarController, let selected = tabs.selectedViewController {
                    top = selected
                } else {
                    break
                }
            }
            return top
        }

        private static var lastRequest: String?
        private static weak var lastController: UIViewController?

        /// Shows `screen` over the app, sliding up from the bottom on the motion contract's
        /// timing (`SlideUpTransition`; a fade under Reduce Motion), and calls `onClose` once it's gone. The same `request` while its screen
        /// is still on top (a double tap) does nothing.
        @discardableResult
        static func show<V: View>(
            _ screen: V, context: SDKContext, request: String, from presenter: UIViewController? = nil, navigation: Bool = true,
            onClose: (() -> Void)? = nil
        ) -> Bool {
            if lastRequest == request, let last = lastController, last.presentingViewController != nil, last.presentedViewController == nil {
                return false
            }
            guard let host = presenter ?? topViewController() else {
                Agent44Log.log("agent44: there's no window to open the screen in yet.")
                return false
            }
            let box = WeakBox<UIViewController>()
            let dismiss: () -> Void = { box.value?.dismiss(animated: true) }
            let root: AnyView
            if navigation {
                root = AnyView(
                    SDKScreen(context: context) {
                        NavigationView { screen.navigationBarHidden(true) }.navigationViewStyle(.stack)
                    }
                    .environment(\.agent44Dismiss, dismiss))
            } else {
                root = AnyView(SDKScreen(context: context) { screen }.environment(\.agent44Dismiss, dismiss))
            }
            let hosting = SDKHostingController(rootView: root)
            box.value = hosting
            hosting.modalPresentationStyle = .fullScreen
            let transition = SlideUpTransition()
            hosting.transition = transition
            hosting.transitioningDelegate = transition
            hosting.onGone = { [weak hosting] in
                if lastController == nil || lastController === hosting { lastRequest = nil }
                onClose?()
            }
            host.present(hosting, animated: true)
            lastRequest = request
            lastController = hosting
            return true
        }
    }
#endif
