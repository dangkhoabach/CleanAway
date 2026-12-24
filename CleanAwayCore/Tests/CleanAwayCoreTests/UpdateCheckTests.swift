import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

@Suite struct UpdateCheckTests {
    private let catalogue = CaskCatalogue(casks: [
        Cask(token: "sketchbook", version: "2.4", appNames: ["Sketchbook.app"], bundleIDs: ["com.example.sketchbook"], homepage: "https://example.com/sketchbook"),
        Cask(token: "atlas", version: "9.0", appNames: ["Atlas.app"], bundleIDs: ["com.example.atlas"], homepage: "https://example.com/atlas", minimumSystem: "26"),
        Cask(token: "weather", version: "3.0", appNames: ["Weather.app"], homepage: "https://example.com/weather"),
        Cask(token: "selfie", version: "2.0", appNames: ["Selfie.app"], bundleIDs: ["com.example.selfie"], homepage: "https://example.com/selfie", updatesItself: true),
    ])

    private func app(_ name: String = "Sketchbook", _ version: String = "2.3", feed: String? = nil) -> InstalledAppInfo {
        InstalledAppInfo(path: "/Applications/\(name).app", name: name, bundleID: "com.example." + name.lowercased(), shortVersion: version,
                         build: version, feedURL: feed)
    }

    private func item(_ version: String, link: String? = nil) -> UpdateCheck.Feed {
        var item = Appcast.Item()
        item.version = version
        item.shortVersion = version
        item.link = link
        return .newest(item)
    }

    private func verdict(_ app: InstalledAppInfo, feed: UpdateCheck.Feed = .notRead, catalogue: CaskCatalogue?? = nil,
                         choice: UpdateCheck.Choice = .init(), system: String = "15.2") -> UpdateCheck.Verdict {
        UpdateCheck.verdict(for: app, feed: feed, catalogue: catalogue ?? self.catalogue, choice: choice, system: system) {
            AppVersion($0).compared(to: AppVersion($1)) == .newer
        }
    }

    private func offer(_ verdict: UpdateCheck.Verdict) -> UpdateCheck.Offer? {
        if case .update(let offer) = verdict { offer } else { nil }
    }

    @Test func theFeedWinsOverTheCatalogue() {
        let feed = "https://example.com/feed.xml"
        #expect(offer(verdict(app(feed: feed), feed: item("2.5")))?.version == "2.5")
        #expect(offer(verdict(app(feed: feed), feed: item("2.5")))?.source == .feed)
        // The maker says there is nothing newer, whatever the catalogue has.
        #expect(verdict(app(feed: feed), feed: item("2.3")) == .current)
    }

    @Test func aBrokenFeedGivesNoVerdictNotAnError() {
        // The catalogue answers in its place, when it knows the app.
        #expect(offer(verdict(app(feed: "https://example.com/feed.xml"), feed: .unreadable))?.source == .homebrew)
        #expect(verdict(app("Unlisted", feed: "https://example.com/feed.xml"), feed: .unreadable) == .unknown(.feedUnreadable))
        #expect(verdict(app("Unlisted", feed: "http://example.com/feed.xml")) == .unknown(.feedNotSecure))
        #expect(verdict(app("Unlisted")) == .unknown(.noSource))
        #expect(verdict(app(), catalogue: .some(nil)) == .unknown(.noSource))
    }

    @Test func anAppStoreCopyIsNeverComparedWithACask() {
        var copy = app()
        copy.isFromAppStore = true
        #expect(verdict(copy) == .appStore)
    }

    @Test func aMajorUpgradeIsMarked() {
        #expect(offer(verdict(app("Sketchbook", "2.3")))?.isMajor == false)
        #expect(offer(verdict(app("Sketchbook", "1.9")))?.isMajor == true)
        #expect(offer(verdict(app("Weather", "2.9")))?.isCertain == false)
    }

    @Test func aVersionThisMacCannotRunIsNotOffered() {
        #expect(verdict(app("Atlas", "8.0")) == .current)
        #expect(offer(verdict(app("Atlas", "8.0"), system: "26.1"))?.version == "9.0")
    }

    @Test func anIgnoredVersionStaysIgnoredUntilANewerOne() {
        guard case .ignored(let ignored) = verdict(app(), choice: .init(ignoredVersion: "2.4")) else { Issue.record("not ignored"); return }
        #expect(ignored.version == "2.4")
        #expect(offer(verdict(app(), feed: item("2.4.1"), choice: .init(ignoredVersion: "2.4")))?.version == "2.4.1")
        #expect(verdict(app(), choice: .init(isExcluded: true)) == .notChecked)
    }

    @Test func eachRowGetsTheButtonOfItsCase() {
        #expect(offer(verdict(app()))?.action == .openPage(URL(string: "https://example.com/sketchbook")!))
        var managed = app()
        managed.homebrewToken = "sketchbook"
        #expect(offer(verdict(managed))?.action == .copyCommand("brew upgrade --cask sketchbook"))
        // An updater of its own goes before Homebrew, which leaves such apps alone.
        managed.hasSparkle = true
        #expect(offer(verdict(managed))?.action == .openApp)
        #expect(offer(verdict(app("Selfie", "1.0")))?.action == .openApp)
        #expect(offer(verdict(app(feed: "https://example.com/feed.xml"), feed: item("3.0", link: "https://example.com/3")))?.action == .openApp)
    }

    @Test func onlyAnHttpsFeedIsRead() {
        #expect(app(feed: "https://example.com/feed.xml").secureFeed != nil)
        for address in ["http://example.com/feed.xml", "file:///etc/hosts", "ftp://example.com/a", "not an address", ""] {
            #expect(app(feed: address).secureFeed == nil, "\(address)")
        }
    }

    // MARK: - What is kept

    private func store() throws -> UpdateStore { UpdateStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue) }

    @Test func choicesAndFeedsAreKept() throws {
        let store = try store()
        try store.setChoice(.init(ignoredVersion: "2.4"), for: "com.example.sketchbook")
        try store.setChoice(.init(isExcluded: true), for: "com.example.atlas")
        #expect(try store.choices() == ["com.example.sketchbook": .init(ignoredVersion: "2.4"), "com.example.atlas": .init(isExcluded: true)])
        try store.setChoice(.init(), for: "com.example.atlas")
        #expect(try store.choices().keys.sorted() == ["com.example.sketchbook"])

        let feeds = ["https://example.com/a": item("2.0", link: "https://example.com/2"), "https://example.com/b": .unreadable]
        try store.setFeeds(feeds)
        #expect(try store.feeds() == feeds)
        try store.setFeeds(["https://example.com/c": .unreadable, "https://example.com/d": .notRead])
        #expect(try store.feeds() == ["https://example.com/c": .unreadable])

        #expect(try store.lastCheck() == nil)
        try store.setLastCheck(Date(timeIntervalSince1970: 1_000))
        #expect(try store.lastCheck() == Date(timeIntervalSince1970: 1_000))
    }
}
