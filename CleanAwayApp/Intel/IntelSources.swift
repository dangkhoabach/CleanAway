import CleanAwayCore
import CoreServices
import Foundation

/// What Intel Software asks macOS for, beside the files the scan reads. It
/// starts nothing for Intel and never goes online.
enum IntelSources {
    struct Apps: Sendable {
        var paths: [String]
        /// Spotlight didn't name one app of the Applications folders: it is
        /// off or still indexing, so apps elsewhere stay unknown.
        var isSpotlightMissing = false
    }

    /// The apps in Applications, and those Spotlight knows elsewhere.
    static func apps(roots: [String] = AppRemovalWatcher.roots, home: String = NSHomeDirectory(),
                     spotlight: () -> [String] = spotlightApps) -> Apps {
        let installed = roots.flatMap(AppRemovalWatcher.appPaths)
        let known = Set(spotlight())
        let elsewhere = known.subtracting(installed).filter { IntelRules.looksAt(app: $0, home: home) }
        return Apps(paths: installed + elsewhere.sorted(), isSpotlightMissing: !installed.isEmpty && known.isDisjoint(with: installed))
    }

    /// Every app bundle Spotlight knows on this Mac, by path.
    static func spotlightApps() -> [String] {
        let isApp = "kMDItemContentTypeTree == 'com.apple.application-bundle'" as CFString
        guard let query = MDQueryCreate(kCFAllocatorDefault, isApp, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [kMDQueryScopeComputer] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let result = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(result).takeUnretainedValue()
            return MDItemCopyAttribute(item, kMDItemPath) as? String
        }
    }

    /// The programs that ran through Rosetta, as System Information lists
    /// them; empty when it doesn't answer.
    static func history() -> RosettaHistory {
        let arguments = ["SPLegacySoftwareDataType", "-json"]
        return RosettaHistory(json: Data((DeveloperToolsCleaner.run("/usr/sbin/system_profiler", arguments, timeout: 10) ?? "").utf8))
    }

    /// The programs Rosetta runs now, by path. macOS doesn't tell the paths
    /// of other users' programs.
    static func running() -> Set<String> {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return [] }
        // Room for those that start in between.
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = processes.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 3, &processes, &size, nil, 0) == 0 else { return [] }
        return Set(processes.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { process in
            guard process.kp_proc.p_flag & P_TRANSLATED != 0 else { return nil }
            var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let length = proc_pidpath(process.kp_proc.p_pid, &path, UInt32(path.count))
            return length > 0 ? String(decoding: path.prefix(Int(length)), as: UTF8.self) : nil
        })
    }

    static func lastOpened(_ app: String) -> Date? {
        NSMetadataItem(url: URL(fileURLWithPath: app))?.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
    }

    static func isRosettaInstalled() -> Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }

    /// Whether something that runs Linux is among these apps, or Colima,
    /// which has none.
    static func runsLinux(apps: [String], home: String = NSHomeDirectory()) -> Bool {
        let names: Set = ["Docker.app", "OrbStack.app", "UTM.app", "Podman Desktop.app"]
        return apps.contains { names.contains(($0 as NSString).lastPathComponent) } || FileManager.default.fileExists(atPath: home + "/.colima")
    }
}
