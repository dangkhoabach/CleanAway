import CryptoKit
import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

/// Which updates CleanAway may install itself, and how a download is told
/// to be the maker's.
@Suite struct UpdateDownloadTests {
    private static let hash = String(repeating: "ab", count: 32)

    private func app(token: String? = nil, team: String? = "TEAM123456", isMovable: Bool = true, key: String? = "key") -> InstalledAppInfo {
        InstalledAppInfo(path: "/Applications/Sketchbook.app", name: "Sketchbook", bundleID: "com.example.sketchbook", shortVersion: "2.3", build: "23",
                         feedURL: "https://example.com/updates/feed.xml", homebrewToken: token, publicKey: key, teamID: team, isMovable: isMovable)
    }

    private func cask(url: String? = "https://example.com/2.4.zip", sha256: String? = hash) -> Cask {
        Cask(token: "sketchbook", version: "2.4,240", appNames: ["Sketchbook.app"], bundleIDs: ["com.example.sketchbook"], url: url, sha256: sha256)
    }

    private func item(url: String? = "https://example.com/2.4.zip", signature: String? = "c2ln", type: String? = nil) -> Appcast.Item {
        var item = Appcast.Item()
        item.version = "24"
        item.shortVersion = "2.4"
        item.url = url
        item.hasDownload = url != nil
        item.signature = signature
        item.installationType = type
        return item
    }

    // MARK: - What may be installed

    @Test func onlyAnAppOfAKnownTeamTheUserCanMoveIsReplaced() {
        #expect(UpdateDownload(cask(), for: app()) != nil && UpdateDownload(item(), for: app()) != nil)
        #expect(UpdateDownload(cask(), for: app(team: nil)) == nil && UpdateDownload(item(), for: app(team: nil)) == nil)
        #expect(UpdateDownload(cask(), for: app(isMovable: false)) == nil && UpdateDownload(item(), for: app(isMovable: false)) == nil)
    }

    @Test func aFileNobodyVouchesForIsNeverInstalled() {
        #expect(UpdateDownload(cask(sha256: nil), for: app()) == nil)
        #expect(UpdateDownload(item(signature: nil), for: app()) == nil)
        #expect(UpdateDownload(item(), for: app(key: nil)) == nil)
    }

    @Test func onlyHttpsIsDownloaded() {
        #expect(UpdateDownload(cask(url: "http://example.com/2.4.zip"), for: app()) == nil)
        #expect(UpdateDownload(item(url: "http://example.com/2.4.zip"), for: app()) == nil)
        #expect(UpdateDownload(item(url: "file:///etc/hosts"), for: app()) == nil)
        // An address without a host is that of the feed.
        #expect(UpdateDownload(item(url: "Sketchbook-2.4.zip"), for: app())?.url.absoluteString == "https://example.com/updates/Sketchbook-2.4.zip")
    }

    @Test func anInstallerPackageIsNotRun() {
        #expect(UpdateDownload(item(type: "package"), for: app()) == nil)
        #expect(UpdateDownload(item(type: "application"), for: app()) != nil)
    }

    @Test func whatHomebrewInstalledIsLeftToIt() {
        #expect(UpdateDownload(cask(), for: app(token: "sketchbook")) == nil)
    }

    @Test func anUncertainMatchIsNotInstalled() {
        func offer(ids: [String]) -> UpdateCheck.Offer? {
            var cask = cask()
            cask.bundleIDs = ids
            let verdict = UpdateCheck.verdict(for: app(), feed: .notRead, catalogue: CaskCatalogue(casks: [cask]), system: "15.2") { _, _ in false }
            if case .update(let offer) = verdict { return offer } else { return nil }
        }
        #expect(offer(ids: ["com.example.sketchbook"])?.download != nil)
        #expect(offer(ids: [])?.isCertain == false && offer(ids: [])?.download == nil)
    }

    // MARK: - The file

    private func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateDownloadTests-\(UUID().uuidString)")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aWrongChecksumIsRefused() throws {
        let file = try file("abc")
        defer { try? FileManager.default.removeItem(at: file) }
        func download(_ hash: String) -> UpdateDownload { UpdateDownload(url: file, proof: .sha256(hash), version: "1") }
        #expect(download("BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD").isProven(by: file))
        #expect(!download(Self.hash).isProven(by: file))
        #expect(!download("").isProven(by: file))
        #expect(!download(Self.hash).isProven(by: file.appendingPathExtension("missing")))
    }

    @Test func aBadSignatureIsRefused() throws {
        let other = try file("the new version, changed"), file = try file("the new version")
        defer { [file, other].forEach { try? FileManager.default.removeItem(at: $0) } }
        let key = Curve25519.Signing.PrivateKey(), stranger = Curve25519.Signing.PrivateKey()
        let signature = try key.signature(for: Data("the new version".utf8)).base64EncodedString()
        func download(key: Curve25519.Signing.PrivateKey, signature: String) -> UpdateDownload {
            UpdateDownload(url: file, proof: .signature(signature, key: key.publicKey.rawRepresentation.base64EncodedString()), version: "1")
        }
        #expect(download(key: key, signature: signature).isProven(by: file))
        #expect(!download(key: key, signature: signature).isProven(by: other))
        #expect(!download(key: stranger, signature: signature).isProven(by: file))
        #expect(!download(key: key, signature: "").isProven(by: file) && !download(key: key, signature: "not base64").isProven(by: file))
    }

    @Test func anotherVersionThanTheOneOfferedIsRefused() throws {
        let fromCask = try #require(UpdateDownload(cask(), for: app())), fromFeed = try #require(UpdateDownload(item(), for: app()))
        #expect(fromCask.isOffered(short: "2.4", build: "240") && !fromCask.isOffered(short: "2.3", build: "23") && !fromCask.isOffered(short: "2.5", build: "250"))
        #expect(fromFeed.isOffered(short: "2.4", build: "24") && !fromFeed.isOffered(short: "2.4", build: "23"))
    }

    // MARK: - What is kept

    @Test func anUpdatedAppIsListedWhileTheOldVersionIsInTheTrash() throws {
        let queue = try AppDatabase(inMemory: DatabaseQueue()).dbQueue, store = UpdateStore(dbQueue: queue), ledger = TrashLedger(dbQueue: queue)
        let trashed = try file("the old version")
        defer { try? FileManager.default.removeItem(at: trashed) }
        let app = ReplacedApp(path: "/Applications/Sketchbook.app", name: "Sketchbook", oldVersion: "2.3", newVersion: "2.4", trashPath: trashed.path)
        try store.setReplaced(app)
        #expect(try store.replacedApps().isEmpty)
        try ledger.record([.init(trashPath: trashed.path, bytes: 1, movedAt: Date(), identity: #require(TrashLedger.identity(of: trashed.path)))])
        #expect(try store.replacedApps() == [app])
        try FileManager.default.removeItem(at: trashed)
        #expect(try store.replacedApps().isEmpty)
        try store.removeReplaced(app.path)
        #expect(try queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM replaced_apps") } == 0)
    }
}
