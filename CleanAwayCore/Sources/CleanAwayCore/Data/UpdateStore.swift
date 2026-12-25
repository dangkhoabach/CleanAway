import Foundation
import GRDB

/// What App Updates keeps between two checks: the user's choices, the last
/// answer of each feed, and when the last check was.
public struct UpdateStore: Sendable {
    let dbQueue: DatabaseQueue

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    // MARK: - Choices

    /// By bundle identifier.
    public func choices() throws -> [String: UpdateCheck.Choice] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT bundle_id, ignored_version, is_excluded FROM update_choices").reduce(into: [:]) {
                $0[$1["bundle_id"]] = UpdateCheck.Choice(ignoredVersion: $1["ignored_version"], isExcluded: $1["is_excluded"])
            }
        }
    }

    public func setChoice(_ choice: UpdateCheck.Choice, for bundleID: String) throws {
        try dbQueue.write { db in
            guard choice != UpdateCheck.Choice() else {
                try db.execute(sql: "DELETE FROM update_choices WHERE bundle_id = ?", arguments: [bundleID])
                return
            }
            try db.execute(sql: "INSERT OR REPLACE INTO update_choices (bundle_id, ignored_version, is_excluded) VALUES (?, ?, ?)",
                           arguments: [bundleID, choice.ignoredVersion, choice.isExcluded])
        }
    }

    // MARK: - Feeds

    /// By address.
    public func feeds() throws -> [String: UpdateCheck.Feed] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT url, item FROM update_feeds").reduce(into: [:]) { feeds, row in
                let item = (row["item"] as String?).flatMap { try? JSONDecoder().decode(Appcast.Item.self, from: Data($0.utf8)) }
                feeds[row["url"]] = item.map(UpdateCheck.Feed.newest) ?? .unreadable
            }
        }
    }

    /// Takes the place of all the answers kept.
    public func setFeeds(_ feeds: [String: UpdateCheck.Feed]) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM update_feeds")
            for (url, feed) in feeds {
                var item: String?
                switch feed {
                case .notRead: continue
                case .unreadable: break
                case .newest(let newest): item = String(decoding: try JSONEncoder().encode(newest), as: UTF8.self)
                }
                try db.execute(sql: "INSERT INTO update_feeds (url, item) VALUES (?, ?)", arguments: [url, item])
            }
        }
    }

    // MARK: - Updated apps

    /// The apps updated here whose version before is still in the Trash: the
    /// ledger has it, and it is the same item.
    public func replacedApps() throws -> [ReplacedApp] {
        let present = Set(TrashLedger.present(try TrashLedger(dbQueue: dbQueue).entries()).map(\.trashPath))
        return try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM replaced_apps ORDER BY name").map {
                ReplacedApp(path: $0["path"], name: $0["name"], oldVersion: $0["old_version"], newVersion: $0["new_version"], trashPath: $0["trash_path"])
            }
        }
        .filter { present.contains($0.trashPath) }
    }

    /// Takes the place of an earlier update of the same app.
    public func setReplaced(_ app: ReplacedApp) throws {
        try dbQueue.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO replaced_apps (path, name, old_version, new_version, trash_path) VALUES (?, ?, ?, ?, ?)",
                           arguments: [app.path, app.name, app.oldVersion, app.newVersion, app.trashPath])
        }
    }

    public func removeReplaced(_ path: String) throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM replaced_apps WHERE path = ?", arguments: [path]) }
    }

    // MARK: - The last check

    /// The last check that got an answer.
    public func lastCheck() throws -> Date? { try date("last_update_check_at") }

    public func setLastCheck(_ date: Date) throws { try set(date, "last_update_check_at") }

    /// The last time the scheduler tried, with an answer or without one.
    func lastAttempt() throws -> Date? { try date("last_update_attempt_at") }

    func setLastAttempt(_ date: Date) throws { try set(date, "last_update_attempt_at") }

    private func date(_ key: String) throws -> Date? {
        try dbQueue.read { db in Double(try AppSettingsStore.get(db, key: key, default: "")).map(Date.init(timeIntervalSince1970:)) }
    }

    private func set(_ date: Date, _ key: String) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: key, value: String(date.timeIntervalSince1970)) }
    }

    /// The versions a notification told about, so none is told twice.
    func announced() throws -> Set<String> {
        try dbQueue.read { db in
            Set(try AppSettingsStore.get(db, key: "announced_updates", default: "").split(separator: "\n").map(String.init))
        }
    }

    func setAnnounced(_ updates: Set<String>) throws {
        try dbQueue.write { db in
            try AppSettingsStore.set(db, key: "announced_updates", value: updates.sorted().joined(separator: "\n"))
        }
    }
}
