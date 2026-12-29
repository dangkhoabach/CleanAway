import Foundation
import GRDB

/// Opens (or creates) the app's SQLite database and keeps it migrated.
public struct AppDatabase: Sendable {
    public let dbQueue: DatabaseQueue

    public init(path: String) throws {
        dbQueue = try DatabaseQueue(path: path)
        try Self.migrator.migrate(dbQueue)
    }

    /// In-memory database for tests and previews.
    public init(inMemory: DatabaseQueue) throws {
        dbQueue = inMemory
        try Self.migrator.migrate(dbQueue)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE app_settings (
                    key TEXT PRIMARY KEY NOT NULL,
                    value TEXT NOT NULL
                )
                """)
            // The Trash ledger, the apps seen installed and the history keep
            // the shapes they have in EasyDock, which had this feature before:
            // its rows are copied over unchanged (`EasyDockImporter`).
            try db.execute(sql: """
                CREATE TABLE trash_ledger (
                    trash_path TEXT PRIMARY KEY NOT NULL,
                    bytes INTEGER NOT NULL,
                    moved_at REAL NOT NULL,
                    device INTEGER NOT NULL,
                    inode INTEGER NOT NULL
                );
                CREATE INDEX trash_ledger_moved_at ON trash_ledger (moved_at);
                CREATE TABLE known_apps (
                    bundle_id TEXT PRIMARY KEY NOT NULL,
                    footprint TEXT NOT NULL,
                    removal_noticed INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE cleanup_runs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    at REAL NOT NULL,
                    kind TEXT NOT NULL,
                    bytes INTEGER NOT NULL,
                    items TEXT NOT NULL,
                    left_items TEXT NOT NULL
                );
                """)
        }
        migrator.registerMigration("v2") { db in
            // App Updates: what the user chose for an app, and the newest
            // version each feed offered; without one the feed couldn't be read.
            try db.execute(sql: """
                CREATE TABLE update_choices (
                    bundle_id TEXT PRIMARY KEY NOT NULL,
                    ignored_version TEXT,
                    is_excluded INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE update_feeds (
                    url TEXT PRIMARY KEY NOT NULL,
                    item TEXT
                );
                """)
        }
        migrator.registerMigration("v3") { db in
            // The apps CleanAway updated, and where the version before is.
            try db.execute(sql: """
                CREATE TABLE replaced_apps (
                    path TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    old_version TEXT NOT NULL,
                    new_version TEXT NOT NULL,
                    trash_path TEXT NOT NULL
                );
                """)
        }
        migrator.registerMigration("v4") { db in
            // Intel Software: what was found inside each app, as JSON, with
            // the stamp that tells whether the app changed since; and the
            // items the user keeps for now.
            try db.execute(sql: """
                CREATE TABLE intel_scan (
                    path TEXT PRIMARY KEY NOT NULL,
                    stamp TEXT NOT NULL,
                    found TEXT NOT NULL,
                    scanned_at REAL NOT NULL
                );
                CREATE TABLE intel_choice (
                    path TEXT PRIMARY KEY NOT NULL,
                    kept_at REAL NOT NULL
                );
                """)
        }
        return migrator
    }
}
