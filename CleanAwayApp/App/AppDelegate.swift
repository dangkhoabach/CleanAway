import AppKit
import CleanAwayCore

/// AppKit glue SwiftUI scenes don't expose: apply the theme, bring over
/// what EasyDock kept, start the updater and the background work, keep
/// running with no window open, and reopen the window from the Dock icon.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // As the tests' host, only the menu bar item starts (it keeps
        // SwiftUI's openWindow for the window tests): no import, no watcher,
        // no scheduler, no updater.
        guard !AppDatabaseLocation.isTestHost else {
            StatusBarController.shared.start()
            return
        }
        ThemePreference.apply()
        if let failure = AppDatabase.openFailure {
            presentDatabaseFailure(failure)
        }
        // Before the scheduler's first tick, so an imported schedule (and the
        // period EasyDock last cleaned in) is what that tick sees, and before
        // the watcher compares the apps installed with the ones known. A
        // failed read is tried again on the next launch.
        if let db = AppDatabase.shared {
            _ = try? EasyDockImporter.importIfNeeded(from: EasyDockImporter.defaultSourcePath(), into: db.dbQueue)
        }

        StatusBarController.shared.start()
        AppRemovalWatcher.shared.start()
        NotificationManager.shared.onRouteSelected = { route in
            AppNavigationState.shared.handleNotificationRoute(route)
        }
        AppScheduler.start()
        // The loop sleeps a fixed interval between ticks, so a sleep/wake
        // cycle leaves it waiting out the rest of that interval — this forces
        // an immediate catch-up tick the moment the Mac wakes. Core has no
        // AppKit dependency, so it can't observe this notification itself.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { await AppScheduler.shared?.tick() }
        }

        _ = AppUpdater.shared   // starts Sparkle's scheduled check (the controller is lazy)
        // Opened at login, CleanAway stays in the menu bar: the window SwiftUI
        // creates a turn later opens hidden. Otherwise `LSUIElement` keeps
        // the app out of the Dock until that window brings the icon back.
        if LoginItemManager.wasOpenedAtLogin() {
            NSApp.hide(nil)
        } else {
            DispatchQueue.main.async { WindowPresenter.showMainWindow() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowPresenter.showMainWindow()
        // Already handled: AppKit's own reopen would bring the window back
        // without the Dock icon.
        return false
    }

    /// Says plainly that settings can't be kept, and where the file it
    /// couldn't open lives.
    private func presentDatabaseFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        let bundle = AppLocale.bundle
        alert.messageText = String(localized: "CleanAway can't open its database", bundle: bundle)
        alert.informativeText = String(localized: "Settings can't be saved until this is fixed.", bundle: bundle)
            + "\n\n\(error.localizedDescription)\n\n"
            + String(localized: "The database is at:", bundle: bundle)
            + "\n\(AppDatabaseLocation.productionPath().path)"
        alert.addButton(withTitle: String(localized: "Continue Anyway", bundle: bundle))
        alert.addButton(withTitle: String(localized: "Show in Finder", bundle: bundle))
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([AppDatabaseLocation.productionPath()])
        }
    }
}
