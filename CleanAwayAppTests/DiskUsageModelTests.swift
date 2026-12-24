import CleanAwayCore
import Foundation
import Testing
@testable import CleanAway

/// The Disk Usage page's model, on a made-up home folder in a temporary
/// directory, moving to a Trash folder of its own.
@MainActor
@Suite struct DiskUsageModelTests {
    private let fileManager = FileManager.default

    private struct Scratch {
        let home: URL
        let trash: URL
    }

    private func scratch() throws -> Scratch {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("DiskUsageModelTests-\(UUID().uuidString)")
        let scratch = Scratch(home: base.appendingPathComponent("home"), trash: base.appendingPathComponent("Trash"))
        try fileManager.createDirectory(at: scratch.home, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: scratch.trash, withIntermediateDirectories: true)
        return scratch
    }

    /// Large enough to be listed rather than counted among the smaller items.
    private func write(megabytes: Int, to path: String, in home: URL) throws {
        let url = home.appendingPathComponent(path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: megabytes * 1_048_576).write(to: url)
    }

    /// Moving to the Trash and removing a download both put the item in
    /// the scratch Trash, so a test sees either.
    private func model(_ scratch: Scratch) -> DiskUsageModel {
        let trash = scratch.trash
        let move: @Sendable (URL) throws -> Void = { url in
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
        return DiskUsageModel(homeDirectory: scratch.home.path, trash: move, evict: move)
    }

    private func scan(_ model: DiskUsageModel) async throws {
        model.startScan()
        for _ in 0..<200 where model.isScanning {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!model.isScanning)
    }

    private func child(_ name: String, of model: DiskUsageModel) throws -> DiskUsage.Node {
        try #require(model.folder?.children.first { $0.name == name })
    }

    @Test func measuresTheHomeFolderAndOpensTheFoldersInIt() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        try write(megabytes: 12, to: "Downloads/big.bin", in: scratch.home)
        try write(megabytes: 15, to: "Downloads/films/one.mov", in: scratch.home)
        let model = model(scratch)
        #expect(model.rootPath == scratch.home.path)
        #expect(model.roots.last == DiskUsageModel.thisMac)

        try await scan(model)
        let downloads = try child("Downloads", of: model)
        #expect(model.action(for: downloads) == .lookOnly)
        model.open(downloads)
        #expect(model.trail == ["Downloads"])
        #expect(model.folder?.children.map(\.name) == ["films", "big.bin"])
        #expect(model.path(of: try child("big.bin", of: model)) == scratch.home.path + "/Downloads/big.bin")
        model.goUp(to: 0)
        #expect(model.trail.isEmpty)
    }

    /// The map and the list show one scan: every byte of the folder is on a
    /// tile, and an item's tile has its share of the map.
    @Test func theMapHoldsWhatTheListShows() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        for (name, megabytes) in [("Movies", 40), ("Pictures", 25), ("Music", 12)] {
            try write(megabytes: megabytes, to: name + "/file.bin", in: scratch.home)
        }
        try write(megabytes: 1, to: "note.txt", in: scratch.home)
        let model = model(scratch)
        try await scan(model)

        let folder = try #require(model.folder)
        let map = TreemapLayout.map(of: folder.children.map(\.bytes), restBytes: folder.smallerBytes,
                                    in: CGRect(x: 0, y: 0, width: 600, height: 400), minimum: Tile.legible)
        #expect(map.items.count == 3)
        #expect(map.restBytes == folder.smallerBytes && map.restBytes > 0)
        #expect(folder.children.prefix(map.items.count).reduce(map.restBytes) { $0 + $1.bytes } == folder.bytes)
        for (node, tile) in zip(folder.children, map.items) {
            #expect(abs(tile.width * tile.height / 240_000 - Double(node.bytes) / Double(folder.bytes)) < 0.000_001)
        }
    }

    /// A clone in iCloud Drive counts in full, one elsewhere for its share.
    /// Skipped where the volume has no clones.
    @Test func countsClonesInFullInICloudDrive() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        for folder in ["Library/Mobile Documents/com~apple~CloudDocs", "Pictures"] {
            try write(megabytes: 12, to: folder + "/file.bin", in: scratch.home)
            let file = scratch.home.appendingPathComponent(folder + "/file.bin").path
            guard clonefile(file, file.replacingOccurrences(of: "file.bin", with: "clone.bin"), 0) == 0 else { return }
        }
        #expect(DiskUsageModel.cloudFolders(homeDirectory: scratch.home.path) == [scratch.home.path + "/Library/Mobile Documents"])
        let model = model(scratch)

        try await scan(model)
        let library = try child("Library", of: model), pictures = try child("Pictures", of: model)
        #expect(library.bytes == 2 * pictures.bytes)
        #expect(pictures.bytes >= 12 * 1_048_576)
    }

    @Test func movesTheUsersOwnFileToTheTrash() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        try write(megabytes: 12, to: "Downloads/big.bin", in: scratch.home)
        try write(megabytes: 15, to: "Downloads/keep.bin", in: scratch.home)
        let model = model(scratch)
        try await scan(model)
        let before = try #require(model.tree?.bytes)
        model.open(try child("Downloads", of: model))
        let big = try child("big.bin", of: model)
        #expect(model.action(for: big) == .moveToTrash)

        await model.moveToTrash(big)
        #expect(fileManager.fileExists(atPath: scratch.trash.appendingPathComponent("big.bin").path))
        #expect(!fileManager.fileExists(atPath: scratch.home.appendingPathComponent("Downloads/big.bin").path))
        #expect(model.folder?.children.map(\.name) == ["keep.bin"])
        #expect(model.tree?.bytes == before - big.bytes)
    }

    /// Nothing is known of what is in it, so it stays.
    @Test func movesNoFolderItCouldNotRead() async throws {
        let scratch = try scratch()
        let locked = scratch.home.appendingPathComponent("Locked")
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent())
        }
        try write(megabytes: 12, to: "Locked/inside.bin", in: scratch.home)
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let model = model(scratch)
        try await scan(model)
        let node = try child("Locked", of: model)
        #expect(!node.isReadable)
        #expect(model.action(for: node) == .lookOnly)

        await model.moveToTrash(node)
        #expect(fileManager.fileExists(atPath: locked.path))
    }

    /// An app's data and a home folder's own folders are only looked at here.
    @Test func movesNothingThatIsOnlyLookedAt() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        try write(megabytes: 12, to: "Library/Application Support/Sample App/data.bin", in: scratch.home)
        try write(megabytes: 12, to: "Library/Mail Store/mail.bin", in: scratch.home)
        let model = model(scratch)
        try await scan(model)
        let library = try child("Library", of: model)
        await model.moveToTrash(library)
        model.open(library)
        let store = try child("Mail Store", of: model)
        #expect(model.action(for: store) == .lookOnly)
        await model.moveToTrash(store)
        model.open(try child("Application Support", of: model))
        let appData = try child("Sample App", of: model)
        #expect(model.action(for: appData) == .open(.uninstall("Sample App")))
        await model.moveToTrash(appData)

        #expect(try fileManager.contentsOfDirectory(atPath: scratch.trash.path).isEmpty)
        #expect(fileManager.fileExists(atPath: scratch.home.appendingPathComponent("Library/Mail Store/mail.bin").path))
    }

    /// Renamed, or made a git repository, since the scan: left where it is.
    @Test func leavesWhatChangedSinceTheScan() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        try write(megabytes: 12, to: "Downloads/big.bin", in: scratch.home)
        try write(megabytes: 12, to: "Downloads/site/page.bin", in: scratch.home)
        let model = model(scratch)
        try await scan(model)
        model.open(try child("Downloads", of: model))
        let big = try child("big.bin", of: model)
        let site = try child("site", of: model)
        let downloads = scratch.home.appendingPathComponent("Downloads")
        try fileManager.moveItem(at: downloads.appendingPathComponent("big.bin"), to: downloads.appendingPathComponent("renamed.bin"))
        try fileManager.createDirectory(at: downloads.appendingPathComponent("site/.git"), withIntermediateDirectories: true)

        await model.moveToTrash(big)
        await model.moveToTrash(site)
        #expect(try fileManager.contentsOfDirectory(atPath: scratch.trash.path).isEmpty)
        #expect(fileManager.fileExists(atPath: downloads.appendingPathComponent("renamed.bin").path))
        #expect(fileManager.fileExists(atPath: downloads.appendingPathComponent("site/page.bin").path))
        #expect(Set(model.folder?.children.map(\.name) ?? []) == ["big.bin", "site"])
    }

    /// Only an item in iCloud Drive has a download to remove.
    @Test func removesNoDownloadOfWhatIsNotInICloud() async throws {
        let scratch = try scratch()
        defer { try? fileManager.removeItem(at: scratch.home.deletingLastPathComponent()) }
        try write(megabytes: 12, to: "Downloads/big.bin", in: scratch.home)
        let model = model(scratch)
        try await scan(model)
        model.open(try child("Downloads", of: model))
        let big = try child("big.bin", of: model)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.inICloud.isEmpty)
        #expect(!DiskUsage.canRemoveDownload(of: DiskUsageModel.cloudItems(at: model.path(of: big))))
        #expect(!DiskUsage.canRemoveDownload(of: DiskUsageModel.cloudItems(at: scratch.home.path + "/Downloads")))

        await model.removeDownload(big)
        #expect(try fileManager.contentsOfDirectory(atPath: scratch.trash.path).isEmpty)
        #expect(model.folder?.children.map(\.name) == ["big.bin"])
    }
}

/// This Mac sorted into kinds, on a made-up data volume.
@MainActor
@Suite struct StorageKindsTests {
    private let fileManager = FileManager.default
    private let megabyte: Int64 = 1_048_576

    /// A data volume with the home folder of a made-up user in it.
    private func scratchVolume() throws -> URL {
        let volume = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("StorageKindsTests-\(UUID().uuidString)")
        for (path, megabytes) in [("Applications/Sample.app/Contents/binary", 14), ("Users/sample/Documents/film.mov", 20),
                                  ("Users/sample/Library/Caches/com.example.sample/cache.db", 12), ("Users/sample/.Trash/old.zip", 1),
                                  ("Users/sample/Library/Application Support/Sample/data.bin", 16), ("private/var/log/system.log", 1)] {
            let url = volume.appendingPathComponent(path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: megabytes * Int(megabyte)).write(to: url)
        }
        return volume
    }

    private func model(_ volume: URL) -> DiskUsageModel {
        let list = #"""
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Containers</key><array><dict>
        <key>ContainerReference</key><string>disk3</string><key>CapacityCeiling</key><integer>1000000000</integer>
        <key>CapacityFree</key><integer>700000000</integer><key>Volumes</key><array>
        <dict><key>DeviceIdentifier</key><string>disk3s1</string><key>Roles</key><array><string>Data</string></array><key>CapacityInUse</key><integer>150000000</integer></dict>
        <dict><key>DeviceIdentifier</key><string>disk3s3</string><key>Roles</key><array><string>System</string></array><key>CapacityInUse</key><integer>100000000</integer></dict>
        <dict><key>DeviceIdentifier</key><string>disk3s6</string><key>Roles</key><array><string>VM</string></array><key>CapacityInUse</key><integer>30000000</integer></dict>
        </array></dict></array></dict></plist>
        """#
        return DiskUsageModel(homeDirectory: "/Users/sample", dataVolume: volume.path, readVolumes: {
            ApfsContainer(plist: Data(list.utf8), holding: "/dev/disk3s3s1").map {
                .init(container: $0, system: "/dev/disk3s3s1", data: "/dev/disk3s1", purgeable: 5_000_000)
            }
        })
    }

    private func scan(_ model: DiskUsageModel, root: String = "/") async throws {
        model.rootPath = root
        model.startScan()
        for _ in 0..<200 where model.isScanning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.isScanning)
    }

    @Test func categoriesUseTheSameScanAsTheMap() async throws {
        let volume = try scratchVolume()
        defer { try? fileManager.removeItem(at: volume) }
        let model = model(volume)
        try await scan(model)
        let tree = try #require(model.tree), breakdown = try #require(model.breakdown)

        #expect(breakdown.bytes[.applications] == tree.children.first { $0.name == "Applications" }?.bytes)
        #expect(breakdown.bytes[.caches]! >= 12 * megabyte && breakdown.bytes[.appData]! >= 16 * megabyte)
        // Too small to be kept in the map, still in their kinds.
        #expect(breakdown.bytes[.logs]! >= megabyte && breakdown.bytes[.trash]! >= megabyte)
        #expect(breakdown.bytes.values.reduce(0, +) == tree.bytes + 130_000_000)
        #expect(breakdown.bytes.values.reduce(0, +) + breakdown.notAccountedFor == breakdown.used)
        #expect(model.purgeableBytes == 5_000_000)
    }

    @Test func aCategoryOpensItsPageOrItsFolder() async throws {
        let volume = try scratchVolume()
        defer { try? fileManager.removeItem(at: volume) }
        let model = model(volume)
        try await scan(model)

        #expect(StorageBreakdown.Kind.caches.page == .junkFiles)
        #expect(StorageBreakdown.Kind.applications.page == .uninstall)
        #expect(StorageBreakdown.Kind.iosFiles.page == .deviceBackups)
        #expect(StorageBreakdown.Kind.systemAssets.page == nil)
        let caches = try #require(model.breakdown?.folders[.caches]?.first)
        model.reveal(caches.path)
        #expect(model.trail == ["Users", "sample", "Library", "Caches"])
        #expect(model.folder?.bytes == caches.bytes)
        // Too small for the map: the page stays where it is.
        #expect(model.trail(to: "/private/var/log") == nil)
        model.reveal("/private/var/log")
        #expect(model.trail == ["Users", "sample", "Library", "Caches"])
        model.reveal("/")
        #expect(model.trail.isEmpty)
    }

    @Test func categoriesShowOnlyForThisMac() async throws {
        let volume = try scratchVolume()
        defer { try? fileManager.removeItem(at: volume) }
        let model = model(volume)
        try await scan(model, root: volume.path + "/Users/sample")
        #expect(model.tree != nil && model.breakdown == nil && model.unreadable.isEmpty)
        try await scan(model)
        #expect(model.breakdown != nil)
        model.rootPath = volume.path + "/Users/sample"
        #expect(model.breakdown == nil)
    }

    /// Moved to the Trash, a file is still on the disk.
    @Test func whatGoesToTheTrashChangesItsKind() async throws {
        let volume = try scratchVolume()
        defer { try? fileManager.removeItem(at: volume) }
        let model = model(volume)
        try await scan(model)
        let before = try #require(model.breakdown)
        model.reveal("/Users/sample/Documents")
        let film = try #require(model.folder?.children.first)
        await model.takeOutOfKinds("/Users/sample/Documents/film.mov", bytes: film.bytes, toTrash: true)
        let after = try #require(model.breakdown)
        #expect(after.bytes[.trash] == before.bytes[.trash]! + film.bytes)
        #expect((before.bytes[.documents] ?? 0) - (after.bytes[.documents] ?? 0) == film.bytes)
    }
}
