import Foundation

/// What is on the startup disk, sorted into kinds: the ones System Settings ›
/// Storage names, and what it adds up as "System Data", taken apart.
///
/// Apple doesn't publish which folder it counts where, so these are
/// CleanAway's own rules and the figures differ from those in Storage.
public struct StorageBreakdown: Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable {
        case applications, documents, iCloudDrive, photos, media, mail, messages, iosFiles, developer, trash, otherUsers, macOS
        case appData, caches, logs, virtualMemory, startup, systemAssets, otherVolumes, other

        /// Part of what Storage shows as one figure, "System Data".
        public var isSystemData: Bool {
            switch self {
            case .applications, .documents, .iCloudDrive, .photos, .media, .mail, .messages, .iosFiles, .developer, .trash, .otherUsers, .macOS: false
            case .appData, .caches, .logs, .virtualMemory, .startup, .systemAssets, .otherVolumes, .other: true
            }
        }
    }

    /// A folder and what it holds of its kind: not what is in it of another.
    public struct Folder: Sendable, Equatable {
        public let path: String
        public let bytes: Int64

        public init(path: String, bytes: Int64) {
            self.path = path
            self.bytes = bytes
        }
    }

    public let bytes: [Kind: Int64]
    /// The folders behind each kind, largest first. A kind that is a volume
    /// of its own has none. For `other`, `/` stands for what is in no folder
    /// of the list.
    public let folders: [Kind: [Folder]]
    /// All that is used on the disk, as APFS counts it.
    public let used: Int64
    public let capacity: Int64
    /// Used, but in no folder that could be read and no volume.
    public let notAccountedFor: Int64

    /// - Parameters:
    ///   - marked: what each folder of `folders(homeDirectory:)` holds, by
    ///     its path as seen from `/`. One that isn't there is left out.
    ///   - measured: what the whole data volume was measured to hold.
    ///   - system: the device `/` is mounted from.
    ///   - data: the device of the data volume.
    public init(marked: [String: Int64], measured: Int64, homeDirectory: String, container: ApfsContainer, system: String, data: String) {
        let kinds = Self.folders(homeDirectory: homeDirectory).filter { marked[$0.key] != nil }
        // What a folder inside another holds goes to the inner one's kind only.
        var own = marked.filter { kinds[$0.key] != nil }
        var rest = measured
        for path in kinds.keys {
            if let outer = Self.nearestFolder(above: path, in: kinds) { own[outer.key]! -= marked[path]! } else { rest -= marked[path]! }
        }
        own["/"] = rest
        var folders: [Kind: [Folder]] = [:]
        for (path, bytes) in own where bytes > 0 { folders[kinds[path] ?? .other, default: []].append(Folder(path: path, bytes: bytes)) }
        self.folders = folders.mapValues { $0.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) } }
        var bytes = folders.mapValues { $0.reduce(0) { $0 + $1.bytes } }

        let systemVolume = container.volume(of: system), dataVolume = container.volume(of: data)
        for volume in container.volumes where volume != dataVolume {
            let kind: Kind = volume == systemVolume ? .macOS
                : volume.roles.contains("VM") ? .virtualMemory
                : volume.roles.contains(where: ["Preboot", "Recovery", "Update"].contains) ? .startup : .otherVolumes
            bytes[kind, default: 0] += volume.bytes
        }
        self.bytes = bytes.filter { $0.value > 0 }
        used = container.used
        capacity = container.capacity
        notAccountedFor = max(0, container.used - bytes.values.reduce(0, +))
    }

    /// The folders that decide the kind of what is in them, down to the next
    /// folder of the list. Anything outside them all is `other`.
    public static func folders(homeDirectory: String) -> [String: Kind] {
        let home = (homeDirectory as NSString).standardizingPath
        let library = home + "/Library"
        var folders: [String: Kind] = [
            "/Applications": .applications, home + "/Applications": .applications,
            "/Users": .otherUsers, home: .documents, library: .other,
            library + "/Mobile Documents": .iCloudDrive,
            // The folders of Dropbox, Google Drive and the like.
            library + "/CloudStorage": .documents,
            home + "/Pictures": .photos,
            home + "/Music": .media, home + "/Movies/TV": .media,
            library + "/Containers/com.apple.BKAgentService": .media,
            library + "/Group Containers/243LU875E5.groups.com.apple.podcasts": .media,
            library + "/Mail": .mail, library + "/Containers/com.apple.mail": .mail,
            library + "/Messages": .messages,
            library + "/Application Support/MobileSync": .iosFiles,
            library + "/Developer": .developer, "/Library/Developer": .developer,
            home + "/.Trash": .trash,
            library + "/Application Support": .appData, library + "/Containers": .appData,
            library + "/Group Containers": .appData, "/Library/Application Support": .appData,
            library + "/Caches": .caches, "/Library/Caches": .caches, "/System/Library/Caches": .caches,
            "/private/var/folders": .caches, "/private/tmp": .caches, "/private/var/tmp": .caches,
            library + "/Logs": .logs, "/Library/Logs": .logs, "/private/var/log": .logs,
            "/private/var/db/diagnostics": .logs, "/private/var/db/uuidtext": .logs,
            "/System/Library/AssetsV2": .systemAssets,
        ]
        // Xcode's simulators and its documentation are kept among macOS's own downloads.
        for name in ["iOSSimulatorRuntime", "watchOSSimulatorRuntime", "appleTVOSSimulatorRuntime", "xrOSSimulatorRuntime", "AppleDeveloperDocumentation"] {
            folders["/System/Library/AssetsV2/com_apple_MobileAsset_" + name] = .developer
        }
        return folders
    }

    /// The kind of what is at `path`.
    public static func kind(of path: String, homeDirectory: String) -> Kind {
        let folders = folders(homeDirectory: homeDirectory)
        return folders[path] ?? nearestFolder(above: path, in: folders)?.value ?? .other
    }

    private static func nearestFolder(above path: String, in folders: [String: Kind]) -> (key: String, value: Kind)? {
        var path = path
        while path.count > 1 {
            path = (path as NSString).deletingLastPathComponent
            if let kind = folders[path] { return (path, kind) }
        }
        return nil
    }
}
