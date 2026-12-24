import Foundation
import GRDB

/// The work CleanAway does on its own: the scheduled cleanup when it is due,
/// deleting for good what it moved to the Trash once that is old enough, and
/// the daily look for newer versions of apps when the user turned it on.
///
/// The app calls `tick()` on a fixed interval, at launch and again on wake;
/// this type owns no loop of its own.
public actor CleanupScheduler {
    /// The schedule is kept by the day, so a look every quarter of an hour is
    /// soon enough, and the app stays asleep in between.
    public static let tickIntervalSecs: UInt64 = 15 * 60

    private let settingsRepo: SettingsRepository
    private let stateStore: SchedulerStateStore
    private let ledger: TrashLedger
    private let history: CleanupHistory
    private let notifier: NotificationSending
    private let alertText: AlertTextLocalizing
    /// Nil in tests that don't exercise cleanup — a nil runner means the
    /// scheduler simply never cleans, which is the correct fallback for a
    /// file-deleting job.
    private let cleanupRunner: CleanupRunning?
    /// Nil in tests that don't exercise it: then nothing is ever checked.
    private let updateChecker: UpdateChecking?
    private let updateStore: UpdateStore

    /// The scheduled cleanup in progress, if any. Kept out of `tick()`
    /// because measuring and trashing caches can take minutes — see
    /// `maybeRunScheduledCleanup`.
    private var cleanupTask: Task<Void, Never>?
    /// Deleting what CleanAway moved to the Trash, once it is old enough.
    private var purgeTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var lastPurgeCheck: Date?
    /// Guards `tick()` against re-entering while a previous run is suspended
    /// — see the comment on `tick()` itself.
    private var tickInFlight = false

    public init(
        dbQueue: DatabaseQueue,
        notifier: NotificationSending,
        cleanupRunner: CleanupRunning? = nil,
        updateChecker: UpdateChecking? = nil,
        alertText: AlertTextLocalizing = EnglishAlertText()
    ) {
        self.settingsRepo = SettingsRepository(dbQueue: dbQueue)
        self.stateStore = SchedulerStateStore(dbQueue: dbQueue)
        self.ledger = TrashLedger(dbQueue: dbQueue)
        self.history = CleanupHistory(dbQueue: dbQueue)
        self.updateStore = UpdateStore(dbQueue: dbQueue)
        self.notifier = notifier
        self.updateChecker = updateChecker
        // No production default: cleanup deletes files, so it runs only
        // where a host has explicitly wired it up.
        self.cleanupRunner = cleanupRunner
        self.alertText = alertText
    }

    /// Waits for work that `tick()` deliberately hands off rather than
    /// awaits. Internal, for tests.
    func waitForBackgroundWork() async {
        await cleanupTask?.value
        await purgeTask?.value
        await updateTask?.value
    }

    /// Runs one cycle immediately — used both by the app's periodic loop and
    /// by its `NSWorkspace.didWakeNotification` handler (Core has no AppKit
    /// dependency, so it can't observe that notification itself).
    public func tick(now: Date = Date()) async {
        // Actors are reentrant, and this method suspends. The app also calls
        // it from `NSWorkspace.didWakeNotification`, which is exactly when the
        // periodic loop is likely to be mid-tick; one guard here keeps both
        // runs from clearing the same check-then-set gates.
        //
        // Skipping is the right answer for a wake-up tick: its job is to stop
        // the loop waiting out the rest of an interval, and a tick already
        // running has that covered.
        guard !tickInFlight else { return }
        tickInFlight = true
        defer { tickInFlight = false }

        await maybeRunScheduledCleanup()
        maybePurgeTrash(now: now)
        maybeCheckForUpdates(now: now)
    }

    // MARK: - Scheduled cleanup

    /// Runs the user's chosen cleanup targets at most once per scheduled
    /// period.
    ///
    /// Three separate things have to be true before a single file moves, and
    /// they are kept separate on purpose: the schedule must be on, the saved
    /// selection must still match targets this build offers, and each of
    /// those targets must be Trash-safe. A selection saved by an older build
    /// is re-filtered here on every run rather than trusted, so nothing an
    /// unattended run touches depends on what was written to the database
    /// months ago.
    private func maybeRunScheduledCleanup() async {
        guard cleanupTask == nil,
              let cleanupRunner, let settings = try? settingsRepo.load(), settings.cleanupScheduleEnabled
        else { return }

        let period = SchedulerStateStore.schedulePeriod(
            frequency: settings.cleanupFrequency,
            dayOfWeek: settings.cleanupDayOfWeek,
            dayOfMonth: settings.cleanupDayOfMonth
        )
        guard period.isDueToday, (try? stateStore.lastCleanupPeriod()) != period.periodIdentifier else { return }

        let selected = Set(settings.cleanupTargetPaths.split(separator: "\n").map(String.init))
        guard !selected.isEmpty else { return }

        let targets = JunkTarget.scheduledCleaningTargets(
            from: selected, available: await cleanupRunner.availableTargets()
        )
        guard !targets.isEmpty else { return }

        // Marked before the work, not after: a clean that crashes or is
        // killed partway must not re-run on the next 15-second tick and start
        // deleting again.
        try? stateStore.markCleanupRun(period: period.periodIdentifier)

        // Handed off rather than awaited. Measuring and trashing a few cache
        // trees can take minutes, and the purge of the Trash waits for it.
        // The period is already marked, so a tick arriving meanwhile cannot
        // start a second run; `cleanupTask` only guards the moment between
        // marking and reading the mark back.
        cleanupTask = Task { [weak self] in
            guard let self else { return }
            await self.runScheduledCleanup(targets, with: cleanupRunner)
            await self.finishCleanupTask()
        }
    }

    private func runScheduledCleanup(_ targets: [JunkTarget], with runner: CleanupRunning) async {
        let result = await runner.clean(targets)
        try? stateStore.recordCleanupRun(
            .init(at: Date(), bytes: result.bytes, locations: targets.count, skipped: result.skipped)
        )
        try? history.record(.init(kind: .scheduled, bytes: result.bytes, items: targets.map(\.name), left: result.skipped))

        // Always announced. An unattended job that moves gigabytes to the
        // Trash without saying so is exactly the kind of silent behaviour
        // this feature must not have.
        let freed = ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file)
        await notify(
            .cleanupFinished(freed: freed, locations: targets.count, skipped: result.skipped),
            route: "/junk"
        )
    }

    private func finishCleanupTask() {
        cleanupTask = nil
    }

    // MARK: - Trash

    /// Deletes for good what CleanAway moved to the Trash once it has sat
    /// there for the days the user chose, the way Finder can for the whole
    /// Trash after 30 days. Nothing else in the Trash is touched, and an
    /// item the user put back, or replaced with another of the same name,
    /// is left alone (`TrashLedger.purge`). Looked at once an hour, after
    /// any cleanup in progress, and only where a host wired up cleaning.
    private func maybePurgeTrash(now: Date) {
        guard cleanupRunner != nil, purgeTask == nil, cleanupTask == nil else { return }
        if let lastPurgeCheck, now.timeIntervalSince(lastPurgeCheck) < 3600 { return }
        lastPurgeCheck = now
        guard let days = try? settingsRepo.load().trashPurgeDays, days > 0,
              let expired = try? ledger.entries(movedBefore: now.addingTimeInterval(-Double(days) * 86_400)),
              !expired.isEmpty
        else { return }
        let ledger = ledger
        purgeTask = Task.detached(priority: .utility) { [weak self] in
            let result = TrashLedger.purge(expired)
            try? ledger.remove(result.settled)
            await self?.finishPurgeTask()
        }
    }

    private func finishPurgeTask() {
        purgeTask = nil
    }

    // MARK: - App updates

    /// At most once in 24 hours, a check made by hand counted too, and only
    /// with both switches on.
    private func maybeCheckForUpdates(now: Date) {
        guard updateTask == nil, let updateChecker,
              let settings = try? settingsRepo.load(), settings.updateChecksEnabled, settings.updateChecksDaily
        else { return }
        // A date in the future comes from a clock that was set back.
        for last in [try? updateStore.lastCheck(), try? updateStore.lastAttempt()] {
            if let last, last <= now, now.timeIntervalSince(last) < 86_400 { return }
        }
        // Marked before the work: without a network it is tried again
        // tomorrow, not every quarter of an hour.
        try? updateStore.setLastAttempt(now)
        updateTask = Task { [weak self] in
            if let found = await updateChecker.check() { await self?.announceUpdates(found, isAsked: settings.updateAlerts) }
            await self?.finishUpdateTask()
        }
    }

    /// Tells about each version once.
    private func announceUpdates(_ found: [(app: String, version: String)], isAsked: Bool) async {
        let known = (try? updateStore.announced()) ?? []
        let fresh = found.filter { !known.contains($0.app + " " + $0.version) }
        try? updateStore.setAnnounced(Set(found.map { $0.app + " " + $0.version }))
        guard isAsked, !fresh.isEmpty else { return }
        await notify(.updatesFound(apps: fresh.map(\.app)), route: "/updates")
    }

    private func finishUpdateTask() {
        updateTask = nil
    }

    /// The single funnel every alert goes through. There is no in-app switch
    /// for notifications: whether one is shown is macOS's permission, asked
    /// for when the user turns on a feature that sends them.
    private func notify(_ message: AlertMessage, route: String?) async {
        let (title, body) = alertText.text(for: message)
        await notifier.notify(title: title, body: body, route: route)
    }
}
