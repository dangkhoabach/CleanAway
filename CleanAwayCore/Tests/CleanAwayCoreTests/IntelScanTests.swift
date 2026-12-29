import Foundation
import Testing
@testable import CleanAwayCore

/// A made-up Mac in a temporary folder: every "program" is a header of 32 to
/// 112 bytes and nothing more.
struct SampleMac {
    let folder: String
    var home: String { folder + "/Users/sam" }
    var root: String { folder + "/disk" }

    init() throws {
        let made = NSTemporaryDirectory() + "SampleMac-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true)
        // The scan resolves links to the real path, and the temporary
        // folder is behind one.
        let real = try #require(realpath(made, nil))
        defer { free(real) }
        folder = String(cString: real)
    }

    func remove() { try? FileManager.default.removeItem(atPath: folder) }

    var scan: IntelScan { IntelScan(home: home, root: root) }

    @discardableResult
    func file(_ path: String, _ data: Data, isExecutable: Bool = true) throws -> String {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path))
        chmod(path, isExecutable ? 0o755 : 0o644)
        return path
    }

    @discardableResult
    func bundle(_ path: String, _ data: Data?, info: [String: Any] = [:]) throws -> String {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var plist: [String: Any] = ["CFBundleIdentifier": "com.example.sample", "CFBundleShortVersionString": "1.2"]
        if data != nil { plist["CFBundleExecutable"] = name }
        plist.merge(info) { $1 }
        try property(plist, at: path + "/Contents/Info.plist")
        if let data { try file(path + "/Contents/MacOS/" + name, data) }
        return path
    }

    func property(_ plist: [String: Any], at path: String) throws {
        try file(path, PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0), isExecutable: false)
    }

    func link(_ path: String, to target: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }

    /// The quick look at each app, the known folders in it, and everything
    /// outside of apps.
    func standard(_ apps: [String]) -> [IntelItem] {
        var scan = scan
        let mains = apps.compactMap { scan.main(of: $0) }
        return mains.compactMap(\.item) + mains.flatMap { scan.parts(of: $0) } + scan.places(apps: Set(apps))
    }

    /// The same with every file of each app, the installers kept and what
    /// macOS wrote down of Rosetta.
    func everything(_ apps: [String], history: RosettaHistory) -> [IntelItem] {
        var scan = scan
        let mains = apps.compactMap { scan.main(of: $0) }
        let items = mains.compactMap(\.item) + mains.flatMap { scan.inside($0)?.items ?? [] } + scan.places(apps: Set(apps)) + scan.installers().items
        return scan.adding(history, to: items)
    }
}

@Suite struct IntelScanTests {
    private let intel = MachO.thin(MachO.intel), arm = MachO.thin(MachO.arm)
    private let intelLoadable = MachO.thin(MachO.intel, MachO.loadable), armLoadable = MachO.thin(MachO.arm, MachO.loadable)
    private var universal: Data { MachO.fat([intel, arm]) }

    /// Everything there is to find, and everything easily taken for it, on
    /// one Mac: what is found is exactly the first.
    @Test func findsAllOfItAndNothingElse() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let apps = mac.root + "/Applications", library = mac.root + "/Library", home = mac.home
        var installed: [String] = []
        func app(_ name: String, _ data: Data, info: [String: Any] = [:]) throws -> String {
            installed.append(try mac.bundle(apps + "/" + name + ".app", data, info: info))
            return installed.last! + "/Contents"
        }

        // Apps
        _ = try mac.file(try app("Kitebird", intel) + "/Helpers/kite-helper", intel)
        _ = try app("Oakleaf", MachO.fat([MachO.thin(MachO.intel32), intel]))
        _ = try app("Papyrus", MachO.thin(MachO.powerPC, bigEndian: true))
        _ = try app("Lantern Run", intel, info: ["LSApplicationCategoryType": "public.app-category.action-games"])
        _ = try app("Quartz", universal, info: ["LSArchitecturePriority": ["x86_64", "arm64"]])
        _ = try app("Meadow", universal, info: ["LSArchitecturePriority": ["arm64", "x86_64"]])
        // An iPhone app, and a folder that only has the name of an app.
        try mac.file(apps + "/Pocket.app/Wrapper/Pocket.app/Pocket", intel)
        try mac.file(home + "/Library/HTTPStorages/com.example.app/data", Data("text".utf8))
        installed += [apps + "/Pocket.app", home + "/Library/HTTPStorages/com.example.app"]

        // Inside an app for Apple silicon
        let sketch = try app("Sketchbook", arm)
        try mac.file(sketch + "/Helpers/sketch-export", intel)
        try mac.bundle(sketch + "/XPCServices/Render.xpc", intel)
        let login = try mac.bundle(sketch + "/Library/LoginItems/Sketch Login.app", arm)
        try mac.file(login + "/Contents/MacOS/login-agent", intel)
        try mac.bundle(sketch + "/Frameworks/Sketch Helper.app", intel)
        let framework = sketch + "/Frameworks/Update.framework"
        try mac.bundle(framework + "/Versions/A/Helpers/Updater.app", intel)
        try mac.link(framework + "/Versions/Current", to: "A")
        // … and what doesn't count there: libraries, a picture that may be
        // run, a link round in a circle, one out of the app, a Java class.
        try mac.file(sketch + "/MacOS/libsketch.dylib", MachO.thin(MachO.intel, MachO.library))
        try mac.file(sketch + "/Helpers/photo.png", Data([0x89, 0x50, 0x4E, 0x47] + Array(repeating: 0, count: 40)))
        try mac.link(sketch + "/Helpers/around", to: "..")
        try mac.link(sketch + "/Helpers/outside", to: apps + "/Kitebird.app/Contents/MacOS/Kitebird")
        try mac.file(sketch + "/Helpers/Main.class", MachO.words([FAT_MAGIC, 52, 1, 1, 1], bigEndian: true))
        // One copy for each chip: the other one is used here.
        try mac.file(sketch + "/Helpers/tool-x86_64", intel)
        try mac.file(sketch + "/Helpers/tool-arm64", arm)
        try mac.file(sketch + "/Helpers/other-x64", intel)
        try mac.file(sketch + "/Helpers/other-arm64", MachO.thin(MachO.intel, MachO.library))

        // Plug-ins, one as its maker's folder has it, one with presets only
        try mac.bundle(library + "/Audio/Plug-Ins/Components/Tideline.component", intelLoadable)
        try mac.bundle(home + "/Library/Audio/Plug-Ins/VST3/Northwind/Reverb.vst3", intelLoadable)
        try mac.bundle(library + "/Audio/Plug-Ins/HAL/Loopline.driver", intelLoadable)
        try mac.bundle(home + "/Library/ColorPickers/Paper.colorPicker", intelLoadable)
        try mac.bundle(library + "/Input Methods/Glyph.app", intel)
        try mac.bundle(library + "/Audio/Plug-Ins/VST/Presets.vst", nil)
        try mac.bundle(library + "/Screen Savers/Snow.saver", MachO.fat([intelLoadable, armLoadable]))
        try mac.file(library + "/OFX/Plugins/Grain.ofx.bundle/Contents/MacOS-x86-64/Grain.ofx", intelLoadable)
        try mac.property(["CFBundleExecutable": "Grain.ofx"], at: library + "/OFX/Plugins/Grain.ofx.bundle/Contents/Info.plist")

        // Printers and scanners
        let filter = try mac.file(library + "/Printers/Northwind/Filter LX/rastertolx", intel)
        let pane = try mac.bundle(library + "/Printers/Northwind/PDEs/Tray.plugin", intelLoadable)
        try mac.file(library + "/Printers/Northwind/Filter LX/libcolor.dylib", MachO.thin(MachO.intel, MachO.library))
        try mac.file(mac.root + "/etc/cups/ppd/Studio_LX.ppd", Data("""
        *PPD-Adobe: "4.3"
        *cupsFilter: "application/vnd.cups-raster 0 \(filter)"
        *cupsFilter: "application/vnd.cups-command 0 commandtoepson"
        *APDialogExtension: "\(pane)"
        """.utf8), isExecutable: false)
        try mac.bundle(library + "/Image Capture/Devices/Northwind Scanner.app", intel)

        // Background items: a program, a script, one whose program is gone,
        // one of an app, one of macOS
        func job(_ label: String, _ program: String) throws {
            try mac.property(["Label": label, "ProgramArguments": [program]], at: library + "/LaunchAgents/\(label).plist")
        }
        let agent = try mac.file(library + "/Northwind/agent", intel)
        let interpreter = try mac.file(mac.root + "/opt/tools/ruby", intel)
        try job("com.example.agent", agent)
        try job("com.example.script", mac.file(library + "/Northwind/nightly.rb", Data("#!\(interpreter) -w\nputs 1\n".utf8)))
        try job("com.example.shell", mac.file(library + "/Northwind/run.sh", Data("#!/bin/sh\nexit 0\n".utf8)))
        try job("com.example.gone", library + "/Northwind/gone")
        try job("com.example.kitebird", apps + "/Kitebird.app/Contents/MacOS/Kitebird")
        let helper = try mac.file(library + "/PrivilegedHelperTools/com.example.helper", intel)
        try job("com.example.helper", helper)

        // Tools, some through links, and what runs others
        let bin = mac.root + "/usr/local/bin"
        try mac.link(bin + "/northwind", to: mac.file(mac.root + "/usr/local/northwind/bin/northwind", intel))
        try mac.link(bin + "/nw", to: mac.root + "/usr/local/northwind/bin/northwind")
        try mac.link(bin + "/true", to: mac.file(mac.root + "/usr/bin/true", intel))
        try mac.link(bin + "/kite", to: apps + "/Kitebird.app/Contents/MacOS/Kitebird")
        try mac.file(mac.root + "/opt/homebrew/bin/jq", arm)
        try mac.link(bin + "/tree", to: mac.file(mac.root + "/usr/local/Cellar/tree/2.1/bin/tree", intel))
        try mac.file(mac.root + "/usr/local/Cellar/zlib/1.3/lib/libz.dylib", MachO.thin(MachO.intel, MachO.library))
        try mac.file(mac.root + "/usr/local/Cellar/notes/1.0/bin/notes", Data("#!/bin/sh\n".utf8))
        try mac.file(library + "/Java/JavaVirtualMachines/oak-11.jdk/Contents/Home/bin/java", intel)
        try mac.file(library + "/Java/JavaVirtualMachines/oak-21.jdk/Contents/Home/bin/java", arm)

        // Deep inside apps, in folders of their makers' own
        let lark = try app("Lark", universal) + "/Resources"
        try mac.file(lark + "/engine/bin/lark-index", intel)
        try mac.file(lark + "/x86_64/pdftool", intel)
        try mac.file(lark + "/arm/pdftool", arm)
        try mac.file(lark + "/x86_64/libpdf.dylib", MachO.thin(MachO.intel, MachO.library))
        try mac.file(lark + "/en.lproj/notes", intel)
        let quill = try app("Quill", arm) + "/Resources"
        for name in ["one.node", "two.so", "three.dylib"] {
            try mac.file(quill + "/modules/" + name, MachO.thin(MachO.intel, MachO.library), isExecutable: false)
        }
        try mac.file(quill + "/modules/four.node", MachO.thin(MachO.arm, MachO.library))
        try mac.file(quill + "/modules/plain", intel, isExecutable: false)
        let cellar = try app("Cellar Door", arm) + "/SharedSupport/wine"
        for name in ["bin/wine64", "bin/wineserver", "bin/widl", "lib/wine/x86_64-unix/wine-preloader"] { try mac.file(cellar + "/" + name, intel) }
        try mac.file(cellar + "/lib/libwine.dylib", MachO.thin(MachO.intel, MachO.library))

        // Installers kept
        try mac.file(home + "/Downloads/Fieldkit Setup.pkg", SamplePackage.data(hostArchitectures: "x86_64"), isExecutable: false)
        try mac.file(home + "/Downloads/Both.pkg", SamplePackage.data(hostArchitectures: "x86_64,arm64"), isExecutable: false)
        try mac.file(home + "/Desktop/Silent.pkg", SamplePackage.data(hostArchitectures: nil), isExecutable: false)

        // What macOS wrote down: an app that unpacks code for Intel, a tool
        // the scan doesn't look for, and what says nothing
        let relay = try app("Relay", arm) + "/MacOS/Relay"
        let odd = try mac.file(library + "/Application Support/Odd/odd-tool", intel)
        let history = RosettaHistory(json: try SampleHistory.json([
            .init("/private/var/folders/zz/T/unpacked/run", 3, "2026-12-01T10:00:00Z", isIntelOnly: true, starter: relay),
            .init("/private/var/folders/zz/T/unpacked2/run", 2, "2026-12-05T10:00:00Z", isIntelOnly: true, starter: relay),
            .init("/private/var/folders/zz/T/other", 1, "2026-12-05T10:00:00Z", isIntelOnly: true, starter: apps + "/Removed.app/Contents/MacOS/Removed"),
            .init(odd, 7, "2026-11-01T10:00:00Z", isIntelOnly: true, starter: relay),
            .init(apps + "/Kitebird.app/Contents/MacOS/Kitebird", 20, "2026-12-14T10:00:00Z", isIntelOnly: true, starter: ""),
            .init(apps + "/Kitebird.app/Contents/Helpers/kite-helper", 1, "2026-10-14T10:00:00Z", isIntelOnly: true, starter: ""),
            // A version before for Intel, a universal tool of macOS, and one of an app
            .init(apps + "/Relay.app/Contents/MacOS/Relay Old", 9, "2026-08-01T10:00:00Z", isIntelOnly: true, starter: relay),
            .init("/usr/bin/true", 8, "2026-12-01T10:00:00Z", isIntelOnly: false, starter: relay),
            .init(apps + "/Meadow.app/Contents/MacOS/Meadow", 2, "2026-12-01T10:00:00Z", isIntelOnly: false, starter: ""),
        ]))

        // Games outside the Applications folder, Wine, kernel extensions
        try mac.bundle(home + "/Library/Application Support/Steam/steamapps/common/Harbor/Harbor.app", intel)
        let wine = home + "/Library/Application Support/heroic/tools/wine/Wine-9/Contents/Resources/wine/bin"
        for name in ["wine64", "wineserver"] { try mac.file(wine + "/" + name, intel) }
        try mac.bundle(library + "/Extensions/Old.kext", intelLoadable)
        try mac.bundle(library + "/Extensions/New.kext", MachO.fat([intelLoadable, armLoadable]))

        let found = mac.everything(installed, history: history)
        let expected: [String: IntelItem.Certainty] = [
            "Kitebird": .stops, "Oakleaf": .stops, "Papyrus": .noLongerOfUse, "Lantern Run": .mayKeepWorking, "Quartz": .check,
            "sketch-export": .stops, "Render": .stops, "login-agent": .stops, "Sketch Helper": .stops, "Updater": .stops,
            "tool-x86_64": .noLongerOfUse, "other-x64": .stops,
            "Tideline": .needsRosettaToLoad, "Reverb": .needsRosettaToLoad, "Loopline": .needsRosettaToLoad, "Paper": .needsRosettaToLoad,
            "Glyph": .stops, "Grain.ofx": .needsRosettaToLoad,
            "rastertolx": .stops, "Tray": .needsRosettaToLoad, "Northwind Scanner": .stops,
            "com.example.agent": .stops, "com.example.script": .stops, "com.example.helper": .stops,
            "northwind": .stops, "Homebrew": .stops, "Java (oak-11)": .stops,
            "Harbor": .mayKeepWorking, "Wine (Heroic)": .check, "Old": .noLongerOfUse,
            "lark-index": .stops, "pdftool": .noLongerOfUse, "Quill": .noLongerOfUse, "Wine (Cellar Door)": .check,
            "Fieldkit Setup.pkg": .check, "Relay": .check, "odd-tool": .stops,
        ]
        #expect(found.map(\.name).sorted() == expected.keys.sorted())
        for item in found { #expect(item.certainty == expected[item.name], "\(item.name)") }
        #expect(Set(found.map(\.id)).count == found.count)

        func item(_ name: String) throws -> IntelItem { try #require(found.first { $0.name == name }) }
        #expect(try item("rastertolx").printers == ["Studio LX"])
        #expect(try item("Tray").printers == ["Studio LX"])
        #expect(try item("Northwind Scanner").printers.isEmpty)
        #expect(try item("Homebrew").count == 2)
        #expect(try item("Quill").count == 3)
        #expect(try item("Quill").id != apps + "/Quill.app")
        #expect(try item("Kitebird").use == .init(launches: 21, last: Date("2026-12-14T10:00:00Z", strategy: .iso8601)))
        #expect(try item("Relay").use == .init(launches: 5, last: Date("2026-12-05T10:00:00Z", strategy: .iso8601)))
        #expect(try item("Oakleaf").use == nil)
        #expect(try item("Wine (Cellar Door)").path.hasSuffix("/bin/wine64"))

        // The first look finds nothing the thorough one doesn't.
        #expect(Set(mac.standard(installed).map(\.id)).isSubset(of: found.map(\.id)))
        #expect(try item("Updater").owner == apps + "/Sketchbook.app")
        #expect(try item("Updater").path.contains("/Versions/A/"))
        #expect(try item("Kitebird").owner == nil)
        #expect(try item("Kitebird").version == "1.2")
        #expect(try item("Harbor").role == .game)
        #expect(try item("Quartz").reason == .prefersIntel)
        #expect(try item("tool-x86_64").reason == .hasAppleSiliconTwin)
        #expect(try abs(#require(item("Kitebird").modified).timeIntervalSinceNow) < 600)
    }

    @Test func findsNothingOnAnEmptyMac() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        #expect(mac.standard([mac.root + "/Applications/Gone.app"]).isEmpty)
    }

    /// Folders and files for the look inside, and where it ends.
    @Test func looksInsideUntilToldOrTooMany() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let app = try mac.bundle(mac.root + "/Applications/Lark.app", arm)
        for index in 0..<40 { try mac.file(app + "/Contents/Resources/\(index)/tool-\(index)", intel) }
        var scan = mac.scan
        let looked = scan.main(of: app)
        let main = try #require(looked)
        let all = scan.inside(main), some = scan.inside(main, limit: 20), stopped = scan.inside(main, isCancelled: { true })
        #expect(all?.items.count == 40 && all?.isComplete == true)
        #expect(try #require(some).items.count < 40 && some?.isComplete == false)
        #expect(stopped == nil)
        // The app's own program, and each of the others, once.
        var fresh = mac.scan
        _ = fresh.inside(main)
        #expect(fresh.tally.files == 40)
    }

    @Test func marksWhatRunsNowAndListsWhatItDidNotKnow() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let apps = mac.root + "/Applications"
        let kite = try mac.bundle(apps + "/Kitebird.app", intel), lark = try mac.bundle(apps + "/Lark.app", arm)
        let odd = try mac.file(mac.root + "/Library/Application Support/Odd/odd-tool", intel)
        let universal = try mac.file(mac.root + "/Library/Application Support/Odd/both", universal)
        var scan = mac.scan
        let mains = [kite, lark].map { scan.main(of: $0) }
        #expect(mains.last??.version != nil && mains.first??.code == .intelOnly)
        let listed = mains.compactMap { $0?.item }
        let (items, running) = scan.adding(running: [
            kite + "/Contents/MacOS/Kitebird", lark + "/Contents/MacOS/Lark", odd, universal, "/usr/bin/true", mac.home + "/Documents/tool",
            "/private/var/folders/zz/T/run",
        ], to: listed)
        #expect(items.map(\.name) == ["Kitebird", "odd-tool"])
        #expect(running == [kite, odd])
    }

    @Test func countsTheModulesOfARuntime() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let oak = mac.home + "/.pyenv/versions/3.9.1"
        try mac.file(oak + "/bin/python3", intel)
        for name in ["a.so", "deeper/b.so"] { try mac.file(oak + "/lib/python3.9/" + name, intelLoadable, isExecutable: false) }
        try mac.file(oak + "/lib/python3.9/c.so", armLoadable)
        var scan = mac.scan
        let found = scan.places(apps: [])
        let counted = scan.countingModules(of: try #require(found.first))
        #expect(found.map(\.name) == ["Python (3.9.1)"] && counted.count == 2)
    }

    /// Replaced, or written over in place; not a file changed deep inside.
    @Test func theStampFollowsTheApp() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let app = try mac.bundle(mac.root + "/Applications/Lark.app", arm)
        let first = try #require(IntelScan.stamp(of: app))
        #expect(IntelScan.stamp(of: app) == first)
        try mac.file(app + "/Contents/Resources/deep/tool", intel)
        #expect(IntelScan.stamp(of: app) == first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: app + "/Contents/MacOS/Lark")
        let second = try #require(IntelScan.stamp(of: app))
        #expect(second != first)
        try FileManager.default.copyItem(atPath: app, toPath: app + ".new")
        try FileManager.default.removeItem(atPath: app)
        try FileManager.default.moveItem(atPath: app + ".new", toPath: app)
        #expect(IntelScan.stamp(of: app) != second)
        #expect(IntelScan.stamp(of: app + "/none") == nil)
    }

    /// A folder macOS keeps from CleanAway is named, one that isn't there not.
    @Test func saysWhichFoldersOfInstallersItCouldNotRead() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        #expect(mac.scan.installers().unread.isEmpty)
        try FileManager.default.createDirectory(atPath: mac.home + "/Downloads", withIntermediateDirectories: true)
        chmod(mac.home + "/Downloads", 0)
        defer { chmod(mac.home + "/Downloads", 0o755) }
        #expect(mac.scan.installers().unread == [mac.home + "/Downloads"])
    }

    @Test func readsOnlyTheStartOfEachFile() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        let app = try mac.bundle(mac.root + "/Applications/Sketchbook.app", arm + Data(count: 1 << 20))
        try mac.file(app + "/Contents/Helpers/big", MachO.fat([MachO.thin(MachO.intel32), intel]) + Data(count: 1 << 20))
        var scan = mac.scan
        let looked = scan.main(of: app)
        let parts = scan.parts(of: try #require(looked))
        #expect(parts.count == 1)
        #expect(scan.tally == .init(files: 2, mostBytesOfAFile: 1024))
    }

    @Test func stopsWhenTold() throws {
        let mac = try SampleMac()
        defer { mac.remove() }
        try mac.bundle(mac.root + "/Library/Audio/Plug-Ins/Components/Tideline.component", intelLoadable)
        var scan = mac.scan
        let all = scan.places(apps: []), stopped = scan.places(apps: [], isCancelled: { true })
        #expect(all.count == 1)
        #expect(stopped.isEmpty)
    }
}
