import AppKit
import CleanAwayCore
import Foundation
import Observation
import Sparkle

/// Drives App Updates: which installed apps have a newer version. What the
/// sources said is kept, so the page opens with the answers of the last
/// check, compared with the apps as they are now; the network is asked only
/// by a check, and only once the user turned the feature on.
@MainActor
@Observable
final class AppUpdatesModel {
    struct Row: Identifiable, Equatable {
        let app: InstalledAppInfo
        let verdict: UpdateCheck.Verdict
        var id: String { app.path }

        var offer: UpdateCheck.Offer? { if case .update(let offer) = verdict { offer } else { nil } }
    }

    /// Where the model reads and asks; tests put their own in place.
    struct Sources: Sendable {
        var apps: @Sendable () -> [InstalledAppInfo]
        var catalogue: @Sendable (_ tag: String?) async throws -> UpdateNetwork.CatalogueAnswer
        var feed: @Sendable (URL) async -> Data?

        static let live = {
            let network = UpdateNetwork()
            return Sources(apps: { UpdateAppReader.apps() }, catalogue: { try await network.catalogue(tag: $0) }, feed: { await network.feed($0) })
        }()
    }

    static let shared = AppUpdatesModel(
        sources: .live,
        store: AppDatabase.shared.map { UpdateStore(dbQueue: $0.dbQueue) },
        catalogueFile: AppDatabaseLocation.productionPath().deletingLastPathComponent().appendingPathComponent("homebrew-casks.json"),
        settings: { SettingsViewModel.shared.settings }
    )

    private let sources: Sources
    private let store: UpdateStore?
    private let catalogueFile: URL
    private let settings: @MainActor () -> AppSettings
    private let system = ProcessInfo.processInfo.operatingSystemVersion

    init(sources: Sources, store: UpdateStore?, catalogueFile: URL, settings: @escaping @MainActor () -> AppSettings) {
        self.sources = sources
        self.store = store
        self.catalogueFile = catalogueFile
        self.settings = settings
    }

    private(set) var rows: [Row] = []
    private(set) var isChecking = false
    /// When the last check was; nil before the first, when there is nothing
    /// to say about any app.
    private(set) var checkedAt: Date?
    /// The list of casks couldn't be downloaded in the last check.
    private(set) var isCatalogueMissing = false
    /// No source answered in the last check.
    private(set) var hasNoAnswer = false
    private var apps: [InstalledAppInfo] = []
    private var catalogue: CaskCatalogue?
    private var feeds: [String: UpdateCheck.Feed] = [:]
    private var choices: [String: UpdateCheck.Choice] = [:]
    private var hasLoaded = false

    var isEnabled: Bool { settings().updateChecksEnabled }

    var updates: [Row] { isEnabled ? rows.filter { $0.offer?.isCertain == true } : [] }
    var possible: [Row] { rows.filter { $0.offer?.isCertain == false } }

    // MARK: - Reading

    /// Each time the page opens: the apps as they are now, without asking
    /// the network again.
    func reload() async {
        guard isEnabled else { return }
        let sources = sources, file = catalogueFile, store = store
        let chip = Self.isAppleSilicon, system = system.majorVersion
        let isFirst = !hasLoaded
        let read = await Task.detached(priority: .userInitiated) {
            (apps: sources.apps(), stored: isFirst ? StoredCatalogue.read(file, isAppleSilicon: chip, system: system) : nil,
             feeds: isFirst ? try? store?.feeds() : nil, choices: try? store?.choices(), checkedAt: try? store?.lastCheck())
        }.value
        apps = read.apps
        if isFirst, catalogue == nil { catalogue = read.stored?.catalogue }
        if isFirst, feeds.isEmpty { feeds = read.feeds ?? [:] }
        choices = read.choices ?? choices
        checkedAt = read.checkedAt
        hasLoaded = true
        judge()
    }

    private func judge() {
        let system = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        let readsFeeds = settings().updateFeedsEnabled
        rows = apps.map { app in
            let feed = readsFeeds ? app.secureFeed.flatMap { feeds[$0.absoluteString] } ?? .notRead : .notRead
            return Row(app: app, verdict: UpdateCheck.verdict(for: app, feed: feed, catalogue: catalogue, choice: choices[app.bundleID] ?? .init(),
                                                              system: system, isNewer: Self.isNewer))
        }
    }

    /// Sparkle's own comparison of two `CFBundleVersion`s.
    nonisolated static func isNewer(_ version: String, _ other: String) -> Bool {
        SUStandardVersionComparator.default.compareVersion(version, toVersion: other) == .orderedDescending
    }

    // MARK: - Checking

    /// Asks the sources again. False when neither the catalogue nor any feed
    /// answered, or the feature is off.
    @discardableResult
    func check() async -> Bool {
        guard isEnabled, !isChecking else { return false }
        isChecking = true
        defer { isChecking = false }
        await reload()

        async let newCatalogue = loadCatalogue()
        async let newFeeds = loadFeeds()
        let (found, answers) = await (newCatalogue, newFeeds)
        // Turned off meanwhile: nothing of the answers is kept.
        guard isEnabled else { return false }
        let hasAnswer = found != nil || answers.values.contains { $0 != .unreadable }
        isCatalogueMissing = found == nil
        hasNoAnswer = !hasAnswer
        // Without a network, what an earlier check found stays.
        if hasAnswer {
            catalogue = found ?? catalogue
            feeds = answers
            judge()
            let now = Date()
            checkedAt = now
            try? store?.setFeeds(answers)
            try? store?.setLastCheck(now)
        }
        return hasAnswer
    }

    /// The whole list of casks; the copy kept when it is still the same.
    /// Nil when there is none to use.
    private func loadCatalogue() async -> CaskCatalogue? {
        let file = catalogueFile, sources = sources
        let chip = Self.isAppleSilicon, system = system.majorVersion
        return await Task.detached(priority: .userInitiated) { () -> CaskCatalogue? in
            let kept = StoredCatalogue.read(file, isAppleSilicon: chip, system: system)
            switch try? await sources.catalogue(kept?.tag) {
            case .unchanged?: return kept?.catalogue
            case .new(let data, let tag)?:
                guard let catalogue = try? CaskCatalogue(json: data, isAppleSilicon: chip, system: system), !catalogue.casks.isEmpty else { return nil }
                StoredCatalogue(tag: tag, isAppleSilicon: chip, system: system, catalogue: catalogue).write(to: file)
                return catalogue
            case nil: return nil
            }
        }.value
    }

    /// Each feed once, a few at a time, from the address the app names.
    private func loadFeeds() async -> [String: UpdateCheck.Feed] {
        guard settings().updateFeedsEnabled else { return [:] }
        let addresses = Set(apps.filter { !$0.isFromAppStore && choices[$0.bundleID]?.isExcluded != true }.compactMap(\.secureFeed))
        let sources = sources, chip = Self.isAppleSilicon
        let system = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return await withTaskGroup(of: (String, UpdateCheck.Feed).self) { group in
            var waiting = addresses.sorted { $0.absoluteString < $1.absoluteString }[...]
            func start(_ url: URL) {
                group.addTask {
                    guard let appcast = await sources.feed(url).flatMap(Appcast.init) else { return (url.absoluteString, .unreadable) }
                    let item = appcast.newest(system: system, isAppleSilicon: chip, isNewer: Self.isNewer)
                    return (url.absoluteString, item.map(UpdateCheck.Feed.newest) ?? .unreadable)
                }
            }
            for url in waiting.prefix(6) { start(url) }
            waiting = waiting.dropFirst(6)
            var answers: [String: UpdateCheck.Feed] = [:]
            for await (address, feed) in group {
                answers[address] = feed
                if let next = waiting.popFirst() { start(next) }
            }
            return answers
        }
    }

    nonisolated static var isAppleSilicon: Bool {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        // Also true for an Intel build run by Rosetta.
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    // MARK: - Choices

    func ignore(_ row: Row) {
        guard let offer = row.offer else { return }
        choose(.init(ignoredVersion: offer.version), for: row.app)
    }

    func setExcluded(_ isExcluded: Bool, _ row: Row) { choose(.init(isExcluded: isExcluded), for: row.app) }

    func stopIgnoring(_ row: Row) { choose(.init(), for: row.app) }

    private func choose(_ choice: UpdateCheck.Choice, for app: InstalledAppInfo) {
        try? store?.setChoice(choice, for: app.bundleID)
        choices[app.bundleID] = choice
        judge()
    }

    /// The button of a row: nothing is installed from here.
    func perform(_ action: UpdateCheck.Action, for app: InstalledAppInfo) {
        switch action {
        case .openApp: NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: .init())
        case .copyCommand(let command):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        case .openPage(let url): NSWorkspace.shared.open(url)
        }
    }
}

/// The casks as last read, on the disk: a hundredth of the list Homebrew
/// publishes, so the page opens at once and works without a network.
private struct StoredCatalogue: Codable {
    var tag: String?
    /// The list differs by chip and by macOS: after an upgrade of macOS it
    /// is read anew.
    var isAppleSilicon: Bool
    var system: Int
    var catalogue: CaskCatalogue

    static func read(_ file: URL, isAppleSilicon: Bool, system: Int) -> StoredCatalogue? {
        guard let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode(Self.self, from: data),
              stored.isAppleSilicon == isAppleSilicon, stored.system == system
        else { return nil }
        return stored
    }

    func write(to file: URL) {
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

/// The daily check, as the scheduler asks for it.
struct ScheduledUpdateChecker: UpdateChecking {
    func check() async -> [(app: String, version: String)]? {
        await MainActor.run { AppUpdatesModel.shared }.checkForScheduler()
    }
}

extension AppUpdatesModel {
    func checkForScheduler() async -> [(app: String, version: String)]? {
        SettingsViewModel.shared.loadIfNeeded()
        guard await check() else { return nil }
        return updates.compactMap { row in row.offer.map { (row.app.name, $0.version) } }
    }
}
