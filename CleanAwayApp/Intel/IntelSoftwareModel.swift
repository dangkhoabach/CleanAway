import CleanAwayCore
import Foundation
import Observation

/// Drives Intel Software: what on this Mac still needs Rosetta. A look has
/// three steps, each adding to the list: the program of every app, then the
/// places where other software for Intel lies, then every file inside the
/// apps, four apps at a time. It looks only while the page is open, and
/// skips the insides of apps that haven't changed since they were last
/// looked through, unless the user asks for a new scan. The Overview asks
/// for the first two steps alone.
@MainActor
@Observable
final class IntelSoftwareModel {
    /// What the model asks; tests put their own in place. None of it goes
    /// online.
    struct Sources: Sendable {
        var apps: @Sendable () -> IntelSources.Apps = { IntelSources.apps() }
        var history: @Sendable () -> RosettaHistory = { IntelSources.history() }
        var running: @Sendable () -> Set<String> = { IntelSources.running() }
        var isRosettaInstalled: @Sendable () -> Bool = { IntelSources.isRosettaInstalled() }
        var runsLinux: @Sendable ([String]) -> Bool = { IntelSources.runsLinux(apps: $0) }
        /// When the user last opened an app, as Spotlight recorded it.
        var lastOpened: @Sendable (String) -> Date? = { IntelSources.lastOpened($0) }
        /// What App Updates knows; nil while it is turned off.
        var advisor: @MainActor @Sendable () -> IntelAdvisor? = { AppUpdatesModel.shared.advisor }
        var trash: @Sendable (URL) throws -> URL? = JunkCleanerService.moveToTrash
        var home = NSHomeDirectory()
        /// The first number of the version of macOS.
        var system = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        var scan = IntelScan()
    }

    /// What is known beside the list.
    struct Facts: Equatable, Sendable {
        var apps = 0
        /// Apps whose every file was looked at, in this look or before.
        var appsDone = 0
        /// The places beside the apps were looked at too.
        var hasLookedAtPlaces = false
        var isRosettaInstalled = true
        var runsLinux = false
        var isSpotlightMissing = false
        /// The folders of installers macOS didn't let CleanAway read.
        var unread: [String] = []
        /// Apps with more files than are looked at, by path.
        var partlyLookedAt: [String] = []
        /// What Rosetta runs now, by `IntelItem.id`.
        var running: Set<String> = []
        /// By path of the app.
        var versions: [String: String] = [:]
        /// By path of the app, of those for Intel only.
        var lastOpened: [String: Date] = [:]
    }

    static let shared = IntelSoftwareModel(
        sources: Sources(),
        store: AppDatabase.shared.map { IntelStore(dbQueue: $0.dbQueue) },
        ledger: AppDatabase.shared.map { TrashLedger(dbQueue: $0.dbQueue) },
        report: { await CleanupViewModel.shared.report($0, kind: .files, bytes: $1, items: $2, left: $3) }
    )

    private let sources: Sources
    private let store: IntelStore?
    private let ledger: TrashLedger?
    /// Tells what was done, the bytes that went to the Trash, their names
    /// and those of what stayed, for the history.
    private let report: @MainActor (String, Int64, [String], [String]) async -> Void

    init(sources: Sources, store: IntelStore?, ledger: TrashLedger? = nil,
         report: @escaping @MainActor (String, Int64, [String], [String]) async -> Void = { _, _, _, _ in }) {
        self.sources = sources
        self.store = store
        self.ledger = ledger
        self.report = report
    }

    private(set) var sections: [Section] = []
    private(set) var facts = Facts()
    private(set) var isScanning = false
    /// When the last look ended that wasn't stopped.
    private(set) var lookedAt: Date?
    /// The user stopped the last look.
    private(set) var wasStopped = false
    /// App Updates is turned off, so nothing is said of newer versions.
    private(set) var updatesAreOff = false
    private(set) var isMoving = false
    private var items: [IntelItem.ID: IntelItem] = [:]
    /// Nil until read; from then on the model knows best.
    private var kept: Set<IntelItem.ID>?
    private var advisor: IntelAdvisor?
    /// Moved to the Trash while a look went on, which may have seen it before.
    private var moved: Set<IntelItem.ID> = []
    private var task: Task<Void, Never>?
    /// The look in progress is the short one of the Overview.
    private var isGlancing = false
    private var arrangement = 0

    /// How many things need Rosetta, but those kept for now.
    var needed: Int { sections.filter(\.group.isCounted).reduce(0) { $0 + $1.count } }

    /// Something needs Rosetta that the user knows of.
    var keepsWhatNeedsRosetta: Bool {
        sections.contains { $0.group == .kept && $0.rows.contains { $0.things.contains(where: \.certainty.isCounted) } }
    }

    /// macOS 28 or later, where most of this no longer runs.
    var isPast: Bool { sources.system >= 28 }

    /// Nothing to show yet, not even that there is nothing.
    var awaitsFigures: Bool { sections.isEmpty && !facts.hasLookedAtPlaces }

    // MARK: - Looking

    /// Each time the page opens.
    func appear() {
        // The tests' host shows this page too, and must not look at the
        // user's own software.
        guard !isIdle else { return }
        scan()
    }

    private var isIdle: Bool { self === Self.shared && AppDatabaseLocation.isTestHost }

    /// What was found before stays until the look ends. `isFresh` looks
    /// into every app again, also those that seem unchanged.
    func scan(isFresh: Bool = false) {
        guard !isScanning else { return }
        // The whole look does all of the short one.
        task?.cancel()
        isGlancing = false
        isScanning = true
        wasStopped = false
        start(isFresh: isFresh)
    }

    /// The short look of the Overview: no app is looked into again, what
    /// was found inside before counts, and the folders macOS asks about
    /// aren't opened.
    func glance() async {
        guard !isIdle, !isScanning, !isGlancing else { return }
        isGlancing = true
        start(isFresh: false)
        await waitForScan()
        isGlancing = false
    }

    private func start(isFresh: Bool) {
        moved = []
        let sources = sources, store = store, findings = Findings(), isGlance = isGlancing, known = sources.advisor()
        updatesAreOff = known == nil
        task = Task {
            let narrowed = await Task.detached { known?.narrowed() }.value
            guard !Task.isCancelled else { return }
            advisor = narrowed
            let work = Task.detached(priority: .utility) { await Self.look(sources, store: store, isFresh: isFresh, isGlance: isGlance, findings: findings) }
            await withTaskCancellationHandler {
                while !Task.isCancelled, await !take(from: findings) { try? await Task.sleep(for: Self.interval) }
            } onCancel: {
                work.cancel()
            }
        }
    }

    /// Ends the look at once and keeps what is listed so far.
    func stop() {
        guard isScanning else { return }
        task?.cancel()
        isScanning = false
        wasStopped = true
    }

    /// Waits for the look in progress, for tests.
    func waitForScan() async { await task?.value }

    /// The list changes at most this often, and by no more rows at a time.
    static let interval = Duration.milliseconds(100)
    nonisolated static let batch = 200

    /// True once the look has ended.
    private func take(from findings: Findings) async -> Bool {
        let (new, newFacts, saved, isOver) = findings.take(Self.batch)
        if facts != newFacts, newFacts.apps > 0 || isOver { facts = newFacts }
        kept = kept ?? saved
        if isOver {
            items = findings.all.reduce(into: [:]) { $0[$1.id] = $1 }
        } else {
            for var item in new {
                // What macOS wrote down of it is added at the end.
                item.use = item.use ?? items[item.id]?.use
                items[item.id] = item
            }
        }
        if isOver || !new.isEmpty { await arrange() }
        guard isOver, !Task.isCancelled else { return isOver }
        guard !isGlancing else { return true }
        lookedAt = Date()
        isScanning = false
        return true
    }

    /// Off the main thread: sorting a long list takes longer than a frame.
    private func arrange() async {
        arrangement += 1
        let turn = arrangement, items = items.values.filter { !moved.contains($0.id) }, kept = kept ?? [], versions = facts.versions, old = sections
        let advisor = advisor
        let new = await Task.detached(priority: .userInitiated) {
            let new = Self.sections(of: items, kept: kept, versions: versions, advisor: advisor)
            return new == old ? nil : new
        }.value
        // One that started later knows more.
        if turn == arrangement, let new { sections = new }
    }

    /// What the look has found and the page hasn't shown yet.
    private final class Findings: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [IntelItem] = []
        private var facts = Facts()
        private var end: [IntelItem]?
        private var keptForNow: Set<String>?

        func add(_ items: [IntelItem], _ facts: Facts) {
            lock.withLock {
                waiting += items
                self.facts = facts
            }
        }

        func finish(_ items: [IntelItem], _ facts: Facts) {
            lock.withLock {
                waiting += items
                end = items
                self.facts = facts
            }
        }

        func take(_ limit: Int) -> (items: [IntelItem], facts: Facts, kept: Set<String>?, isOver: Bool) {
            lock.withLock {
                let taken = Array(waiting.prefix(limit))
                waiting.removeFirst(taken.count)
                return (taken, facts, keptForNow, end != nil && taken.isEmpty)
            }
        }

        var all: [IntelItem] { lock.withLock { end ?? [] } }

        func setKept(_ kept: Set<String>) { lock.withLock { keptForNow = kept } }
    }

    nonisolated private static func look(_ sources: Sources, store: IntelStore?, isFresh: Bool, isGlance: Bool, findings: Findings) async {
        findings.setKept((try? store?.keptForNow()) ?? [])
        // It takes a moment, and the rest doesn't need it at first.
        async let history = sources.history()
        let apps = sources.apps()
        var scan = sources.scan, facts = Facts()
        facts.isRosettaInstalled = sources.isRosettaInstalled()
        facts.runsLinux = sources.runsLinux(apps.paths)
        facts.isSpotlightMissing = apps.isSpotlightMissing

        var mains: [IntelScan.Main] = []
        for path in apps.paths {
            guard !Task.isCancelled else { return }
            if let main = scan.main(of: path) { mains.append(main) }
        }
        facts.apps = mains.count
        facts.versions = mains.reduce(into: [:]) { $0[$1.app] = $1.version }
        for main in mains where main.item?.reason == .intelOnly { facts.lastOpened[main.app] = sources.lastOpened(main.app) }
        findings.add(mains.compactMap(\.item), facts)

        // Read before the look, so that a change during it is seen next time.
        let stamps = mains.reduce(into: [String: String]()) { $0[$1.app] = IntelScan.stamp(of: $1.app) }
        var insides = isFresh ? [:] : ((try? store?.insides()) ?? [:]).filter { $1.stamp == stamps[$0] }.mapValues(\.inside)
        let waiting = mains.filter { insides[$0.app] == nil }
        var parts: [IntelItem] = []
        for main in waiting {
            guard !Task.isCancelled else { return }
            parts += scan.parts(of: main)
        }
        var places = scan.places(apps: Set(apps.paths)) { Task.isCancelled }
        guard !Task.isCancelled else { return }
        if !isGlance {
            let installers = scan.installers()
            places += installers.items
            facts.unread = installers.unread
        }
        facts.appsDone = mains.count - waiting.count
        facts.hasLookedAtPlaces = true
        findings.add(insides.values.flatMap(\.items) + parts + places, facts)

        var new: [String: IntelStore.Kept] = [:]
        await withTaskGroup(of: (app: String, inside: IntelScan.Inside?).self) { group in
            var next = isGlance ? [] : waiting[...]
            func start() {
                guard let main = next.popFirst() else { return }
                group.addTask {
                    var scan = sources.scan
                    return (main.app, scan.inside(main) { Task.isCancelled })
                }
            }
            for _ in 0..<4 { start() }
            for await (app, inside) in group {
                guard let inside else { continue }
                insides[app] = inside
                if let stamp = stamps[app] { new[app] = .init(stamp: stamp, inside: inside) }
                facts.appsDone += 1
                findings.add(inside.items, facts)
                start()
            }
        }
        // Also when stopped: what was looked through needn't be again.
        if !isGlance { try? store?.setInsides(new, apps: Set(apps.paths), at: Date()) }
        guard !Task.isCancelled else { return }

        places = places.map { $0.role == .runtime && $0.count == nil ? scan.countingModules(of: $0) { Task.isCancelled } : $0 }
        facts.partlyLookedAt = insides.filter { !$1.isComplete }.keys.sorted()
        var found = mains.compactMap(\.item)
        if isGlance { found += parts }
        for inside in insides.values { found += inside.items }
        let all = await scan.adding(history, to: found + places)
        let (items, running) = scan.adding(running: sources.running(), to: all)
        facts.running = running
        guard !Task.isCancelled else { return }
        findings.finish(items, facts)
    }

    // MARK: - Keep for Now

    func isKept(_ things: [IntelItem]) -> Bool { things.allSatisfy { kept?.contains($0.id) == true } }

    /// The user knows of it and lets it be: it moves to the last group and
    /// isn't counted.
    func setKept(_ isKept: Bool, _ things: [IntelItem]) async {
        let ids = Set(things.map(\.id))
        for id in ids { try? store?.setKeptForNow(isKept, id, at: Date()) }
        kept = isKept ? kept?.union(ids) ?? ids : kept?.subtracting(ids)
        await arrange()
    }

    // MARK: - Removing

    /// What a row leads to; the first is its button, all are in its menu.
    enum Deed: Hashable, Sendable { case seeUpdate, uninstall, moveToTrash, showInFinder }

    func deeds(for row: Row) -> [Deed] {
        let ways = Set(row.things.map { IntelRules.removal(of: $0, home: sources.home) })
        let removal: Deed? = switch ways.count == 1 ? ways.first! : nil {
        case .uninstall: .uninstall
        case .moveToTrash: .moveToTrash
        case nil: nil
        }
        let update: Deed? = row.outlook?.hasUpdate == true ? .seeUpdate : nil
        // Once it doesn't run any more, removing it comes first.
        return (isPast ? [removal, update] : [update, removal]).compactMap { $0 } + [.showInFinder]
    }

    /// Called only after the view's confirmation dialog is accepted. What
    /// changed since the look stays where it is: it may have been updated.
    func moveToTrash(_ things: [IntelItem]) async {
        guard !isMoving else { return }
        isMoving = true
        defer { isMoving = false }
        let trash = sources.trash
        let results = await Task.detached(priority: .userInitiated) {
            things.map { item -> (id: IntelItem.ID, bytes: Int64, trashed: String?, isChanged: Bool) in
                guard IntelScan.isAsFound(item) else { return (item.id, 0, nil, true) }
                let bytes = AppUninstaller.size(of: item.path)
                guard let url = try? trash(URL(fileURLWithPath: item.path)) else { return (item.id, 0, nil, false) }
                return (item.id, bytes, url.path, false)
            }
        }.value
        let done = results.filter { $0.trashed != nil }, stayed = results.filter { $0.trashed == nil }
        let bytes = done.reduce(0) { $0 + $1.bytes }, name = things[0].name
        try? ledger?.record(done.compactMap { result in
            TrashLedger.identity(of: result.trashed!).map { .init(trashPath: result.trashed!, bytes: result.bytes, movedAt: Date(), identity: $0) }
        })
        moved.formUnion(done.map(\.id))
        for result in done { items[result.id] = nil }
        await arrange()
        let message = stayed.isEmpty
            ? String(localized: "Moved \(CleanupViewModel.formatBytes(bytes)) to the Trash.", bundle: AppLocale.bundle)
            : stayed.contains(where: \.isChanged)
            ? String(localized: "Not moved, they changed since the scan: \(name).", bundle: AppLocale.bundle)
            : String(localized: "Could not move \(name) to the Trash.", bundle: AppLocale.bundle)
        await report(message, bytes, done.isEmpty ? [] : [name], stayed.isEmpty ? [] : [name])
    }
}

// MARK: - The list

extension IntelSoftwareModel {
    /// The groups of the list, in order.
    enum Group: Int, CaseIterable, Sendable {
        case stops, needsRosettaToLoad, mayKeepWorking, check, noLongerOfUse, kept

        init(_ certainty: IntelItem.Certainty) {
            self = switch certainty {
            case .stops: .stops
            case .needsRosettaToLoad: .needsRosettaToLoad
            case .mayKeepWorking: .mayKeepWorking
            case .check: .check
            case .noLongerOfUse: .noLongerOfUse
            }
        }

        var isCounted: Bool { self == .stops || self == .needsRosettaToLoad }
    }

    enum Row: Identifiable, Equatable, Sendable {
        /// One thing; a plug-in in several formats is one too.
        case thing([IntelItem], isUnderApp: Bool, outlook: IntelOutlook? = nil)
        /// An app that needs no Rosetta itself, above its parts that do.
        case app(path: String, version: String?, parts: Int, outlook: IntelOutlook? = nil)

        /// A list measures a row once: one that gets longer is another row.
        var id: String {
            switch self {
            case .thing(let items, let isUnderApp, let outlook):
                "\(items[0].id)|\(items.count)|\(isUnderApp)|\(items[0].use != nil)|\(outlook?.advice.count ?? 0)"
            case .app(let path, _, _, let outlook): "\(path)|app|\(outlook?.advice.count ?? 0)"
            }
        }

        /// Nil where App Updates knows nothing.
        var outlook: IntelOutlook? {
            switch self {
            case .thing(_, _, let outlook), .app(_, _, _, let outlook): outlook
            }
        }

        var things: [IntelItem] { if case .thing(let items, _, _) = self { items } else { [] } }

        var name: String {
            switch self {
            case .thing(let items, _, _): items[0].name
            case .app(let path, _, _, _): IntelSoftwareModel.name(of: path)
            }
        }

        /// What Show in Finder selects.
        var paths: [String] {
            switch self {
            case .thing(let items, _, _): items.map(\.path)
            case .app(let path, _, _, _): [path]
            }
        }
    }

    struct Section: Identifiable, Equatable, Sendable {
        let group: Group
        let rows: [Row]
        var id: Group { group }
        /// The apps above their parts aren't among the things found.
        var count: Int { rows.count { !$0.things.isEmpty } }
    }

    nonisolated static func sections(of items: [IntelItem], kept: Set<IntelItem.ID>, versions: [String: String], advisor: IntelAdvisor? = nil) -> [Section] {
        let groups = Dictionary(grouping: items) { kept.contains($0.id) ? .kept : Group($0.certainty) }
        return Group.allCases.compactMap { group in
            groups[group].map { Section(group: group, rows: rows(of: $0, isByApp: group == .stops || group == .noLongerOfUse, versions: versions, advisor: advisor)) }
        }
    }

    nonisolated private static func rows(of items: [IntelItem], isByApp: Bool, versions: [String: String], advisor: IntelAdvisor?) -> [Row] {
        var entries: [(name: String, rows: [Row])] = [], listed: Set<IntelItem.ID> = []
        if isByApp {
            let parts = Dictionary(grouping: items.filter { $0.role == .part || $0.role == .libraries }) { $0.owner ?? "" }
            for (app, parts) in parts where !app.isEmpty && parts.contains(where: { $0.role == .part }) {
                let sorted = parts.sorted { ($0.role == .libraries ? 1 : 0, $0.name, $0.path) < ($1.role == .libraries ? 1 : 0, $1.name, $1.path) }
                let outlook = advisor?.outlook(ofAppAt: app, isForIntel: false)
                entries.append((name(of: app), [.app(path: app, version: versions[app], parts: parts.count, outlook: outlook)] + sorted.map { .thing([$0], isUnderApp: true) }))
                listed.formUnion(parts.map(\.id))
            }
        }
        // The same plug-in for several hosts, put there by one installer.
        let things = Dictionary(grouping: items.filter { !listed.contains($0.id) }) { item in
            if case .plugin = item.role { "\(item.name)|\(item.version ?? "")" } else { item.id }
        }
        entries += things.values.map { things in
            let things = things.sorted { $0.path < $1.path }
            let isForIntel = [.intelOnly, .legacyCode].contains(things[0].reason)
            let outlook = [.app, .game, .starter].contains(things[0].role) ? advisor?.outlook(ofAppAt: things[0].path, isForIntel: isForIntel) : nil
            return (things[0].name, [.thing(things, isUnderApp: false, outlook: outlook)])
        }
        return entries.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.rows[0].id < b.rows[0].id : order == .orderedAscending
        }.flatMap(\.rows)
    }

    nonisolated static func name(of app: String) -> String { ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
}
