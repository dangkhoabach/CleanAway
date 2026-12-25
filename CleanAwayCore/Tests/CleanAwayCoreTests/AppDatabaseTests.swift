import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

@Suite struct AppDatabaseTests {
    @Test func aFreshDatabaseHasEveryTable() throws {
        let db = try AppDatabase(inMemory: DatabaseQueue())
        for table in ["app_settings", "trash_ledger", "known_apps", "cleanup_runs", "update_choices", "update_feeds", "replaced_apps"] {
            let exists = try db.dbQueue.read { try $0.tableExists(table) }
            #expect(exists, "\(table)")
        }
    }

    @Test func migratingTwiceIsANoOp() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("cleanaway-\(UUID().uuidString).db").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        _ = try AppDatabase(path: path)
        let reopened = try AppDatabase(path: path)
        let applied = try reopened.dbQueue.read { try AppDatabase.migrator.appliedMigrations($0) }
        #expect(applied == ["v1", "v2", "v3"])
    }

    /// A database of a version before App Updates keeps every row.
    @Test func upgradingAnOlderDatabaseLosesNothing() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v1")
        try queue.write { db in
            try AppSettingsStore.set(db, key: "trash_purge_days", value: "30")
            try db.execute(sql: """
                INSERT INTO trash_ledger VALUES ('/Users/sample/.Trash/a', 10, 1000, 1, 2);
                INSERT INTO known_apps VALUES ('com.example.sample', '{}', 0);
                INSERT INTO cleanup_runs (at, kind, bytes, items, left_items) VALUES (1000, 'junk', 10, '[]', '[]');
                """)
        }
        let app = try AppDatabase(inMemory: queue)
        for table in ["app_settings", "trash_ledger", "known_apps", "cleanup_runs"] {
            #expect(try app.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") } == 1, "\(table)")
        }
        let settings = try SettingsRepository(dbQueue: app.dbQueue).load()
        #expect(settings.trashPurgeDays == 30 && !settings.updateChecksEnabled)
    }

    @Test func settingsFallBackToTheDefaultAndOverwrite() throws {
        let db = try AppDatabase(inMemory: DatabaseQueue())
        try db.dbQueue.write { db in
            #expect(try AppSettingsStore.get(db, key: "k", default: "fallback") == "fallback")
            try AppSettingsStore.set(db, key: "k", value: "one")
            try AppSettingsStore.set(db, key: "k", value: "two")
            #expect(try AppSettingsStore.get(db, key: "k", default: "fallback") == "two")
        }
    }
}
