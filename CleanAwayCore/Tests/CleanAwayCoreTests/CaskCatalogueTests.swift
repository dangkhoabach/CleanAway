import Foundation
import Testing
@testable import CleanAwayCore

/// Matching installed apps with a made-up catalogue in Homebrew's shape.
@Suite struct CaskCatalogueTests {
    private static let json = Data(#"""
    [
      {"token": "sketchbook", "version": "2.4,2400", "homepage": "https://example.com/sketchbook", "auto_updates": true, "disabled": false,
       "deprecated": false, "depends_on": {"macos": {">=": ["14"]}}, "variations": {
         "sonoma": {"version": "2.1", "url": "https://example.com/intel-old.dmg"},
         "arm64_sonoma": {"version": "2.2"},
         "tahoe": {"version": "2.3"}
       }, "artifacts": [
         {"uninstall": [{"quit": "com.example.Sketchbook"}]},
         {"app": ["Sketchbook.app"], "target": "/Applications/Sketchbook.app"},
         {"zap": [{"trash": ["~/Library/Preferences/com.example.sketchbook.plist", "~/Library/Caches/com.example.sketchbook.helper*",
                             "~/Library/Application Support/Sketchbook"], "rmdir": "~/Library/Example"}]}
       ]},
      {"token": "sketchbook@beta", "version": "3.0b1", "homepage": "https://example.com", "auto_updates": null, "disabled": false,
       "deprecated": false, "depends_on": {}, "variations": {}, "artifacts": [
         {"app": ["Sketchbook.app"]}, {"zap": [{"trash": "~/Library/Preferences/com.example.sketchbook.plist"}]}
       ]},
      {"token": "reader", "version": "latest", "homepage": "https://example.org/reader", "auto_updates": null, "disabled": false,
       "deprecated": false, "depends_on": {"macos": {}}, "variations": {}, "artifacts": [
         {"app": ["Reader Installer/Reader 5.app", {"target": "Reader.app"}]},
         {"zap": [{"trash": ["~/Library/Saved Application State/org.example.reader.savedState"]}]}
       ]},
      {"token": "weather", "version": "1.5", "homepage": "https://example.org/weather", "auto_updates": null, "disabled": false,
       "deprecated": false, "depends_on": {"arch": [{"type": "arm", "bits": 64}]}, "variations": {}, "artifacts": [{"app": ["Weather.app"]}]},
      {"token": "tunnel", "version": "7.1", "homepage": "https://example.net/tunnel", "auto_updates": null, "disabled": false,
       "deprecated": false, "depends_on": {}, "variations": {}, "artifacts": [
         {"pkg": ["Tunnel.pkg"]}, {"uninstall": [{"quit": ["net.example.tunnel", "net.example.tunnel.agent"], "pkgutil": "net.example.pkg"}]}
       ]},
      {"token": "gone", "version": "1.0", "homepage": "", "auto_updates": null, "disabled": true, "deprecated": false, "depends_on": {},
       "variations": {}, "artifacts": [{"app": ["Gone.app"]}]},
      {"token": "font-sample", "version": "1.0", "homepage": "", "auto_updates": null, "disabled": false, "deprecated": false,
       "depends_on": {}, "variations": {}, "artifacts": [{"font": ["Sample.ttf"]}]}
    ]
    """#.utf8)

    private func catalogue(isAppleSilicon: Bool = true, system: Int = 27) throws -> CaskCatalogue {
        try CaskCatalogue(json: Self.json, isAppleSilicon: isAppleSilicon, system: system)
    }

    @Test func keepsOnlyWhatInstallsAnApp() throws {
        #expect(try catalogue().casks.map(\.token) == ["sketchbook", "reader", "weather", "tunnel"])
        #expect(try catalogue(isAppleSilicon: false).casks.map(\.token) == ["sketchbook", "reader", "tunnel"])
        let sketchbook = try #require(try catalogue().casks.first)
        #expect(sketchbook.bundleIDs == ["com.example.Sketchbook", "com.example.sketchbook.helper"])
        #expect(sketchbook.updatesItself && sketchbook.minimumSystem == "14" && sketchbook.shownVersion == "2.4")
        #expect(try catalogue().casks[1].appNames == ["Reader.app"])
    }

    // MARK: - Notes

    private static let noted = Data(#"""
    [
      {"token": "atlas", "version": "4.0", "url": "https://example.com/atlas-arm.dmg", "caveats_rosetta": null, "disabled": false, "deprecated": false,
       "depends_on": {}, "variations": {"golden_gate": {"url": "https://example.com/atlas-intel.dmg"}, "arm64_big_sur": {"caveats_rosetta": true}},
       "artifacts": [{"app": ["Atlas.app"]}, {"uninstall": [{"quit": "com.example.atlas"}]}]},
      {"token": "bramble", "version": "2.0", "url": "https://example.com/bramble.dmg", "caveats_rosetta": true, "disabled": false, "deprecated": false,
       "depends_on": {}, "variations": {}, "artifacts": [{"app": ["Bramble.app"]}, {"uninstall": [{"quit": "com.example.bramble"}]}]},
      {"token": "clover", "version": "1.8", "url": "https://example.com/clover.dmg", "caveats_rosetta": true, "disabled": true, "deprecated": false,
       "deprecation_date": "2024-05-10", "deprecation_reason": "discontinued", "deprecation_replacement_cask": "atlas",
       "disable_date": "2025-05-10", "disable_reason": "discontinued", "disable_replacement_cask": "atlas",
       "depends_on": {}, "variations": {}, "artifacts": [{"app": ["Clover.app"]}, {"uninstall": [{"quit": "com.example.clover"}]}]},
      {"token": "dune", "version": "3", "url": "https://example.com/dune.dmg", "disabled": true, "deprecated": false, "disable_date": "2026-09-01",
       "disable_reason": "fails_gatekeeper_check", "depends_on": {}, "variations": {}, "artifacts": [{"app": ["Dune.app"]}]},
      {"token": "elm", "version": "1", "url": "https://example.com/elm.dmg", "disabled": false, "deprecated": false,
       "depends_on": {"arch": [{"type": "arm", "bits": 64}]}, "variations": {}, "artifacts": [{"app": ["Elm.app"]}]},
      {"token": "fern", "version": "1", "url": "https://example.com/fern.dmg", "disabled": false, "deprecated": false,
       "depends_on": {}, "variations": {}, "artifacts": [{"app": ["Fern.app"]}]}
    ]
    """#.utf8)

    @Test func notesSayWhatHomebrewKnowsOfRosettaAndOfTheMaker() throws {
        let catalogue = try CaskCatalogue(json: Self.noted, isAppleSilicon: true, system: 27)
        func note(_ name: String) -> CaskNote? { catalogue.note(fileName: name + ".app", bundleID: "com.example." + name.lowercased())?.note }
        #expect(note("Atlas") == CaskNote(hasAppleSiliconBuild: true))
        #expect(note("Bramble") == CaskNote(needsRosetta: true))
        #expect(note("Clover") == CaskNote(needsRosetta: true, ending: .discontinued, endedOn: "2024-05-10", replacement: "atlas"))
        #expect(note("Elm") == CaskNote(hasAppleSiliconBuild: true))
        // Why Homebrew stopped is not always about the maker.
        #expect(note("Dune") == nil)
        #expect(note("Fern") == nil)
        // On an older macOS the newest version for it still needs Rosetta.
        #expect(try CaskCatalogue(json: Self.noted, isAppleSilicon: true, system: 11).notes?["atlas"]?.needsRosetta == true)
    }

    /// App Updates offers none of the casks Homebrew stopped looking after.
    @Test func aRetiredCaskIsNoUpdate() throws {
        let catalogue = try CaskCatalogue(json: Self.noted, isAppleSilicon: true, system: 27)
        #expect(catalogue.casks.map(\.token) == ["atlas", "bramble", "elm", "fern"])
        #expect(catalogue.retired?.map(\.token) == ["clover"])
        #expect(catalogue.match(fileName: "Clover.app", bundleID: "com.example.clover") == nil)
    }

    @Test func aCopyKeptBeforeThereWereNotesIsStillRead() throws {
        let old = Data(#"{"casks": [{"token": "atlas", "version": "4.0", "appNames": ["Atlas.app"], "bundleIDs": [], "homepage": "", "updatesItself": false}]}"#.utf8)
        let catalogue = try JSONDecoder().decode(CaskCatalogue.self, from: old)
        #expect(catalogue.casks.map(\.token) == ["atlas"] && catalogue.notes == nil && catalogue.retired == nil)
        #expect(catalogue.note(fileName: "Atlas.app", bundleID: "com.example.atlas") == nil)
        let new = try CaskCatalogue(json: Self.noted, isAppleSilicon: true, system: 27)
        #expect(try JSONDecoder().decode(CaskCatalogue.self, from: JSONEncoder().encode(new)) == new)
    }

    @Test func aCaskIsMatchedByBundleIdentifierNotByNameAlone() throws {
        let catalogue = try catalogue()
        let match = try #require(catalogue.match(fileName: "sketchbook.app", bundleID: "com.example.sketchbook"))
        #expect(match.cask.token == "sketchbook" && match.isCertain)
        // Another app that happens to have the same file name.
        #expect(catalogue.match(fileName: "Sketchbook.app", bundleID: "org.other.sketchbook") == nil)
        // The cask names no identifier: only a guess.
        #expect(catalogue.match(fileName: "Weather.app", bundleID: "org.example.weather")?.isCertain == false)
        #expect(catalogue.match(fileName: "Weather.app", bundleID: "") == nil)
    }

    /// Its cask can't name the app, only the package that installs it.
    @Test func anAppFromAPackageIsMatchedByItsIdentifier() throws {
        let match = try #require(try catalogue().match(fileName: "Tunnel.app", bundleID: "net.example.tunnel"))
        #expect(match.cask.token == "tunnel" && match.isCertain)
    }

    @Test func twoCasksOfOneAppAreNoCertainMatch() {
        let casks = ["office", "office-still"].map { Cask(token: $0, version: "1", appNames: ["Office.app"], bundleIDs: ["org.example.office"]) }
        #expect(CaskCatalogue(casks: casks).match(fileName: "Office.app", bundleID: "org.example.office") == .init(cask: casks[0], isCertain: false))
    }

    @Test func aChannelCaskIsNotPickedOverThePlainOne() throws {
        #expect(try !catalogue().casks.contains { $0.token.contains("@") })
    }

    @Test func theVariationForThisChipAndSystemIsUsed() throws {
        func version(_ isAppleSilicon: Bool, _ system: Int) throws -> String? { try catalogue(isAppleSilicon: isAppleSilicon, system: system).casks.first?.version }
        #expect(try version(true, 27) == "2.4,2400")
        #expect(try version(true, 14) == "2.2")
        #expect(try version(false, 14) == "2.1")
        #expect(try version(false, 26) == "2.3")
        // Newer than every name known: as the newest known.
        #expect(try version(true, 30) == "2.4,2400")
    }

    // MARK: - Versions

    private func order(_ cask: String, _ short: String, _ build: String) -> AppVersion.Order {
        Cask(token: "sample", version: cask, appNames: ["Sample.app"]).compared(toShort: short, build: build)
    }

    @Test func theBuildAfterTheCommaCanSettleEquality() {
        #expect(order("2.1.3,2134", "2.1.2", "2134") == .same)
        #expect(order("2.4,2400", "2.4", "9") == .same)
        // Many apps leave their build at 1.
        #expect(order("2.0,1", "1.0", "1") == .newer)
    }

    @Test func aBuildWrittenIntoTheVersionIsTheSameVersion() {
        #expect(order("3.37.750", "3.37", "750") == .same)
        #expect(order("1.18-818", "1.18", "818") == .same)
        #expect(order("3.37.751", "3.37", "750") == .newer)
        #expect(order("5120", "3.1", "5120") == .same)
    }

    @Test func anEmptyShortVersionFallsBackToTheBuild() {
        #expect(order("6.1,1791918634", "", "6.1") == .same)
        #expect(order("6.2,1791918634", "", "6.1") == .newer)
    }

    @Test func aHigherInstalledVersionIsNotAnUpdate() {
        #expect(order("2.1.3,1", "2.6.2", "1") == .older)
    }

    @Test func theLatestKeywordGivesNoVerdict() {
        #expect(order("latest", "1.0", "1") == .unknown)
    }

    /// The catalogue adds a build number the app itself doesn't write.
    @Test func aBuildOnlyTheCatalogueWritesIsNoUpdate() {
        #expect(order("10.0.0.4893", "10.0.0", "10.0.0") == .same)
        #expect(order("10.0.0.4893", "9.1.0", "9.1.0") == .newer)
        // The app writes its build: that one tells.
        #expect(order("10.0.0.4893", "10.0.0", "4800") == .newer)
        // A short number is a fix of its own, and two parts are too few to know.
        #expect(order("1.5.10.4", "1.5.10", "1.5.10") == .newer)
        #expect(order("26.12.190", "26.12", "26.12") == .newer)
    }

    /// A download is kept only when Homebrew vouches for the file and one
    /// app comes out of it.
    @Test func onlyAPlainDownloadWithAChecksumIsKept() throws {
        let hash = String(repeating: "ab", count: 32), other = String(repeating: "cd", count: 32)
        func cask(_ fields: String, artifacts: String = #"{"app": ["A.app"]}"#) throws -> Cask? {
            let json = #"[{"token": "a", "version": "1", "url": "https://example.com/a.zip", "artifacts": ["# + artifacts + "], " + fields + "}]"
            return try CaskCatalogue(json: Data(json.utf8), isAppleSilicon: true, system: 27).casks.first
        }
        let plain = try cask(#""sha256": "\#(hash)", "url_specs": {"verified": "example.com/"}, "container": null"#)
        #expect(plain?.url == "https://example.com/a.zip" && plain?.sha256 == hash)
        for fields in [#""sha256": "no_check""#, #""sha256": null"#, #""sha256": "\#(hash)", "url_specs": {"referer": "https://example.com"}"#,
                       #""sha256": "\#(hash)", "container": {"nested": "a.dmg"}"#] {
            let cask = try cask(fields)
            #expect(cask != nil && cask?.url == nil && cask?.sha256 == nil, "\(fields)")
        }
        #expect(try cask(#""sha256": "\#(hash)""#, artifacts: #"{"app": ["A.app"]}, {"pkg": ["a.pkg"]}"#)?.url == nil)
        let varied = try cask(#""sha256": "\#(hash)", "variations": {"arm64_golden_gate": {"url": "https://example.com/arm.zip", "sha256": "\#(other)"}}"#)
        #expect(varied?.url == "https://example.com/arm.zip" && varied?.sha256 == other)
    }
}
