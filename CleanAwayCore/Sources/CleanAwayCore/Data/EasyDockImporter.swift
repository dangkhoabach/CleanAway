import Foundation
import GRDB

/// Brings the cleanup schedule, the record of what was moved to the Trash,
/// the apps seen installed and the cleanup history over from EasyDock,
/// which had this feature before CleanAway did, so someone switching apps
/// does not have to set them up again or lose what is still pending.
///
/// Runs once per install, whether or not EasyDock's database is there.
/// EasyDock's file is opened read-only and never written to. Nothing already
/// in CleanAway's database is overwritten: a setting chosen here, or a row
/// with the same key, stays as it is.
public enum EasyDockImporter {
    /// The settings and the scheduler's bookkeeping. Without the period
    /// guard (`last_cleanup_period`), a cleanup EasyDock already ran this
    /// week would run again on CleanAway's first tick.
    static let importedKeys = SettingsRepository.keys + SchedulerStateStore.keys

    /// Each table with the columns copied. The rows keep their keys, so an
    /// item moved to the Trash by EasyDock is still deleted for good on
    /// time, and an app already reported as removed is not reported again.
    static let tables: [(name: String, columns: [String])] = [
        ("trash_ledger", ["trash_path", "bytes", "moved_at", "device", "inode"]),
        ("known_apps", ["bundle_id", "footprint", "removal_noticed"]),
        ("cleanup_runs", ["at", "kind", "bytes", "items", "left_items"]),
    ]

    static let doneKey = "easydock_import_done"
    static let importedAtKey = "easydock_import_at"

    /// What one import brought over.
    public struct Summary: Sendable, Equatable {
        public var settings = 0
        public var rows: [String: Int] = [:]

        public var isEmpty: Bool { settings == 0 && rows.values.allSatisfy { $0 == 0 } }
    }

    /// Where EasyDock keeps its database.
    public static func defaultSourcePath() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("com.dangkhoabach.easydock/easydock.db").path
    }

    /// Copies what EasyDock has into `dbQueue` and says what it copied;
    /// `nil` once an earlier call has finished. A source that exists but
    /// can't be read throws, and is tried again on the next launch. An
    /// EasyDock too old to have a table simply has nothing to give from it.
    @discardableResult
    public static func importIfNeeded(from sourcePath: String, into dbQueue: DatabaseQueue, now: Date = Date()) throws -> Summary? {
        let done = try dbQueue.read { db in try AppSettingsStore.get(db, key: doneKey, default: "0") == "1" }
        guard !done else { return nil }

        var settings: [String: String] = [:]
        var rows: [String: [[DatabaseValue]]] = [:]
        if FileManager.default.fileExists(atPath: sourcePath) {
            var configuration = Configuration()
            configuration.readonly = true
            let source = try DatabaseQueue(path: sourcePath, configuration: configuration)
            try source.read { db in
                if try db.tableExists("app_settings") {
                    for row in try Row.fetchAll(db, sql: "SELECT key, value FROM app_settings") {
                        let key: String = row["key"]
                        if importedKeys.contains(key) { settings[key] = row["value"] }
                    }
                }
                for table in tables where try db.tableExists(table.name) {
                    let sql = "SELECT \(table.columns.joined(separator: ", ")) FROM \(table.name)"
                    rows[table.name] = try Row.fetchAll(db, sql: sql).map { row in
                        table.columns.map { row[$0] as DatabaseValue }
                    }
                }
            }
            try source.close()
        }

        var summary = Summary()
        try dbQueue.write { db in
            for (key, value) in settings {
                try db.execute(sql: "INSERT OR IGNORE INTO app_settings (key, value) VALUES (?, ?)", arguments: [key, value])
                summary.settings += db.changesCount
            }
            for table in tables {
                let placeholders = Array(repeating: "?", count: table.columns.count).joined(separator: ", ")
                let sql = "INSERT OR IGNORE INTO \(table.name) (\(table.columns.joined(separator: ", "))) VALUES (\(placeholders))"
                for values in rows[table.name] ?? [] {
                    try db.execute(sql: sql, arguments: StatementArguments(values))
                    summary.rows[table.name, default: 0] += db.changesCount
                }
            }
            // The history keeps its newest hundred, as `CleanupHistory.record` does.
            try db.execute(
                sql: "DELETE FROM cleanup_runs WHERE id NOT IN (SELECT id FROM cleanup_runs ORDER BY at DESC, id DESC LIMIT ?)",
                arguments: [CleanupHistory.limit]
            )
            if !summary.isEmpty {
                try AppSettingsStore.set(db, key: importedAtKey, value: String(now.timeIntervalSince1970))
            }
            try AppSettingsStore.set(db, key: doneKey, value: "1")
        }
        return summary
    }

    /// When EasyDock's data was imported, for the Settings page; `nil` when
    /// nothing was.
    public static func importDate(in dbQueue: DatabaseQueue) throws -> Date? {
        let raw = try dbQueue.read { db in try AppSettingsStore.get(db, key: importedAtKey, default: "") }
        return Double(raw).map(Date.init(timeIntervalSince1970:))
    }
}

/// Whether an EasyDock that still has Cleanup is set to clean on its own
/// schedule, so CleanAway can say that both apps would clean in the same
/// period until EasyDock is updated.
public enum EasyDockOverlap {
    /// The first EasyDock without Cleanup.
    public static let versionWithoutCleanup = "1.12.0"

    /// True for a version older than `versionWithoutCleanup`; a version that
    /// can't be read says nothing.
    public static func stillHasCleanup(version: String) -> Bool {
        let parts = version.split(separator: ".")
        guard !parts.isEmpty, parts.allSatisfy({ Int($0) != nil }) else { return false }
        return version.compare(versionWithoutCleanup, options: .numeric) == .orderedAscending
    }

    /// Reads EasyDock's own setting, read-only. False when the file is not
    /// there or can't be read: no reminder is better than a wrong one.
    public static func scheduleIsOn(at sourcePath: String) -> Bool {
        guard FileManager.default.fileExists(atPath: sourcePath) else { return false }
        var configuration = Configuration()
        configuration.readonly = true
        guard let source = try? DatabaseQueue(path: sourcePath, configuration: configuration) else { return false }
        defer { try? source.close() }
        let value = try? source.read { db -> String? in
            guard try db.tableExists("app_settings") else { return nil }
            return try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = 'cleanup_schedule_enabled'")
        }
        return value == "1"
    }
}
