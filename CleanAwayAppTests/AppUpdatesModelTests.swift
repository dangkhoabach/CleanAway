import CleanAwayCore
import Foundation
import GRDB
import Testing
@testable import CleanAway

/// What App Updates asks of the network, and when. Nothing here reads the
/// apps on this Mac or goes online: every source is made up.
@MainActor
@Suite struct AppUpdatesModelTests {
    /// Counts what the model asks for.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func add(_ value: String) { lock.withLock { values.append(value) } }
        var all: [String] { lock.withLock { values } }
    }

    private final class Setup {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppUpdatesModelTests-\(UUID().uuidString)")
        let log = Log()
        let store: UpdateStore
        var settings = AppSettings.defaults
        var file: URL { folder.appendingPathComponent("casks.json") }

        init(isOn: Bool = true) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            store = UpdateStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
            settings.updateChecksEnabled = isOn
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        @MainActor
        func model(apps: [InstalledAppInfo]? = nil, catalogue: Data? = AppUpdatesModelTests.catalogue, feed: Data? = AppUpdatesModelTests.feed) -> AppUpdatesModel {
            let log = log, apps = apps ?? AppUpdatesModelTests.apps
            return AppUpdatesModel(sources: .init(
                apps: { apps },
                catalogue: { tag in
                    log.add("catalogue \(tag ?? "-")")
                    guard let catalogue else { throw URLError(.notConnectedToInternet) }
                    return tag == "one" ? .unchanged : .new(catalogue, tag: "one")
                },
                feed: { url in
                    log.add("feed \(url.absoluteString)")
                    return feed
                }
            ), store: store, catalogueFile: file, settings: { self.settings })
        }
    }

    nonisolated private static let catalogue = Data(#"""
    [{"token":"sketchbook","version":"3.1","homepage":"https://sketchbook.example/","artifacts":[{"app":["Sketchbook.app"]},{"uninstall":[{"quit":"com.example.Sketchbook"}]}]},
     {"token":"reader","version":"1.4","homepage":"https://reader.example/","artifacts":[{"app":["Reader.app"]}]}]
    """#.utf8)

    nonisolated private static let feed = Data(#"""
    <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
    <enclosure url="https://planner.example/2.zip" sparkle:version="20" sparkle:shortVersionString="2.0"/></item></channel></rss>
    """#.utf8)

    nonisolated private static let apps = [
        InstalledAppInfo(path: "/Applications/Planner.app", name: "Planner", bundleID: "com.example.Planner", shortVersion: "1.9", build: "19",
                         feedURL: "https://planner.example/feed.xml", hasSparkle: true),
        InstalledAppInfo(path: "/Applications/Reader.app", name: "Reader", bundleID: "com.example.Reader", shortVersion: "1.3", build: "13"),
        InstalledAppInfo(path: "/Applications/Sketchbook.app", name: "Sketchbook", bundleID: "com.example.Sketchbook", shortVersion: "3.0", build: "30"),
        InstalledAppInfo(path: "/Applications/Weather.app", name: "Weather", bundleID: "com.example.Weather", shortVersion: "1.0", build: "1",
                         feedURL: "http://weather.example/feed.xml", hasSparkle: true),
    ]

    // MARK: - The network

    @Test func nothingIsFetchedUntilTheFeatureIsOn() async throws {
        let setup = try Setup(isOn: false), model = setup.model()
        await model.reload()
        #expect(await model.check() == false)
        #expect(setup.log.all.isEmpty && model.rows.isEmpty)

        setup.settings.updateChecksEnabled = true
        // Opening the page alone asks nothing.
        await model.reload()
        #expect(setup.log.all.isEmpty)
        #expect(await model.check())
        #expect(!setup.log.all.isEmpty)
    }

    @Test func theCatalogueIsAskedForWholeNeverPerApp() async throws {
        let setup = try Setup(), model = setup.model()
        await model.check()
        #expect(setup.log.all.filter { $0.hasPrefix("catalogue") } == ["catalogue -"])
        #expect(UpdateNetwork.request(UpdateNetwork.catalogue).url?.absoluteString == "https://formulae.brew.sh/api/cask.json")
    }

    @Test func aFeedRequestCarriesNoVersionAndNoCookie() throws {
        let request = UpdateNetwork.request(try #require(URL(string: "https://planner.example/feed.xml")))
        #expect(request.url?.absoluteString == "https://planner.example/feed.xml")
        #expect(!request.httpShouldHandleCookies && request.httpBody == nil && request.httpMethod == "GET")
        let headers = try #require(request.allHTTPHeaderFields)
        #expect(Set(headers.keys) == ["User-Agent", "Accept-Language"])
        #expect(headers["User-Agent"]?.hasPrefix("CleanAway/") == true && headers["User-Agent"]?.contains(" ") == false)
    }

    @Test func anHttpFeedIsNotRead() async throws {
        let setup = try Setup(), model = setup.model()
        await model.check()
        #expect(setup.log.all.filter { $0.hasPrefix("feed") } == ["feed https://planner.example/feed.xml"])
        #expect(model.rows.first { $0.app.name == "Weather" }?.verdict == .unknown(.feedNotSecure))
        #expect(!UpdateNetwork.isAllowed(URL(string: "http://planner.example/")) && !UpdateNetwork.isAllowed(URL(string: "file:///etc/hosts")))
    }

    @Test func feedsAreNotReadWhenTurnedOff() async throws {
        let setup = try Setup()
        setup.settings.updateFeedsEnabled = false
        await setup.model().check()
        #expect(setup.log.all == ["catalogue -"])
    }

    @Test func anUnchangedCatalogueIsNotDownloadedAgain() async throws {
        let setup = try Setup()
        await setup.model().check()
        // Another start of the app: the tag of the copy on the disk is sent.
        let model = setup.model()
        await model.check()
        #expect(setup.log.all.filter { $0.hasPrefix("catalogue") } == ["catalogue -", "catalogue one"])
        #expect(model.updates.map(\.app.name) == ["Planner", "Sketchbook"])
    }

    @Test func theTestHostNeverTouchesTheNetwork() async {
        await #expect(throws: UpdateNetwork.Failure.self) { try await UpdateNetwork().catalogue(tag: nil) }
        #expect(await UpdateNetwork().feed(URL(string: "https://planner.example/feed.xml")!) == nil)
    }

    @Test func urlSessionAppearsInOneFileOnly() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var found: [String] = []
        for folder in ["CleanAwayApp", "CleanAwayCore/Sources"] {
            let files = try #require(FileManager.default.enumerator(at: sources.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                if ["URLSession", "NWConnection", "NSURLConnection", "CFHTTP"].contains(where: text.contains) { found.append(file.lastPathComponent) }
            }
        }
        #expect(found == ["UpdateNetwork.swift"])
    }

    // MARK: - The answers

    @Test func theLastAnswersAreThereAtTheNextStart() async throws {
        let setup = try Setup()
        await setup.model().check()
        let asked = setup.log.all.count
        let model = setup.model()
        await model.reload()
        #expect(setup.log.all.count == asked)
        #expect(model.checkedAt != nil && model.updates.map(\.app.name) == ["Planner", "Sketchbook"])
    }

    @Test func withoutANetworkTheEarlierAnswersStay() async throws {
        let setup = try Setup()
        await setup.model().check()
        let model = setup.model(catalogue: nil, feed: nil)
        #expect(await model.check() == false)
        #expect(model.hasNoAnswer && model.isCatalogueMissing)
        #expect(model.updates.map(\.app.name) == ["Planner", "Sketchbook"])
    }

    @Test func aChoiceIsKept() async throws {
        let setup = try Setup(), model = setup.model()
        await model.check()
        model.ignore(try #require(model.updates.first { $0.app.name == "Sketchbook" }))
        model.setExcluded(true, try #require(model.updates.first { $0.app.name == "Planner" }))
        #expect(model.updates.isEmpty)

        let next = setup.model()
        let before = setup.log.all.count
        await next.check()
        #expect(next.updates.isEmpty)
        // The feed of an app that isn't checked isn't asked for either.
        #expect(!setup.log.all.dropFirst(before).contains { $0.hasPrefix("feed") })
        for row in next.rows where row.app.name != "Weather" { next.stopIgnoring(row) }
        #expect(next.rows.first { $0.app.name == "Sketchbook" }?.offer?.version == "3.1")
    }

    // MARK: - The page

    @Test func thePageExplainsBeforeItIsTurnedOn() {
        for (checked, checking, failed) in [(false, false, false), (true, false, false), (false, true, false), (true, false, true)] {
            #expect(AppUpdatesTab.phase(isEnabled: false, hasChecked: checked, isChecking: checking, hasNoAnswer: failed) == .off)
        }
    }

    @Test func noResultIsShownBeforeTheCheckEnds() {
        let phase = { AppUpdatesTab.phase(isEnabled: true, hasChecked: $0, isChecking: $1, hasNoAnswer: $2) }
        #expect(phase(false, false, false) == .checking)
        #expect(phase(false, true, false) == .checking)
        #expect(phase(false, true, true) == .checking)
        #expect(phase(false, false, true) == .noAnswer)
        // An earlier answer stays on the page during the next check.
        #expect(phase(true, true, false) == .list && phase(true, false, true) == .list)
    }

    @Test func theSidebarCountsOnlyCertainUpdates() async throws {
        let setup = try Setup(), model = setup.model()
        await model.check()
        #expect(model.updates.map(\.app.name) == ["Planner", "Sketchbook"])
        // Reader matches the catalogue by its name alone.
        #expect(model.possible.map(\.app.name) == ["Reader"])
        setup.settings.updateChecksEnabled = false
        #expect(model.updates.isEmpty)
    }

    // MARK: - Reading the apps

    @Test func anAppIsReadFromItsBundle() throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("UpdateAppReaderTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func make(_ name: String, _ info: [String: String], holding extra: [String] = []) throws {
            let contents = folder.appendingPathComponent("Applications/\(name).app/Contents")
            for path in [""] + extra { try FileManager.default.createDirectory(at: contents.appendingPathComponent(path), withIntermediateDirectories: true) }
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try make("Planner", ["CFBundleIdentifier": "com.example.Planner", "CFBundleShortVersionString": "1.9", "CFBundleVersion": "19",
                             "SUFeedURL": "https://planner.example/feed.xml"], holding: ["Frameworks/Sparkle.framework"])
        try make("Notes Plus", ["CFBundleIdentifier": "com.example.Notes", "CFBundleShortVersionString": "4.0"], holding: ["_MASReceipt/receipt"])
        try make("Sample System", ["CFBundleIdentifier": "com.apple.sample"])
        try make("CleanAway", ["CFBundleIdentifier": "com.dangkhoabach.cleanaway"])
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Caskroom/planner/1.9/Planner.app"), withIntermediateDirectories: true)

        let apps = UpdateAppReader.apps(roots: [folder.path + "/Applications"], caskrooms: [folder.path + "/Caskroom", folder.path + "/none"])
        #expect(apps.map(\.name) == ["Notes Plus", "Planner"])
        let notes = try #require(apps.first), planner = try #require(apps.last)
        #expect(notes.isFromAppStore && !notes.hasSparkle && notes.feedURL == nil && notes.homebrewToken == nil)
        #expect(planner.hasSparkle && planner.feedURL == "https://planner.example/feed.xml" && planner.homebrewToken == "planner")
        #expect(planner.shortVersion == "1.9" && planner.build == "19" && !planner.isFromAppStore)
    }
}
