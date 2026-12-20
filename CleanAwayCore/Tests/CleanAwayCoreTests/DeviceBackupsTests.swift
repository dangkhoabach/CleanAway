import Foundation
import Testing
@testable import CleanAwayCore

/// Works on a made-up backup folder, with made-up devices.
@Suite struct DeviceBackupsTests {
    private func folder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("DeviceBackupsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func write(_ values: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: url)
    }

    private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(day) * 86_400) }

    /// One backup folder as Finder leaves it.
    private func backup(_ name: String, in folder: URL, info: [String: Any], encrypted: Bool? = false, state: String? = "finished") throws {
        let backup = folder.appendingPathComponent(name)
        try write(info, to: backup.appendingPathComponent("Info.plist"))
        if let encrypted { try write(["IsEncrypted": encrypted, "Version": "10.0"], to: backup.appendingPathComponent("Manifest.plist")) }
        if let state { try write(["SnapshotState": state, "IsFullBackup": false], to: backup.appendingPathComponent("Status.plist")) }
        try Data("x".utf8).write(to: backup.appendingPathComponent("3d0d7e5fb2ce288813306e4d4636395e047a3d28"))
    }

    private func found(_ listing: DeviceBackups.Listing) -> [DeviceBackups.Backup] {
        if case .found(let backups) = listing { return backups }
        Issue.record("Expected backups, got \(listing)")
        return []
    }

    @Test func noFolderMeansNoBackups() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(DeviceBackups.list(folder: folder.appendingPathComponent("Backup").path) == .none)
        #expect(DeviceBackups.list(folder: folder.path) == .found([]))
    }

    /// The folder is there but can't be listed: what macOS does without
    /// Full Disk Access.
    @Test func anUnreadableFolderNeedsFullDiskAccess() throws {
        let folder = try folder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        #expect(DeviceBackups.list(folder: folder.path) == .needsFullDiskAccess)
    }

    /// Only the name, model, version, date and encryption are read; the
    /// identifiers and numbers in Info.plist are not part of the result.
    @Test func readsWhatTellsBackupsApart() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup("00008110-000A1B2C3D4E5F60", in: folder, info: [
            "Device Name": "Alex's iPhone", "Display Name": "Alex's iPhone", "Product Name": "iPhone 15 Pro",
            "Product Type": "iPhone16,1", "Product Version": "18.2", "Last Backup Date": date(3),
            "Unique Identifier": "00008110-000A1B2C3D4E5F60", "IMEI": "000000000000000", "Serial Number": "F00000000000",
            "Phone Number": "+00 000 000 000", "Installed Applications": ["com.example.app"],
        ], encrypted: true)

        let backups = found(DeviceBackups.list(folder: folder.path))

        #expect(backups == [DeviceBackups.Backup(
            path: folder.path + "/00008110-000A1B2C3D4E5F60", deviceName: "Alex's iPhone", product: "iPhone 15 Pro",
            systemVersion: "18.2", date: date(3), isEncrypted: true
        )])
        #expect(backups.first?.isPad == false)
    }

    /// An older backup of a device that has a newer one is the one most
    /// worth removing; each device's newest is not marked.
    @Test func marksTheOlderBackupsOfADevice() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone: [String: Any] = ["Device Name": "Alex's iPhone", "Product Type": "iPhone16,1", "Unique Identifier": "PHONE"]
        try backup("PHONE", in: folder, info: phone.merging(["Last Backup Date": date(9)]) { $1 })
        // An archived copy: the device's folder name with the date after it.
        try backup("PHONE-20261001-101500", in: folder, info: phone.merging(["Last Backup Date": date(1)]) { $1 })
        try backup("TABLET", in: folder, info: ["Device Name": "Studio iPad", "Product Type": "iPad13,4",
                                                 "Unique Identifier": "TABLET", "Last Backup Date": date(5)], encrypted: nil)

        let backups = found(DeviceBackups.list(folder: folder.path))

        #expect(backups.map(\.deviceName) == ["Alex's iPhone", "Studio iPad", "Alex's iPhone"])
        #expect(backups.map(\.isOlderOfDevice) == [false, false, true])
        #expect(backups.map(\.product) == ["iPhone16,1", "iPad13,4", "iPhone16,1"])
        #expect(backups.map(\.isPad) == [false, true, false])
        // No Manifest.plist: not known to be encrypted.
        #expect(backups[1].isEncrypted == false)
    }

    /// A backup Finder is still writing is left out, as a virtual machine
    /// whose app is open is.
    @Test func leavesOutABackupBeingMade() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup("DONE", in: folder, info: ["Device Name": "Done"])
        try backup("BUSY", in: folder, info: ["Device Name": "Busy"], state: "uploading")
        try backup("NO-STATUS", in: folder, info: ["Device Name": "No status"], state: nil)

        #expect(found(DeviceBackups.list(folder: folder.path)).map(\.deviceName) == ["Done", "No status"])
        #expect(DeviceBackups.isInProgress(at: folder.path + "/BUSY"))
        #expect(!DeviceBackups.isInProgress(at: folder.path + "/DONE"))
        #expect(!DeviceBackups.isInProgress(at: folder.path + "/NO-STATUS"))
    }

    /// A folder without Info.plist is not a backup; a backup missing some
    /// keys is still listed, with what it has.
    @Test func skipsWhatIsNotABackupAndKeepsOneWithMissingKeys() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Snapshot"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        try backup("BARE", in: folder, info: [:], encrypted: nil, state: nil)

        let backups = found(DeviceBackups.list(folder: folder.path))

        #expect(backups.count == 1)
        #expect(backups.first?.deviceName == nil && backups.first?.date == nil && backups.first?.isOlderOfDevice == false)
    }

    /// People move the backups to another disk and leave a link in their
    /// place: the link is followed.
    @Test func followsAMovedBackupFolder() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let moved = folder.appendingPathComponent("External/Backup")
        try backup("PHONE", in: moved, info: ["Device Name": "Alex's iPhone"])
        let link = folder.appendingPathComponent("MobileSync/Backup")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: moved)

        #expect(found(DeviceBackups.list(folder: link.path)).map(\.deviceName) == ["Alex's iPhone"])
        #expect(DeviceBackups.folder(homeDirectory: "/Users/sample") == "/Users/sample/Library/Application Support/MobileSync/Backup")
    }
}
