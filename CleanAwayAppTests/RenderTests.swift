import AppKit
import CleanAwayCore
import GRDB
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
    private func render(_ view: some View, size: NSSize, appearance: NSAppearance.Name, to url: URL) async throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Not a nested run loop: the tasks of the views run too.
        try await Task.sleep(for: .seconds(1))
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
                try await render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: height), appearance: appearance,
                           to: folder.appendingPathComponent("page-\(page.rawValue)-\(language).png"))
            }
            // Large Files shows the device backups in a mode of their own.
            navigation.sidebarSelection = .largeFiles
            cleanup.largeFilesMode = .backups
            defer { cleanup.largeFilesMode = .largest }
            try await render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: 900), appearance: appearance,
                       to: folder.appendingPathComponent("page-backups-\(language).png"))
            // Disk Usage with a folder opened: rows that point to another page.
            navigation.sidebarSelection = .diskUsage
            if let library = diskUsage.folder?.children.first(where: { $0.name == "Library" }) { diskUsage.open(library) }
            defer { diskUsage.goUp(to: 0) }
            try await render(ContentView().environment(\.locale, locale), size: NSSize(width: 760, height: 900), appearance: appearance,
                       to: folder.appendingPathComponent("page-diskUsage-library-\(language).png"))
            try await render(MenuBarPanelView().environment(\.locale, locale).background(.background),
                       size: NSSize(width: MenuBarPanelView.width, height: 460), appearance: appearance,
                       to: folder.appendingPathComponent("panel-\(language).png"))
        }
    }
    /// The Categories of Disk Usage and App Updates, at the width a page has
    /// in the smallest window, with a disk and apps made up for it.
    @Test func renderCategoriesAndAppUpdates() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CLEANAWAY_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SettingsViewModel.shared.loadIfNeeded()
        let before = SettingsViewModel.shared.settings.updateChecksEnabled
        defer { SettingsViewModel.shared.settings.updateChecksEnabled = before }

        let usage = DiskUsageModel(homeDirectory: "/Users/alex")
        let breakdown = try sampleBreakdown()
        let updates = try sampleUpdates(isAnswering: true), silent = try sampleUpdates(isAnswering: false)
        SettingsViewModel.shared.settings.updateChecksEnabled = true
        let waiting = try sampleUpdates(isAnswering: true, after: .seconds(60))
        await updates.check()
        // One on its way, one waiting, one that failed, and one done earlier.
        let working = try sampleUpdates(isAnswering: true, isInstalling: true)
        await working.check()
        working.install(try #require(working.updates.first { $0.app.name.hasPrefix("Photo") }))
        await working.waitForInstall()
        working.installAll(working.updatable)
        try await Task.sleep(for: .milliseconds(300))
        #expect(working.waiting.count == 1)
        defer { working.stopInstalling() }
        await silent.check()

        for (language, appearance) in [("en", NSAppearance.Name.aqua), ("vi", .darkAqua), ("vi", .aqua), ("en", .darkAqua)] {
            func draw(_ name: String, height: CGFloat, _ page: some View) async throws {
                let look = appearance == .aqua ? "light" : "dark"
                try await render(page.themed().environment(\.locale, Locale(identifier: language)).background(Theme.window),
                           size: NSSize(width: 540, height: height), appearance: appearance,
                           to: folder.appendingPathComponent("\(name)-\(language)-\(look).png"))
            }
            try await draw("categories", height: 1900, StorageKindsView(model: usage, breakdown: breakdown) { _ in })
            SettingsViewModel.shared.settings.updateChecksEnabled = false
            try await draw("updates-off", height: 640, AppUpdatesTab(model: updates))
            SettingsViewModel.shared.settings.updateChecksEnabled = true
            try await draw("updates-list", height: 760, AppUpdatesTab(model: updates, opened: Set(AppUpdatesTab.Group.allCases)))
            try await draw("updates-installing", height: 620, AppUpdatesTab(model: working))
            try await draw("updates-noanswer", height: 480, AppUpdatesTab(model: silent))
            try await draw("updates-checking", height: 480, AppUpdatesTab(model: waiting))
        }
    }

    private func sampleBreakdown() throws -> StorageBreakdown {
        let gigabyte: Int64 = 1_000_000_000
        let list = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Containers</key><array><dict>
        <key>ContainerReference</key><string>disk3</string><key>CapacityCeiling</key><integer>\(494 * gigabyte)</integer>
        <key>CapacityFree</key><integer>\(112 * gigabyte)</integer><key>Volumes</key><array>
        <dict><key>DeviceIdentifier</key><string>disk3s1</string><key>Roles</key><array><string>Data</string></array><key>CapacityInUse</key><integer>\(350 * gigabyte)</integer></dict>
        <dict><key>DeviceIdentifier</key><string>disk3s3</string><key>Roles</key><array><string>System</string></array><key>CapacityInUse</key><integer>\(12 * gigabyte)</integer></dict>
        <dict><key>DeviceIdentifier</key><string>disk3s2</string><key>Roles</key><array><string>Preboot</string></array><key>CapacityInUse</key><integer>\(9 * gigabyte)</integer></dict>
        <dict><key>DeviceIdentifier</key><string>disk3s6</string><key>Roles</key><array><string>VM</string></array><key>CapacityInUse</key><integer>\(5 * gigabyte)</integer></dict>
        </array></dict></array></dict></plist>
        """
        let home = "/Users/alex", library = home + "/Library"
        let marked: [String: Int64] = [
            "/Applications": 48, "/Users": 262, home: 251, library: 139, home + "/Pictures": 38, home + "/Music": 11, library + "/Mail": 4,
            library + "/Messages": 6, library + "/Mobile Documents": 9, library + "/Application Support": 37,
            library + "/Application Support/MobileSync": 21, library + "/Containers": 24, library + "/Caches": 16, library + "/Logs": 1,
            library + "/Developer": 31, home + "/.Trash": 3, "/Library/Application Support": 5, "/private/var/folders": 7,
            "/private/var/db/diagnostics": 2, "/System/Library/AssetsV2": 8,
        ].mapValues { $0 * gigabyte }
        return StorageBreakdown(marked: marked, measured: 336 * gigabyte, homeDirectory: home,
                                container: try #require(ApfsContainer(plist: Data(list.utf8), holding: "/dev/disk3s3s1")),
                                system: "/dev/disk3s3s1", data: "/dev/disk3s1")
    }

    private func sampleUpdates(isAnswering: Bool, after delay: Duration = .zero, isInstalling: Bool = false) throws -> AppUpdatesModel {
        func app(_ name: String, _ version: String, feed: String? = nil, store: Bool = false, homebrew: String? = nil) -> InstalledAppInfo {
            InstalledAppInfo(path: "/Applications/\(name).app", name: name, bundleID: "com.example.\(name)", shortVersion: version, build: version,
                             feedURL: feed, hasSparkle: feed != nil, isFromAppStore: store, homebrewToken: homebrew,
                             publicKey: "key", teamID: "TEAM123456", isMovable: true)
        }
        let apps = [
            app("Garden Planner", "3.4.1", feed: "https://planner.example/feed.xml"), app("Notes Plus", "4.0", store: true),
            app("Photo Workshop Professional Edition", "11.2.6"), app("Reader", "1.3"), app("Recipe Box", "2.0", feed: "http://recipes.example/feed.xml"),
            app("Sketchbook", "8.1", homebrew: "sketchbook"), app("Star Chart", "5.2"), app("Weather Station", "1.0"),
        ]
        func cask(_ token: String, _ name: String, _ version: String, quits: String?) -> String {
            let quit = quits.map { ",{\"uninstall\":[{\"quit\":\"\($0)\"}]}" } ?? ""
            return "{\"token\":\"\(token)\",\"version\":\"\(version)\",\"homepage\":\"https://\(token).example/\",\"url\":\"https://\(token).example/new.zip\",\"sha256\":\"\(String(repeating: "ab", count: 32))\",\"artifacts\":[{\"app\":[\"\(name).app\"]}\(quit)]}"
        }
        let catalogue = Data(("[" + [
            cask("photo-workshop", "Photo Workshop Professional Edition", "12.0", quits: "com.example.Photo Workshop Professional Edition"),
            cask("reader", "Reader", "1.4", quits: nil), cask("sketchbook", "Sketchbook", "8.2", quits: "com.example.Sketchbook"),
            cask("star-chart", "Star Chart", "5.2", quits: "com.example.Star Chart"),
            cask("weather-station", "Weather Station", "1.1", quits: "com.example.Weather Station"),
        ].joined(separator: ",") + "]").utf8)
        let feed = Data("""
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <enclosure url="https://planner.example/35.zip" sparkle:version="3.5" sparkle:shortVersionString="3.5" sparkle:edSignature="c2ln"/></item></channel></rss>
        """.utf8)
        var settings = AppSettings.defaults
        settings.updateChecksEnabled = true
        let isOn = settings
        var store: UpdateStore?
        if isInstalling {
            let queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
            let trashed = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString)")
            try Data().write(to: trashed)
            try TrashLedger(dbQueue: queue).record([.init(trashPath: trashed.path, bytes: 1, movedAt: Date(), identity: #require(TrashLedger.identity(of: trashed.path)))])
            store = UpdateStore(dbQueue: queue)
            try store?.setReplaced(.init(path: "/Applications/Star Chart.app", name: "Star Chart", oldVersion: "5.1", newVersion: "5.2", trashPath: trashed.path))
        }
        // Nothing is downloaded: one stops at once, the other waits at 42 %.
        let installer = AppInstaller(tools: .init(download: { url, _, progress in
            guard url.host() == "planner.example" else { throw URLError(.networkConnectionLost) }
            progress(0.42)
            try await Task.sleep(for: .seconds(600))
        }))
        return AppUpdatesModel(sources: .init(
            apps: { apps },
            catalogue: { _ in
                try await Task.sleep(for: delay)
                guard isAnswering else { throw URLError(.notConnectedToInternet) }
                return .new(catalogue, tag: nil)
            },
            feed: { _ in isAnswering ? feed : nil }
        ), store: store, catalogueFile: FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString).json"),
           settings: { isOn }, installer: installer)
    }
}
