import CleanAwayCore
import Foundation
import Observation

/// Drives Intel Software: what on this Mac still needs Rosetta. A look has
/// three steps, each adding to the list: the program of every app, then the
/// places where other software for Intel lies, then every file inside the
/// apps, four apps at a time. It looks only while the page is open, and
/// skips the insides of apps that haven't changed since they were last
/// looked through, unless the user asks for a new scan.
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
    }

    static let shared = IntelSoftwareModel(sources: Sources(), store: AppDatabase.shared.map { IntelStore(dbQueue: $0.dbQueue) })

    private let sources: Sources
    private let store: IntelStore?

    init(sources: Sources, store: IntelStore?) {
        self.sources = sources
        self.store = store
    }

    private(set) var sections: [Section] = []
    private(set) var facts = Facts()
    private(set) var isScanning = false
    /// When the last look ended that wasn't stopped.
    private(set) var lookedAt: Date?
    /// The user stopped the last look.
    private(set) var wasStopped = false
    private var items: [IntelItem.ID: IntelItem] = [:]
    /// Nil until read; from then on the model knows best.
    private var kept: Set<IntelItem.ID>?
    private var task: Task<Void, Never>?
    private var arrangement = 0

    /// How many things need Rosetta, but those kept for now.
    var needed: Int { sections.filter(\.group.isCounted).reduce(0) { $0 + $1.count } }

    /// Something needs Rosetta that the user knows of.
    var keepsWhatNeedsRosetta: Bool {
        sections.contains { $0.group == .kept && $0.rows.contains { $0.things.contains(where: \.certainty.isCounted) } }
    }

    /// Nothing to show yet, not even that there is nothing.
    var awaitsFigures: Bool { sections.isEmpty && !facts.hasLookedAtPlaces }

    // MARK: - Looking

    /// Each time the page opens.
    func appear() {
        // The tests' host shows this page too, and must not look at the
        // user's own software.
        guard self !== Self.shared || !AppDatabaseLocation.isTestHost else { return }
        scan()
    }

    /// What was found before stays until the look ends. `isFresh` looks
    /// into every app again, also those that seem unchanged.
    func scan(isFresh: Bool = false) {
        guard !isScanning else { return }
        isScanning = true
        wasStopped = false
        let sources = sources, store = store, findings = Findings()
        task = Task {
            let work = Task.detached(priority: .utility) { await Self.look(sources, store: store, isFresh: isFresh, findings: findings) }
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
        lookedAt = Date()
        isScanning = false
        return true
    }

    /// Off the main thread: sorting a long list takes longer than a frame.
    private func arrange() async {
        arrangement += 1
        let turn = arrangement, items = Array(items.values), kept = kept ?? [], versions = facts.versions, old = sections
        let new = await Task.detached(priority: .userInitiated) {
            let new = Self.sections(of: items, kept: kept, versions: versions)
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

    nonisolated private static func look(_ sources: Sources, store: IntelStore?, isFresh: Bool, findings: Findings) async {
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
        let installers = scan.installers()
        places += installers.items
        facts.unread = installers.unread
        facts.appsDone = mains.count - waiting.count
        facts.hasLookedAtPlaces = true
        findings.add(insides.values.flatMap(\.items) + parts + places, facts)

        var new: [String: IntelStore.Kept] = [:]
        await withTaskGroup(of: (app: String, inside: IntelScan.Inside?).self) { group in
            var next = waiting[...]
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
        try? store?.setInsides(new, apps: Set(apps.paths), at: Date())
        guard !Task.isCancelled else { return }

        places = places.map { $0.role == .runtime && $0.count == nil ? scan.countingModules(of: $0) { Task.isCancelled } : $0 }
        facts.partlyLookedAt = insides.filter { !$1.isComplete }.keys.sorted()
        let all = await scan.adding(history, to: mains.compactMap(\.item) + insides.values.flatMap(\.items) + places)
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
        case thing([IntelItem], isUnderApp: Bool)
        /// An app that needs no Rosetta itself, above its parts that do.
        case app(path: String, version: String?, parts: Int)

        /// A list measures a row once: one that gets longer is another row.
        var id: String {
            switch self {
            case .thing(let items, let isUnderApp): "\(items[0].id)|\(items.count)|\(isUnderApp)|\(items[0].use != nil)"
            case .app(let path, _, _): path + "|app"
            }
        }

        var things: [IntelItem] { if case .thing(let items, _) = self { items } else { [] } }

        var name: String {
            switch self {
            case .thing(let items, _): items[0].name
            case .app(let path, _, _): IntelSoftwareModel.name(of: path)
            }
        }

        /// What Show in Finder selects.
        var paths: [String] {
            switch self {
            case .thing(let items, _): items.map(\.path)
            case .app(let path, _, _): [path]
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

    nonisolated static func sections(of items: [IntelItem], kept: Set<IntelItem.ID>, versions: [String: String]) -> [Section] {
        let groups = Dictionary(grouping: items) { kept.contains($0.id) ? .kept : Group($0.certainty) }
        return Group.allCases.compactMap { group in
            groups[group].map { Section(group: group, rows: rows(of: $0, isByApp: group == .stops || group == .noLongerOfUse, versions: versions)) }
        }
    }

    nonisolated private static func rows(of items: [IntelItem], isByApp: Bool, versions: [String: String]) -> [Row] {
        var entries: [(name: String, rows: [Row])] = [], listed: Set<IntelItem.ID> = []
        if isByApp {
            let parts = Dictionary(grouping: items.filter { $0.role == .part || $0.role == .libraries }) { $0.owner ?? "" }
            for (app, parts) in parts where !app.isEmpty && parts.contains(where: { $0.role == .part }) {
                let sorted = parts.sorted { ($0.role == .libraries ? 1 : 0, $0.name, $0.path) < ($1.role == .libraries ? 1 : 0, $1.name, $1.path) }
                entries.append((name(of: app), [.app(path: app, version: versions[app], parts: parts.count)] + sorted.map { .thing([$0], isUnderApp: true) }))
                listed.formUnion(parts.map(\.id))
            }
        }
        // The same plug-in for several hosts, put there by one installer.
        let things = Dictionary(grouping: items.filter { !listed.contains($0.id) }) { item in
            if case .plugin = item.role { "\(item.name)|\(item.version ?? "")" } else { item.id }
        }
        entries += things.values.map { things in
            let things = things.sorted { $0.path < $1.path }
            return (things[0].name, [.thing(things, isUnderApp: false)])
        }
        return entries.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.rows[0].id < b.rows[0].id : order == .orderedAscending
        }.flatMap(\.rows)
    }

    nonisolated static func name(of app: String) -> String { ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
}
