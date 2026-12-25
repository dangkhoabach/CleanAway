import CryptoKit
import Foundation
import GRDB
import os
import Testing
@testable import CleanAway
@testable import CleanAwayCore

/// Updating an app, in a temporary folder with made-up apps, a folder that
/// stands in for the Trash and a "download" that copies a file. Unpacking,
/// reading and moving are the real ones.
@Suite struct AppInstallerTests {
    private final class Mac: @unchecked Sendable {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("AppInstallerTests-\(UUID().uuidString)")
        var installed: URL { root.appendingPathComponent("Applications/Planner.app") }
        var trash: URL { root.appendingPathComponent("Trash") }
        var archive: URL { root.appendingPathComponent("archive") }
        private let lock = NSLock()
        private var steps: [AppInstaller.Step] = []
        private var runs = 0

        init() throws {
            try makeApp(at: installed, version: "1.9")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func makeApp(at url: URL, version: String, id: String = "com.example.Planner", minimum: String = "14.0") throws {
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": version, "CFBundleExecutable": "Planner",
                        "LSMinimumSystemVersion": minimum]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            // The program of macOS itself, for the chips it is made for.
            try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/Planner").path)
        }

        /// A zip, a disk image or a tar archive with the new version in it.
        func pack(_ kind: String = "zip", version: String = "2.0", id: String = "com.example.Planner", in folder: String = "", minimum: String = "14.0") throws {
            let source = root.appendingPathComponent("source")
            try makeApp(at: source.appendingPathComponent(folder + "Planner 2.app"), version: version, id: id, minimum: minimum)
            try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("Applications").path, withDestinationPath: installed.deletingLastPathComponent().path)
            let (tool, arguments) = switch kind {
            case "dmg": ("/usr/bin/hdiutil", ["create", "-quiet", "-format", "UDRO", "-srcfolder", source.path, archive.path + ".dmg"])
            case "tar": ("/usr/bin/tar", ["-czf", archive.path, "-C", source.path, "."])
            default: ("/usr/bin/ditto", ["-ck", source.path, archive.path])
            }
            _ = try #require(DeveloperToolsCleaner.run(tool, arguments, timeout: 60))
            if kind == "dmg" { try FileManager.default.moveItem(atPath: archive.path + ".dmg", toPath: archive.path) }
        }

        func tools(isRunning: Bool = false, runsAfterwards: Bool = false, isSameMaker: Bool = true, isAccepted: Bool = true, canMove: Bool = true) -> AppInstaller.Tools {
            AppInstaller.Tools(
                download: { [archive] _, file, progress in
                    progress(1)
                    try FileManager.default.removeItem(at: file, ifThere: true)
                    try FileManager.default.copyItem(at: archive, to: file)
                },
                isRunning: { _ in self.lock.withLock { self.runs += 1; return isRunning || (runsAfterwards && self.runs > 1) } },
                isSameMaker: { _, _ in isSameMaker }, isAccepted: { _ in isAccepted },
                trash: { [trash] path in
                    guard canMove else { throw CocoaError(.fileWriteNoPermission) }
                    let place = trash.appendingPathComponent(UUID().uuidString + ".app").path
                    try FileManager.default.moveItem(atPath: path, toPath: place)
                    return place
                }
            )
        }

        /// The offer the catalogue makes for the app, with the checksum of the archive.
        func offer(version: String = "2.0", sha256: String? = nil) throws -> (UpdateDownload, InstalledAppInfo) {
            var app = try #require(UpdateAppReader.app(at: installed.path))
            app.teamID = "TEAM123456"
            let hash = try sha256 ?? SHA256.hash(data: Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
            let cask = Cask(token: "planner", version: version, appNames: ["Planner.app"], url: "https://planner.example/2.zip", sha256: hash)
            return (try #require(UpdateDownload(cask, for: app)), app)
        }

        func install(_ tools: AppInstaller.Tools? = nil, version: String = "2.0", sha256: String? = nil) async throws -> String {
            let (download, app) = try offer(version: version, sha256: sha256)
            return try await AppInstaller(tools: tools ?? self.tools()).install(download, over: app) { step in self.lock.withLock { self.steps.append(step) } }
        }

        var seen: [AppInstaller.Step] { lock.withLock { steps } }
        var version: String? { UpdateAppReader.app(at: installed.path)?.shortVersion }
        var trashed: [String] { (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? [] }
        /// The app is as it was, and nothing went to the Trash.
        var isUntouched: Bool { version == "1.9" && trashed.isEmpty }
    }

    @Test(arguments: ["zip", "dmg", "tar"])
    func theNewVersionTakesThePlaceAndTheOldOneIsKept(kind: String) async throws {
        let mac = try Mac()
        try mac.pack(kind)
        let trashed = try await mac.install()
        #expect(mac.version == "2.0" && UpdateAppReader.app(at: trashed)?.shortVersion == "1.9")
        // Under the name it had, whatever the archive calls it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: mac.installed.deletingLastPathComponent().path) == ["Planner.app"])
        #expect(mac.seen == [.downloading(nil), .downloading(1), .checking, .replacing])
    }

    @Test func anAppInAFolderOfTheArchiveIsFound() async throws {
        let mac = try Mac()
        try mac.pack(in: "Planner for Mac/")
        _ = try await mac.install()
        #expect(mac.version == "2.0")
    }

    @Test func aRunningAppIsLeftAlone() async throws {
        let mac = try Mac()
        try mac.pack()
        await #expect(throws: AppInstaller.Failure.isRunning) { try await mac.install(mac.tools(isRunning: true)) }
        #expect(mac.isUntouched && mac.seen.isEmpty)
        // Opened while the new version was on its way.
        let other = try Mac()
        try other.pack()
        await #expect(throws: AppInstaller.Failure.isRunning) { try await other.install(other.tools(runsAfterwards: true)) }
        #expect(other.isUntouched)
    }

    @Test func aFailedCheckLeavesTheOldAppInPlace() async throws {
        func check(_ failure: AppInstaller.Failure, sha256: String? = nil, offered: String = "2.0", tools: (Mac) -> AppInstaller.Tools = { $0.tools() },
                   pack: (Mac) throws -> Void = { try $0.pack() }) async throws {
            let mac = try Mac()
            try pack(mac)
            let chosen = tools(mac)
            await #expect(throws: failure) { try await mac.install(chosen, version: offered, sha256: sha256) }
            #expect(mac.isUntouched, "\(failure)")
        }
        try await check(.notTheFile, sha256: String(repeating: "ab", count: 32))
        try await check(.notTheApp, offered: "2.1")
        try await check(.notTheApp, pack: { try $0.pack(id: "com.example.Other") })
        try await check(.wontRun, pack: { try $0.pack(minimum: "99.0") })
        try await check(.cannotUnpack, pack: { try Data("not an archive".utf8).write(to: $0.archive) })
        try await check(.anotherMaker, tools: { $0.tools(isSameMaker: false) })
        try await check(.notAccepted, tools: { $0.tools(isAccepted: false) })
        try await check(.cannotReplace, tools: { $0.tools(canMove: false) })
        try await check(.download, tools: { mac in
            var tools = mac.tools()
            tools.download = { _, _, _ in throw URLError(.networkConnectionLost) }
            return tools
        })
    }

    @Test func nothingIsDeletedWhenThePlaceIsTaken() async throws {
        let mac = try Mac()
        try mac.pack()
        var tools = mac.tools()
        let trash = tools.trash, installed = mac.installed.path
        // Something takes the place the moment the old version has left it.
        tools.trash = { path in
            let trashed = try trash(path)
            if path == installed { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false) }
            return trashed
        }
        let chosen = tools
        await #expect(throws: AppInstaller.Failure.placeTaken) { try await mac.install(chosen) }
        // What is in the way isn't deleted, and the old version isn't lost.
        #expect(mac.trashed.count == 1)
    }

    @Test func theOldAppComesBackWhenTheNewOneCantBeMovedIn() async throws {
        let mac = try Mac()
        try mac.pack()
        let trashed = try await mac.install()
        // The version to put back is gone by the time it is moved.
        var tools = mac.tools()
        let trash = tools.trash
        tools.trash = { path in
            try FileManager.default.removeItem(atPath: trashed)
            return try trash(path)
        }
        let old = ReplacedApp(path: mac.installed.path, name: "Planner", oldVersion: "1.9", newVersion: "2.0", trashPath: trashed)
        #expect(throws: AppInstaller.Failure.cannotReplace) { try AppInstaller(tools: tools).putBack(old) }
        #expect(mac.version == "2.0" && mac.trashed.isEmpty)
    }

    @Test func anAppThatChangedMeanwhileIsLeftAlone() async throws {
        let mac = try Mac()
        try mac.pack()
        var tools = mac.tools()
        let download = tools.download
        tools.download = { url, file, progress in
            try await download(url, file, progress)
            try FileManager.default.removeItem(at: mac.installed)
            try mac.makeApp(at: mac.installed, version: "1.9.5")
        }
        let chosen = tools
        await #expect(throws: AppInstaller.Failure.changedMeanwhile) { try await mac.install(chosen) }
        #expect(mac.version == "1.9.5" && mac.trashed.isEmpty)
    }

    @Test func anUnsignedAppIsOfNoMaker() throws {
        let mac = try Mac()
        #expect(!AppInstaller.isSameMaker(mac.installed.path, as: mac.installed.path))
        // Signed by Apple, but with no team to compare.
        #expect(!AppInstaller.isSameMaker("/System/Applications/Calculator.app", as: "/System/Applications/Calculator.app"))
    }

    // MARK: - From the page

    @MainActor
    /// The others hold the same app at places of their own.
    private func model(_ mac: Mac, others: [Mac] = [], version: String = "2.0", store: UpdateStore, ledger: TrashLedger, tools: AppInstaller.Tools? = nil, onReport: @escaping @MainActor (String) -> Void = { _ in }) throws -> AppUpdatesModel {
        let hash = SHA256.hash(data: try Data(contentsOf: mac.archive)).map { String(format: "%02x", $0) }.joined()
        let catalogue = Data("""
        [{"token":"planner","version":"\(version)","url":"https://planner.example/2.zip","sha256":"\(hash)","homepage":"https://planner.example/",
          "artifacts":[{"app":["Planner.app"]},{"uninstall":[{"quit":"com.example.Planner"}]}]}]
        """.utf8)
        var settings = AppSettings.defaults
        settings.updateChecksEnabled = true
        let isOn = settings
        return AppUpdatesModel(sources: .init(
            apps: {
                ([mac] + others).compactMap {
                    var app = UpdateAppReader.app(at: $0.installed.path)
                    app?.teamID = "TEAM123456"
                    return app
                }
            },
            catalogue: { _ in .new(catalogue, tag: nil) }, feed: { _ in nil }
        ), store: store, catalogueFile: mac.root.appendingPathComponent("casks.json"), settings: { isOn },
           installer: AppInstaller(tools: tools ?? mac.tools()), ledger: ledger, report: { _, _, item in onReport(item) })
    }

    @MainActor @Test func anUpdateCanBePutBack() async throws {
        let mac = try Mac(), queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        let store = UpdateStore(dbQueue: queue), ledger = TrashLedger(dbQueue: queue)
        try mac.pack()
        var history: [String] = []
        let model = try model(mac, store: store, ledger: ledger) { history.append($0) }
        await model.check()
        // A check finds; it replaces nothing.
        #expect(model.updates.first?.offer?.download != nil && mac.isUntouched && mac.seen.isEmpty)

        model.install(try #require(model.updates.first))
        await model.waitForInstall()
        #expect(mac.version == "2.0" && model.updates.isEmpty && model.installing == nil && model.failures.isEmpty)
        let old = try #require(model.replaced.first)
        #expect(old.oldVersion == "1.9" && old.newVersion == "2.0")
        // Deleted for good after the days the user chose, like the rest.
        #expect(try ledger.entries().map(\.trashPath) == [old.trashPath])

        await model.putBack(old)
        #expect(mac.version == "1.9" && model.replaced.isEmpty && model.updates.count == 1)
        #expect(try ledger.entries().count == 1 && !ledger.entries().map(\.trashPath).contains(old.trashPath))
        #expect(history == ["Planner 1.9 → 2.0", "Planner 2.0 → 1.9"])

        // Pressed again on a row that is out of date.
        await model.putBack(old)
        #expect(mac.version == "1.9" && model.failures.values.first == .notInTrash)
    }

    @MainActor @Test func aCancelledUpdateLeavesTheAppAndSaysNothing() async throws {
        let mac = try Mac(), queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        try mac.pack()
        var tools = mac.tools()
        tools.download = { _, _, _ in try await Task.sleep(for: .seconds(60)) }
        let model = try model(mac, store: UpdateStore(dbQueue: queue), ledger: TrashLedger(dbQueue: queue), tools: tools)
        await model.check()
        model.install(try #require(model.updates.first))
        #expect(model.installing != nil)
        model.cancelInstall()
        await model.waitForInstall()
        #expect(mac.isUntouched && model.installing == nil && model.failures.isEmpty && model.updates.count == 1)
    }

    @MainActor @Test func whyAnUpdateFailedStaysOnItsRow() async throws {
        let mac = try Mac(), queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        try mac.pack()
        let model = try model(mac, store: UpdateStore(dbQueue: queue), ledger: TrashLedger(dbQueue: queue), tools: mac.tools(isAccepted: false))
        await model.check()
        model.install(try #require(model.updates.first))
        await model.waitForInstall()
        #expect(mac.isUntouched && model.failures == [mac.installed.path: .notAccepted] && model.replaced.isEmpty)
    }

    // MARK: - Update All

    @MainActor @Test func allAreUpdatedOneAfterTheOther() async throws {
        let macs = try (0..<3).map { _ in try Mac() }, queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        try macs[0].pack(version: "1.10")
        var tools = macs[0].tools()
        let open = macs[1].installed.path, download = tools.download, atOnce = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        tools.isRunning = { $0 == open }
        tools.download = { url, file, progress in
            atOnce.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            try await Task.sleep(for: .milliseconds(50))
            try await download(url, file, progress)
            atOnce.withLock { $0.now -= 1 }
        }
        var history: [String] = []
        let model = try model(macs[0], others: [macs[1], macs[2]], version: "1.10", store: UpdateStore(dbQueue: queue),
                              ledger: TrashLedger(dbQueue: queue), tools: tools) { history.append($0) }
        await model.check()
        #expect(model.updatable.count == 3)

        model.installAll(model.updatable)
        #expect(model.installing?.path == macs[0].installed.path && model.waiting == [open, macs[2].installed.path])
        await model.waitForInstall()
        // The open one is left alone and says why; the one after it still has its turn.
        #expect(macs.map(\.version) == ["1.10", "1.9", "1.10"] && model.failures == [open: .isRunning])
        #expect(model.replaced.count == 2 && history.count == 2 && model.updatable.map(\.id) == [open])
        #expect(atOnce.withLock { $0.most } == 1 && model.installing == nil && model.waiting.isEmpty)
    }

    @MainActor @Test func cancellingOneGoesOnAndStoppingEndsAll() async throws {
        let macs = try (0..<3).map { _ in try Mac() }, queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        try macs[0].pack(version: "1.10")
        var tools = macs[0].tools()
        tools.download = { _, _, _ in try await Task.sleep(for: .seconds(60)) }
        let model = try model(macs[0], others: [macs[1], macs[2]], version: "1.10", store: UpdateStore(dbQueue: queue),
                              ledger: TrashLedger(dbQueue: queue), tools: tools)
        await model.check()
        model.installAll(model.updatable)
        model.cancelInstall()
        while model.installing?.path != macs[1].installed.path { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.waiting == [macs[2].installed.path])
        model.stopInstalling()
        await model.waitForInstall()
        #expect(macs.allSatisfy(\.isUntouched) && model.installing == nil && model.waiting.isEmpty && model.failures.isEmpty)
    }

    @MainActor @Test func aMajorVersionOrOneIgnoredMeanwhileIsNotTaken() async throws {
        let macs = try (0..<2).map { _ in try Mac() }, queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue
        let store = UpdateStore(dbQueue: queue), ledger = TrashLedger(dbQueue: queue)
        try macs[0].pack()
        let major = try model(macs[0], store: store, ledger: ledger)
        await major.check()
        #expect(major.updates.count == 1 && major.updatable.isEmpty)

        try macs[1].pack(version: "1.10")
        let minor = try model(macs[1], version: "1.10", store: store, ledger: ledger)
        await minor.check()
        let confirmed = minor.updatable
        minor.ignore(try #require(confirmed.first))
        minor.installAll(confirmed)
        await minor.waitForInstall()
        #expect(confirmed.count == 1 && macs.allSatisfy(\.isUntouched) && minor.installing == nil && minor.waiting.isEmpty)
    }
}

private extension FileManager {
    func removeItem(at url: URL, ifThere: Bool) throws { if fileExists(atPath: url.path) { try removeItem(at: url) } }
}
