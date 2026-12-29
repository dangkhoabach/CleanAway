import Foundation

/// An app in the catalogue of Homebrew: the version its maker offers now,
/// and what tells it apart from other apps.
public struct Cask: Codable, Sendable, Equatable {
    /// Its name in Homebrew: `brew upgrade --cask <token>`.
    public var token: String
    /// `latest` when the maker's download has no version. After a comma
    /// come a build number and other things its address needs.
    public var version: String
    public var appNames: [String]
    /// The app's identifier and those of its helpers.
    public var bundleIDs: [String]
    public var homepage: String
    /// The app has an updater of its own.
    public var updatesItself: Bool
    public var minimumSystem: String?
    /// The maker's download and the SHA-256 it must have. Nil when Homebrew
    /// can't vouch for the file, or when it takes more than unpacking one app.
    public var url: String?
    public var sha256: String?

    public init(token: String, version: String, appNames: [String], bundleIDs: [String] = [], homepage: String = "",
                updatesItself: Bool = false, minimumSystem: String? = nil, url: String? = nil, sha256: String? = nil) {
        self.token = token
        self.version = version
        self.appNames = appNames
        self.bundleIDs = bundleIDs
        self.homepage = homepage
        self.updatesItself = updatesItself
        self.minimumSystem = minimumSystem
        self.url = url
        self.sha256 = sha256
    }

    /// The version people see.
    public var shownVersion: String { version.split(separator: ",").first.map(String.init) ?? version }

    /// How the version offered compares with an installed one.
    public func compared(toShort short: String, build: String) -> AppVersion.Order {
        let fields = version.split(separator: ",").map(String.init)
        guard let offered = fields.first, offered != "latest" else { return .unknown }
        guard !short.isEmpty else { return AppVersion(offered).compared(to: AppVersion(build)) }
        let order = AppVersion(offered).compared(to: AppVersion(short))
        guard order == .newer, !build.isEmpty else { return order }
        // The catalogue may write the build in place of the short version,
        // after it ("3.37.750" is build 750 of 3.37), or behind a comma. A
        // build of one or two digits is too common to settle anything.
        if offered == build || AppVersion(offered).compared(to: AppVersion(short + "." + build)) == .same { return .same }
        if build.count > 2, fields.dropFirst().contains(build) { return .same }
        // "10.0.0.4893" is 10.0.0 for an app that writes no build: said to be
        // newer, it would stay so after every update.
        let parts = offered.split(separator: "."), last = parts.last ?? ""
        let isOnlyInCatalogue = parts.count == 4 && last.count > 2 && last.allSatisfy(\.isNumber) && AppVersion(build) == AppVersion(short)
        return isOnlyInCatalogue && short.split(separator: ".").count == 3
            && AppVersion(parts.dropLast().joined(separator: ".")).compared(to: AppVersion(short)) == .same ? .same : .newer
    }
}

/// What Homebrew says of a cask besides its version, for an app that has
/// code only for Intel.
public struct CaskNote: Codable, Sendable, Equatable {
    /// Why its maker's version is the last one, in Homebrew's words.
    public enum Ending: String, Codable, Sendable {
        case discontinued, unmaintained
        case noLongerAvailable = "no_longer_available"
    }

    /// The newest version still needs Rosetta.
    public var needsRosetta = false
    /// The maker has a download of its own for Apple silicon.
    public var hasAppleSiliconBuild = false
    public var ending: Ending?
    /// The day Homebrew wrote that down: "2024-05-10".
    public var endedOn: String?
    /// The cask Homebrew names in its place.
    public var replacement: String?
}

/// The casks that install an app, as this Mac would get them.
public struct CaskCatalogue: Codable, Sendable, Equatable {
    public let casks: [Cask]
    /// The casks Homebrew no longer looks after that have a note. They are
    /// kept apart: their version is no update.
    public let retired: [Cask]?
    /// By token. Nil in a copy kept by a version of CleanAway that didn't
    /// read them.
    public let notes: [String: CaskNote]?

    public init(casks: [Cask], retired: [Cask] = [], notes: [String: CaskNote]? = [:]) {
        self.casks = casks
        self.retired = retired
        self.notes = notes
    }

    /// The names Homebrew gives the versions of macOS, by their first number.
    private static let systems = [11: "big_sur", 12: "monterey", 13: "ventura", 14: "sonoma", 15: "sequoia", 26: "tahoe", 27: "golden_gate"]

    /// - Parameters:
    ///   - json: the list of all casks, `cask.json` of formulae.brew.sh.
    ///   - system: the first number of this Mac's version of macOS.
    public init(json: Data, isAppleSilicon: Bool, system: Int) throws {
        // A cask can differ by chip and by macOS. For a macOS newer than the
        // names known here, the newest one is the closest.
        let name = Self.systems[min(system, Self.systems.keys.max()!)] ?? ""
        let key = (isAppleSilicon ? "arm64_" : "") + name
        let all = try JSONDecoder().decode([RawCask].self, from: json)
        let casks = all.compactMap { $0.cask(variation: key, isAppleSilicon: isAppleSilicon) }
        var notes: [String: CaskNote] = [:]
        for cask in all { notes[cask.token] = cask.note(appleSilicon: "arm64_" + name, intel: name) }
        let retired = all.filter { notes[$0.token] != nil }
            .compactMap { $0.cask(variation: key, isAppleSilicon: isAppleSilicon, isRetired: true) }
        let tokens = Set((casks + retired).map(\.token))
        self.init(casks: casks, retired: retired, notes: notes.filter { tokens.contains($0.key) })
    }

    /// What Homebrew says of an installed app, also when it no longer looks
    /// after its cask.
    public func note(fileName: String, bundleID: String) -> (match: Match, note: CaskNote)? {
        let match = match(fileName: fileName, bundleID: bundleID)
            ?? CaskCatalogue(casks: retired ?? []).match(fileName: fileName, bundleID: bundleID)
        return match.flatMap { match in notes?[match.cask.token].map { (match, $0) } }
    }

    /// Only what `match` and `note` need for these apps: looking through
    /// thousands of casks for each app would take far longer.
    func only(for apps: [InstalledAppInfo]) -> CaskCatalogue {
        let ids = Set(apps.map { $0.bundleID.lowercased() }), names = Set(apps.map { ($0.path as NSString).lastPathComponent.lowercased() })
        func concerns(_ cask: Cask) -> Bool {
            cask.appNames.contains { names.contains($0.lowercased()) } || cask.bundleIDs.contains { ids.contains($0.lowercased()) }
        }
        return CaskCatalogue(casks: casks.filter(concerns), retired: (retired ?? []).filter(concerns), notes: notes)
    }

    public struct Match: Sendable, Equatable {
        public let cask: Cask
        /// The app's name and identifier are both the cask's.
        public let isCertain: Bool
    }

    /// The cask of an installed app. One of the same file name but with
    /// other identifiers is another app. Casks of a beta or an older line
    /// (`firefox@beta`) are left out.
    public func match(fileName: String, bundleID: String) -> Match? {
        guard !bundleID.isEmpty else { return nil }
        let known = casks.filter { cask in cask.bundleIDs.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame } }
        let named = casks.filter { cask in cask.appNames.contains { $0.caseInsensitiveCompare(fileName) == .orderedSame } }
        let both = named.filter { cask in known.contains { $0.token == cask.token } }
        if let first = both.first { return Match(cask: first, isCertain: both.count == 1) }
        // What an installer package puts in place isn't named in its cask.
        let packages = known.filter(\.appNames.isEmpty)
        if let first = packages.first { return Match(cask: first, isCertain: packages.count == 1) }
        return named.first(where: \.bundleIDs.isEmpty).map { Match(cask: $0, isCertain: false) }
    }
}

/// The few fields read of a cask, in the shape Homebrew publishes them.
private struct RawCask: Decodable {
    let token: String
    let version: String?
    let homepage: String?
    let url: String?
    let url_specs: Specs?
    let sha256: String?
    let container: Container?
    let auto_updates: Bool?
    let disabled: Bool?
    let deprecated: Bool?
    let caveats_rosetta: Bool?
    let deprecation_date: String?
    let deprecation_reason: String?
    let deprecation_replacement_cask: String?
    let disable_date: String?
    let disable_reason: String?
    let disable_replacement_cask: String?
    let artifacts: [Artifact]
    let depends_on: Requirement?
    let variations: [String: Variation]?

    /// What is different on one chip and one macOS.
    struct Variation: Decodable {
        let version: String?
        let url: String?
        let url_specs: Specs?
        let sha256: String?
        let auto_updates: Bool?
        let disabled: Bool?
        let caveats_rosetta: Bool?
        let artifacts: [Artifact]?
        let depends_on: Requirement?
    }

    struct Requirement: Decodable {
        struct Chip: Decodable { let type: String }
        let macos: [String: [String]]?
        let arch: [Chip]?
    }

    /// What the maker's server wants with the request, such as a referrer:
    /// then it is not for a plain download.
    struct Specs: Decodable {
        let isPlain: Bool
        init(from decoder: Decoder) throws {
            isPlain = try decoder.container(keyedBy: Key.self).allKeys.allSatisfy { $0.stringValue == "verified" }
        }
    }

    /// An archive inside the archive.
    struct Container: Decodable {}

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    enum Artifact: Decodable {
        case app(String), package, identifiers(quit: [String], paths: [String]), other

        /// `["Sample.app", { "target": "Other Name.app" }]`
        private struct AppName: Decodable {
            struct Options: Decodable { let target: String? }
            let name: String?
            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                name = (try? container.decode(String.self)) ?? (try? container.decode(Options.self))?.target
            }
        }

        private struct Removal: Decodable {
            let quit: Texts?
            let trash: Texts?
            let delete: Texts?
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            if container.contains(Key("app")) {
                let names = try container.decode([AppName].self, forKey: Key("app")).compactMap(\.name)
                self = .app(((names.last ?? "") as NSString).lastPathComponent)
            } else if container.contains(Key("pkg")) {
                self = .package
            } else if let removals = (try? container.decode([Removal].self, forKey: Key("uninstall")))
                ?? (try? container.decode([Removal].self, forKey: Key("zap"))) {
                self = .identifiers(quit: removals.flatMap { $0.quit?.all ?? [] },
                                    paths: removals.flatMap { ($0.trash?.all ?? []) + ($0.delete?.all ?? []) })
            } else {
                self = .other
            }
        }
    }

    /// One string, or a list of them.
    struct Texts: Decodable {
        let all: [String]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            all = (try? container.decode([String].self)) ?? (try? container.decode(String.self)).map { [$0] } ?? []
        }
    }

    /// Nil when there is nothing to say.
    func note(appleSilicon: String, intel: String) -> CaskNote? {
        let onAppleSilicon = variations?[appleSilicon]
        var note = CaskNote()
        note.needsRosetta = (onAppleSilicon?.caveats_rosetta ?? caveats_rosetta) == true
        let chips = (onAppleSilicon?.depends_on ?? depends_on)?.arch
        note.hasAppleSiliconBuild = !note.needsRosetta
            && (chips.map { $0.allSatisfy { $0.type == "arm" } } ?? ((onAppleSilicon?.url ?? url) != (variations?[intel]?.url ?? url)))
        note.ending = (disable_reason ?? deprecation_reason).flatMap(CaskNote.Ending.init)
        if note.ending != nil { note.endedOn = deprecation_date ?? disable_date }
        note.replacement = deprecation_replacement_cask ?? disable_replacement_cask
        return note == CaskNote() ? nil : note
    }

    func cask(variation key: String, isAppleSilicon: Bool, isRetired: Bool = false) -> Cask? {
        let variation = variations?[key]
        let requirement = variation?.depends_on ?? depends_on
        guard !token.contains("@"), (deprecated == true || (variation?.disabled ?? disabled) == true) == isRetired,
              let version = variation?.version ?? version
        else { return nil }
        if let chips = requirement?.arch, !chips.contains(where: { $0.type == (isAppleSilicon ? "arm" : "intel") }) { return nil }

        var names: [String] = [], identifiers: [String] = [], isPackage = false
        for artifact in variation?.artifacts ?? artifacts {
            switch artifact {
            case .app(let name): names.append(name)
            case .package: isPackage = true
            case .identifiers(let quit, let paths): identifiers += quit + paths.compactMap(Self.identifier(inPath:))
            case .other: break
            }
        }
        guard !names.isEmpty || isPackage else { return nil }
        var seen: Set<String> = []
        let sha256 = variation?.sha256 ?? sha256
        let isPlain = !isPackage && container == nil && (variation?.url_specs ?? url_specs)?.isPlain != false
            && sha256?.count == 64
        return Cask(token: token, version: version, appNames: names, bundleIDs: identifiers.filter { seen.insert($0.lowercased()).inserted },
                    homepage: homepage ?? "", updatesItself: (variation?.auto_updates ?? auto_updates) == true,
                    minimumSystem: requirement?.macos?[">="]?.first,
                    url: isPlain ? variation?.url ?? url : nil, sha256: isPlain ? sha256 : nil)
    }

    /// The folders of the Library where apps name their files by identifier.
    private static let folders: Set<String> = [
        "Preferences", "Caches", "Saved Application State", "HTTPStorages", "Containers", "WebKit", "Application Scripts",
        "Application Support", "Cookies",
    ]

    /// The identifier in the name of a file an app leaves in the Library:
    /// `~/Library/Preferences/com.example.app.plist`.
    private static func identifier(inPath path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 3, var name = parts.last, folders.contains(parts[parts.count - 2]) else { return nil }
        for ending in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(ending) { name.removeLast(ending.count) }
        if name.hasSuffix("*") { name.removeLast() }
        guard !name.contains("*"), !name.contains(" "), !name.hasSuffix("."), name.dropFirst().contains(".") else { return nil }
        return name
    }
}
