import Foundation
import GRDB

/// CleanAway's settings in `app_settings`. The keys and defaults of the
/// cleanup settings are the ones EasyDock used, so values imported from it
/// read back unchanged.
public struct AppSettings: Equatable, Sendable {
    /// Cleans the chosen Junk Files locations on a schedule instead of only
    /// on a click. Off by default — this deletes files, so it is never
    /// something the user gets without asking.
    public var cleanupScheduleEnabled: Bool
    /// "daily" | "weekly" | "monthly".
    public var cleanupFrequency: String
    public var cleanupDayOfWeek: Int
    public var cleanupDayOfMonth: Int
    /// The selected targets' paths, newline-separated. Stored as paths rather
    /// than indexes so reordering or adding a target in a later build cannot
    /// silently repoint a saved selection at something else.
    public var cleanupTargetPaths: String
    /// What CleanAway moved to the Trash while cleaning or uninstalling is
    /// deleted for good after this many days. 0 keeps it until the Trash is
    /// emptied.
    public var trashPurgeDays: Int
    /// A notification when an app removed by dragging it to the Trash left
    /// files in the Library.
    public var removedAppAlerts: Bool
    /// App Updates. Off until the user turns it on: it asks other servers
    /// than the one CleanAway's own updates come from.
    public var updateChecksEnabled = false
    /// Reads the feeds that apps name, each from the app's maker; without
    /// it only the catalogue of Homebrew is used.
    public var updateFeedsEnabled = true
    public var updateChecksDaily = false
    public var updateAlerts = false

    public static let defaults = AppSettings(
        cleanupScheduleEnabled: false,
        cleanupFrequency: "weekly",
        cleanupDayOfWeek: 0,
        cleanupDayOfMonth: 1,
        cleanupTargetPaths: "",
        trashPurgeDays: 7,
        removedAppAlerts: true
    )
}

public struct SettingsRepository: Sendable {
    let dbQueue: DatabaseQueue

    /// The keys EasyDock had too, for `EasyDockImporter`.
    static let keys = [
        "cleanup_schedule_enabled", "cleanup_frequency", "cleanup_day_of_week", "cleanup_day_of_month",
        "cleanup_target_paths", "trash_purge_days", "removed_app_alerts",
    ]

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    public func load() throws -> AppSettings {
        try dbQueue.read { db in
            let d = AppSettings.defaults
            func int(_ key: String, _ fallback: Int) throws -> Int {
                Int(try AppSettingsStore.get(db, key: key, default: String(fallback))) ?? fallback
            }
            return AppSettings(
                cleanupScheduleEnabled: try AppSettingsStore.get(db, key: "cleanup_schedule_enabled", default: "0") == "1",
                cleanupFrequency: try AppSettingsStore.get(db, key: "cleanup_frequency", default: d.cleanupFrequency),
                cleanupDayOfWeek: try int("cleanup_day_of_week", d.cleanupDayOfWeek),
                cleanupDayOfMonth: try int("cleanup_day_of_month", d.cleanupDayOfMonth),
                cleanupTargetPaths: try AppSettingsStore.get(db, key: "cleanup_target_paths", default: d.cleanupTargetPaths),
                trashPurgeDays: max(0, try int("trash_purge_days", d.trashPurgeDays)),
                removedAppAlerts: try AppSettingsStore.get(db, key: "removed_app_alerts", default: "1") == "1",
                updateChecksEnabled: try AppSettingsStore.get(db, key: "update_checks_enabled", default: "0") == "1",
                updateFeedsEnabled: try AppSettingsStore.get(db, key: "update_feeds_enabled", default: "1") == "1",
                updateChecksDaily: try AppSettingsStore.get(db, key: "update_checks_daily", default: "0") == "1",
                updateAlerts: try AppSettingsStore.get(db, key: "update_alerts", default: "0") == "1"
            )
        }
    }

    public func update(_ settings: AppSettings) throws {
        try dbQueue.write { db in
            try AppSettingsStore.set(db, key: "cleanup_schedule_enabled", value: settings.cleanupScheduleEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "cleanup_frequency", value: settings.cleanupFrequency)
            try AppSettingsStore.set(db, key: "cleanup_day_of_week", value: String(settings.cleanupDayOfWeek))
            try AppSettingsStore.set(db, key: "cleanup_day_of_month", value: String(settings.cleanupDayOfMonth))
            try AppSettingsStore.set(db, key: "cleanup_target_paths", value: settings.cleanupTargetPaths)
            try AppSettingsStore.set(db, key: "trash_purge_days", value: String(settings.trashPurgeDays))
            try AppSettingsStore.set(db, key: "removed_app_alerts", value: settings.removedAppAlerts ? "1" : "0")
            try AppSettingsStore.set(db, key: "update_checks_enabled", value: settings.updateChecksEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "update_feeds_enabled", value: settings.updateFeedsEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "update_checks_daily", value: settings.updateChecksDaily ? "1" : "0")
            try AppSettingsStore.set(db, key: "update_alerts", value: settings.updateAlerts ? "1" : "0")
        }
    }
}
