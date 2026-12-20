import Foundation
import Testing
@testable import CleanAwayCore
@testable import CleanAway

/// The device backups page and the Overview's own rules, on made-up
/// folders and entries: nothing here reads the real backups or moves a file.
@MainActor
@Suite struct OverviewAndBackupsTests {
    private func folder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("OverviewAndBackupsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A finished backup, or one Finder is still writing, with a file of
    /// `bytes` in it.
    private func backup(_ name: String, in folder: URL, device: String, bytes: Int, state: String = "finished") throws -> URL {
        let backup = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["Device Name": device, "Unique Identifier": name], format: .xml, options: 0)
            .write(to: backup.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: ["SnapshotState": state], format: .xml, options: 0)
            .write(to: backup.appendingPathComponent("Status.plist"))
        try Data(repeating: 1, count: bytes).write(to: backup.appendingPathComponent("0a1b2c"))
        return backup
    }

    @Test func listsBackupsLargestFirstWithTheirSizes() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try backup("SMALL", in: folder, device: "Studio iPad", bytes: 10_000)
        _ = try backup("LARGE", in: folder, device: "Alex's iPhone", bytes: 400_000)

        let found = CleanupViewModel.findBackups(folder: folder.path)

        #expect(!found.needsFullDiskAccess)
        #expect(found.rows.map(\.backup.deviceName) == ["Alex's iPhone", "Studio iPad"])
        #expect(found.rows[0].bytes >= 400_000 && found.rows[1].bytes >= 10_000)
    }

    @Test func saysWhenMacOSHidesTheBackups() throws {
        let folder = try folder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)

        let model = CleanupViewModel()
        model.show(CleanupViewModel.findBackups(folder: folder.path))

        #expect(model.backupsNeedFullDiskAccess)
        #expect(model.backupRows.isEmpty)
        #expect(model.hasScannedBackups)
    }

    /// A backup Finder started writing after the scan stays where it is,
    /// and the message says it was not moved.
    @Test func leavesABackupFinderStartedWriting() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try backup("PHONE", in: folder, device: "Alex's iPhone", bytes: 1_000)
        let model = CleanupViewModel()
        model.show(CleanupViewModel.findBackups(folder: folder.path))
        let row = try #require(model.backupRows.first)
        model.backupSelection = [row.id]
        try PropertyListSerialization.data(fromPropertyList: ["SnapshotState": "uploading"], format: .xml, options: 0)
            .write(to: path.appendingPathComponent("Status.plist"))

        await model.trashSelectedBackups()

        #expect(FileManager.default.fileExists(atPath: path.path))
        #expect(model.backupRows.map(\.id) == [row.id])
        #expect(model.backupSelection.isEmpty)
        #expect(model.statusMessage?.contains("Alex's iPhone") == true)
    }

    /// A new look keeps only the picks that are still there.
    @Test func aNewLookKeepsWhatIsStillThere() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = try backup("KEPT", in: folder, device: "Kept", bytes: 1_000)
        let model = CleanupViewModel()
        model.backupSelection = [kept.path, folder.path + "/GONE"]

        model.show(CleanupViewModel.findBackups(folder: folder.path))

        #expect(model.backupSelection == [kept.path])
    }

    /// Only an open app's caches and a running build's are taken off the
    /// figure; a download in a cache folder is already out of the size.
    /// The Overview cleans its own choice: what is ticked on Junk Files
    /// stays ticked, and stays where it is.
    @Test func cleaningFromTheOverviewKeepsThePicksOfJunkFiles() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let caches = root.appendingPathComponent("Caches"), logs = root.appendingPathComponent("Logs")
        let trash = root.appendingPathComponent("Trash")
        for dir in [caches, logs, trash] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let cache = caches.appendingPathComponent("com.example.Sketchbook"), log = logs.appendingPathComponent("Sketchbook.log")
        try Data(repeating: 1, count: 64 * 1024).write(to: cache)
        try Data(repeating: 1, count: 64 * 1024).write(to: log)
        let targets = [caches, logs].map {
            JunkTarget(name: $0.lastPathComponent, detail: "", path: $0.path, mode: .contents, deletesPermanently: false)
        }
        let model = CleanupViewModel(cleaner: JunkCleanerService(
            targets: targets,
            discard: { url in
                let moved = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: moved)
                return moved
            },
            ledger: nil, running: { [] }, runningTools: { [] }))
        model.junkTargets = targets
        await model.measureJunk()
        model.select(true, items: model.junkItems[logs.path] ?? [], in: targets[1])
        model.junkSelection = [logs.path]

        await model.clean(paths: [caches.path], picked: [])

        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(FileManager.default.fileExists(atPath: log.path))
        #expect(model.junkSelection == [logs.path])
        #expect(model.isSelected(try #require(model.junkItems[logs.path]?.first), in: targets[1]))
        #expect(model.junkItemSelection == [log.path])
    }

    @Test func readyToCleanTakesOffOnlyWhatACleanLeaves() {
        let caches = "/Users/example/Library/Caches"
        let items: [String: [JunkCleanerService.Item]] = [caches: [
            .init(id: caches + "/com.example.Big", bytes: 500),
            .init(id: caches + "/ms-playwright", bytes: 200, needsReview: true),
            .init(id: caches + "/com.example.Open", bytes: 100, openApp: "Open"),
            .init(id: caches + "/org.swift.swiftpm", bytes: 50, isBuilding: true),
        ]]
        #expect(OverviewModel.leftAlone(items) == [caches: 150])
    }

    /// An app Spotlight has no date for is not taken for unused.
    @Test func anAppWithoutADateIsNotUnused() {
        let now = Date()
        #expect(OverviewModel.isUnused(lastUsed: now.addingTimeInterval(-91 * 86_400), now: now))
        #expect(!OverviewModel.isUnused(lastUsed: now.addingTimeInterval(-89 * 86_400), now: now))
        #expect(!OverviewModel.isUnused(lastUsed: nil, now: now))
    }

    /// What goes to the history: the device and the date, never its identifier.
    @Test func aBackupIsNamedByItsDeviceInTheHistory() {
        let backup = DeviceBackups.Backup(path: "/b/00008110-000A1B2C3D4E5F60", deviceName: "Alex's iPhone", product: nil,
                                          systemVersion: nil, date: nil, isEncrypted: false)
        #expect(CleanupViewModel.title(of: backup) == "Alex's iPhone")
        let bare = DeviceBackups.Backup(path: "/b/X", deviceName: nil, product: "iPad13,4", systemVersion: nil, date: nil, isEncrypted: false)
        #expect(CleanupViewModel.title(of: bare) == "iPad13,4")
    }
}
