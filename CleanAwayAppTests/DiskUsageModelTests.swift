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
