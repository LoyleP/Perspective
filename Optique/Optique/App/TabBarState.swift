import SwiftUI

/// The floating tab bar's state. It shows on the four main pages only: a pushed screen (anything one level or more
/// below a tab's first page) hides it, and an article reader or the comments sheet can hide it on their own.
@MainActor
@Observable
final class TabBarState {
    var isHidden = false
    /// Tabs whose first page is covered by a page pushed on top of it.
    var coveredTabs: Set<Int> = []
    /// Scrolling down shrinks the bar; scrolling back up restores it.
    var isCompact = false
}

private struct TabBarScrollModifier: ViewModifier {
    @Environment(\.tabBarState) private var tabBar

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { old, new in
                let delta = new - old
                if new <= 0 || delta < -4 {
                    if tabBar.isCompact { tabBar.isCompact = false }
                } else if delta > 4, new > 40 {
                    if !tabBar.isCompact { tabBar.isCompact = true }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Shrinks the floating tab bar while the user scrolls down, restores it on scroll up.
    func shrinksTabBarOnScroll() -> some View { modifier(TabBarScrollModifier()) }
}

private struct TabBarStateKey: EnvironmentKey {
    @MainActor static let defaultValue = TabBarState()
}

extension EnvironmentValues {
    var tabBarState: TabBarState {
        get { self[TabBarStateKey.self] }
        set { self[TabBarStateKey.self] = newValue }
    }
}

private struct TabBarClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Room the floating tab bar takes at the bottom of a pushed page (set by RootView).
    var tabBarClearance: CGFloat {
        get { self[TabBarClearanceKey.self] }
        set { self[TabBarClearanceKey.self] = newValue }
    }
}

private struct TabBarClearanceModifier: ViewModifier {
    func body(content: Content) -> some View { content }
}

extension View {
    /// Pushed pages hide the floating bar, so they leave no room for it (kept so every page can still ask for it).
    func tabBarClearance() -> some View { modifier(TabBarClearanceModifier()) }
}

/// Reports whether a tab's first page is on screen. UIKit calls `viewWillDisappear` on it when a page is pushed on top
/// and `viewWillAppear` when that page goes away (also when an interactive swipe-back starts or is cancelled), so the
/// tab bar can follow the navigation without every screen having to say anything.
struct RootPresenceReader: UIViewControllerRepresentable {
    let tab: Int
    let state: TabBarState

    func makeUIViewController(context: Context) -> Controller { Controller(tab: tab, state: state) }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        let tabID: Int
        let state: TabBarState

        init(tab: Int, state: TabBarState) {
            self.tabID = tab
            self.state = state
            super.init(nibName: nil, bundle: nil)
            view.isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            state.coveredTabs.remove(tabID)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            state.coveredTabs.insert(tabID)
        }
    }
}
