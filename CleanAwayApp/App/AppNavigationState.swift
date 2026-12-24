import Observation

/// Sidebar selection, shared between `ContentView` and whatever opens a page
/// from outside the window: the menu items (Settings…), the menu bar panel
/// and a click on a notification (`NotificationManager`'s routes, wired in
/// `AppDelegate`).
@MainActor
@Observable
final class AppNavigationState {
    static let shared = AppNavigationState()

    var sidebarSelection: SidebarSection = .overview

    private init() {}

    /// The routes CleanAway's notifications carry: `/junk` after a
    /// scheduled cleanup, `/uninstall/<bundle ID>` for an app removed with
    /// files left behind, `/updates` for newer versions of apps.
    func handleNotificationRoute(_ route: String) {
        let removedApp = "/uninstall/"
        if route.hasPrefix(removedApp) {
            sidebarSelection = .uninstall
            Task { await CleanupViewModel.shared.showLeftovers(ofRemoved: String(route.dropFirst(removedApp.count))) }
            return
        }
        if route == "/junk" { sidebarSelection = .junk }
        if route == "/updates" { sidebarSelection = .appUpdates }
    }
}
