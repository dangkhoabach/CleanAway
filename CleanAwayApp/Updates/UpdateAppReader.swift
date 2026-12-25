import CleanAwayCore
import Foundation
import Security

/// Reads what App Updates compares from the apps in Applications: their
/// versions, the feed they name, and who installed them.
enum UpdateAppReader {
    /// Where Homebrew keeps a folder for each app it installed.
    private static let caskrooms = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]

    /// Every app but macOS's own and CleanAway, which has its own update check.
    static func apps(roots: [String] = AppRemovalWatcher.roots, caskrooms: [String] = caskrooms) -> [InstalledAppInfo] {
        let managed = homebrewApps(in: caskrooms)
        return AppRemovalWatcher.index(roots).keys.compactMap { app(at: $0, managed: managed) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func app(at path: String, managed: [String: String] = [:]) -> InstalledAppInfo? {
        guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"),
              let bundleID = info["CFBundleIdentifier"] as? String
        else { return nil }
        let fileName = (path as NSString).lastPathComponent
        func text(_ key: String) -> String { (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let exists = { FileManager.default.fileExists(atPath: path + $0) }
        return InstalledAppInfo(
            path: path, name: (fileName as NSString).deletingPathExtension, bundleID: bundleID,
            shortVersion: text("CFBundleShortVersionString"), build: text("CFBundleVersion"),
            feedURL: text("SUFeedURL").isEmpty ? nil : text("SUFeedURL"),
            hasSparkle: exists("/Contents/Frameworks/Sparkle.framework"),
            isFromAppStore: exists("/Contents/_MASReceipt/receipt"),
            homebrewToken: managed[fileName],
            publicKey: text("SUPublicEDKey").isEmpty ? nil : text("SUPublicEDKey"),
            teamID: teamID(at: path), isMovable: !AppUninstaller.needsAdministrator(toMove: path)
        )
    }

    /// The team named in an app's signature, read without checking it.
    static func teamID(at path: String) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// File name of an app to the cask it came with: Homebrew leaves a link
    /// to each app it installed in `<token>/<version>/`.
    private static func homebrewApps(in caskrooms: [String]) -> [String: String] {
        let list = { (path: String) in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] }
        var apps: [String: String] = [:]
        for room in caskrooms {
            // The name goes into a command the user pastes into a shell.
            for token in list(room) where token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-@._+".contains($0)) }) {
                for version in list("\(room)/\(token)") where !version.hasPrefix(".") {
                    for name in list("\(room)/\(token)/\(version)") where name.hasSuffix(".app") { apps[name] = token }
                }
            }
        }
        return apps
    }
}
