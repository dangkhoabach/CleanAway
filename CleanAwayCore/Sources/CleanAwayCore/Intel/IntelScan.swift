import Foundation

/// Looks for software that has code only for Intel. Reads the first bytes of
/// files and a few property lists; runs nothing, changes nothing and asks no
/// other tool. One value belongs to one thread.
public struct IntelScan: Sendable {
    /// What was read, for the limits the tests hold the scan to.
    struct Tally: Equatable, Sendable {
        var files = 0
        var mostBytesOfAFile = 0
    }

    /// The main program of an app.
    public struct Main: Sendable {
        public let app: String
        public let version: String?
        public let code: MachOHeader.Code
        public let item: IntelItem?
    }

    private let home: String
    /// Put before the absolute folders of `IntelPlaces`; tests give a folder
    /// of their own.
    private let root: String
    private(set) var tally = Tally()

    public init(home: String = NSHomeDirectory()) { self.init(home: home, root: "") }

    /// Tests give a folder that stands for the whole disk.
    public init(home: String, root: String) {
        self.home = home
        self.root = root
    }

    // MARK: Apps

    /// Nil for an iPhone app, a script in the shape of an app, and a folder
    /// that only has the name of one.
    public mutating func main(of app: String) -> Main? {
        guard let bundle = Bundle(at: app) else { return nil }
        let inGameLibrary = IntelPlace.all.contains { $0.role == .game && $0.folders.contains { app.hasPrefix(full($0) + "/") } }
        return main(of: bundle, role: bundle.isGame || inGameLibrary ? .game : .app)
    }

    private mutating func main(of bundle: Bundle, role: IntelItem.Role, owner: String? = nil) -> Main? {
        for program in bundle.programs {
            guard let header = header(at: program) else { continue }
            let facts = IntelRules.Facts(
                role: role, code: header.code, isProgram: header.isProgram, prefersIntel: bundle.prefersIntel,
                hasAppleSiliconTwin: header.code == .intelOnly && role == .part && hasAppleSiliconTwin(program, in: owner)
            )
            return Main(app: bundle.path, version: bundle.version, code: header.code,
                        item: item(facts, path: bundle.path, name: bundle.name, owner: owner, version: bundle.version, program: program))
        }
        return nil
    }

    /// The programs inside an app, in the folders where Apple's rules put
    /// them. Those of an app that is itself for Intel only are left out:
    /// they stop with it.
    public mutating func parts(of main: Main) -> [IntelItem] {
        guard main.code != .intelOnly, main.code != .legacy else { return [] }
        return parts(in: main.app, owner: main.app, depth: 1)
    }

    private static let partFolders = ["MacOS", "Helpers", "XPCServices", "PlugIns", "Applications", "Library/LoginItems",
                                      "Library/LaunchServices", "Library/SystemExtensions"]
    private static let partBundles: Set<String> = ["app", "xpc", "appex", "systemextension"]

    private mutating func parts(in bundle: String, owner: String, depth: Int) -> [IntelItem] {
        func list(_ folder: String) -> [String] { names(in: folder).map { folder + "/" + $0 } }
        var paths = Self.partFolders.flatMap { list(bundle + "/Contents/" + $0) }
        for path in list(bundle + "/Contents/Frameworks") {
            // Electron's helper apps lie beside the frameworks.
            if Self.partBundles.contains((path as NSString).pathExtension) { paths.append(path) }
            guard path.hasSuffix(".framework") else { continue }
            // "Current" is a link to one of the others.
            for version in list(path + "/Versions") where kind(of: version) == .folder {
                paths += ["Helpers", "XPCServices"].flatMap { list(version + "/" + $0) }
            }
        }
        // The bundle's own program was looked at first.
        let own = Bundle(at: bundle)?.programs ?? []
        return paths.filter { !own.contains($0) }.flatMap { part(at: $0, owner: owner, depth: depth) }
    }

    private mutating func part(at path: String, owner: String, depth: Int) -> [IntelItem] {
        switch kind(of: path) {
        case .folder:
            guard Self.partBundles.contains((path as NSString).pathExtension), let bundle = Bundle(at: path) else { return [] }
            guard let main = main(of: bundle, role: .part, owner: owner) else { return [] }
            guard main.code != .intelOnly, main.code != .legacy, depth > 0 else { return [main.item].compactMap { $0 } }
            return [main.item].compactMap { $0 } + parts(in: path, owner: owner, depth: depth - 1)
        case .program:
            return [program(at: path, role: .part, owner: owner)].compactMap { $0 }
        case .other, nil:
            return []
        }
    }

    /// What a look at every file inside an app found, kept between scans.
    public struct Inside: Codable, Equatable, Sendable {
        public let items: [IntelItem]
        /// False when the app has more files than are looked at.
        public let isComplete: Bool
    }

    /// Every file that may run and every library inside an app: all that
    /// `parts(of:)` finds, and what lies in folders of the maker's own. Nil
    /// when cancelled.
    public mutating func inside(_ main: Main, limit: Int = 200_000, isCancelled: () -> Bool = { false }) -> Inside? {
        guard main.code != .intelOnly, main.code != .legacy else { return Inside(items: [], isComplete: true) }
        var listing = FolderListing()
        defer { listing.close() }
        let appName = ((main.app as NSString).lastPathComponent as NSString).deletingPathExtension
        var items: [IntelItem] = [], engines: [IntelItem] = [], libraries = 0
        // Programs of bundles, looked at with their bundle.
        var known = Set(Bundle(at: main.app)?.programs ?? [])
        var folders = [main.app], seen = 0
        while let folder = folders.popLast() {
            guard seen < limit else { break }
            if isCancelled() { return nil }
            listing.read(folder)
            seen += listing.count
            for name in listing.folders where name != "_CodeSignature" && !name.hasSuffix(".lproj") {
                let path = folder + "/" + name
                if Self.partBundles.contains((name as NSString).pathExtension), let bundle = Bundle(at: path),
                   let part = self.main(of: bundle, role: .part, owner: main.app) {
                    known.formUnion(bundle.programs)
                    if let item = part.item { items.append(item) }
                    guard part.code != .intelOnly, part.code != .legacy else { continue }
                }
                folders.append(path)
            }
            for (index, name) in listing.code.enumerated() {
                if index % 256 == 255, isCancelled() { return nil }
                let path = folder + "/" + name
                guard !known.contains(path), let header = header(at: path) else { continue }
                if header.code == .intelOnly, !header.isProgram {
                    libraries += 1
                } else if IntelPlace.enginePrograms.contains(name) {
                    if let item = program(at: path, header: header, role: .engine, name: "Wine (\(appName))", owner: main.app) { engines.append(item) }
                } else if let item = program(at: path, header: header, role: .part, owner: main.app) {
                    items.append(item)
                }
            }
        }

        // An engine comes with tools and libraries of its own.
        engines = Self.onePerEngine(engines.sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) })
        let own = engines.map(Self.folder(ofEngine:))
        items = engines + items.filter { item in !own.contains(where: item.path.hasPrefix) }
        // Where a part runs as Intel, the libraries for Intel are likely its.
        if libraries > 0, !items.contains(where: { $0.reason == .intelOnly }) {
            items += [item(.init(role: .libraries, code: .intelOnly), path: main.app, name: appName,
                           owner: main.app, program: main.app)].compactMap { $0 }
            items[items.count - 1].count = libraries
        }
        return Inside(items: items.sorted { $0.path < $1.path }, isComplete: folders.isEmpty)
    }

    /// A runtime for Intel with the number of binary modules added to it,
    /// each of which needs a new copy along with it.
    public mutating func countingModules(of runtime: IntelItem, isCancelled: () -> Bool = { false }) -> IntelItem {
        var listing = FolderListing()
        defer { listing.close() }
        var folders = [runtime.path], seen = 0, modules = 0
        while let folder = folders.popLast(), seen < 200_000, !isCancelled() {
            listing.read(folder)
            seen += listing.count
            folders += listing.folders.map { folder + "/" + $0 }
            for name in listing.code where ["so", "node"].contains((name as NSString).pathExtension) {
                if header(at: folder + "/" + name)?.code == .intelOnly { modules += 1 }
            }
        }
        var runtime = runtime
        runtime.count = modules
        return runtime
    }

    /// Changes when an app is replaced, or its program or Info.plist
    /// written anew: then what was kept of its inside is out of date. A file
    /// changed deeper inside is seen only by a new look.
    public static func stamp(of app: String) -> String? {
        guard let bundle = Bundle(at: app) else { return nil }
        func times(_ path: String) -> [Int]? {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            return [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, Int(info.st_size)]
        }
        var info = stat()
        guard stat(app, &info) == 0, let program = bundle.programs.lazy.compactMap(times).first,
              let plist = times(app + "/Contents/Info.plist")
        else { return nil }
        // The first number goes up when the scan learns to see more.
        let fields = [1, Int(info.st_ino), info.st_birthtimespec.tv_sec, info.st_birthtimespec.tv_nsec] + plist + program
        return fields.map(String.init).joined(separator: ".")
    }

    /// Still what it was when it was found: not updated since, not gone,
    /// and no link in its place.
    public static func isAsFound(_ item: IntelItem) -> Bool {
        var info = stat()
        guard lstat(item.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return false }
        for program in Bundle(at: item.path)?.programs ?? [item.path] where stat(program, &info) == 0 {
            return item.modified == Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
        }
        return false
    }

    /// Whether the same file with code for Apple silicon lies beside this
    /// one, under a name or in a folder that names the chip: `x86_64/tool`
    /// and `arm64/tool`, `tool-x64` and `tool`.
    private mutating func hasAppleSiliconTwin(_ path: String, in owner: String?) -> Bool {
        guard let owner, path.hasPrefix(owner + "/") else { return false }
        let parts = path.dropFirst(owner.count + 1).split(separator: "/").map(String.init)
        for (index, name) in parts.enumerated() {
            guard let plain = IntelRules.withoutIntelWord(name) else { continue }
            let folder = ([owner] + parts[..<index]).joined(separator: "/")
            for other in names(in: folder) where other != name && IntelRules.withoutChipWords(other) == plain {
                let twin = ([folder, other] + parts[(index + 1)...]).joined(separator: "/")
                if let code = header(at: twin)?.code, code == .appleSilicon || code == .universal { return true }
            }
        }
        return false
    }

    // MARK: Everything else

    /// What lies outside of `apps`, whose insides `parts(of:)` looks at.
    public mutating func places(apps: Set<String>, isCancelled: () -> Bool = { false }) -> [IntelItem] {
        var found: [IntelItem] = []
        let uses = printerUses()
        for place in IntelPlace.all {
            for folder in place.folders {
                if isCancelled() { return [] }
                found += look(in: place, folder: full(folder), apps: apps, printers: uses)
            }
        }
        found += engines()
        found += launchItems(apps: apps)
        if isCancelled() { return [] }
        found += tools(apps: apps)
        found += runtimes()
        if let homebrew = intelHomebrew() { found.append(homebrew) }

        // A helper of a background item is found in its folder and by its job.
        var seen: Set<String> = []
        return found.filter { seen.insert($0.path).inserted }
    }

    private mutating func look(in place: IntelPlace, folder: String, apps: Set<String>, printers: [PrinterUse]) -> [IntelItem] {
        var found: [IntelItem] = []
        for path in entries(of: folder, bundles: place.bundles, depth: place.depth) {
            guard !apps.contains(path) else { continue }
            let start = found.count
            if place.bundles.contains((path as NSString).pathExtension) {
                guard let bundle = Bundle(at: path), let main = main(of: bundle, role: place.role) else { continue }
                if let item = main.item { found.append(item) }
                if path.hasSuffix(".app") { found += parts(of: main) }
            } else if place.takesFiles, let item = program(at: path, role: place.role) {
                found.append(item)
            }
            guard place.role == .printer, found.count > start else { continue }
            found[start].printers = printers.filter { $0.uses(path) }.map(\.printer)
        }
        return found
    }

    private mutating func engines() -> [IntelItem] {
        var found: [IntelItem] = []
        for engine in IntelPlace.engines {
            let programs = entries(of: full(engine.folder), bundles: [], depth: IntelPlace.engineDepth).filter {
                IntelPlace.enginePrograms.contains(($0 as NSString).lastPathComponent)
            }
            found += Self.onePerEngine(programs.compactMap { program(at: $0, role: .engine, name: "Wine (\(engine.app))") })
        }
        return found
    }

    /// The first program of each engine stands for the others, which lie
    /// beside it in `bin` or below `lib` next to that.
    private static func onePerEngine(_ programs: [IntelItem]) -> [IntelItem] {
        programs.reduce(into: []) { engines, program in
            if !engines.contains(where: { program.path.hasPrefix(folder(ofEngine: $0)) }) { engines.append(program) }
        }
    }

    private static func folder(ofEngine program: IntelItem) -> String {
        ((program.path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent + "/"
    }

    private mutating func launchItems(apps: Set<String>) -> [IntelItem] {
        var found: [IntelItem] = []
        for (folder, scope) in IntelPlace.launchd {
            for name in names(in: full(folder)) where name.hasSuffix(".plist") {
                let path = full(folder) + "/" + name
                guard let plist = NSDictionary(contentsOfFile: path) as? [String: Any],
                      let job = LaunchItem(plist: plist, path: path, scope: scope), !LaunchItems.isApple(job.label),
                      let named = job.programPath, named.hasPrefix("/"), let program = Self.resolved(named), !isSystem(program),
                      !isCovered(program, by: apps)
                else { continue }
                found += [self.program(at: program, role: .backgroundItem, name: job.label)
                    ?? script(at: program, role: .backgroundItem, name: job.label)].compactMap { $0 }
            }
        }
        return found
    }

    /// A script is as much for Intel as the program its first line names.
    private mutating func script(at path: String, role: IntelItem.Role, name: String) -> IntelItem? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: 256), start.starts(with: Data("#!".utf8)),
              let line = String(decoding: start.dropFirst(2), as: UTF8.self).split(whereSeparator: \.isNewline).first,
              let interpreter = line.split(separator: " ").first.map(String.init), interpreter.hasPrefix("/"), !isSystem(interpreter),
              let header = header(at: interpreter)
        else { return nil }
        return item(.init(role: role, code: header.code, isProgram: header.isProgram), path: path, name: name, program: path)
    }

    private mutating func tools(apps: Set<String>) -> [IntelItem] {
        var found: [IntelItem] = []
        var seen: Set<String> = []
        for folder in IntelPlace.toolFolders.map(full) {
            for name in names(in: folder) {
                guard let path = Self.resolved(folder + "/" + name), seen.insert(path).inserted, !isSystem(path), !isCovered(path, by: apps),
                      !path.hasPrefix(full(IntelPlace.intelHomebrew) + "/"), let item = program(at: path, role: .tool, name: name)
                else { continue }
                found.append(item)
            }
        }
        return found
    }

    private mutating func runtimes() -> [IntelItem] {
        var found: [IntelItem] = []
        for (name, folders, program) in IntelPlace.runtimes {
            for folder in folders {
                let each = folder.hasSuffix("/*") ? names(in: full(String(folder.dropLast(2)))).map { full(String(folder.dropLast(1))) + $0 }
                    : [full(folder)]
                for path in each {
                    guard let header = header(at: path + "/" + program) else { continue }
                    let version = ((path as NSString).lastPathComponent as NSString)
                    let label = version.pathExtension == "jdk" ? version.deletingPathExtension : version as String
                    found += [item(.init(role: .runtime, code: header.code, isProgram: header.isProgram), path: path,
                                   name: "\(name) (\(label))", program: path + "/" + program)].compactMap { $0 }
                }
            }
        }
        return found
    }

    /// One line for a Homebrew that installs for Intel, with how many of its
    /// packages have code only for it.
    private mutating func intelHomebrew() -> IntelItem? {
        let cellar = full(IntelPlace.intelHomebrew)
        var packages = 0
        for package in names(in: cellar) {
            if isForIntel(package: cellar + "/" + package) { packages += 1 }
        }
        guard packages > 0 else { return nil }
        return IntelItem(path: cellar, name: "Homebrew", role: .runtime, certainty: .stops, reason: .intelOnly, count: packages)
    }

    private mutating func isForIntel(package: String) -> Bool {
        for version in names(in: package) {
            for folder in ["bin", "sbin", "lib"] {
                let path = "\(package)/\(version)/\(folder)"
                for name in names(in: path) where header(at: path + "/" + name)?.code == .intelOnly { return true }
            }
        }
        return false
    }

    // MARK: Installers

    /// The installer packages at the top of Downloads and the Desktop that
    /// say they are for Intel, and the folders that couldn't be listed:
    /// macOS asks the user before an app may.
    public func installers() -> (items: [IntelItem], unread: [String]) {
        var found: [IntelItem] = [], unread: [String] = []
        for folder in [home + "/Downloads", home + "/Desktop"] {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
                if FileManager.default.fileExists(atPath: folder) { unread.append(folder) }
                continue
            }
            for name in names.sorted() where ["pkg", "mpkg"].contains((name as NSString).pathExtension.lowercased()) {
                let path = folder + "/" + name
                guard let chips = InstallerPackage.hostArchitectures(at: path), chips.contains("x86_64"), !chips.contains("arm64") else { continue }
                found += [item(.init(role: .installer, code: .intelOnly), path: path, name: name, program: path)].compactMap { $0 }
            }
        }
        return (found, unread)
    }

    // MARK: Rosetta

    /// `items` with what macOS wrote down of each running through Rosetta,
    /// and with what ran that way and isn't among them.
    public mutating func adding(_ history: RosettaHistory, to items: [IntelItem]) -> [IntelItem] {
        var items = items
        for entry in history.entries where !isSystem(entry.path) {
            if let index = Self.holder(of: entry.path, in: items) {
                items[index].add(entry)
            } else if IntelRules.isTemporary(withoutRoot(entry.path)) {
                // Unpacked to run and gone since, so only its starter can be
                // named. Any other program that is gone was replaced or removed.
                guard entry.isIntelOnly, let app = LaunchItems.appBundle(containing: entry.starter), let bundle = Bundle(at: app) else { continue }
                if let index = items.firstIndex(where: { $0.path == app && $0.role != .libraries }) {
                    items[index].add(entry)
                    continue
                }
                guard let starter = item(.init(role: .starter, code: .intelOnly), path: app, name: bundle.name, version: bundle.version,
                                         program: entry.starter)
                else { continue }
                items.append(starter)
                items[items.count - 1].add(entry)
            } else if var found = unlisted(entry.path) {
                found.add(entry)
                items.append(found)
            }
        }
        return items
    }

    /// `items` with the programs that Rosetta runs now and that aren't
    /// among them, and which of them all run, by `IntelItem.id`.
    public mutating func adding(running paths: Set<String>, to items: [IntelItem]) -> (items: [IntelItem], running: Set<IntelItem.ID>) {
        var items = items, running: Set<IntelItem.ID> = []
        for path in paths.sorted() where !isSystem(path) {
            if let index = Self.holder(of: path, in: items) {
                running.insert(items[index].id)
            } else if !IntelRules.isTemporary(withoutRoot(path)), let found = unlisted(path) {
                items.append(found)
                running.insert(found.id)
            }
        }
        return (items, running)
    }

    /// The innermost item that holds a program.
    private static func holder(of program: String, in items: [IntelItem]) -> Int? {
        items.indices.filter {
            ![.libraries, .starter].contains(items[$0].role) && (program == items[$0].path || program.hasPrefix(items[$0].path + "/"))
        }.max { items[$0].path.count < items[$1].path.count }
    }

    /// A program for Intel in a folder the scan doesn't look in.
    private mutating func unlisted(_ path: String) -> IntelItem? {
        guard !IntelRules.asksFirst(path, home: home), !path.contains("/.Trash/") else { return nil }
        let app = LaunchItems.appBundle(containing: path)
        return program(at: path, role: app == nil ? .tool : .part, owner: app)
    }

    // MARK: Printers

    /// What the description of a printer set up on this Mac names: the
    /// filters it prints through, its panes in the print dialog, its app.
    struct PrinterUse {
        let printer: String
        let paths: [String]

        init(printer: String, description: String) {
            self.printer = printer
            paths = description.split(whereSeparator: \.isNewline).compactMap { line in
                guard ["*cupsFilter", "*APDialogExtension", "*APPrinterUtilityPath"].contains(where: line.hasPrefix),
                      let value = line.split(separator: "\"").dropFirst().first
                else { return nil }
                // "application/vnd.cups-raster 0 /Library/Printers/…": the
                // path comes last and may have spaces.
                if value.hasPrefix("/") { return String(value) }
                return value.range(of: " /").map { String(value[value.index(after: $0.lowerBound)...]) }
            }
        }

        func uses(_ path: String) -> Bool { paths.contains { $0 == path || $0.hasPrefix(path + "/") } }
    }

    private func printerUses() -> [PrinterUse] {
        let folder = full("/etc/cups/ppd")
        return names(in: folder).filter { $0.hasSuffix(".ppd") }.compactMap { name in
            FileManager.default.contents(atPath: folder + "/" + name).map {
                PrinterUse(printer: (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " "),
                           description: String(decoding: $0, as: UTF8.self))
            }
        }
    }

    // MARK: Files

    private mutating func header(at path: String) -> MachOHeader? {
        MachOHeader.read(at: path) { bytes in
            tally.files += 1
            tally.mostBytesOfAFile = max(tally.mostBytesOfAFile, bytes)
        }
    }

    /// The item for a file of code that isn't in a bundle; nil for a library.
    private mutating func program(at path: String, role: IntelItem.Role, name: String? = nil, owner: String? = nil) -> IntelItem? {
        header(at: path).flatMap { program(at: path, header: $0, role: role, name: name, owner: owner) }
    }

    private mutating func program(at path: String, header: MachOHeader, role: IntelItem.Role, name: String? = nil,
                                  owner: String? = nil) -> IntelItem? {
        // A file for older chips doesn't say what it is without another read.
        guard header.isProgram || header.code == .legacy || role == .printer && header.isLoadable else { return nil }
        let twin = header.code == .intelOnly && role == .part && hasAppleSiliconTwin(path, in: owner)
        return item(.init(role: role, code: header.code, isProgram: header.isProgram, hasAppleSiliconTwin: twin), path: path,
                    name: name ?? (path as NSString).lastPathComponent, owner: owner, program: path)
    }

    private func item(_ facts: IntelRules.Facts, path: String, name: String, owner: String? = nil, version: String? = nil,
                      program: String) -> IntelItem? {
        guard let verdict = IntelRules.verdict(facts) else { return nil }
        var info = stat()
        let modified = stat(program, &info) == 0 ? Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)) : nil
        return IntelItem(path: path, name: name, role: facts.role, certainty: verdict.certainty, reason: verdict.reason, owner: owner,
                         version: version, modified: modified)
    }

    private func full(_ folder: String) -> String { folder.hasPrefix("~") ? home + folder.dropFirst() : root + folder }

    private func isSystem(_ path: String) -> Bool { IntelRules.isSystem(withoutRoot(path)) }

    private func withoutRoot(_ path: String) -> String { path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path }

    private func isCovered(_ path: String, by apps: Set<String>) -> Bool {
        LaunchItems.appBundle(containing: path).map(apps.contains) ?? false
    }

    /// The bundles and executable files below a folder, nearest first. Links
    /// aren't followed.
    private func entries(of folder: String, bundles: Set<String>, depth: Int) -> [String] {
        var found: [String] = []
        var folders = [folder]
        var seen = 0
        for level in 0...depth {
            var next: [String] = []
            for folder in folders {
                for name in names(in: folder) {
                    seen += 1
                    guard seen <= IntelPlace.mostEntries else { return found }
                    let path = folder + "/" + name
                    switch kind(of: path) {
                    case .folder where bundles.contains((name as NSString).pathExtension), .program: found.append(path)
                    case .folder where level < depth: next.append(path)
                    case .folder, .other, nil: break
                    }
                }
            }
            folders = next
        }
        return found
    }

    private enum Kind { case folder, program, other }

    private func kind(of path: String) -> Kind? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return switch info.st_mode & S_IFMT {
        case S_IFDIR: .folder
        case S_IFREG where info.st_mode & 0o111 != 0: .program
        default: .other
        }
    }

    private func names(in folder: String) -> [String] { Self.names(in: folder) }

    private static func names(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// What the scan needs of a bundle, read from its Info.plist directly:
    /// Foundation's `Bundle` keeps what it read until CleanAway quits.
    private struct Bundle {
        let path: String
        let version: String?
        let isGame: Bool
        let prefersIntel: Bool
        /// Where its program may be: OpenFX plug-ins may keep theirs for
        /// Intel in a folder of its own.
        let programs: [String]

        var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

        init?(at path: String) {
            guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any],
                  let program = info["CFBundleExecutable"] as? String, !program.isEmpty
            else { return nil }
            self.path = path
            version = info["CFBundleShortVersionString"] as? String
            isGame = (info["LSApplicationCategoryType"] as? String)?.contains("games") == true
            let order = info["LSArchitecturePriority"] as? [String] ?? []
            prefersIntel = order.firstIndex(of: "x86_64").map { $0 < order.firstIndex(of: "arm64") ?? .max } ?? false
            programs = ["MacOS", "MacOS-x86-64"].map { path + "/Contents/" + $0 + "/" + program }
        }
    }
}

private extension IntelItem {
    mutating func add(_ entry: RosettaHistory.Entry) {
        use = Use(launches: (use?.launches ?? 0) + entry.launches, last: [use?.last, entry.last].compactMap { $0 }.max())
    }
}
