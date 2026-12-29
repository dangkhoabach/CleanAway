import AppKit
import CleanAwayCore
import Foundation
import Observation
import Sparkle

/// Drives App Updates: which installed apps have a newer version. What the
/// sources said is kept, so the page opens with the answers of the last
/// check, compared with the apps as they are now; the network is asked only
/// by a check, and only once the user turned the feature on. An update is
/// installed only when the user asks for it, one app after the other.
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
        settings: { SettingsViewModel.shared.settings },
        installer: AppInstaller(tools: .init(download: { try await UpdateNetwork().download($0, to: $1, progress: $2) })),
        ledger: AppDatabase.shared.map { TrashLedger(dbQueue: $0.dbQueue) },
        report: { await CleanupViewModel.shared.report($0, kind: .updates, bytes: $1, items: [$2], left: []) }
    )

    private let sources: Sources
    private let store: UpdateStore?
    private let catalogueFile: URL
    private let settings: @MainActor () -> AppSettings
    private let system = ProcessInfo.processInfo.operatingSystemVersion
    private let installer: AppInstaller?
    private let ledger: TrashLedger?
    /// Tells what was done, the bytes that went to the Trash, and the line for the history.
    private let report: @MainActor (String, Int64, String) async -> Void

    init(sources: Sources, store: UpdateStore?, catalogueFile: URL, settings: @escaping @MainActor () -> AppSettings,
         installer: AppInstaller? = nil, ledger: TrashLedger? = nil,
         report: @escaping @MainActor (String, Int64, String) async -> Void = { _, _, _ in }) {
        self.sources = sources
        self.store = store
        self.catalogueFile = catalogueFile
        self.settings = settings
        self.installer = installer
        self.ledger = ledger
        self.report = report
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
    /// The app being updated, by path, and how far it is.
    private(set) var installing: (path: String, step: AppInstaller.Step)?
    /// The apps whose turn comes after that one, by path.
    private(set) var waiting: [String] = []
    /// Why the last update of an app didn't happen, by path.
    private(set) var failures: [String: AppInstaller.Failure] = [:]
    /// The apps updated here that can go back to the version before.
    private(set) var replaced: [ReplacedApp] = []
    private var installTask: Task<Void, Never>?

    var isEnabled: Bool { settings().updateChecksEnabled }

    var updates: [Row] { isEnabled ? rows.filter { $0.offer?.isCertain == true } : [] }
    /// What can be updated together. A new major version may have to be
    /// paid for, so it is only installed when asked for by itself.
    var updatable: [Row] { updates.filter { $0.offer?.download != nil && $0.offer?.isMajor == false } }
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
             feeds: isFirst ? try? store?.feeds() : nil, choices: try? store?.choices(), checkedAt: try? store?.lastCheck(),
             replaced: (try? store?.replacedApps()) ?? [])
        }.value
        apps = read.apps
        if isFirst, catalogue == nil { catalogue = read.stored?.catalogue }
        if isFirst, feeds.isEmpty { feeds = read.feeds ?? [:] }
        choices = read.choices ?? choices
        checkedAt = read.checkedAt
        // One that has changed since, by its own updater or by hand, is past going back.
        replaced = read.replaced.filter { old in read.apps.contains { $0.path == old.path && $0.shownVersion == old.newVersion } }
        hasLoaded = true
        judge()
    }

    private func judge() {
        let system = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        rows = apps.map { app in
            Row(app: app, verdict: UpdateCheck.verdict(for: app, feed: feed(of: app), catalogue: catalogue, choice: choices[app.bundleID] ?? .init(),
                                                       system: system, isNewer: Self.isNewer))
        }
    }

    private func feed(of app: InstalledAppInfo) -> UpdateCheck.Feed {
        settings().updateFeedsEnabled ? app.secureFeed.flatMap { feeds[$0.absoluteString] } ?? .notRead : .notRead
    }

    /// What is known here, for Intel Software. Nil while this is turned off.
    var advisor: IntelAdvisor? {
        guard isEnabled else { return nil }
        return IntelAdvisor(answers: rows.map { .init(app: $0.app, feed: feed(of: $0.app), verdict: $0.verdict) }, catalogue: catalogue)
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
            switch try? await sources.catalogue(kept?.etag) {
            case .unchanged?: return kept?.catalogue
            case .new(let data, let tag)?:
                guard let catalogue = try? CaskCatalogue(json: data, isAppleSilicon: chip, system: system), !catalogue.casks.isEmpty else { return nil }
                StoredCatalogue(etag: tag, isAppleSilicon: chip, system: system, catalogue: catalogue).write(to: file)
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

    // MARK: - Installing

    /// Downloads the new version, checks it and puts it in the place of the
    /// old one, which goes to the Trash.
    func install(_ row: Row) {
        guard installing == nil, let installer, let offer = row.offer, let download = offer.download else { return }
        let app = row.app
        failures[app.path] = nil
        installing = (app.path, .downloading(nil))
        installTask = Task {
            let outcome: Result<String, AppInstaller.Failure>?
            do {
                outcome = .success(try await Self.offMain {
                    try await installer.install(download, over: app) { step in
                        Task { @MainActor in
                            // One that arrives late says nothing of the next app.
                            if self.installing?.path == app.path { self.installing?.step = step }
                        }
                    }
                })
            } catch is CancellationError {
                outcome = nil
            } catch {
                outcome = .failure(error as? AppInstaller.Failure ?? .cannotReplace)
            }
            switch outcome {
            case .success(let trashed)?:
                let version = UpdateAppReader.app(at: app.path)?.shownVersion ?? offer.version
                let bytes = await record(trashed)
                try? store?.setReplaced(.init(path: app.path, name: app.name, oldVersion: app.shownVersion, newVersion: version, trashPath: trashed))
                await report(String(localized: "Updated \(app.name) to \(version). The version before is in the Trash.", bundle: AppLocale.bundle), bytes,
                             "\(app.name) \(app.shownVersion) → \(version)")
            case .failure(let failure)?: failures[app.path] = failure
            case nil: break
            }
            await reload()
            installing = nil
            installNext()
        }
    }

    /// One after the other. One that fails says why on its row, and the next goes on.
    func installAll(_ rows: [Row]) {
        guard installing == nil else { return }
        waiting = rows.map(\.id)
        installNext()
    }

    /// The first one waiting that still has an update: it may have been
    /// ignored, or have updated itself, since.
    private func installNext() {
        while !waiting.isEmpty {
            let path = waiting.removeFirst()
            if let row = updatable.first(where: { $0.id == path }) { return install(row) }
        }
    }

    /// Ends the update in progress and forgets those waiting.
    func stopInstalling() {
        waiting = []
        cancelInstall()
    }

    /// Stops a download or a check. Once the app is being replaced it ends by itself.
    func cancelInstall() { installTask?.cancel() }

    /// Waits for the update in progress and those waiting, for tests.
    func waitForInstall() async {
        var last: Task<Void, Never>?
        while installTask != last {
            last = installTask
            await last?.value
        }
    }

    func putBack(_ app: ReplacedApp) async {
        guard installing == nil, let installer else { return }
        installing = (app.path, .replacing)
        failures[app.path] = nil
        do {
            // Still the item that was moved there, not another by that name.
            guard try store?.replacedApps().contains(app) == true else { throw AppInstaller.Failure.notInTrash }
            let trashed = try await Self.offMain { try installer.putBack(app) }
            try? ledger?.remove([app.trashPath])
            let bytes = await record(trashed)
            try? store?.removeReplaced(app.path)
            await report(String(localized: "Put back \(app.name) \(app.oldVersion). The newer version is in the Trash.", bundle: AppLocale.bundle), bytes,
                         "\(app.name) \(app.newVersion) → \(app.oldVersion)")
        } catch {
            failures[app.path] = error as? AppInstaller.Failure ?? .cannotReplace
        }
        await reload()
        installing = nil
    }

    /// Writes down what went to the Trash, so that it is deleted for good
    /// after the days the user chose, like all CleanAway moves there.
    private func record(_ trashed: String) async -> Int64 {
        let bytes = await Task.detached(priority: .userInitiated) { AppUninstaller.size(of: trashed) }.value
        if let identity = TrashLedger.identity(of: trashed) {
            try? ledger?.record([.init(trashPath: trashed, bytes: bytes, movedAt: Date(), identity: identity)])
        }
        return bytes
    }

    /// Unpacking and checking take seconds. Cancelling the caller cancels it.
    nonisolated private static func offMain<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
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

    /// The app's own way of updating.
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
    /// Under a name of its own: a copy without the downloads is read anew.
    var etag: String?
    /// The list differs by chip and by macOS: after an upgrade of macOS it
    /// is read anew.
    var isAppleSilicon: Bool
    var system: Int
    var catalogue: CaskCatalogue

    static func read(_ file: URL, isAppleSilicon: Bool, system: Int) -> StoredCatalogue? {
        guard let data = try? Data(contentsOf: file), var stored = try? JSONDecoder().decode(Self.self, from: data),
              stored.isAppleSilicon == isAppleSilicon, stored.system == system
        else { return nil }
        // A copy without the notes is used until the next check, which then
        // asks for the whole list.
        if stored.catalogue.notes == nil { stored.etag = nil }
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
