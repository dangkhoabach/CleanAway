import AppKit
import CleanAwayCore
import Foundation
import Security

/// Puts a new version of an app in the place of the old one: downloads it,
/// proves that it is the maker's, and only then moves the old version to
/// the Trash and the new one where it was. Up to that move nothing but a
/// temporary folder is touched, and an app that isn't replaced stays whole.
///
/// The app goes as one item, never file by file: macOS lets no other app
/// change what is inside an app, and a half-updated one would not open.
struct AppInstaller: Sendable {
    enum Failure: Error, Equatable {
        case isRunning, download, notTheFile, cannotUnpack, notTheApp, anotherMaker, notAccepted, wontRun, changedMeanwhile, cannotReplace, placeTaken, notInTrash
    }

    enum Step: Equatable, Sendable {
        /// How much has arrived, from 0 to 1; nil while that isn't known.
        case downloading(Double?)
        case checking
        case replacing
    }

    /// What the installer asks of macOS and of the network; tests put their
    /// own in place.
    struct Tools: Sendable {
        var download: @Sendable (_ url: URL, _ file: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
        var isRunning: @Sendable (_ path: String) -> Bool = AppInstaller.isRunning
        var isSameMaker: @Sendable (_ new: String, _ old: String) -> Bool = AppInstaller.isSameMaker
        /// Gatekeeper's answer.
        var isAccepted: @Sendable (_ path: String) -> Bool = {
            DeveloperToolsCleaner.run("/usr/sbin/spctl", ["--assess", "--type", "execute", $0], timeout: 120) != nil
        }
        /// Moves an item to the Trash and gives where it is there.
        var trash: @Sendable (_ path: String) throws -> String = {
            var url: NSURL?
            try FileManager.default.trashItem(at: URL(fileURLWithPath: $0), resultingItemURL: &url)
            guard let path = url?.path else { throw Failure.cannotReplace }
            return path
        }
    }

    let tools: Tools

    /// Gives where the old version is in the Trash.
    func install(_ download: UpdateDownload, over app: InstalledAppInfo, onStep: @escaping @Sendable (Step) -> Void) async throws -> String {
        guard !tools.isRunning(app.path) else { throw Failure.isRunning }
        let fileManager = FileManager.default, place = URL(fileURLWithPath: app.path)
        // On the disk the app is on, so that it is moved in, not copied.
        let folder = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place, create: true)
        defer { try? fileManager.removeItem(at: folder) }

        onStep(.downloading(nil))
        let file = folder.appendingPathComponent("download")
        do { try await tools.download(download.url, file) { onStep(.downloading($0)) } } catch {
            try Task.checkCancellation()
            throw Failure.download
        }
        try Task.checkCancellation()

        onStep(.checking)
        guard download.isProven(by: file) else { throw Failure.notTheFile }
        let new = try Self.unpack(file, in: folder, findingAppLike: app)
        guard let info = UpdateAppReader.app(at: new.path), info.bundleID == app.bundleID,
              download.isOffered(short: info.shortVersion, build: info.build)
        else { throw Failure.notTheApp }
        guard Self.runsHere(new) else { throw Failure.wontRun }
        guard tools.isSameMaker(new.path, app.path) else { throw Failure.anotherMaker }
        // Gatekeeper must accept it, unless it doesn't accept the installed
        // version either and the maker's own signature vouches for the file.
        if !tools.isAccepted(new.path) {
            guard case .signature = download.proof, !tools.isAccepted(app.path) else { throw Failure.notAccepted }
        }
        try Task.checkCancellation()

        onStep(.replacing)
        // The app may have updated itself, or been opened, in the meantime.
        guard !tools.isRunning(app.path) else { throw Failure.isRunning }
        guard let current = UpdateAppReader.app(at: app.path), current.shortVersion == app.shortVersion, current.build == app.build
        else { throw Failure.changedMeanwhile }
        return try replace(app.path, with: new.path)
    }

    /// Puts the version in the Trash back, and the one in its place in the
    /// Trash. Gives where that one is now.
    func putBack(_ app: ReplacedApp) throws -> String {
        guard !tools.isRunning(app.path) else { throw Failure.isRunning }
        guard FileManager.default.fileExists(atPath: app.trashPath + "/Contents/Info.plist") else { throw Failure.notInTrash }
        return try replace(app.path, with: app.trashPath)
    }

    private func replace(_ path: String, with new: String) throws -> String {
        guard let trashed = try? tools.trash(path) else { throw Failure.cannotReplace }
        do { try FileManager.default.moveItem(atPath: new, toPath: path) } catch {
            guard (try? FileManager.default.moveItem(atPath: trashed, toPath: path)) != nil else { throw Failure.placeTaken }
            throw Failure.cannotReplace
        }
        LSRegisterURL(URL(fileURLWithPath: path) as CFURL, true)
        return trashed
    }

    // MARK: - Checks

    /// The app, or anything inside it, is running.
    static func isRunning(_ path: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { running in
            [running.bundleURL, running.executableURL].contains { $0.map { $0.path == path || $0.path.hasPrefix(path + "/") } ?? false }
        }
    }

    /// It is made for this chip and for this version of macOS.
    static func runsHere(_ app: URL) -> Bool {
        let bundle = Bundle(url: app)
        if let minimum = bundle?.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String {
            let parts = minimum.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
            let needed = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2])
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(needed) else { return false }
        }
        return AppUpdatesModel.isAppleSilicon || bundle?.executableArchitectures?.contains(NSNumber(value: NSBundleExecutableArchitectureX86_64)) == true
    }

    /// The new version's signature is whole, down to the code inside it, is
    /// of the same team, and is what the old version says its updates must
    /// be: its designated requirement.
    static func isSameMaker(_ new: String, as old: String) -> Bool {
        guard let team = UpdateAppReader.teamID(at: old), team == UpdateAppReader.teamID(at: new) else { return false }
        var oldCode: SecStaticCode?, newCode: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: old) as CFURL, [], &oldCode) == errSecSuccess, let oldCode,
              SecStaticCodeCreateWithPath(URL(fileURLWithPath: new) as CFURL, [], &newCode) == errSecSuccess, let newCode,
              SecCodeCopyDesignatedRequirement(oldCode, [], &requirement) == errSecSuccess, let requirement
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess
    }

    // MARK: - The archive

    /// Unpacks a zip, a disk image or a tar archive, told by what is in the
    /// file, and gives the app in it, named as the installed one.
    static func unpack(_ file: URL, in folder: URL, findingAppLike app: InstalledAppInfo) throws -> URL {
        let contents = folder.appendingPathComponent("contents"), new = folder.appendingPathComponent((app.path as NSString).lastPathComponent)
        let fileManager = FileManager.default
        func run(_ tool: String, _ arguments: [String]) throws {
            guard DeveloperToolsCleaner.run(tool, arguments, timeout: 900) != nil else { throw Failure.cannotUnpack }
        }
        try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
        let isImage = isDiskImage(file)
        if isImage {
            // One that asks to agree to a license first ends here: that is
            // for the user to read, not for CleanAway to accept.
            try run("/usr/bin/hdiutil", ["attach", file.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", contents.path])
        } else if isZip(file) {
            try run("/usr/bin/ditto", ["-xk", file.path, contents.path])
        } else {
            try run("/usr/bin/tar", ["-xf", file.path, "-C", contents.path])
        }
        defer { if isImage { _ = DeveloperToolsCleaner.run("/usr/bin/hdiutil", ["detach", contents.path, "-force"], timeout: 60) } }
        guard let found = findApp(app.bundleID, in: contents) else { throw Failure.notTheApp }
        // Out of a disk image it is copied, whole, with its links.
        if isImage { try run("/usr/bin/ditto", [found.path, new.path]) } else { try fileManager.moveItem(at: found, to: new) }
        return new
    }

    /// The app with this identifier, at most two folders deep. Links aren't
    /// followed: a disk image has one to the Applications folder.
    private static func findApp(_ bundleID: String, in folder: URL, depth: Int = 0) -> URL? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let folders = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []).filter {
            guard let values = try? $0.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
        if let app = folders.first(where: { $0.pathExtension == "app" && UpdateAppReader.app(at: $0.path)?.bundleID == bundleID }) { return app }
        guard depth < 2 else { return nil }
        return folders.lazy.filter { $0.pathExtension != "app" }.compactMap { findApp(bundleID, in: $0, depth: depth + 1) }.first
    }

    private static func isZip(_ file: URL) -> Bool { bytes(of: file, at: 0, count: 4) == Data([0x50, 0x4B, 0x03, 0x04]) }

    /// A disk image ends with a block that starts with "koly".
    private static func isDiskImage(_ file: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
        return size > 512 && bytes(of: file, at: size - 512, count: 4) == Data("koly".utf8)
    }

    private static func bytes(of file: URL, at offset: UInt64, count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        return try? handle.read(upToCount: count)
    }
}
