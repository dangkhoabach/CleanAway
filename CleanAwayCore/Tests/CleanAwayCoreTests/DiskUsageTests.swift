import Foundation
import Testing
@testable import CleanAwayCore

/// The Disk Usage tree, on made-up folders in a temporary directory.
@Suite struct DiskUsageTests {
    private let fileManager = FileManager.default

    private func scratch() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("DiskUsageTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
    }

    private func allocated(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0)
    }

    /// Every item kept: the tree as the tests look at it.
    private func scan(_ root: URL, minimumBytes: Int64 = 1, cloudFolders: Set<String> = [], isOtherDisk: ((String) -> Bool)? = nil,
                      onChild: (DiskUsage.Node) -> Void = { _ in }) -> DiskUsage.Node? {
        DiskUsage.scan(root.path, minimumBytes: minimumBytes, cloudFolders: cloudFolders, isCancelled: { false }, onChild: onChild,
                       isOtherDisk: isOtherDisk)
    }

    @Test func measuresEachFolderAsFolderSizeDoes() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(300_000, to: root.appendingPathComponent("top.bin"))
        try write(200_000, to: root.appendingPathComponent("a/one.bin"))
        try write(100_000, to: root.appendingPathComponent("a/b/two.bin"))

        let tree = try #require(scan(root))
        let a = try #require(tree.children.first { $0.name == "a" })
        #expect(tree.bytes == FolderSize.allocatedBytes(of: root.path))
        #expect(a.bytes == FolderSize.allocatedBytes(of: root.appendingPathComponent("a").path))
        #expect(tree.children.reduce(tree.smallerBytes) { $0 + $1.bytes } == tree.bytes)
        #expect(tree.children.map(\.name) == ["top.bin", "a"] || tree.children.map(\.name) == ["a", "top.bin"])
        #expect(a.children.first { $0.name == "b" }?.children.map(\.name) == ["two.bin"])
    }

    @Test func listsTheLargestFirst() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(100_000, to: root.appendingPathComponent("small.bin"))
        try write(400_000, to: root.appendingPathComponent("big/file.bin"))
        try write(200_000, to: root.appendingPathComponent("middle.bin"))

        #expect(try #require(scan(root)).children.map(\.name) == ["big", "middle.bin", "small.bin"])
    }

    /// A file with two names is on the disk once; a link is not followed.
    @Test func countsAHardLinkOnceAndFollowsNoLink() throws {
        let root = try scratch()
        let elsewhere = try scratch()
        defer { try? fileManager.removeItem(at: root); try? fileManager.removeItem(at: elsewhere) }
        let file = root.appendingPathComponent("file.bin")
        try write(200_000, to: file)
        try fileManager.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fileManager.linkItem(at: file, to: root.appendingPathComponent("sub/again.bin"))
        try write(500_000, to: elsewhere.appendingPathComponent("big.bin"))
        try fileManager.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: elsewhere)

        let tree = try #require(scan(root))
        #expect(tree.bytes == (try allocated(file)))
        #expect(!tree.children.contains { $0.name == "link" })
    }

    /// iCloud keeps a clone of each file it uploads where no folder shows
    /// it, and lets it go with the download: in iCloud Drive a clone counts
    /// in full, elsewhere for its share. Skipped where the volume has no
    /// clones.
    @Test func countsClonesInFullInICloudDrive() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        for folder in ["cloud/inside", "local"] {
            let file = root.appendingPathComponent("\(folder)/file.bin")
            try write(400_000, to: file)
            guard clonefile(file.path, root.appendingPathComponent("\(folder)/clone.bin").path, 0) == 0 else { return }
        }
        let one = try allocated(root.appendingPathComponent("local/file.bin"))
        let cloud = root.appendingPathComponent("cloud").path

        let tree = try #require(scan(root, cloudFolders: [cloud]))
        #expect(tree.children.first { $0.name == "cloud" }?.bytes == 2 * one)
        #expect(tree.children.first { $0.name == "local" }?.bytes == one)
        #expect(try #require(scan(root.appendingPathComponent("cloud/inside"), cloudFolders: [cloud])).bytes == 2 * one)
        #expect(try #require(scan(root)).bytes == 2 * one)
    }

    /// The files of a connected iPhone, a drive or a share are on another
    /// disk: left out, not counted.
    @Test func leavesOutWhatIsOnAnotherDisk() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(100_000, to: root.appendingPathComponent("here.bin"))
        try write(500_000, to: root.appendingPathComponent("phone/photo.heic"))

        let tree = try #require(scan(root, isOtherDisk: { $0.hasSuffix("/phone") }))
        #expect(tree.children.map(\.name) == ["here.bin"])
        #expect(tree.bytes == (try allocated(root.appendingPathComponent("here.bin"))))
    }

    @Test func aBundleIsOneItem() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let app = root.appendingPathComponent("Thing.app")
        try write(300_000, to: app.appendingPathComponent("Contents/MacOS/Thing"))

        let tree = try #require(scan(root))
        let thing = try #require(tree.children.first)
        #expect(thing.kind == .package)
        #expect(thing.children.isEmpty)
        #expect(thing.bytes == FolderSize.allocatedBytes(of: app.path))
    }

    /// Below the size, or below a hundredth of its folder, an item is only
    /// counted.
    @Test func foldsSmallItemsIntoACount() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let names = ["big.bin": 2_000_000, "tiny.bin": 4_000, "share.bin": 12_000, "folder/inside.bin": 8_000]
        for (name, bytes) in names { try write(bytes, to: root.appendingPathComponent(name)) }

        let tree = try #require(scan(root, minimumBytes: 10_000))
        // share.bin is under a hundredth of the folder, and one of its ten largest.
        #expect(tree.children.map(\.name) == ["big.bin", "share.bin"])
        #expect(tree.smallerCount == 2)
        let small = try ["tiny.bin", "folder/inside.bin"].reduce(Int64(0)) { $0 + (try allocated(root.appendingPathComponent($1))) }
        #expect(tree.smallerBytes == small)
    }

    /// One huge item doesn't hide the rest: the ten largest stay, then the
    /// share decides.
    @Test func keepsTheTenLargestWhatever() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(20_000_000, to: root.appendingPathComponent("huge.bin"))
        for index in 0..<12 { try write(12_000 + 4_096 * index, to: root.appendingPathComponent("file\(index).bin")) }

        let tree = try #require(scan(root, minimumBytes: 10_000))
        #expect(tree.children.map(\.name) == ["huge.bin"] + (3..<12).reversed().map { "file\($0).bin" })
        #expect(tree.smallerCount == 3)
    }

    @Test func marksGitRepositories() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root.appendingPathComponent("code/app/.git"), withIntermediateDirectories: true)
        try write(100_000, to: root.appendingPathComponent("code/app/src/main.swift"))
        // A worktree has a `.git` file.
        try write(100, to: root.appendingPathComponent("code/worktree/.git"))
        try write(100_000, to: root.appendingPathComponent("photos/trip.jpg"))

        let tree = try #require(scan(root))
        let code = try #require(tree.children.first { $0.name == "code" })
        let photos = try #require(tree.children.first { $0.name == "photos" })
        #expect(tree.holdsRepository && code.holdsRepository && !code.isRepository)
        #expect(code.children.first { $0.name == "app" }?.isRepository == true)
        #expect(code.children.first { $0.name == "worktree" }?.isRepository == true)
        #expect(!photos.holdsRepository)
    }

    /// A folder macOS keeps closed still shows, so it can say why.
    @Test func keepsAFolderThatCannotBeRead() throws {
        let root = try scratch()
        let closed = root.appendingPathComponent("closed")
        try write(100_000, to: closed.appendingPathComponent("inside.bin"))
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
            try? fileManager.removeItem(at: root)
        }

        let tree = try #require(scan(root, minimumBytes: 10_000))
        #expect(tree.children.map(\.name) == ["closed"])
        #expect(tree.children.first?.isReadable == false)
    }

    /// Each folder of the root is told when it is measured, before any is
    /// folded into the count; a file below the size is only ever counted.
    @Test func tellsEachItemOfTheRootAsItIsMeasured() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        for name in ["a.bin", "b/one.bin", "c/two.bin"] { try write(50_000, to: root.appendingPathComponent(name)) }

        var told: [String] = []
        _ = scan(root, minimumBytes: 10_000_000, onChild: { told.append($0.name) })
        #expect(Set(told) == ["b", "c"])
    }

    @Test func givesNothingWhenCancelledOrUnreadable() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(50_000, to: root.appendingPathComponent("a/one.bin"))

        #expect(DiskUsage.scan(root.path, isCancelled: { true }) == nil)
        #expect(DiskUsage.scan(root.appendingPathComponent("missing").path) == nil)
    }

    /// Under 10 MB a folder is not kept in the tree; asked about, it still
    /// gives its size.
    @Test func aSmallAnchorFolderIsStillCounted() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let logs = root.appendingPathComponent("Library/Logs")
        try write(50_000, to: logs.appendingPathComponent("app.log"))
        try write(80_000, to: root.appendingPathComponent("Library/other.bin"))

        let found = try #require(DiskUsage.measure(root.path, marks: [logs.path, root.path + "/missing"]))
        #expect(found.tree.children.isEmpty)
        #expect(found.marked == [logs.path: try #require(FolderSize.allocatedBytes(of: logs.path))])
        #expect(found.tree == DiskUsage.scan(root.path))
    }

    @Test func anUnreadableFolderIsCountedNotGuessed() throws {
        let root = try scratch()
        let closed = root.appendingPathComponent("a/closed")
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path)
            try? fileManager.removeItem(at: root)
        }
        try write(50_000, to: closed.appendingPathComponent("one.bin"))
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)

        let found = try #require(DiskUsage.measure(root.path, marks: [closed.path]))
        #expect(found.unreadable == [DiskUsage.UnreadableFolder(path: closed.path, isUsersOwn: true)])
        #expect(found.marked.isEmpty)
        #expect(found.tree.bytes == 0)
    }

    // MARK: - What a row may do

    /// What was moved to the Trash leaves the tree, and every folder above it shrinks by its size.
    @Test func takesAnItemOutWithItsSize() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try write(400_000, to: root.appendingPathComponent("a/big.bin"))
        try write(100_000, to: root.appendingPathComponent("a/small.bin"))
        try write(300_000, to: root.appendingPathComponent("b.bin"))

        let tree = try #require(scan(root))
        let big = try #require(tree.children.first { $0.name == "a" }?.children.first { $0.name == "big.bin" })
        let after = tree.removing(["a", "big.bin"])
        let a = try #require(after.children.first { $0.name == "a" })
        #expect(after.bytes == tree.bytes - big.bytes)
        #expect(a.children.map(\.name) == ["small.bin"])
        // Smaller than b.bin now, so listed after it.
        #expect(after.children.map(\.name) == ["b.bin", "a"])
        #expect(tree.removing(["a", "gone.bin"]) == tree)
        #expect(tree.removing([]) == tree)
    }

    // MARK: - Local snapshots and iCloud

    /// As `tmutil` prints them, with none and with two out of order.
    @Test func readsTheDatesOfLocalSnapshots() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(DiskUsage.snapshotDates(inListing: "Snapshot dates for disk /:\n", timeZone: utc).isEmpty)
        #expect(DiskUsage.snapshotDates(inListing: "", timeZone: utc).isEmpty)

        let dates = DiskUsage.snapshotDates(inListing: "Snapshot dates for disk /:\n2026-12-20-101500\n2026-12-19-235959\nnot a date\n", timeZone: utc)
        #expect(dates.map { ISO8601DateFormatter().string(from: $0) } == ["2026-12-19T23:59:59Z", "2026-12-20T10:15:00Z"])
    }

    @Test func removesADownloadOnlyWhenEverythingIsInICloud() {
        func item(_ ubiquitous: Bool = true, downloaded: Bool = true, uploaded: Bool = true) -> DiskUsage.CloudItem {
            DiskUsage.CloudItem(isUbiquitous: ubiquitous, isDownloaded: downloaded, isUploaded: uploaded)
        }
        #expect(DiskUsage.canRemoveDownload(of: [item()]))
        #expect(DiskUsage.canRemoveDownload(of: [item(), item(downloaded: false)]))
        // Not uploaded yet: the copy on this Mac is the only one.
        #expect(!DiskUsage.canRemoveDownload(of: [item(), item(uploaded: false)]))
        // Not in iCloud at all.
        #expect(!DiskUsage.canRemoveDownload(of: [item(), item(false)]))
        // Nothing downloaded, or nothing at all: nothing to remove.
        #expect(!DiskUsage.canRemoveDownload(of: [item(downloaded: false)]))
        #expect(!DiskUsage.canRemoveDownload(of: []))
    }

    @Test func onlyTheUsersOwnThingsGoToTheTrash() {
        let home = "/Users/alex"
        func action(_ path: String, holds: Bool = false, inside: Bool = false) -> DiskUsage.Action {
            DiskUsage.action(for: path, holdsRepository: holds, insideRepository: inside, homeDirectory: home)
        }
        #expect(action("/Users/alex/Movies/trip.mov") == .moveToTrash)
        #expect(action("/Users/alex/Old renders") == .moveToTrash)
        for path in ["/Users/alex", "/Users/alex/Movies", "/Users/alex/Documents", "/Users/alex/Library",
                     "/Users/alex/Library/Preferences/com.example.plist", "/Users/alex/Library/Mobile Documents/notes",
                     "/Users/alex/Library/Application Support", "/Users/alex/.ssh", "/Users/alex/.npm/_cacache",
                     "/Users/alex/Movies/../Library/Fonts", "/Users/alexander/film.mov", "/Users/other/Movies/trip.mov",
                     "/Applications/Utilities", "/Applications/Atlas Studio.app/Contents", "/System/Library", "/Volumes/Drive/film.mov"] {
            #expect(action(path) == .lookOnly, "\(path)")
        }
    }

    @Test func pointsToThePageThatDealsWithIt() {
        let home = "/Users/alex"
        func action(_ path: String, holds: Bool = false, inside: Bool = false) -> DiskUsage.Action {
            DiskUsage.action(for: path, holdsRepository: holds, insideRepository: inside, homeDirectory: home)
        }
        #expect(action("/Users/alex/Library/Caches") == .open(.junkFiles))
        #expect(action("/Users/alex/Library/Caches/com.example.App") == .open(.junkFiles))
        #expect(action("/Users/alex/Library/Application Support/MobileSync/Backup/0000-1111") == .open(.deviceBackups))
        // Finder keeps nothing else there, so it is no app's data.
        #expect(action("/Users/alex/Library/Application Support/MobileSync") == .open(.deviceBackups))
        #expect(action("/Users/alex/Library/Application Support/Atlas Studio/Cache") == .open(.uninstall("Atlas Studio")))
        #expect(action("/Users/alex/Library/Containers/com.example.App") == .open(.uninstall("com.example.App")))
        #expect(action("/Users/alex/Library/Group Containers/group.com.example") == .open(.uninstall("group.com.example")))
        #expect(action("/Applications/Atlas Studio.app") == .open(.uninstall("Atlas Studio")))
        #expect(action("/Users/alex/Applications/Tool.app") == .open(.uninstall("Tool")))
        #expect(action("/Users/alex/Developer", holds: true) == .open(.projects))
        #expect(action("/Users/alex/Developer/app/assets/intro.mov", inside: true) == .open(.projects))
    }
}
