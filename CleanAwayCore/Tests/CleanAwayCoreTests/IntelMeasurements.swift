import Foundation
import Testing
@testable import CleanAwayCore

/// Measurements for the Mac at hand, run by name before a release:
///   CLEANAWAY_MEASURE=1 swift test -c release -Xswiftc -enable-testing --filter IntelMeasurements
/// Machines differ too much for them to be part of every test run.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CLEANAWAY_MEASURE"] != nil))
struct IntelMeasurements {
    /// The apps in the two Applications folders and one folder down.
    private func apps() -> [String] {
        func list(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 }
        }
        let entries: [String] = list("/Applications") + list(NSHomeDirectory() + "/Applications")
        let folders = entries.filter { !$0.hasSuffix(".app") }
        return (entries + folders.flatMap(list)).filter { $0.hasSuffix(".app") }
    }

    /// Every file of code in the folders of tools and in the apps gets the
    /// same answer as from Apple's `lipo`.
    @Test func agreesWithLipo() throws {
        var files = ["/usr/bin", "/bin", "/usr/sbin", "/usr/libexec", "/opt/homebrew/bin"].flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 }
        }
        for app in apps() {
            for folder in ["/Contents/MacOS", "/Contents/Frameworks", "/Contents/Helpers"] {
                guard let walk = FileManager.default.enumerator(atPath: app + folder) else { continue }
                while let name = walk.nextObject() as? String, walk.level < 6 { files.append(app + folder + "/" + name) }
            }
        }
        files = files.filter { path in
            var info = stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && access(path, R_OK) == 0
        }
        // Code first, and others to a total of 4,000: most files aren't code.
        let code = files.filter { MachOHeader.read(at: $0) != nil }
        let compared = Array(code.prefix(3000)) + files.filter { MachOHeader.read(at: $0) == nil }.prefix(1000)

        let results = Results()
        DispatchQueue.concurrentPerform(iterations: compared.count) { index in
            let lipo = Self.lipo(compared[index])
            let expected: MachOHeader.Code? = lipo.map { chips in
                let intel = chips.contains { $0.hasPrefix("x86_64") }, arm = chips.contains { $0.hasPrefix("arm64") && !$0.hasPrefix("arm64_32") }
                return intel && arm ? .universal : intel ? .intelOnly : arm ? .appleSilicon
                    : chips.allSatisfy { ["i386", "ppc", "ppc7400", "ppc64"].contains($0) } ? .legacy : .other
            }
            results.add(expected, agrees: MachOHeader.read(at: compared[index])?.code == expected)
        }
        print("lipo: \(compared.count) files, \(results.summary)")
        #expect(results.differences == 0)
        #expect(compared.count >= 2000)
    }

    /// 300 made-up apps with ten programs each, and 600 plug-ins.
    @Test func scansManyAppsInASecond() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let intel = MachO.thin(MachO.intel), arm = MachO.thin(MachO.arm)
        let apps = try (0..<300).map { index in
            let app = try mac.bundle(mac.root + "/Applications/App \(index).app", index % 10 == 0 ? intel : arm)
            for helper in 0..<6 { try mac.file(app + "/Contents/Helpers/helper-\(helper)", helper == 0 && index % 7 == 0 ? intel : arm) }
            try mac.bundle(app + "/Contents/XPCServices/Work.xpc", arm)
            try mac.bundle(app + "/Contents/Library/LoginItems/Login.app", arm)
            try mac.bundle(app + "/Contents/PlugIns/Share.appex", arm)
            try mac.file(app + "/Contents/Frameworks/Kit.framework/Versions/A/Helpers/kit-helper", arm)
            return app
        }
        for index in 0..<600 {
            try mac.bundle(mac.root + "/Library/Audio/Plug-Ins/VST3/Maker \(index % 40)/Effect \(index).vst3",
                           MachO.thin(index % 3 == 0 ? MachO.intel : MachO.arm, MachO.loadable))
        }

        var scan = mac.scan
        var mains: [IntelScan.Main] = [], parts: [IntelItem] = [], places: [IntelItem] = []
        let clock = ContinuousClock()
        let first = clock.measure { mains = apps.compactMap { scan.main(of: $0) } }
        let rest = clock.measure {
            parts = mains.flatMap { scan.parts(of: $0) }
            places = scan.places(apps: Set(apps))
        }
        print("300 apps and 600 plug-ins: programs \(first), the rest \(rest), \(scan.tally)")
        // Every seventh app has a helper for Intel; every seventieth is for
        // Intel itself and stands for its parts.
        #expect(mains.compactMap(\.item).count == 30 && parts.count == 38 && places.count == 200)
        #expect(first < .milliseconds(100))
        #expect(rest < .seconds(1))
        #expect(scan.tally.mostBytesOfAFile <= 1024)
    }

    /// Prints numbers only.
    @Test func looksAtThisMac() throws {
        let apps = apps()
        var scan = IntelScan()
        var mains: [IntelScan.Main] = [], found: [IntelItem] = []
        let clock = ContinuousClock()
        let first = clock.measure {
            mains = apps.compactMap { scan.main(of: $0) }
            found = mains.compactMap(\.item) + scan.places(apps: Set(apps)) + mains.flatMap { scan.parts(of: $0) }
        }
        let insides = Insides()
        let thorough = clock.measure { insides.look(into: mains, scan: IntelScan()) }
        let known = Set(found.map(\.id))
        found += insides.items.filter { !known.contains($0.id) }

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPLegacySoftwareDataType", "-json"]
        process.standardOutput = pipe
        try process.run()
        let history = RosettaHistory(json: pipe.fileHandleForReading.readDataToEndOfFile())
        process.waitUntilExit()
        found = scan.adding(history, to: found)

        let counts = Dictionary(grouping: found) { "\($0.certainty)/\($0.role)/\($0.reason)" }.mapValues(\.count).sorted { $0.key < $1.key }
        print("this Mac: \(apps.count) apps, first look \(first), inside \(thorough), \(history.entries.count) in the history")
        for (kind, count) in counts { print("this Mac:   \(kind) \(count)") }
        #expect(first < .seconds(1))
    }

    /// Made-up apps of 3,000 files each: how long a look at every file
    /// takes, how much memory, how soon it stops, and how soon the page is
    /// there again with what was kept. 100 apps, or `CLEANAWAY_MEASURE_APPS`.
    @Test func looksInsideManyApps() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let count = ProcessInfo.processInfo.environment["CLEANAWAY_MEASURE_APPS"].flatMap(Int.init) ?? 100
        let intel = MachO.thin(MachO.intel), arm = MachO.thin(MachO.arm)
        let model = try mac.bundle(mac.root + "/Model.app", arm, info: ["CFBundleExecutable": "Model"])
        for folder in 0..<60 {
            for file in 0..<50 {
                let name = model + "/Contents/Resources/\(folder)/file-\(file)"
                if file == 0 { try mac.file(name, folder == 0 ? intel : arm) } else { try mac.file(name + ".txt", Data(count: 40), isExecutable: false) }
            }
        }
        try FileManager.default.createDirectory(atPath: mac.root + "/Applications", withIntermediateDirectories: true)
        let apps = (0..<count).map { mac.root + "/Applications/App \($0).app" }
        for app in apps { try #require(clonefile(model, app, 0) == 0) }
        var scan = mac.scan
        let mains = apps.compactMap { scan.main(of: $0) }

        let clock = ContinuousClock(), before = Self.peakMegabytes()
        let entries = count * 3066, insides = Insides()
        let time = clock.measure { insides.look(into: mains, scan: mac.scan) }
        let memory = Self.peakMegabytes() - before
        #expect(insides.items.count == count)

        let stopping = Insides()
        let late = DispatchTime.now() + .milliseconds(100)
        let whole = clock.measure { stopping.look(into: mains, scan: mac.scan) { DispatchTime.now() > late } }

        let store = IntelStore(dbQueue: try AppDatabase(path: mac.folder + "/sample.db").dbQueue)
        let kept = insides.found.mapValues { IntelStore.Kept(stamp: "", inside: $0) }
        let stamped = Dictionary(uniqueKeysWithValues: kept.compactMap { path, kept in
            IntelScan.stamp(of: path).map { (path, IntelStore.Kept(stamp: $0, inside: kept.inside)) }
        })
        try store.setInsides(stamped, apps: Set(apps), at: Date())
        var again = 0
        let reopening = try clock.measure {
            let known = try store.insides()
            var scan = mac.scan
            for app in apps where scan.main(of: app) != nil && known[app]?.stamp == IntelScan.stamp(of: app) { again += 1 }
            _ = scan.places(apps: Set(apps))
        }
        print("inside \(count) apps: \(entries) entries in \(time), \(time / entries) each, \(memory) MB more; stopped after \(whole); again \(reopening)")
        #expect(again == count)
        #expect(time / entries < .microseconds(40))
        #expect(memory <= 50)
        #expect(whole < .milliseconds(200))
        #expect(reopening < .milliseconds(300))
    }

    private static func peakMegabytes() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss / 1_048_576
    }

    /// Four apps at a time, as the page does.
    private final class Insides: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var found: [String: IntelScan.Inside] = [:]
        private var next = 0
        var items: [IntelItem] { found.values.flatMap(\.items) }

        func look(into mains: [IntelScan.Main], scan: IntelScan, isCancelled: @escaping @Sendable () -> Bool = { false }) {
            DispatchQueue.concurrentPerform(iterations: 4) { _ in
                var scan = scan
                while let main = lock.withLock({ () -> IntelScan.Main? in
                    defer { next += 1 }
                    return next < mains.count ? mains[next] : nil
                }), let inside = scan.inside(main, isCancelled: isCancelled) {
                    lock.withLock { found[main.app] = inside }
                }
            }
        }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        private(set) var differences = 0
        var summary: String { counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ", different \(differences)" }

        func add(_ code: MachOHeader.Code?, agrees: Bool) {
            lock.withLock {
                counts[code?.rawValue ?? "no code", default: 0] += 1
                if !agrees { differences += 1 }
            }
        }
    }

    /// Nil for a file that isn't code.
    private static func lipo(_ path: String) -> [String]? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        process.arguments = ["-archs", path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
