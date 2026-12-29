@testable import CleanAwayCore
import Foundation
import GRDB
import Testing
@testable import CleanAway

/// A made-up disk with a few apps. The files of code are only headers,
/// written here; nothing of them can run.
final class SampleIntelMac: @unchecked Sendable {
    let folder: String
    var home: String { folder + "/home" }
    var root: String { folder + "/disk" }
    let store: IntelStore

    static let intel: UInt32 = 0x0100_0007, arm: UInt32 = 0x0100_000C

    init() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/IntelSoftware-\(UUID().uuidString)"
        store = IntelStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }

    @discardableResult
    func file(_ path: String, chip: UInt32, isLibrary: Bool = false) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let words: [UInt32] = [0xFEED_FACF, chip, 0, isLibrary ? 6 : 2, 0, 0, 0, 0]
        try words.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: path)) }
        chmod(path, 0o755)
        return path
    }

    @discardableResult
    func bundle(_ path: String, chip: UInt32, version: String = "1.0", isGame: Bool = false) throws -> String {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        try file(path + "/Contents/MacOS/" + name, chip: chip)
        var info: [String: Any] = ["CFBundleExecutable": name, "CFBundleShortVersionString": version]
        if isGame { info["LSApplicationCategoryType"] = "public.app-category.games" }
        try (info as NSDictionary).write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
        return path
    }

    func app(_ name: String, chip: UInt32, version: String = "1.0", isGame: Bool = false) throws -> String {
        try bundle(root + "/Applications/\(name).app", chip: chip, version: version, isGame: isGame)
    }

    /// Nothing here asks macOS about this Mac.
    func sources(_ apps: [String]) -> IntelSoftwareModel.Sources {
        .init(apps: { .init(paths: apps) }, history: { RosettaHistory(json: Data()) }, running: { [] }, isRosettaInstalled: { true },
              runsLinux: { _ in false }, lastOpened: { _ in nil }, advisor: { nil }, trash: { [folder] url in
                  let target = URL(fileURLWithPath: folder + "/Trash/" + url.lastPathComponent)
                  try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                  try FileManager.default.moveItem(at: url, to: target)
                  return target
              }, home: home, system: 27, scan: IntelScan(home: home, root: root))
    }

    /// What App Updates would know of an app after a check of this catalogue.
    static func advisor(_ apps: [(path: String, version: String)], _ catalogue: CaskCatalogue) -> IntelAdvisor {
        IntelAdvisor(answers: apps.map { path, version in
            let name = IntelSoftwareModel.name(of: path)
            let app = InstalledAppInfo(path: path, name: name, bundleID: "com.example." + name.replacingOccurrences(of: " ", with: ""), shortVersion: version, build: version)
            let verdict = UpdateCheck.verdict(for: app, feed: .notRead, catalogue: catalogue, system: "27.3") { _, _ in false }
            return .init(app: app, feed: .notRead, verdict: verdict)
        }, catalogue: catalogue)
    }

    static func cask(_ name: String, _ version: String) -> Cask {
        let id = name.replacingOccurrences(of: " ", with: "")
        return Cask(token: id.lowercased(), version: version, appNames: [name + ".app"], bundleIDs: ["com.example." + id], homepage: "https://example.com/" + id)
    }

    @MainActor func model(_ apps: [String]) -> IntelSoftwareModel { IntelSoftwareModel(sources: sources(apps), store: store) }
}

@MainActor
@Suite struct IntelSoftwareModelTests {
    private let intel = SampleIntelMac.intel, arm = SampleIntelMac.arm

    private func names(_ model: IntelSoftwareModel, _ group: IntelSoftwareModel.Group) -> [String] {
        (model.sections.first { $0.group == group }?.rows ?? []).map { row in
            switch row {
            case .thing(let things, let isUnderApp, _): (isUnderApp ? "  " : "") + things[0].name
            case .app(let path, let version, let parts, _): "\(IntelSoftwareModel.name(of: path)) \(version ?? "") with \(parts)"
            }
        }
    }

    @Test func sortsWhatItFindsAndCountsWhatNeedsRosetta() async throws {
        let mac = try SampleIntelMac()
        let sketch = try mac.app("Sketchbook", chip: arm, version: "7.1")
        try mac.file(sketch + "/Contents/Helpers/sketch-export", chip: intel)
        try mac.file(sketch + "/Contents/Resources/deep/updater", chip: intel)
        let quill = try mac.app("Quill", chip: arm)
        try mac.file(quill + "/Contents/Resources/old.dylib", chip: intel, isLibrary: true)
        for folder in ["Components/Tideline.component", "VST3/Tideline.vst3"] {
            let path = mac.root + "/Library/Audio/Plug-Ins/" + folder
            try mac.bundle(path, chip: intel, version: "1.4")
            try mac.file(path + "/Contents/MacOS/Tideline", chip: intel, isLibrary: true)
        }
        let model = mac.model([sketch, quill, try mac.app("Kitebird", chip: intel, version: "4.2"),
                               try mac.app("Lantern", chip: intel, isGame: true), try mac.app("Meadow", chip: arm)])
        #expect(model.awaitsFigures && model.needed == 0)
        model.scan()
        #expect(model.isScanning)
        await model.waitForScan()

        #expect(names(model, .stops) == ["Kitebird", "Sketchbook 7.1 with 2", "  sketch-export", "  updater"])
        // One plug-in in two formats is one thing.
        #expect(names(model, .needsRosettaToLoad) == ["Tideline"])
        #expect(names(model, .mayKeepWorking) == ["Lantern"])
        #expect(names(model, .noLongerOfUse) == ["Quill"])
        #expect(model.needed == 4)
        #expect(!model.isScanning && model.lookedAt != nil && !model.wasStopped && !model.awaitsFigures)
        #expect(model.facts.apps == 5 && model.facts.appsDone == 5)
    }

    @Test func whatIsKeptForNowIsNotCountedAndIsRemembered() async throws {
        let mac = try SampleIntelMac()
        let apps = [try mac.app("Kitebird", chip: intel), try mac.app("Oakleaf", chip: intel)]
        let model = mac.model(apps)
        model.scan()
        await model.waitForScan()
        let kite = try #require(model.sections.first?.rows.first?.things)
        await model.setKept(true, kite)
        #expect(model.isKept(kite) && model.needed == 1 && names(model, .kept) == ["Kitebird"])

        let later = mac.model(apps)
        later.scan()
        await later.waitForScan()
        #expect(names(later, .stops) == ["Oakleaf"] && names(later, .kept) == ["Kitebird"])
        await later.setKept(false, kite)
        #expect(later.needed == 2 && names(later, .kept) == [])
    }

    /// A choice made while the look goes on is not taken back by it.
    @Test func keepingDuringAScanStays() async throws {
        let mac = try SampleIntelMac(), apps = [try mac.app("Kitebird", chip: intel)]
        let model = mac.model(apps)
        model.scan()
        await model.waitForScan()
        let kite = try #require(model.sections.first?.rows.first?.things)
        model.scan(isFresh: true)
        try await Task.sleep(for: .milliseconds(20))
        await model.setKept(true, kite)
        await model.waitForScan()
        #expect(model.needed == 0 && names(model, .kept) == ["Kitebird"] && model.keepsWhatNeedsRosetta)
    }

    /// Only apps that changed are looked through again, unless asked.
    @Test func looksInsideAgainOnlyWhatChanged() async throws {
        let mac = try SampleIntelMac()
        let lark = try mac.app("Lark", chip: arm), wren = try mac.app("Wren", chip: arm)
        let model = mac.model([lark, wren])
        model.scan()
        await model.waitForScan()
        #expect(try model.needed == 0 && mac.store.insides().count == 2)

        // Deep inside: the stamp of the app stays, so it isn't seen yet.
        for app in [lark, wren] { try mac.file(app + "/Contents/Resources/x/tool", chip: intel) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: wren + "/Contents/Info.plist")
        model.scan()
        await model.waitForScan()
        #expect(names(model, .stops) == ["Wren 1.0 with 1", "  tool"])
        model.scan(isFresh: true)
        await model.waitForScan()
        #expect(model.needed == 2)

        // What is gone leaves the list with the next look.
        try FileManager.default.removeItem(atPath: wren)
        model.scan()
        await model.waitForScan()
        #expect(names(model, .stops) == ["Lark 1.0 with 1", "  tool"])
    }

    @Test func stoppingEndsItAtOnceAndKeepsWhatWasFound() async throws {
        let mac = try SampleIntelMac()
        let kite = try mac.app("Kitebird", chip: intel)
        let lark = try mac.app("Lark", chip: arm)
        // System Information takes its time, so that there is some to stop.
        var sources = mac.sources([kite, lark])
        sources.history = {
            Thread.sleep(forTimeInterval: 0.5)
            return RosettaHistory(json: Data())
        }
        let model = IntelSoftwareModel(sources: sources, store: mac.store)
        model.scan()
        while model.needed == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.isScanning)
        model.stop()
        #expect(!model.isScanning && model.wasStopped && model.lookedAt == nil)
        let clock = ContinuousClock(), start = clock.now
        await model.waitForScan()
        #expect(clock.now - start < .milliseconds(100))
        #expect(names(model, .stops) == ["Kitebird"] && model.lookedAt == nil)

        // The next look carries on.
        model.scan()
        await model.waitForScan()
        #expect(model.facts.appsDone == 2 && !model.wasStopped && model.lookedAt != nil)
    }

    /// The list changes at most ten times a second.
    @Test func theListGrowsInBatches() async throws {
        let mac = try SampleIntelMac()
        let lark = try mac.app("Lark", chip: arm)
        for number in 0..<450 { try mac.file(lark + "/Contents/Helpers/tool-\(number)", chip: intel) }
        let model = mac.model([lark])
        var sizes: [Int] = []
        model.scan()
        while model.isScanning {
            if model.needed != sizes.last { sizes.append(model.needed) }
            try await Task.sleep(for: .milliseconds(10))
        }
        sizes.append(model.needed)
        #expect(model.needed == 450)
        #expect(zip(sizes, sizes.dropFirst()).allSatisfy { $1 - $0 <= IntelSoftwareModel.batch }, "\(sizes)")
    }

    @Test func tellsWhatRunsAndWhatRan() async throws {
        let mac = try SampleIntelMac()
        let kite = try mac.app("Kitebird", chip: intel), oak = try mac.app("Oakleaf", chip: intel)
        var sources = mac.sources([kite, oak])
        sources.running = { [oak + "/Contents/MacOS/Oakleaf"] }
        sources.history = {
            RosettaHistory(json: Data("""
            {"SPLegacySoftwareDataType": [{"process_identity": {"identity_path": "\(kite)/Contents/MacOS/Kitebird"}, "responsible_identity": {},
             "number_of_times_launched": 21, "previously_launched_date": "2026-12-14T08:00:00Z", "reason": "reason_x86_only"}]}
            """.utf8))
        }
        let model = IntelSoftwareModel(sources: sources, store: nil)
        model.scan()
        await model.waitForScan()
        #expect(model.facts.running == [oak])
        #expect(model.sections.first?.rows.flatMap(\.things).map { $0.use?.launches } == [21, nil])
    }

    // MARK: - The way on

    @Test func tellsWhatAppUpdatesKnowsAndLeadsThere() async throws {
        let mac = try SampleIntelMac()
        let kite = try mac.app("Kitebird", chip: intel, version: "4.2"), oak = try mac.app("Oakleaf", chip: intel), lark = try mac.app("Lark", chip: arm)
        try mac.file(lark + "/Contents/Helpers/tool", chip: intel)
        var sources = mac.sources([kite, oak, lark])
        let catalogue = CaskCatalogue(casks: [SampleIntelMac.cask("Kitebird", "5.0"), SampleIntelMac.cask("Lark", "2.0")],
                                      retired: [SampleIntelMac.cask("Oakleaf", "1.0")], notes: ["oakleaf": CaskNote(ending: .discontinued, endedOn: "2024-05-10")])
        let advisor = SampleIntelMac.advisor([(kite, "4.2"), (oak, "1.0"), (lark, "1.0")], catalogue)
        sources.advisor = { advisor }
        let model = IntelSoftwareModel(sources: sources, store: nil)
        model.scan()
        await model.waitForScan()
        #expect(!model.updatesAreOff)

        let rows = try #require(model.sections.first?.rows)
        #expect(rows.map(\.name) == ["Kitebird", "Lark", "tool", "Oakleaf"])
        #expect(rows.map { $0.outlook?.advice } == [[.newerUnmarked("5.0")], [], nil, [.ended(.discontinued, on: "2024-05-10", replacement: nil)]])
        #expect(rows.map { model.deeds(for: $0) } == [[.seeUpdate, .uninstall, .showInFinder], [.seeUpdate, .showInFinder], [.showInFinder], [.uninstall, .showInFinder]])

        // Turned off, nothing of it is left.
        sources.advisor = { nil }
        let off = IntelSoftwareModel(sources: sources, store: nil)
        off.scan()
        await off.waitForScan()
        #expect(off.updatesAreOff && off.sections.flatMap(\.rows).allSatisfy { $0.outlook == nil })
        // Once macOS no longer runs them, removing comes first.
        sources.advisor = { advisor }
        sources.system = 28
        let past = IntelSoftwareModel(sources: sources, store: nil)
        past.scan()
        await past.waitForScan()
        #expect(past.isPast && !model.isPast && past.deeds(for: rows[0]) == [.uninstall, .seeUpdate, .showInFinder])
    }

    /// A plug-in in two formats goes as one, into the history and onto the
    /// list of what CleanAway moved to the Trash.
    @Test func movesTheUsersOwnPluginsToTheTrash() async throws {
        let mac = try SampleIntelMac(), library = mac.home + "/Library/Audio/Plug-Ins/"
        for path in ["Components/Tideline.component", "VST3/Tideline.vst3", "VST3/Harbor.vst3"].map({ library + $0 }) {
            try mac.bundle(path, chip: intel)
            try mac.file(path + "/Contents/MacOS/" + IntelSoftwareModel.name(of: path), chip: intel, isLibrary: true)
        }
        let database = try AppDatabase(inMemory: DatabaseQueue()), history = CleanupHistory(dbQueue: database.dbQueue)
        var message = ""
        let model = IntelSoftwareModel(sources: mac.sources([]), store: nil, ledger: TrashLedger(dbQueue: database.dbQueue)) {
            message = $0
            try? history.record(.init(kind: .files, bytes: $1, items: $2, left: $3))
        }
        model.scan()
        await model.waitForScan()
        let rows = try #require(model.sections.first?.rows)
        #expect(rows.map(\.name) == ["Harbor", "Tideline"] && model.deeds(for: rows[1]) == [.moveToTrash, .showInFinder])
        await model.moveToTrash(rows[1].things)
        #expect(names(model, .needsRosettaToLoad) == ["Harbor"] && model.needed == 1)
        #expect(!FileManager.default.fileExists(atPath: library + "VST3/Tideline.vst3") && FileManager.default.fileExists(atPath: mac.folder + "/Trash/Tideline.vst3"))
        #expect(try TrashLedger(dbQueue: database.dbQueue).entries().count == 2)
        #expect(try history.runs().map(\.items) == [["Tideline"]] && !message.isEmpty)

        // Updated since the look, it stays.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: library + "VST3/Harbor.vst3/Contents/MacOS/Harbor")
        await model.moveToTrash(rows[0].things)
        #expect(FileManager.default.fileExists(atPath: library + "VST3/Harbor.vst3") && model.needed == 1)
        #expect(try history.runs().first?.left == ["Harbor"])
    }

    /// The Overview's look counts what is known of the insides, but looks
    /// into no app itself, and gives way to the page.
    @Test func theOverviewsLookIsShort() async throws {
        let mac = try SampleIntelMac()
        let kite = try mac.app("Kitebird", chip: intel), lark = try mac.app("Lark", chip: arm)
        try mac.file(lark + "/Contents/Helpers/tool", chip: intel)
        try mac.file(lark + "/Contents/Resources/x/deep", chip: intel)
        let model = mac.model([kite, lark])
        await model.glance()
        #expect(model.needed == 2 && !model.isScanning && model.lookedAt == nil && !model.awaitsFigures)
        #expect(try mac.store.insides().isEmpty)
        model.scan()
        await model.waitForScan()
        #expect(model.needed == 3 && model.lookedAt != nil)
        let later = mac.model([kite, lark])
        await later.glance()
        #expect(later.needed == 3)

        async let short: Void = later.glance()
        await Task.yield()
        later.scan()
        #expect(later.isScanning)
        await later.waitForScan()
        await short
        #expect(later.needed == 3 && later.lookedAt != nil && !later.isScanning)
    }

    @Test func everySentenceIsInBothLanguages() {
        let english = IntelWords(locale: Locale(identifier: "en")), vietnamese = IntelWords(locale: Locale(identifier: "vi"))
        let ended = IntelAdvice.ended(.discontinued, on: "2024-05-10", replacement: "wren")
        #expect(english.advice(ended) == "Discontinued by its maker (Homebrew, May 10, 2024). Homebrew names wren in its place.")
        #expect(english.advice(.ended(.unmaintained, on: nil, replacement: nil)) == "No longer maintained (Homebrew).")
        let all: [IntelAdvice] = [ended, .ended(.unmaintained, on: nil, replacement: nil), .ended(.noLongerAvailable, on: nil, replacement: nil), .fromAppStore,
                                  .newerForAppleSilicon("5"), .newerInFeed("5"), .newestNeedsRosetta, .hasAppleSiliconBuild, .newerUnmarked("5")]
        #expect(all.allSatisfy { english.advice($0) != vietnamese.advice($0) })
        #expect(vietnamese.advice(.newerUnmarked("5.0")) == "Đã có bản 5.0; Homebrew không ghi là cần Rosetta.")
        let parts = IntelSoftwareModel.Row.app(path: "/a.app", version: "7.1", parts: 1)
        #expect(english.caption(parts, facts: .init()) == "Apple silicon, with 1 Intel part · 7.1")
    }

    @Test func exportsWhatThePageShows() async throws {
        let mac = try SampleIntelMac()
        let kite = try mac.app("Kitebird", chip: intel, version: "4.2"), lark = try mac.app("Lark", chip: arm)
        try mac.file(lark + "/Contents/Helpers/tool", chip: intel)
        var sources = mac.sources([kite, lark])
        let advisor = SampleIntelMac.advisor([(kite, "4.2")], CaskCatalogue(casks: [SampleIntelMac.cask("Kitebird", "5.0")]))
        sources.advisor = { advisor }
        sources.running = { [kite + "/Contents/MacOS/Kitebird"] }
        let model = IntelSoftwareModel(sources: sources, store: nil)
        model.scan()
        await model.waitForScan()
        let vietnamese = IntelReportExporter(model: model, words: IntelWords(locale: Locale(identifier: "vi")))

        // Two things, so two lines under the names of the columns, in English.
        let table = vietnamese.text(.csv).components(separatedBy: "\r\n")
        #expect(table.count == 4 && table[3].isEmpty)
        #expect(table[1].hasPrefix("stops,no,app,Kitebird,,\(kite),4.2,") && table[1].contains(",5.0,"))
        #expect(table[1].hasSuffix("Version 5.0 exists; Homebrew doesn't mark it as needing Rosetta.; Running now through Rosetta"))
        #expect(table[2].hasPrefix("stops,no,helper,tool,\(lark),"))

        let text = vietnamese.text(.markdown)
        #expect(text.hasPrefix("# Phần mềm Intel\n") && text.contains("macOS 28, bản lớn kế tiếp của macOS"))
        #expect(text.contains("Đã có bản 5.0") && text.contains("## Những gì trang này không xem"))
        #expect(text.contains(ProcessInfo.processInfo.hostName) == false && text.contains("Mac này đang có Rosetta"))
    }

    // MARK: - What it asks macOS

    @Test func takesAppsFromSpotlightThatAreNotInApplications() throws {
        let mac = try SampleIntelMac()
        let inside = try mac.app("Kitebird", chip: intel), folder = mac.root + "/Applications"
        let elsewhere = "/opt/tools/Wren.app"
        let found = IntelSources.apps(roots: [folder], home: "/Users/sample") {
            [inside, elsewhere, "/Users/sample/Documents/Old.app", "/Users/sample/.Trash/Gone.app", "/System/Applications/Clock.app",
             inside + "/Contents/Helpers/Part.app", "/Volumes/Backup/Kitebird.app"]
        }
        #expect(found.paths == [inside, elsewhere] && !found.isSpotlightMissing)
        let silent = IntelSources.apps(roots: [folder], home: "/Users/sample") { [] }
        #expect(silent.paths == [inside] && silent.isSpotlightMissing)
    }

    @Test func knowsWhatRunsLinux() throws {
        let mac = try SampleIntelMac()
        #expect(!IntelSources.runsLinux(apps: ["/Applications/Kitebird.app"], home: mac.home))
        #expect(IntelSources.runsLinux(apps: ["/Applications/UTM.app"], home: mac.home))
        try FileManager.default.createDirectory(atPath: mac.home + "/.colima", withIntermediateDirectories: true)
        #expect(IntelSources.runsLinux(apps: [], home: mac.home))
    }

    /// The tests' host shows the window: the page must not look at this Mac.
    @Test func theSharedModelDoesNothingInTests() {
        IntelSoftwareModel.shared.appear()
        #expect(!IntelSoftwareModel.shared.isScanning)
    }
}
