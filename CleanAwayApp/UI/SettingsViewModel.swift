import CleanAwayCore
import Foundation
import Observation

/// The settings every part of the app reads, loaded once and saved on every
/// change, and what the Settings page says about the scheduled cleanup.
@MainActor
@Observable
final class SettingsViewModel {
    static let shared = SettingsViewModel(
        database: AppDatabase.shared,
        requestNotificationAuthorization: { Task { _ = await NotificationManager.shared.requestAuthorization() } }
    )

    /// Nil only when the database failed to open: the startup alert covers
    /// that case, so every action here does nothing rather than repeating
    /// the complaint.
    private let database: AppDatabase?
    private let requestNotificationAuthorization: @MainActor () -> Void
    private var isLoaded = false

    /// Saved on every change rather than debounced: it is a handful of keys,
    /// and nothing is left waiting for a quit to discard.
    var settings: AppSettings = .defaults {
        didSet {
            guard isLoaded, oldValue != settings else { return }
            if let database {
                try? SettingsRepository(dbQueue: database.dbQueue).update(settings)
            }
            if Self.startsSendingNotifications(from: oldValue, to: settings) {
                requestNotificationAuthorization()
            }
        }
    }

    /// What the scheduler last did on the user's behalf. Read whenever the
    /// page opens, not observed: it changes in the background a few times a
    /// day at most, and a stale figure for the length of one visit is fine.
    var lastCleanupRun: SchedulerStateStore.CleanupRun?
    /// When the settings and history of EasyDock's Cleanup were brought over,
    /// if anything was.
    var easyDockImportDate: Date?

    init(database: AppDatabase?, requestNotificationAuthorization: @escaping @MainActor () -> Void) {
        self.database = database
        self.requestNotificationAuthorization = requestNotificationAuthorization
    }

    func loadIfNeeded() {
        guard !isLoaded else { return }
        settings = database.flatMap { try? SettingsRepository(dbQueue: $0.dbQueue).load() } ?? .defaults
        easyDockImportDate = database.flatMap { try? EasyDockImporter.importDate(in: $0.dbQueue) }
        isLoaded = true
        refreshLastRun()
    }

    func refreshLastRun() {
        lastCleanupRun = database.flatMap { try? SchedulerStateStore(dbQueue: $0.dbQueue).lastCleanupRun() }
    }

    /// Notifications are asked for at the moment the user turns on something
    /// that sends them, so the macOS prompt has context instead of appearing
    /// at launch.
    static func startsSendingNotifications(from old: AppSettings, to new: AppSettings) -> Bool {
        (!old.cleanupScheduleEnabled && new.cleanupScheduleEnabled)
            || (!old.removedAppAlerts && new.removedAppAlerts)
            || (!old.updateAlerts && new.updateAlerts)
    }
}
