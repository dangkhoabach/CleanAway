import Foundation

/// What fills a folder: its tree, measured in one walk, largest first.
///
/// Sizes are counted as `FolderSize` counts them: a file with several names
/// once, a clone as its share of the blocks, links not followed. The walk
/// stays on the disk of the folder it starts from: a drive, a share, or the
/// files of a connected iPhone that macOS mounts inside the home folder
/// (`~/Library/Developer/CoreDevice/DeviceFS`) are on another one, and
/// walking those is slow and counts nothing of this disk.
public enum DiskUsage {
    public struct Node: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case file, folder
            /// An app or another bundle: one item, not a folder to open.
            case package
        }

        public let name: String
        public let bytes: Int64
        public let kind: Kind
        /// False for a folder that could not be listed, such as one macOS
        /// keeps for apps given Full Disk Access.
        public let isReadable: Bool
        /// It has a `.git` of its own.
        public let isRepository: Bool
        /// It, or a folder inside it, is a git repository.
        public let holdsRepository: Bool
        /// The items kept, largest first. The others are counted in
        /// `smallerCount` and `smallerBytes`.
        public let children: [Node]
        public let smallerCount: Int
        public let smallerBytes: Int64

        /// The tree without the item reached by `names` from here, its size
        /// taken off every folder above it. Unchanged when no such item is kept.
        public func removing(_ names: [String]) -> Node {
            guard let first = names.first, let index = children.firstIndex(where: { $0.name == first }) else { return self }
            var children = children
            let removed: Int64
            if names.count == 1 {
                removed = children.remove(at: index).bytes
            } else {
                let smaller = children[index].removing(Array(names.dropFirst()))
                removed = children[index].bytes - smaller.bytes
                children[index] = smaller
            }
            return Node(name: name, bytes: bytes - removed, kind: kind, isReadable: isReadable, isRepository: isRepository,
                        holdsRepository: holdsRepository, children: children.sorted(by: Self.largestFirst),
                        smallerCount: smallerCount, smallerBytes: smallerBytes)
        }

        public static func largestFirst(_ a: Node, _ b: Node) -> Bool { (a.bytes, b.name) > (b.bytes, a.name) }
    }

    /// An item is kept when it is at least this big and at least
    /// `minimumShare` of its folder, or one of its `alwaysKept` largest:
    /// a few thousand items for 330 GB, and a folder opened still shows
    /// what fills it. A folder that can't be read is always kept.
    public static let minimumBytes: Int64 = 10 * 1_048_576
    public static let minimumShare = 0.01
    /// The largest items of a folder kept whatever their share, so a folder
    /// that one huge item fills still shows what else is in it.
    public static let alwaysKept = 10

    /// What one walk found: the tree, and what the tree doesn't keep.
    public struct Measurement: Sendable, Equatable {
        public let tree: Node
        /// What each folder asked about holds, however small it is.
        public let marked: [String: Int64]
        /// The folders that could not be listed.
        public let unreadable: [UnreadableFolder]
    }

    public struct UnreadableFolder: Sendable, Equatable {
        public let path: String
        /// It is the user's own: macOS opens it to apps given Full Disk
        /// Access. The others belong to macOS, which opens them to no app.
        public let isUsersOwn: Bool
    }

    /// As `scan`, and also what each folder of `marks` holds.
    public static func measure(
        _ root: String, marks: Set<String>, cloudFolders: Set<String> = [], isCancelled: () -> Bool = { false },
        onChild: (Node) -> Void = { _ in }
    ) -> Measurement? {
        measure(root, minimumBytes: minimumBytes, marks: marks, cloudFolders: cloudFolders, isCancelled: isCancelled, onChild: onChild, isOtherDisk: nil)
    }

    /// The tree below `root`; nil when `root` can't be listed or the walk
    /// was cancelled. `onChild` gets each item of `root` as soon as it is
    /// measured. Below the folders of `cloudFolders`, in iCloud Drive, a
    /// clone counts in full.
    public static func scan(
        _ root: String, cloudFolders: Set<String> = [], isCancelled: () -> Bool = { false }, onChild: (Node) -> Void = { _ in }
    ) -> Node? {
        scan(root, minimumBytes: minimumBytes, cloudFolders: cloudFolders, isCancelled: isCancelled, onChild: onChild, isOtherDisk: nil)
    }

    /// `isOtherDisk` stands in for comparing disks in tests.
    static func scan(
        _ root: String, minimumBytes: Int64, cloudFolders: Set<String> = [], isCancelled: () -> Bool, onChild: (Node) -> Void,
        isOtherDisk: ((String) -> Bool)?
    ) -> Node? {
        measure(root, minimumBytes: minimumBytes, marks: [], cloudFolders: cloudFolders, isCancelled: isCancelled, onChild: onChild,
                isOtherDisk: isOtherDisk)?.tree
    }

    private static func measure(
        _ root: String, minimumBytes: Int64, marks: Set<String>, cloudFolders: Set<String>, isCancelled: () -> Bool,
        onChild: (Node) -> Void, isOtherDisk: ((String) -> Bool)?
    ) -> Measurement? {
        withoutActuallyEscaping(isCancelled) { isCancelled in
            var scanner = Scanner(minimumBytes: minimumBytes, marks: marks, cloudFolders: cloudFolders, isCancelled: isCancelled, isOtherDisk: isOtherDisk)
            defer { scanner.walker.buffer.deallocate() }
            let name = (root as NSString).lastPathComponent
            let inCloud = cloudFolders.contains { root == $0 || root.hasPrefix($0 + "/") }
            guard case .measured(let node) = scanner.node(at: root, name: name, isRoot: true, inCloud: inCloud, onChild: onChild)
            else { return nil }
            return Measurement(tree: node, marked: scanner.marked, unreadable: scanner.unreadable)
        }
    }

    private struct Scanner {
        let minimumBytes: Int64
        let marks: Set<String>
        let cloudFolders: Set<String>
        let isCancelled: () -> Bool
        let isOtherDisk: ((String) -> Bool)?
        var walker = FolderSize.Walker()
        var rootDevice: dev_t = 0
        var marked: [String: Int64] = [:]
        var unreadable: [UnreadableFolder] = []

        enum Outcome {
            case measured(Node)
            /// On another disk: not part of this one.
            case leftOut
            case cancelled
        }

        mutating func node(at path: String, name: String, isRoot: Bool, inCloud: Bool, onChild: (Node) -> Void) -> Outcome {
            if isCancelled() { return .cancelled }
            let fd = open(path, O_RDONLY | O_DIRECTORY | (isRoot ? 0 : O_NOFOLLOW))
            guard fd >= 0 else { return isRoot ? .cancelled : .measured(noteUnreadable(path, name: name)) }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0 else { return isRoot ? .cancelled : .measured(noteUnreadable(path, name: name)) }
            if isRoot {
                rootDevice = info.st_dev
            } else if isOtherDisk?(path) ?? (info.st_dev != rootDevice) {
                return .leftOut
            }

            var folders: [String] = []
            var items: [Node] = []
            var smallCount = 0
            var smallBytes: Int64 = 0
            var isRepository = false
            let minimumBytes = minimumBytes
            walker.countsClonesInFull = inCloud
            let listed = walker.list(fd) { entry in
                if entry.isNamed(".git") { isRepository = true }
                if entry.isFolder {
                    folders.append(entry.name)
                } else if entry.isFile, entry.bytes >= minimumBytes {
                    items.append(.file(entry.name, bytes: entry.bytes))
                } else if entry.isFile {
                    smallCount += 1
                    smallBytes += entry.bytes
                }
            }
            guard listed else { return isRoot ? .cancelled : .measured(noteUnreadable(path, name: name)) }
            if isRoot { items.forEach(onChild) }

            for folder in folders {
                let childPath = path + "/" + folder
                let childInCloud = inCloud || cloudFolders.contains(childPath)
                switch node(at: childPath, name: folder, isRoot: false, inCloud: childInCloud, onChild: { _ in }) {
                case .cancelled: return .cancelled
                case .leftOut: continue
                case .measured(var child):
                    if child.kind == .folder, Self.isPackage(childPath) { child = child.asPackage }
                    items.append(child)
                    if isRoot { onChild(child) }
                }
            }

            let total = items.reduce(smallBytes) { $0 + $1.bytes }
            if marks.contains(path) { marked[path] = total }
            var kept: [Node] = []
            for (index, item) in items.sorted(by: Node.largestFirst).enumerated() {
                let isShown = index < DiskUsage.alwaysKept || Double(item.bytes) >= Double(total) * DiskUsage.minimumShare
                // A folder that can't be read measures 0 and still has to say so.
                if !item.isReadable || item.bytes >= minimumBytes && isShown {
                    kept.append(item)
                } else {
                    smallCount += 1
                    smallBytes += item.bytes
                }
            }
            return .measured(Node(
                name: name, bytes: total, kind: .folder, isReadable: true, isRepository: isRepository,
                holdsRepository: isRepository || items.contains(where: \.holdsRepository),
                children: kept, smallerCount: smallCount, smallerBytes: smallBytes
            ))
        }

        private mutating func noteUnreadable(_ path: String, name: String) -> Node {
            var info = stat()
            unreadable.append(UnreadableFolder(path: path, isUsersOwn: lstat(path, &info) == 0 && info.st_uid == getuid()))
            return .unreadable(name)
        }

        /// Asked only of folders with an extension, as every bundle has one.
        static func isPackage(_ path: String) -> Bool {
            guard !(path as NSString).pathExtension.isEmpty else { return false }
            return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]).isPackage) == true
        }
    }

    // MARK: - What a row may do

    /// The page that deals with what is in a folder.
    public enum Page: Sendable, Equatable {
        case junkFiles, projects, deviceBackups
        /// The app the folder is named after, as Uninstall finds it.
        case uninstall(String)
    }

    public enum Action: Sendable, Equatable {
        case moveToTrash
        case lookOnly
        case open(Page)
    }

    /// The home folder's own folders: they stay even when empty.
    static let homeFolders: Set<String> = ["Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
    static let appDataFolders = ["Application Support", "Containers", "Group Containers"]

    /// Only what is the user's own, outside `~/Library`, may go to the Trash
    /// from here. An app's data goes with the app, through Uninstall; caches,
    /// build folders and device backups have their own pages; the rest is
    /// only looked at.
    ///
    /// - Parameters:
    ///   - holdsRepository: the item is or holds a git repository.
    ///   - insideRepository: a folder above it is one.
    public static func action(for path: String, holdsRepository: Bool, insideRepository: Bool, homeDirectory: String) -> Action {
        let home = (homeDirectory as NSString).standardizingPath
        let path = (path as NSString).standardizingPath
        // An app goes through Uninstall, wherever it was installed.
        for applications in ["/Applications", home + "/Applications"] where path.hasPrefix(applications + "/") {
            let parts = path.dropFirst(applications.count + 1).split(separator: "/")
            if parts.count == 1, parts[0].hasSuffix(".app") { return .open(.uninstall(String(parts[0].dropLast(4)))) }
            return .lookOnly
        }
        guard path.hasPrefix(home + "/") else { return .lookOnly }
        let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let first = parts.first else { return .lookOnly }

        if first == "Library" {
            let inside = Array(parts.dropFirst())
            guard let area = inside.first else { return .lookOnly }
            if area == "Caches" { return .open(.junkFiles) }
            if inside.starts(with: ["Application Support", "MobileSync"]) { return .open(.deviceBackups) }
            if appDataFolders.contains(area), inside.count >= 2 { return .open(.uninstall(inside[1])) }
            return .lookOnly
        }
        // Dot folders hold settings and keys (`.ssh`, `.config`), and tools' own data.
        if first.hasPrefix(".") { return .lookOnly }
        if parts.count == 1, homeFolders.contains(first) { return .lookOnly }
        if holdsRepository || insideRepository { return .open(.projects) }
        return .moveToTrash
    }

    // MARK: - Local snapshots and iCloud

    /// The dates in what `tmutil listlocalsnapshotdates /` prints, oldest
    /// first: one `2026-12-20-101500` a line, in the Mac's time zone, under
    /// a heading that is skipped.
    public static func snapshotDates(inListing output: String, timeZone: TimeZone = .current) -> [Date] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return output.split(whereSeparator: \.isNewline)
            .compactMap { formatter.date(from: $0.trimmingCharacters(in: .whitespaces)) }
            .sorted()
    }

    /// A file in iCloud Drive, or a bundle, as its resource values tell.
    public struct CloudItem: Sendable, Equatable {
        public var isUbiquitous: Bool
        public var isDownloaded: Bool
        public var isUploaded: Bool

        public init(isUbiquitous: Bool, isDownloaded: Bool, isUploaded: Bool) {
            self.isUbiquitous = isUbiquitous
            self.isDownloaded = isDownloaded
            self.isUploaded = isUploaded
        }
    }

    /// The download of a row, the items in it, may be removed only when all
    /// of them are in iCloud already: one that isn't uploaded has its only
    /// copy on this Mac. And only when there is something to remove.
    public static func canRemoveDownload(of items: [CloudItem]) -> Bool {
        !items.isEmpty && items.allSatisfy { $0.isUbiquitous && $0.isUploaded } && items.contains(where: \.isDownloaded)
    }
}

private extension DiskUsage.Node {
    static func file(_ name: String, bytes: Int64) -> Self {
        Self(name: name, bytes: bytes, kind: .file, isReadable: true, isRepository: false, holdsRepository: false,
             children: [], smallerCount: 0, smallerBytes: 0)
    }

    static func unreadable(_ name: String) -> Self {
        Self(name: name, bytes: 0, kind: .folder, isReadable: false, isRepository: false, holdsRepository: false,
             children: [], smallerCount: 0, smallerBytes: 0)
    }

    /// A bundle is one item: what is inside is not listed.
    var asPackage: Self {
        Self(name: name, bytes: bytes, kind: .package, isReadable: isReadable, isRepository: isRepository,
             holdsRepository: holdsRepository, children: [], smallerCount: 0, smallerBytes: 0)
    }
}
