import Foundation
import Testing
@testable import CleanAwayCore

@Suite struct IntelRulesTests {
    private func certainty(_ role: IntelItem.Role, _ code: MachOHeader.Code = .intelOnly, isProgram: Bool = true, prefersIntel: Bool = false,
                           twin: Bool = false) -> IntelItem.Certainty? {
        IntelRules.verdict(.init(role: role, code: code, isProgram: isProgram, prefersIntel: prefersIntel, hasAppleSiliconTwin: twin))?.certainty
    }

    @Test func whatRunsOnItsOwnStops() {
        for role in [IntelItem.Role.app, .part, .printer, .scanner, .backgroundItem, .tool, .runtime] {
            #expect(certainty(role) == .stops)
        }
        // An input method is an app of its own.
        #expect(certainty(.plugin(.inputMethod)) == .stops)
    }

    @Test func whatIsLoadedNeedsRosettaToLoad() {
        for kind in IntelItem.PluginKind.allCases { #expect(certainty(.plugin(kind), isProgram: false) == .needsRosettaToLoad) }
        #expect(certainty(.printer, isProgram: false) == .needsRosettaToLoad)
        #expect(certainty(.scanner, isProgram: false) == .needsRosettaToLoad)
    }

    @Test func whatAppleLeftOpenIsNotCounted() {
        #expect(certainty(.game) == .mayKeepWorking)
        #expect(certainty(.engine) == .check)
        #expect(certainty(.installer) == .check)
        #expect(certainty(.starter) == .check)
        #expect(certainty(.app, .universal, prefersIntel: true) == .check)
        #expect(IntelItem.Certainty.allCases.filter(\.isCounted) == [.stops, .needsRosettaToLoad])
    }

    @Test func whatNeverRunsHereIsOfNoUse() {
        #expect(certainty(.kernelExtension) == .noLongerOfUse)
        #expect(certainty(.app, .legacy) == .noLongerOfUse)
        #expect(certainty(.plugin(.vst), .legacy, isProgram: false) == .noLongerOfUse)
        #expect(certainty(.part, twin: true) == .noLongerOfUse)
        #expect(certainty(.libraries) == .noLongerOfUse)
    }

    @Test func whatHasAppleSiliconCodeIsLeftOut() {
        for role in [IntelItem.Role.app, .game, .part, .plugin(.vst3), .engine, .kernelExtension] {
            #expect(certainty(role, .appleSilicon) == nil)
            #expect(certainty(role, .universal) == nil)
            #expect(certainty(role, .other) == nil)
        }
        // The choice means nothing where there is no code for Intel.
        #expect(certainty(.app, .appleSilicon, prefersIntel: true) == nil)
    }

    @Test func tellsNamesForOneChipFromAnother() {
        for (intel, other) in [("x86_64", "arm64"), ("x86_64", "arm"), ("darwin-x64", "darwin-arm64"), ("tool-x86_64", "tool"),
                               ("Tool_Intel", "tool-arm64"), ("osx-x64", "osx-aarch64")] {
            #expect(IntelRules.withoutIntelWord(intel) == IntelRules.withoutChipWords(other), "\(intel) and \(other)")
        }
        #expect(IntelRules.withoutIntelWord("arm64") == nil)
        #expect(IntelRules.withoutIntelWord("Resources") == nil)
        #expect(IntelRules.withoutIntelWord("darwin-x64") != IntelRules.withoutChipWords("linux-arm64"))
    }

    @Test func looksOnlyAtAppsThatAreInUseAndMayBeRead() {
        let home = "/Users/sam"
        func looks(_ path: String) -> Bool { IntelRules.looksAt(app: path, home: home) }
        #expect(looks("/Applications/Sketchbook.app"))
        #expect(looks(home + "/Library/Application Support/Launcher/Sketchbook.app"))
        #expect(looks("/usr/local/lib/Sketchbook.app"))
        #expect(!looks("/Applications/Sketchbook.app/Contents/Helpers/Export.app"))
        #expect(!looks(home + "/.Trash/Sketchbook.app"))
        #expect(!looks("/Volumes/Backup/Sketchbook.app"))
        #expect(!looks("/System/Applications/Notes.app"))
        #expect(!looks(home + "/Documents/Sketchbook.app"))
        #expect(!looks(home + "/Library/Containers/com.example.a/Data/Sketchbook.app"))
    }
}
