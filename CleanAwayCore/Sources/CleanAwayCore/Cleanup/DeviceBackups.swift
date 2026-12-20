import Foundation

/// The iPhone and iPad backups Finder keeps on the Mac, one folder each in
/// `~/Library/Application Support/MobileSync/Backup`. Each takes gigabytes
/// and can be the only copy of a device's data, so it is always one to look
/// at first and nothing is picked for the user.
///
/// Only what is needed to tell the backups apart is read: the device's name
/// and model, its system version, the date, and whether the backup is
/// encrypted. The identifiers, numbers and app lists in `Info.plist`, and
/// every file of the backup itself, are left unread.
public enum DeviceBackups {
    public struct Backup: Sendable, Equatable, Identifiable {
        public var id: String { path }
        public let path: String
        public let deviceName: String?
        /// "iPhone 15 Pro", or the model's code ("iPhone16,1") when the
        /// backup doesn't name it.
        public let product: String?
        public let systemVersion: String?
        public let date: Date?
        public let isEncrypted: Bool
        /// A newer backup of the same device is on the Mac too.
        public internal(set) var isOlderOfDevice = false

        public var isPad: Bool { [product, deviceName].contains { $0?.hasPrefix("iPad") == true } }

        public init(path: String, deviceName: String?, product: String?, systemVersion: String?, date: Date?,
                    isEncrypted: Bool, isOlderOfDevice: Bool = false) {
            self.path = path
            self.deviceName = deviceName
            self.product = product
            self.systemVersion = systemVersion
            self.date = date
            self.isEncrypted = isEncrypted
            self.isOlderOfDevice = isOlderOfDevice
        }
    }

    public enum Listing: Sendable, Equatable {
        /// No backup was ever made on this Mac.
        case none
        /// The folder is there, but macOS shows what is in it only to apps
        /// with Full Disk Access.
        case needsFullDiskAccess
        /// The finished backups, newest first; a backup being made is left out.
        case found([Backup])
    }

    public static func folder(homeDirectory: String) -> String {
        homeDirectory + "/Library/Application Support/MobileSync/Backup"
    }

    public static func list(folder: String) -> Listing {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder) else { return .none }
        guard let entries = try? fileManager.contentsOfDirectory(atPath: folder) else { return .needsFullDiskAccess }
        var found: [(backup: Backup, device: String?)] = []
        for entry in entries.sorted() where !entry.hasPrefix(".") {
            let path = folder + "/" + entry
            guard let info = plist(path + "/Info.plist"), !isInProgress(at: path) else { continue }
            let backup = Backup(
                path: path,
                deviceName: info["Device Name"] as? String ?? info["Display Name"] as? String,
                product: info["Product Name"] as? String ?? info["Product Type"] as? String,
                systemVersion: info["Product Version"] as? String,
                date: info["Last Backup Date"] as? Date,
                isEncrypted: plist(path + "/Manifest.plist")?["IsEncrypted"] as? Bool ?? false
            )
            found.append((backup, info["Unique Identifier"] as? String ?? info["Target Identifier"] as? String))
        }
        // The newest of each device is the one to keep; one without a date
        // is never taken for newer.
        let newest = Dictionary(grouping: found.filter { $0.device != nil }) { $0.device! }
            .compactMapValues { backups in backups.max { ($0.backup.date ?? .distantPast) < ($1.backup.date ?? .distantPast) }?.backup.path }
        let backups = found.map { item -> Backup in
            var backup = item.backup
            if let device = item.device, let kept = newest[device] { backup.isOlderOfDevice = kept != backup.path }
            return backup
        }
        return .found(backups.sorted { ($0.date ?? .distantPast, $1.path) > ($1.date ?? .distantPast, $0.path) })
    }

    /// Finder is writing the backup now: `Status.plist` says so until the
    /// snapshot is finished. A backup without one is not being made.
    public static func isInProgress(at path: String) -> Bool {
        guard let status = plist(path + "/Status.plist"), let state = status["SnapshotState"] as? String else { return false }
        return state != "finished"
    }

    private static func plist(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
