import CryptoKit
import Foundation

/// A new version CleanAway can fetch and put in place itself: where it is,
/// and how to tell that the file is the one the maker published.
///
/// Only for an app signed by a team, which the new version must be signed by
/// too, and which the user can move without an administrator's password.
public struct UpdateDownload: Sendable, Equatable {
    public enum Proof: Sendable, Equatable {
        /// The SHA-256 the catalogue of Homebrew gives.
        case sha256(String)
        /// The maker's EdDSA signature, checked with the key in the app that
        /// is installed.
        case signature(String, key: String)
    }

    public let url: URL
    public let proof: Proof
    /// The version it must turn out to be: the feed's `CFBundleVersion`, or
    /// the one the catalogue writes.
    let version: String

    /// The download of a feed. Nil without a signature, and for an installer
    /// package, which would run code of its own.
    init?(_ item: Appcast.Item, for app: InstalledAppInfo) {
        guard Self.isReplaceable(app), let signature = item.signature, let key = app.publicKey, item.installationType != "package",
              let url = item.url.flatMap({ URL(string: $0, relativeTo: app.secureFeed) })?.absoluteURL, Self.isSecure(url)
        else { return nil }
        self.init(url: url, proof: .signature(signature, key: key), version: item.version)
    }

    /// The download of a cask. An app Homebrew installed is left to it: it
    /// keeps a record of the version it put there.
    init?(_ cask: Cask, for app: InstalledAppInfo) {
        guard Self.isReplaceable(app), app.homebrewToken == nil, let sha256 = cask.sha256, let url = cask.url.flatMap(URL.init(string:)), Self.isSecure(url)
        else { return nil }
        self.init(url: url, proof: .sha256(sha256), version: cask.version)
    }

    init(url: URL, proof: Proof, version: String) {
        self.url = url
        self.proof = proof
        self.version = version
    }

    private static func isReplaceable(_ app: InstalledAppInfo) -> Bool { app.teamID != nil && app.isMovable && !app.isFromAppStore }
    private static func isSecure(_ url: URL) -> Bool { url.scheme?.lowercased() == "https" && url.host != nil }

    /// Whether the file is the one its maker published.
    public func isProven(by file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return false }
        switch proof {
        case .sha256(let expected):
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected.lowercased()
        case .signature(let signature, let key):
            guard let signature = Data(base64Encoded: signature), let key = Data(base64Encoded: key),
                  let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key)
            else { return false }
            return publicKey.isValidSignature(signature, for: data)
        }
    }

    /// Whether the app in the download is of the version that was offered.
    public func isOffered(short: String, build: String) -> Bool {
        switch proof {
        case .sha256: Cask(token: "", version: version, appNames: []).compared(toShort: short, build: build) == .same
        case .signature: (build.isEmpty ? short : build) == version
        }
    }
}

/// An app CleanAway updated, while the version before is still in the Trash.
public struct ReplacedApp: Sendable, Equatable, Identifiable {
    /// Where the app is.
    public var path: String
    public var name: String
    public var oldVersion: String
    public var newVersion: String
    public var trashPath: String

    public var id: String { path }

    public init(path: String, name: String, oldVersion: String, newVersion: String, trashPath: String) {
        self.path = path
        self.name = name
        self.oldVersion = oldVersion
        self.newVersion = newVersion
        self.trashPath = trashPath
    }
}
