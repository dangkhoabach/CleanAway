import CleanAwayCore
import Foundation
import Observation

/// Drives the Disk Usage page: what fills a folder, measured in one walk and
/// then opened level by level from memory. A model of its own, like Projects:
/// the page shares the pane and the status line with the others, and nothing
/// else.
@MainActor
@Observable
final class DiskUsageModel {
    typealias Node = DiskUsage.Node

    static let shared = DiskUsageModel()

    /// Shown as `/`, walked from the data volume: the sealed system volume
    /// reports the same disk, so a walk from `/` would count everything a
    /// second time through `/System/Volumes/Data`.
    static let thisMac = ScanRoot(title: "This Mac", path: "/")
    nonisolated static let dataVolume = "/System/Volumes/Data"

    private let homeDirectory: String
    private let trash: @Sendable (URL) throws -> Void
    private let evict: @Sendable (URL) throws -> Void

    init(homeDirectory: String = NSHomeDirectory(),
         trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
         evict: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) }) {
        self.homeDirectory = homeDirectory
        self.trash = trash
        self.evict = evict
        let fileManager = FileManager.default
        roots = ScanRoot.presets(homeDirectory: homeDirectory).filter { fileManager.fileExists(atPath: $0.path) } + [Self.thisMac]
        rootPath = homeDirectory
    }

    /// The folders Large Files offers, and the whole Mac.
    let roots: [ScanRoot]
    var rootPath: String {
        didSet { if rootPath != oldValue { forgetScan() } }
    }
    /// The last scan of `rootPath`; nil when it couldn't be read.
    private(set) var tree: Node?
    private(set) var hasScanned = false
    private(set) var isScanning = false
    /// The items of the root measured so far, while a scan runs.
    private(set) var measured: [Node] = []
    /// The folders opened below the root, outermost first.
    private(set) var trail: [String] = []
    private(set) var isMoving = false
    /// The installed apps, to tell whose data a folder is.
    private(set) var apps: [AppFootprint] = []
    /// Time Machine's snapshots on this Mac, read with a scan of This Mac.
    private(set) var snapshotDates: [Date]?
    /// The items of the folder shown that are in iCloud Drive, by path.
    private(set) var inICloud: Set<String> = []
    private var scanTask: Task<Void, Never>?

    var rootTitle: String { roots.first { $0.path == rootPath }?.title ?? (rootPath as NSString).lastPathComponent }

    /// The folder shown: the root, or the one opened inside it.
    var folder: Node? {
        trail.reduce(tree) { node, name in node?.children.first { $0.name == name } }
    }

    func startScan() {
        forgetScan()
        isScanning = true
        let isThisMac = rootPath == Self.thisMac.path
        let walked = isThisMac ? Self.dataVolume : rootPath
        let homeDirectory = homeDirectory
        let (stream, continuation) = AsyncStream.makeStream(of: Node.self)
        let walk = Task.detached(priority: .userInitiated) { () -> Node? in
            defer { continuation.finish() }
            let cloud = Self.cloudFolders(homeDirectory: homeDirectory)
            return DiskUsage.scan(walked, cloudFolders: isThisMac ? Set(cloud.map { Self.dataVolume + $0 }) : cloud,
                                  isCancelled: { Task.isCancelled }, onChild: { continuation.yield($0) })
        }
        scanTask = Task { [weak self] in
            await withTaskCancellationHandler {
                for await child in stream where !Task.isCancelled { self?.measured.append(child) }
                let found = await walk.value
                guard !Task.isCancelled, let self else { return }
                self.tree = found
                self.measured = []
                self.hasScanned = true
                self.isScanning = false
                self.findICloudItems()
                if walked == Self.dataVolume {
                    self.snapshotDates = await Task.detached(priority: .utility) { Self.readSnapshotDates() }.value
                }
                if self.apps.isEmpty { self.apps = await CleanupViewModel.shared.appFootprints() }
            } onCancel: {
                walk.cancel()
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        measured = []
    }

    private func forgetScan() {
        cancelScan()
        tree = nil
        hasScanned = false
        trail = []
        snapshotDates = nil
        inICloud = []
    }

    func open(_ node: Node) {
        guard folder?.children.contains(node) == true, node.kind == .folder, node.isReadable else { return }
        trail.append(node.name)
        findICloudItems()
    }

    /// Back to the folder `depth` levels below the root; 0 is the root.
    func goUp(to depth: Int) {
        trail = Array(trail.prefix(depth))
        findICloudItems()
    }

    /// The path of an item of the folder shown.
    func path(of node: Node) -> String {
        ([rootPath] + trail + [node.name]).reduce("") { ($0 as NSString).appendingPathComponent($1) }
    }

    /// What the row of an item of the folder shown may do. A folder that
    /// couldn't be read is only looked at: what is in it is not known.
    func action(for node: Node) -> DiskUsage.Action {
        let opened = trail.indices.map { Array(trail.prefix($0)) }.compactMap { names in
            names.reduce(tree) { node, name in node?.children.first { $0.name == name } }
        }
        let action = DiskUsage.action(for: path(of: node), holdsRepository: node.holdsRepository,
                                      insideRepository: opened.contains(where: \.isRepository) || folder?.isRepository == true,
                                      homeDirectory: homeDirectory)
        return action == .moveToTrash && !node.isReadable ? .lookOnly : action
    }

    /// The installed app whose data the item is, as Uninstall finds it; nil
    /// for one of macOS's own, which Uninstall doesn't remove.
    func app(for node: Node) -> AppFootprint? {
        guard case .open(.uninstall(let name)) = action(for: node) else { return nil }
        let path = path(of: node)
        let app = apps.first { $0.path == path } ?? JunkInUse.app(of: name, among: apps)
        guard let app, !AppLeftovers.isProtected(bundleID: app.bundleID, path: app.path) else { return nil }
        return app
    }

    /// Called only after the view's confirmation dialog is accepted. What
    /// changed since the scan stays where it is.
    func moveToTrash(_ node: Node) async {
        guard !isMoving, !isScanning, action(for: node) == .moveToTrash else { return }
        isMoving = true
        defer { isMoving = false }
        let path = path(of: node), names = trail + [node.name], trash = trash
        let outcome = await Task.detached(priority: .userInitiated) { () -> Bool? in
            guard Self.isAsScanned(node, at: path) else { return nil }
            return (try? trash(URL(fileURLWithPath: path))) != nil
        }.value

        switch outcome {
        case true?:
            tree = tree?.removing(names)
            let message = String(localized: "Moved \(CleanupViewModel.formatBytes(node.bytes)) to the Trash.", bundle: AppLocale.bundle)
            await CleanupViewModel.shared.report(message, kind: .files, bytes: node.bytes, items: [node.name], left: [])
        case false?:
            CleanupViewModel.shared.statusMessage = String(localized: "Could not move \(node.name) to the Trash.", bundle: AppLocale.bundle)
        case nil:
            CleanupViewModel.shared.statusMessage = String(localized: "Not moved, they changed since the scan: \(node.name).", bundle: AppLocale.bundle)
        }
    }

    /// Still there, of the same kind, not a link now, and a folder not
    /// made a git repository since.
    nonisolated static func isAsScanned(_ node: Node, at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return node.kind == .file
        case S_IFDIR: return node.kind != .file && (node.kind == .package || !FileManager.default.fileExists(atPath: path + "/.git"))
        default: return false
        }
    }

    // MARK: - Time Machine and iCloud

    /// Nil when `tmutil` couldn't tell.
    nonisolated static func readSnapshotDates() -> [Date]? {
        DeveloperToolsCleaner.run("/usr/bin/tmutil", ["listlocalsnapshotdates", "/"], timeout: 10)
            .map { DiskUsage.snapshotDates(inListing: $0) }
    }

    /// One resource value an item, read again whenever a folder opens.
    private func findICloudItems() {
        guard let folder else { return }
        let paths = folder.children.map(path(of:))
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) { Set(paths.filter(Self.isInICloud)) }.value
            self?.inICloud.subtract(paths)
            self?.inICloud.formUnion(found)
        }
    }

    /// iCloud Drive, and Desktop and Documents when they are kept in it.
    nonisolated static func cloudFolders(homeDirectory: String) -> Set<String> {
        let home = (homeDirectory as NSString).standardizingPath
        return Set([home + "/Library/Mobile Documents"] + ["Desktop", "Documents"].map { home + "/" + $0 }.filter(isInICloud))
    }

    nonisolated static func isInICloud(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    /// The item, or for a folder every file and bundle in it, as iCloud tells.
    nonisolated static func cloudItems(at path: String) -> [DiskUsage.CloudItem] {
        let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsUploadedKey,
                                      .isDirectoryKey, .isPackageKey]
        func item(_ url: URL) -> DiskUsage.CloudItem? {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            if values.isDirectory == true, values.isPackage != true { return nil }
            let status = values.ubiquitousItemDownloadingStatus
            return DiskUsage.CloudItem(isUbiquitous: values.isUbiquitousItem == true,
                                       isDownloaded: status != nil && status != .notDownloaded,
                                       isUploaded: values.ubiquitousItemIsUploaded == true)
        }
        let url = URL(fileURLWithPath: path)
        if let single = item(url) { return [single] }
        // An item that can't be read counts as not uploaded: nothing is removed.
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants])
        else { return [DiskUsage.CloudItem(isUbiquitous: false, isDownloaded: false, isUploaded: false)] }
        return walk.compactMap { ($0 as? URL).flatMap(item) }
    }

    /// The copy on this Mac goes; the item stays in iCloud Drive and
    /// downloads again when it is opened. Only when all of it is uploaded.
    func removeDownload(_ node: Node) async {
        let path = path(of: node)
        guard !isMoving, !isScanning, inICloud.contains(path) else { return }
        isMoving = true
        defer { isMoving = false }
        let names = trail + [node.name], evict = evict
        let outcome = await Task.detached(priority: .userInitiated) { () -> Bool? in
            guard DiskUsage.canRemoveDownload(of: Self.cloudItems(at: path)) else { return nil }
            return (try? evict(URL(fileURLWithPath: path))) != nil
        }.value

        switch outcome {
        case true?:
            tree = tree?.removing(names)
            CleanupViewModel.shared.statusMessage =
                String(localized: "Removed the download of \(node.name), \(CleanupViewModel.formatBytes(node.bytes)). It stays in iCloud Drive.", bundle: AppLocale.bundle)
        case false?:
            CleanupViewModel.shared.statusMessage =
                String(localized: "Could not remove the download of \(node.name).", bundle: AppLocale.bundle)
        case nil:
            CleanupViewModel.shared.statusMessage =
                String(localized: "Not removed: part of \(node.name) isn't in iCloud yet, so this Mac has the only copy.", bundle: AppLocale.bundle)
        }
    }
}
