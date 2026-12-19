import CryptoKit
import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

@Suite struct EasyDockImporterTests {
    /// A database laid out as EasyDock 1.10 and later keep theirs, with
    /// settings of other features beside the ones that move.
    private func makeSource(tables: Bool = true, configure: (Database) throws -> Void = { _ in }) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db")
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE app_settings (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
            for (key, value) in [
                ("cleanup_schedule_enabled", "1"), ("cleanup_frequency", "monthly"), ("cleanup_day_of_week", "3"),
                ("cleanup_day_of_month", "12"), ("cleanup_target_paths", "/Users/me/Library/Caches"),
                ("trash_purge_days", "30"), ("removed_app_alerts", "0"), ("last_cleanup_period", "2026-12"),
                ("last_cleanup_run_at", "1765000000"), ("last_cleanup_run_bytes", "4096"),
                ("last_cleanup_run_locations", "2"), ("last_cleanup_run_skipped", "Logs"),
                ("clipboard_max_items", "500"), ("keep_awake_minutes", "60"), ("signalbar_import_done", "1"),
            ] {
                try db.execute(sql: "INSERT INTO app_settings VALUES (?, ?)", arguments: [key, value])
            }
            if tables {
                try db.execute(sql: """
                    CREATE TABLE trash_ledger (trash_path TEXT PRIMARY KEY NOT NULL, bytes INTEGER NOT NULL,
                        moved_at REAL NOT NULL, device INTEGER NOT NULL, inode INTEGER NOT NULL);
                    CREATE TABLE known_apps (bundle_id TEXT PRIMARY KEY NOT NULL, footprint TEXT NOT NULL,
                        removal_noticed INTEGER NOT NULL DEFAULT 0);
                    CREATE TABLE cleanup_runs (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, kind TEXT NOT NULL,
                        bytes INTEGER NOT NULL, items TEXT NOT NULL, left_items TEXT NOT NULL);
                    CREATE TABLE clipboard_items (id INTEGER PRIMARY KEY, content BLOB);
                    INSERT INTO trash_ledger VALUES ('/Users/me/.Trash/Caches 1', 2048, 1765000000, 16777232, 4242);
                    INSERT INTO known_apps VALUES ('com.example.notes',
                        '{"bundleID":"com.example.Notes","name":"Notes","path":"/Applications/Notes.app","embeddedIDs":[],"groups":[],"names":["Notes"]}', 1);
                    INSERT INTO cleanup_runs (at, kind, bytes, items, left_items) VALUES (1765000000, 'scheduled', 4096, 'Caches', 'Logs');
                    INSERT INTO cleanup_runs (at, kind, bytes, items, left_items) VALUES (1765100000, 'uninstall', 8192, 'Notes', '');
                    """)
            }
            try configure(db)
        }
        try queue.close()
        return url
    }

    private func makeTarget() throws -> DatabaseQueue {
        try AppDatabase(inMemory: DatabaseQueue()).dbQueue
    }

    @Test func everythingTheFeatureKeptIsBroughtOver() throws {
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()

        let summary = try #require(try EasyDockImporter.importIfNeeded(from: source.path, into: target))

        #expect(summary.settings == 12)
        #expect(summary.rows == ["trash_ledger": 1, "known_apps": 1, "cleanup_runs": 2])
        let settings = try SettingsRepository(dbQueue: target).load()
        #expect(settings == AppSettings(
            cleanupScheduleEnabled: true, cleanupFrequency: "monthly", cleanupDayOfWeek: 3, cleanupDayOfMonth: 12,
            cleanupTargetPaths: "/Users/me/Library/Caches", trashPurgeDays: 30, removedAppAlerts: false
        ))
        let state = SchedulerStateStore(dbQueue: target)
        #expect(try state.lastCleanupPeriod() == "2026-12")
        #expect(try state.lastCleanupRun() == .init(at: Date(timeIntervalSince1970: 1_765_000_000), bytes: 4096, locations: 2, skipped: ["Logs"]))
        #expect(try TrashLedger(dbQueue: target).entries() == [
            .init(trashPath: "/Users/me/.Trash/Caches 1", bytes: 2048, movedAt: Date(timeIntervalSince1970: 1_765_000_000),
                  identity: .init(device: 16_777_232, inode: 4242)),
        ])
        let apps = try KnownAppStore(dbQueue: target).all()
        #expect(apps.map(\.footprint.bundleID) == ["com.example.Notes"])
        #expect(apps.map(\.removalNoticed) == [true])
        #expect(try CleanupHistory(dbQueue: target).runs().map(\.kind) == [.uninstall, .scheduled])
        #expect(try EasyDockImporter.importDate(in: target) != nil)
    }

    /// Clipboard, Keep Awake and EasyDock's own bookkeeping stay where they are.
    @Test func settingsOfOtherFeaturesAreLeft() throws {
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()

        try EasyDockImporter.importIfNeeded(from: source.path, into: target)

        for key in ["clipboard_max_items", "keep_awake_minutes", "signalbar_import_done"] {
            let value = try target.read { db in try AppSettingsStore.get(db, key: key, default: "absent") }
            #expect(value == "absent", "\(key)")
        }
        #expect(try target.read { try !$0.tableExists("clipboard_items") })
    }

    @Test func itRunsOnce() throws {
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()

        #expect(try EasyDockImporter.importIfNeeded(from: source.path, into: target) != nil)
        var settings = try SettingsRepository(dbQueue: target).load()
        settings.trashPurgeDays = 1
        try SettingsRepository(dbQueue: target).update(settings)

        #expect(try EasyDockImporter.importIfNeeded(from: source.path, into: target) == nil)
        #expect(try SettingsRepository(dbQueue: target).load().trashPurgeDays == 1)
        #expect(try CleanupHistory(dbQueue: target).runs().count == 2)
    }

    /// Without EasyDock there is nothing to bring, and nothing to look for again.
    @Test func noEasyDockMeansNothingToImport() throws {
        let target = try makeTarget()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("absent-\(UUID().uuidString).db").path

        let summary = try #require(try EasyDockImporter.importIfNeeded(from: missing, into: target))

        #expect(summary.isEmpty)
        #expect(try SettingsRepository(dbQueue: target).load() == .defaults)
        #expect(try EasyDockImporter.importDate(in: target) == nil)
        #expect(try EasyDockImporter.importIfNeeded(from: missing, into: target) == nil)
        #expect(!FileManager.default.fileExists(atPath: missing))
    }

    /// EasyDock before 1.7 had the schedule but no Trash ledger, known apps
    /// or history.
    @Test func anOlderEasyDockGivesWhatItHas() throws {
        let source = try makeSource(tables: false)
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()

        let summary = try #require(try EasyDockImporter.importIfNeeded(from: source.path, into: target))

        #expect(summary.settings == 12)
        #expect(summary.rows.isEmpty)
        #expect(try SettingsRepository(dbQueue: target).load().cleanupScheduleEnabled)
    }

    /// A file that can't be read is tried again next launch, not given up on.
    @Test func anUnreadableSourceIsTriedAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a database, only text long enough to be read as a header".utf8).write(to: url)
        let target = try makeTarget()

        #expect(throws: (any Error).self) { try EasyDockImporter.importIfNeeded(from: url.path, into: target) }

        try FileManager.default.removeItem(at: url)
        let good = try makeSource()
        try FileManager.default.moveItem(at: good, to: url)
        #expect(try EasyDockImporter.importIfNeeded(from: url.path, into: target)?.settings == 12)
    }

    /// Whatever CleanAway already holds wins over what EasyDock had: a
    /// setting chosen here, a Trash item recorded here.
    @Test func nothingAlreadyHereIsOverwritten() throws {
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()
        try target.write { db in try AppSettingsStore.set(db, key: "trash_purge_days", value: "1") }
        let here = TrashLedger.Entry(trashPath: "/Users/me/.Trash/Caches 1", bytes: 1, movedAt: Date(timeIntervalSince1970: 1_766_000_000),
                                     identity: .init(device: 1, inode: 2))
        try TrashLedger(dbQueue: target).record([here])

        let summary = try #require(try EasyDockImporter.importIfNeeded(from: source.path, into: target))

        #expect(summary.rows["trash_ledger"] == 0)
        #expect(try TrashLedger(dbQueue: target).entries() == [here])
        let loaded = try SettingsRepository(dbQueue: target).load()
        #expect(loaded.trashPurgeDays == 1)
        #expect(loaded.cleanupFrequency == "monthly")
    }

    @Test func theHistoryKeepsItsNewestHundred() throws {
        let source = try makeSource { db in
            for index in 0..<150 {
                try db.execute(sql: "INSERT INTO cleanup_runs (at, kind, bytes, items, left_items) VALUES (?, 'junk', 1, 'Caches', '')",
                               arguments: [1_700_000_000 + index])
            }
        }
        defer { try? FileManager.default.removeItem(at: source) }
        let target = try makeTarget()

        try EasyDockImporter.importIfNeeded(from: source.path, into: target)

        let runs = try CleanupHistory(dbQueue: target).runs()
        #expect(runs.count == CleanupHistory.limit)
        #expect(runs.first?.kind == .uninstall)
    }

    /// Opened read-only: EasyDock's file is the same, byte for byte, after.
    @Test func easyDocksFileIsNotChanged() throws {
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let before = SHA256.hash(data: try Data(contentsOf: source))

        try EasyDockImporter.importIfNeeded(from: source.path, into: try makeTarget())

        #expect(SHA256.hash(data: try Data(contentsOf: source)) == before)
    }
}

/// While EasyDock still has its own Cleanup, both apps may hold the same
/// Trash item in their ledgers after the import. Whichever deletes it
/// first wins; the other finds it gone and lets the entry go.
@Suite struct SharedTrashItemTests {
    @Test func theSecondLedgerDeletesNothingAndSettles() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shared-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = folder.appendingPathComponent("Caches 1")
        try Data("x".utf8).write(to: item)
        let entry = TrashLedger.Entry(trashPath: item.path, bytes: 1, movedAt: .distantPast,
                                      identity: try #require(TrashLedger.identity(of: item.path)))

        let first = TrashLedger.purge([entry])
        #expect(first.freed == 1 && first.settled == [item.path])
        #expect(!FileManager.default.fileExists(atPath: item.path))

        // Something else now carries the same name: it is not the item moved.
        try Data("y".utf8).write(to: item)
        var removed: [URL] = []
        let second = TrashLedger.purge([entry], remove: { removed.append($0) })
        #expect(second.freed == 0 && second.settled == [item.path])
        #expect(removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: item.path))
    }
}

/// The reminder that an older EasyDock still cleans on its own schedule.
@Suite struct EasyDockOverlapTests {
    @Test func onlyVersionsBeforeTheSplitStillHaveCleanup() {
        for version in ["1.11.0", "1.7.3", "1.11.9", "0.9"] {
            #expect(EasyDockOverlap.stillHasCleanup(version: version), "\(version)")
        }
        for version in ["1.12.0", "1.12.1", "1.20.0", "2.0", "", "1.x", "beta"] {
            #expect(!EasyDockOverlap.stillHasCleanup(version: version), "\(version)")
        }
    }

    private func source(schedule: String?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db")
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE app_settings (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
            if let schedule {
                try db.execute(sql: "INSERT INTO app_settings VALUES ('cleanup_schedule_enabled', ?)", arguments: [schedule])
            }
        }
        try queue.close()
        return url
    }

    @Test func readsEasyDocksOwnSchedule() throws {
        let on = try source(schedule: "1"), off = try source(schedule: "0"), unset = try source(schedule: nil)
        defer { for url in [on, off, unset] { try? FileManager.default.removeItem(at: url) } }

        #expect(EasyDockOverlap.scheduleIsOn(at: on.path))
        #expect(!EasyDockOverlap.scheduleIsOn(at: off.path))
        #expect(!EasyDockOverlap.scheduleIsOn(at: unset.path))
    }

    /// A missing file, or one that is not a database, gives no reminder.
    @Test func anUnreadableSourceSaysNothing() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db")
        #expect(!EasyDockOverlap.scheduleIsOn(at: missing.path))
        #expect(!FileManager.default.fileExists(atPath: missing.path))

        let garbage = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db")
        try Data("not a database".utf8).write(to: garbage)
        defer { try? FileManager.default.removeItem(at: garbage) }
        #expect(!EasyDockOverlap.scheduleIsOn(at: garbage.path))
    }
}
