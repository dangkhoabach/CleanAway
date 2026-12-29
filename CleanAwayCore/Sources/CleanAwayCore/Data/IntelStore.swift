import Foundation
import GRDB

/// What the Intel Software page keeps: what it found inside each app, so
/// that only apps that changed are looked through again, and what the user
/// chose to keep for now.
public struct IntelStore: Sendable {
    let dbQueue: DatabaseQueue

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    public struct Kept: Equatable, Sendable {
        /// `IntelScan.stamp(of:)` of the app when it was looked through.
        public let stamp: String
        public let inside: IntelScan.Inside

        public init(stamp: String, inside: IntelScan.Inside) {
            self.stamp = stamp
            self.inside = inside
        }
    }

    // MARK: - Inside the apps

    /// By path of the app.
    public func insides() throws -> [String: Kept] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT path, stamp, found FROM intel_scan").reduce(into: [:]) { kept, row in
                guard let inside = try? JSONDecoder().decode(IntelScan.Inside.self, from: Data((row["found"] as String).utf8)) else { return }
                kept[row["path"]] = Kept(stamp: row["stamp"], inside: inside)
            }
        }
    }

    /// Adds what was found now, and lets go of the apps not in `apps`.
    public func setInsides(_ insides: [String: Kept], apps: Set<String>, at date: Date) throws {
        try dbQueue.write { db in
            for path in try String.fetchAll(db, sql: "SELECT path FROM intel_scan") where !apps.contains(path) {
                try db.execute(sql: "DELETE FROM intel_scan WHERE path = ?", arguments: [path])
            }
            for (path, kept) in insides {
                try db.execute(sql: "INSERT OR REPLACE INTO intel_scan (path, stamp, found, scanned_at) VALUES (?, ?, ?, ?)",
                               arguments: [path, kept.stamp, String(decoding: try JSONEncoder().encode(kept.inside), as: UTF8.self),
                                           date.timeIntervalSince1970])
            }
        }
    }

    // MARK: - Keep for Now

    /// The items, by `IntelItem.id`.
    public func keptForNow() throws -> Set<String> {
        try dbQueue.read { db in Set(try String.fetchAll(db, sql: "SELECT path FROM intel_choice")) }
    }

    public func setKeptForNow(_ isKept: Bool, _ id: String, at date: Date) throws {
        try dbQueue.write { db in
            if isKept {
                try db.execute(sql: "INSERT OR REPLACE INTO intel_choice (path, kept_at) VALUES (?, ?)", arguments: [id, date.timeIntervalSince1970])
            } else {
                try db.execute(sql: "DELETE FROM intel_choice WHERE path = ?", arguments: [id])
            }
        }
    }
}
