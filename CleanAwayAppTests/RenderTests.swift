import AppKit
import CleanAwayCore
import SwiftUI
import Testing
@testable import CleanAway

/// Draws every page of the window and the menu bar panel to PNG files for a
/// look at the layout, in English and light and in Vietnamese and dark.
///
/// Runs only from `scripts/render-pages.sh`, which makes a home folder of
/// sample files before the app starts, so the pages never show the user's
/// own files.
private func renderingIsAsked() -> Bool {
    let environment = ProcessInfo.processInfo.environment
    guard environment["CLEANAWAY_RENDER_DIR"] != nil, let home = environment["CFFIXED_USER_HOME"] else { return false }
    // /tmp and /private/tmp are the same folder.
    let resolved = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    return resolved(NSHomeDirectory()) == resolved(home)
}

@MainActor
@Suite(.serialized, .enabled(if: renderingIsAsked()))
struct RenderTests {
    private func render(_ view: some View, size: NSSize, appearance: NSAppearance.Name, to url: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    /// A cleanup history; the sample files come from `render-pages.sh`.
    private func seedHistory() throws {
        let database = try #require(AppDatabase.shared)
        let history = CleanupHistory(dbQueue: database.dbQueue)
        let day: TimeInterval = 86_400
        try history.record(.init(at: Date().addingTimeInterval(-9 * day), kind: .junk, bytes: 812_000_000,
                                 items: ["App caches", "Logs", "Xcode DerivedData"], left: ["Sketchbook is open"]))
        try history.record(.init(at: Date().addingTimeInterval(-4 * day), kind: .projects, bytes: 1_240_000_000,
                                 items: ["garden-planner/node_modules", "recipe-box/.next"]))
        try history.record(.init(at: Date().addingTimeInterval(-1 * day), kind: .files, bytes: 3_400_000_000,
                                 items: ["Old Backup.dmg"]))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The window at its smallest width, 760 points, each page tall enough
    /// to show all of it.
    @Test func renderEveryPage() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CLEANAWAY_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try seedHistory()

        // Saved before the page loads them: turned on through the view model,
        // the schedule would ask macOS for notifications.
        let database = try #require(AppDatabase.shared)
        var saved = try SettingsRepository(dbQueue: database.dbQueue).load()
        saved.cleanupScheduleEnabled = true
        saved.cleanupTargetPaths = NSHomeDirectory() + "/Library/Caches"
        try SettingsRepository(dbQueue: database.dbQueue).update(saved)
        SettingsViewModel.shared.loadIfNeeded()

        let cleanup = CleanupViewModel.shared
        // The window started measuring as the app opened.
        try await waitUntil { !cleanup.junkTargets.isEmpty && !cleanup.isMeasuring }
        await cleanup.loadTargets()
        if cleanup.junkSizes.isEmpty { await cleanup.measureJunk() }
        cleanup.loadScanRoots()
        cleanup.selectedRootPath = NSHomeDirectory()
        cleanup.startScan()
        try await waitUntil { !cleanup.isScanning }
        cleanup.startDuplicateScan()
        try await waitUntil { !cleanup.isScanning }
        let projects = ProjectCleanupModel.shared
        projects.startScan()
        try await waitUntil { !projects.isScanning }
        await cleanup.scanDownloads()
        cleanup.loadHistory()
        await OverviewModel.shared.scan()
        let diskUsage = DiskUsageModel.shared
        diskUsage.startScan()
        try await waitUntil { !diskUsage.isScanning }

        let navigation = AppNavigationState.shared
        let before = navigation.sidebarSelection
        defer { navigation.sidebarSelection = before }
        let languageBefore = UserDefaults.standard.string(forKey: "languagePreference")
        defer { UserDefaults.standard.set(languageBefore, forKey: "languagePreference") }

        for (language, appearance) in [("en", NSAppearance.Name.aqua), ("vi", .darkAqua)] {
            let locale = Locale(identifier: language)
            // The panel and the notifications take the in-app language themselves.
            UserDefaults.standard.set(language, forKey: "languagePreference")
            for page in SidebarSection.allCases {
                navigation.sidebarSelection = page
                let height: CGFloat = page == .settings ? 1500 : 900
                try render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: height), appearance: appearance,
                           to: folder.appendingPathComponent("page-\(page.rawValue)-\(language).png"))
            }
            // Large Files shows the device backups in a mode of their own.
            navigation.sidebarSelection = .largeFiles
            cleanup.largeFilesMode = .backups
            defer { cleanup.largeFilesMode = .largest }
            try render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: 900), appearance: appearance,
                       to: folder.appendingPathComponent("page-backups-\(language).png"))
            // Disk Usage with a folder opened: rows that point to another page.
            navigation.sidebarSelection = .diskUsage
            if let library = diskUsage.folder?.children.first(where: { $0.name == "Library" }) { diskUsage.open(library) }
            defer { diskUsage.goUp(to: 0) }
            try render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: 900), appearance: appearance,
                       to: folder.appendingPathComponent("page-diskUsage-library-\(language).png"))
            try render(MenuBarPanelView().environment(\.locale, locale).background(.background),
                       size: NSSize(width: MenuBarPanelView.width, height: 460), appearance: appearance,
                       to: folder.appendingPathComponent("panel-\(language).png"))
        }
    }
}
