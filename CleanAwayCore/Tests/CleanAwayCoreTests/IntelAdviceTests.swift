import Foundation
import Testing
@testable import CleanAwayCore

@Suite struct IntelAdviceTests {
    private static let path = "/Applications/Kitebird.app"
    private static let app = InstalledAppInfo(path: path, name: "Kitebird", bundleID: "com.example.kitebird", shortVersion: "4.2", build: "420")

    private static func cask(_ version: String = "5.0", ids: [String] = ["com.example.kitebird"]) -> Cask {
        Cask(token: "kitebird", version: version, appNames: ["Kitebird.app"], bundleIDs: ids, homepage: "https://example.com/kitebird")
    }

    /// What is said once App Updates judged the app by these answers.
    private func outlook(feed: UpdateCheck.Feed = .notRead, catalogue: CaskCatalogue? = nil, app: InstalledAppInfo = app, choice: UpdateCheck.Choice = .init(),
                         isForIntel: Bool = true) -> IntelOutlook? {
        let verdict = UpdateCheck.verdict(for: app, feed: feed, catalogue: catalogue, choice: choice, system: "27.3") {
            $0.compare($1, options: .numeric) == .orderedDescending
        }
        let advisor = IntelAdvisor(answers: [.init(app: app, feed: feed, verdict: verdict)], catalogue: catalogue)
        let outlook = advisor.outlook(ofAppAt: Self.path, isForIntel: isForIntel)
        // With less to look through, it says the same.
        #expect(advisor.narrowed().outlook(ofAppAt: Self.path, isForIntel: isForIntel) == outlook)
        return outlook
    }

    private func feed(_ version: String, hardware: String? = nil) -> UpdateCheck.Feed {
        var item = Appcast.Item()
        (item.version, item.shortVersion, item.hardware, item.hasDownload) = (version + "0", version, hardware, true)
        return .newest(item)
    }

    @Test func withoutASourceNothingIsSaid() {
        #expect(outlook() == IntelOutlook())
        #expect(outlook(feed: .unreadable) == IntelOutlook())
        #expect(IntelAdvisor(answers: [], catalogue: nil).outlook(ofAppAt: Self.path, isForIntel: true) == nil)
        // Nor of an app the user left out of App Updates.
        #expect(outlook(catalogue: CaskCatalogue(casks: [Self.cask()]), choice: .init(isExcluded: true)) == nil)
    }

    @Test func theFeedOfTheMakerGoesFirst() {
        let marked = CaskCatalogue(casks: [Self.cask()], notes: ["kitebird": CaskNote(needsRosetta: true)])
        let known = outlook(feed: feed("50", hardware: "arm64"), catalogue: marked)
        #expect(known?.advice == [.newerForAppleSilicon("50")] && known?.hasUpdate == true)
        #expect(outlook(feed: feed("50"), catalogue: marked)?.advice == [.newestNeedsRosetta])
        #expect(outlook(feed: feed("50"))?.advice == [.newerInFeed("50")])
        // The installed version is the newest: its feed says nothing of the way on.
        #expect(outlook(feed: feed("4", hardware: "arm64"))?.advice == [])
    }

    @Test func homebrewSaysWhetherTheNewestVersionNeedsRosetta() {
        func said(_ version: String, _ notes: [String: CaskNote]) -> IntelOutlook? {
            outlook(catalogue: CaskCatalogue(casks: [Self.cask(version)], notes: notes))
        }
        let page = URL(string: "https://example.com/kitebird")
        #expect(said("5.0", [:]) == IntelOutlook(advice: [.newerUnmarked("5.0")], hasUpdate: true, page: page))
        #expect(said("4.2", [:]) == IntelOutlook(page: page))
        #expect(said("5.0", ["kitebird": CaskNote(needsRosetta: true)]) == IntelOutlook(advice: [.newestNeedsRosetta], hasUpdate: true, page: page))
        #expect(said("4.2", ["kitebird": CaskNote(hasAppleSiliconBuild: true)]) == IntelOutlook(advice: [.hasAppleSiliconBuild], page: page))
    }

    /// A list without notes marks nothing, so nothing is said of its marks.
    @Test func anOldCopyOfTheCatalogueClaimsNothing() throws {
        let old = try JSONDecoder().decode(CaskCatalogue.self, from: JSONEncoder().encode(["casks": [Self.cask()]]))
        #expect(outlook(catalogue: old)?.advice == [] && outlook(catalogue: old)?.hasUpdate == true)
    }

    @Test func aCaskMatchedByNameAloneSaysNothing() {
        let catalogue = CaskCatalogue(casks: [Self.cask(ids: [])], notes: ["kitebird": CaskNote(needsRosetta: true, ending: .discontinued)])
        #expect(outlook(catalogue: catalogue) == IntelOutlook())
    }

    @Test func theEndOfAnAppIsToldWithItsDateAndWhatFollowsIt() {
        let note = CaskNote(needsRosetta: true, ending: .discontinued, endedOn: "2024-05-10", replacement: "wren")
        let ended = IntelAdvice.ended(.discontinued, on: "2024-05-10", replacement: "wren")
        let found = outlook(catalogue: CaskCatalogue(casks: [], retired: [Self.cask("4.2")], notes: ["kitebird": note]))
        #expect(found == IntelOutlook(advice: [ended], page: URL(string: "https://example.com/kitebird")))
        // Its last version can still be one for Apple silicon.
        var native = note
        (native.needsRosetta, native.hasAppleSiliconBuild) = (false, true)
        #expect(outlook(catalogue: CaskCatalogue(casks: [], retired: [Self.cask("4.2")], notes: ["kitebird": native]))?.advice == [ended, .hasAppleSiliconBuild])
    }

    @Test func anAppForAppleSiliconWithPartsForIntelIsOnlyToldWhatConcernsThem() {
        func said(_ note: CaskNote?) -> [IntelAdvice]? {
            outlook(catalogue: CaskCatalogue(casks: [Self.cask()], notes: note.map { ["kitebird": $0] } ?? [:]), isForIntel: false)?.advice
        }
        #expect(said(CaskNote(needsRosetta: true)) == [.newestNeedsRosetta])
        #expect(said(CaskNote(hasAppleSiliconBuild: true)) == [] && said(nil) == [])
        #expect(outlook(feed: feed("50", hardware: "arm64"), isForIntel: false) == IntelOutlook(hasUpdate: true))
    }

    @Test func theAppStoreUpdatesItsOwn() {
        var app = Self.app
        app.isFromAppStore = true
        #expect(outlook(app: app) == IntelOutlook(advice: [.fromAppStore]))
    }

    // MARK: - Removing

    @Test func onlyWhatIsTheUsersOwnCanBeRemoved() {
        func removal(_ path: String, _ role: IntelItem.Role) -> IntelRules.Removal? {
            IntelRules.removal(of: IntelItem(path: path, name: "", role: role, certainty: .stops, reason: .intelOnly), home: "/Users/sam")
        }
        #expect(removal(Self.path, .app) == .uninstall && removal("/Users/sam/Games/Lantern.app", .game) == .uninstall)
        // A store keeps track of these, and a program without a bundle has nothing to uninstall.
        #expect(removal("/Users/sam/Library/Application Support/Steam/steamapps/common/Lantern/Lantern.app", .game) == nil)
        #expect(removal("/Users/sam/Games/lantern", .game) == nil)
        #expect(removal("/Users/sam/Library/Audio/Plug-Ins/VST3/Tide.vst3", .plugin(.vst3)) == .moveToTrash)
        #expect(removal("/Library/Audio/Plug-Ins/VST3/Tide.vst3", .plugin(.vst3)) == nil)
        #expect(removal("/Users/sam/Downloads/Setup.pkg", .installer) == .moveToTrash)
        #expect(removal("/Users/sam/bin/convert", .tool) == .moveToTrash)
        #expect(removal("/Users/sam/.local/share/tools/convert", .tool) == nil && removal("/usr/local/bin/convert", .tool) == nil)
        let others: [IntelItem.Role] = [.part, .printer, .scanner, .backgroundItem, .runtime, .engine, .kernelExtension, .libraries, .starter]
        #expect(others.allSatisfy { removal("/Users/sam/Library/x.app", $0) == nil })
    }

    @Test func whatChangedSinceIsNotAsFound() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let intel = MachO.thin(MachO.intel, MachO.loadable)
        let plugin = try mac.bundle(mac.root + "/Library/Audio/Plug-Ins/VST3/Tide.vst3", intel)
        var scan = mac.scan
        let item = try #require(scan.places(apps: []).first)
        #expect(item.path == plugin && IntelScan.isAsFound(item))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: plugin + "/Contents/MacOS/Tide")
        #expect(!IntelScan.isAsFound(item))
        try FileManager.default.removeItem(atPath: plugin)
        #expect(!IntelScan.isAsFound(item))
        try mac.link(plugin, to: "/Applications")
        #expect(!IntelScan.isAsFound(item))
    }
}
