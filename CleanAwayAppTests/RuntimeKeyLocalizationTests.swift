import CleanAwayCore
import Foundation
import Testing
@testable import CleanAway

/// Strings the views translate from a value at runtime (`LocalizedStringKey(target.name)`,
/// `LocalizedStringKey($0.rawValue)`): the compiler can't extract them, so a catalog sync drops
/// them unless they are kept by hand, and the Vietnamese app then shows English.
@MainActor
@Suite struct RuntimeKeyLocalizationTests {
    private static let missing = "\u{0}missing"

    private static var vietnamese: Bundle? {
        Bundle.main.path(forResource: "vi", ofType: "lproj").flatMap(Bundle.init(path:))
    }

    private static func untranslated(_ keys: [String]) -> [String] {
        guard let bundle = vietnamese else { return keys }
        return keys.filter { bundle.localizedString(forKey: $0, value: missing, table: nil) == missing }
    }

    /// A detail that is only a path ("~/Library/Logs") reads the same in every language.
    @Test func junkLocationsHaveVietnamese() {
        let targets = JunkTarget.defaults(homeDirectory: "/Users/sample", userCacheDirectory: "/private/var/folders/x/C")
        let keys = targets.flatMap { [$0.name, $0.detail] }.filter { !($0.hasPrefix("~/") && !$0.contains(" ")) }
        #expect(Self.untranslated(keys) == [])
    }

    @Test func largeFilesChoicesHaveVietnamese() {
        let keys = CleanupViewModel.LargeFilesMode.allCases.map(\.rawValue)
            + FileKind.allCases.map(\.rawValue)
            + ScanRoot.presets(homeDirectory: "/Users/sample").map(\.title)
            + [HeavyItems.Kind.virtualMachine, .model].map(\.rawValue)
        #expect(Self.untranslated(keys) == [])
    }

    @MainActor @Test func diskUsageFoldersHaveVietnamese() {
        #expect(Self.untranslated(DiskUsageModel(homeDirectory: "/Users/sample").roots.map(\.title)) == [])
    }

    @Test func uninstallSortHasVietnamese() {
        #expect(Self.untranslated(CleanupViewModel.AppSort.allCases.map(\.rawValue)) == [])
    }
}
