import CleanAwayCore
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
              runsLinux: { _ in false }, scan: IntelScan(home: home, root: root))
    }

    @MainActor func model(_ apps: [String]) -> IntelSoftwareModel { IntelSoftwareModel(sources: sources(apps), store: store) }
}

@MainActor
@Suite struct IntelSoftwareModelTests {
    private let intel = SampleIntelMac.intel, arm = SampleIntelMac.arm

    private func names(_ model: IntelSoftwareModel, _ group: IntelSoftwareModel.Group) -> [String] {
        (model.sections.first { $0.group == group }?.rows ?? []).map { row in
            switch row {
            case .thing(let things, let isUnderApp): (isUnderApp ? "  " : "") + things[0].name
            case .app(let path, let version, let parts): "\(IntelSoftwareModel.name(of: path)) \(version ?? "") with \(parts)"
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
