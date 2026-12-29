import Foundation

/// From what was read of a file to what can be said of it. Two facts carry
/// everything here: macOS never mixes Intel and Apple silicon code in one
/// process, and from macOS 28 Rosetta only serves some older games.
public enum IntelRules {
    struct Facts {
        var role: IntelItem.Role
        var code: MachOHeader.Code
        /// It runs as a process of its own.
        var isProgram = true
        var prefersIntel = false
        var hasAppleSiliconTwin = false
    }

    /// Nil when it has nothing to do with Rosetta.
    static func verdict(_ facts: Facts) -> (certainty: IntelItem.Certainty, reason: IntelItem.Reason)? {
        switch facts.code {
        case .appleSilicon, .other: return nil
        case .universal: return facts.prefersIntel ? (.check, .prefersIntel) : nil
        case .legacy: return (.noLongerOfUse, .legacyCode)
        case .intelOnly: break
        }
        if facts.hasAppleSiliconTwin { return (.noLongerOfUse, .hasAppleSiliconTwin) }
        switch facts.role {
        case .kernelExtension: return (.noLongerOfUse, .kernelExtension)
        case .game: return (.mayKeepWorking, .intelOnly)
        // Apple hasn't said whether the engines that run Windows programs
        // are part of what stays.
        case .engine: return (.check, .intelOnly)
        case .installer: return (.check, .saysIntel)
        case .starter: return (.check, .startedIntel)
        case .libraries: return (.noLongerOfUse, .neverLoaded)
        case .app, .part, .plugin, .printer, .scanner, .backgroundItem, .tool, .runtime:
            return (facts.isProgram ? .stops : .needsRosettaToLoad, .intelOnly)
        }
    }

    /// Part of macOS itself, which comes with some Intel code of its own.
    static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) && !path.hasPrefix("/usr/local/")
    }

    /// Whether an app found by Spotlight is looked at. Left out: apps inside
    /// apps, which are parts of them, apps in the Trash or on another disk,
    /// and those in the folders macOS asks about before an app may read them.
    public static func looksAt(app path: String, home: String) -> Bool {
        let folder = (path as NSString).deletingLastPathComponent + "/"
        return !folder.contains(".app/") && !folder.contains("/.Trash/") && !folder.hasPrefix("/Volumes/")
            && !isSystem(path) && !asksFirst(path, home: home)
    }

    /// In a folder macOS asks the user about before an app may read it.
    static func asksFirst(_ path: String, home: String) -> Bool {
        ["Documents", "Desktop", "Downloads", "Library/Containers", "Library/Group Containers", "Library/Mobile Documents",
         "Library/CloudStorage"].contains { path.hasPrefix(home + "/" + $0 + "/") }
    }

    /// Where programs unpack what they need for a while.
    static func isTemporary(_ path: String) -> Bool {
        ["/private/var/folders/", "/var/folders/", "/private/tmp/", "/tmp/"].contains(where: path.hasPrefix)
    }

    /// `name` without the words that tell one chip's copy from another's:
    /// "darwin-x64" and "darwin-arm64" both give "darwin". Nil when no word
    /// for Intel is in it.
    static func withoutIntelWord(_ name: String) -> String? {
        let short = withoutChipWords(name, intelWords)
        return short == name.lowercased() ? nil : withoutChipWords(short, armWords)
    }

    static func withoutChipWords(_ name: String) -> String { withoutChipWords(withoutChipWords(name, intelWords), armWords) }

    private static let intelWords = ["x86_64", "x86-64", "amd64", "x64", "intel"]
    private static let armWords = ["arm64", "aarch64", "arm"]

    private static func withoutChipWords(_ name: String, _ words: [String]) -> String {
        var name = name.lowercased()
        for word in words {
            guard let range = name.range(of: word) else { continue }
            name.removeSubrange(range)
            return name.trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        }
        return name
    }
}
