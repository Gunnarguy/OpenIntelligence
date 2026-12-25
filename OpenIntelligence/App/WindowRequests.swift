//
//  WindowRequests.swift
//  OpenIntelligence
//
//  Which of an iPad's windows shows what a link, a notification, a menu or an action asks for (2026-12-24). The Mac's
//  own rule is `MacShellCommands.takesRequests`.
//

#if os(iOS)
    import Combine
    import SwiftUI
    import UIKit

    /// One per window. Through 5.9 the window opened last changed its tab for a request, and the first window to hear of it
    /// took it, so with two open a question or a shared file could end up in the one the person wasn't using.
    @MainActor
    final class WindowRequests {
        private struct Entry {
            weak var window: WindowRequests?
        }

        /// The windows, the one that came forward last at the end.
        private static var all: [Entry] = []

        /// The scene this window is in, once its view is in one (`WindowRequestReader`).
        fileprivate weak var scene: UIWindowScene? {
            didSet { hasHadAScene = true }
        }
        private var hasHadAScene = false

        /// A request as it is posted, for the window that is to show it (`AppNavigationRequest.onPost`).
        let posted = PassthroughSubject<AppDestination, Never>()

        /// A closed window can stay in memory for a while.
        var isOpen: Bool {
            guard let scene else { return !hasHadAScene }
            return scene.activationState != .unattached
        }

        /// Whether the person can see this window. One in the background is open and not on screen.
        var isOnScreen: Bool {
            guard let scene else { return !hasHadAScene }
            return scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
        }

        /// Whether this is the window in use among those on screen.
        var isInFrontOnScreen: Bool {
            Self.frontmost(
                of: Self.all.compactMap { $0.window }, isOpen: { $0.isOnScreen }, hasFocus: { $0.hasFocus }
            ).map { $0 === self } ?? isOnScreen
        }

        /// `activeAppearance` says which of several windows on screen is in use; both of them are `.foregroundActive`.
        private var hasFocus: Bool {
            guard let scene, scene.activationState != .background, scene.activationState != .unattached else { return false }
            return scene.traitCollection.activeAppearance == .active
        }

        /// The window in use, or the last one that was, as when a notification opens the app. Nil when none is open.
        static var front: WindowRequests? {
            frontmost(of: all.compactMap { $0.window }, isOpen: { $0.isOpen }, hasFocus: { $0.hasFocus })
        }

        static func frontmost<Window>(
            of windows: [Window], isOpen: (Window) -> Bool, hasFocus: (Window) -> Bool
        ) -> Window? {
            let open = windows.filter(isOpen)
            return open.last(where: hasFocus) ?? open.last
        }

        /// Whether this window acts on a request. Always true with one window.
        var takesRequests: Bool { Self.front.map { $0 === self } ?? true }

        /// This window is the one in use: it opened, it got the focus, or the system handed it something to open.
        func cameForward() {
            Self.all.removeAll { $0.window == nil || $0.window === self }
            Self.all.append(Entry(window: self))
            guard Self.all.count > 1 else { return }
            // What was left for another window that didn't come forward goes to the one that did.
            AppNavigationRequest.shared.takeAll { _ in true }.forEach(AppNavigationRequest.post)
        }

        /// This window became active. With several on screen they all do, and the one with the focus stays in front.
        func becameActive() {
            if let front = Self.front, front !== self, front.hasFocus { return }
            cameForward()
        }
    }

    /// Tells a window's `WindowRequests` which scene it is in and when it gets the focus.
    private struct WindowRequestReader: UIViewRepresentable {
        let requests: WindowRequests

        func makeUIView(context: Context) -> ReaderView { ReaderView(requests) }

        func updateUIView(_ view: ReaderView, context: Context) {}

        final class ReaderView: UIView {
            private weak var requests: WindowRequests?

            init(_ requests: WindowRequests) {
                self.requests = requests
                super.init(frame: .zero)
                isUserInteractionEnabled = false
                registerForTraitChanges([UITraitActiveAppearance.self]) { (view: ReaderView, _: UITraitCollection) in
                    if view.traitCollection.activeAppearance == .active { view.requests?.cameForward() }
                }
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                // Kept when the view leaves its window, so that a closed window is known by its scene.
                if let scene = window?.windowScene { requests?.scene = scene }
            }
        }
    }

    /// Shows a request in the window it was sent to, and lets that window's screens ask whether one is theirs to take.
    struct WindowRequestsShown: ViewModifier {
        let requests: WindowRequests
        let show: (AppDestination) -> Void

        func body(content: Content) -> some View {
            content
                .background {
                    WindowRequestReader(requests: requests).frame(width: 0, height: 0).accessibilityHidden(true)
                }
                .environment(\.windowRequests, requests)
                .onReceive(requests.posted) { destination in show(destination) }
        }
    }

    extension EnvironmentValues {
        /// The window's `WindowRequests`; nil outside a main window.
        @Entry var windowRequests: WindowRequests? = nil
    }
#endif
