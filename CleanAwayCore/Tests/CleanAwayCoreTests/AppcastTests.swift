import Foundation
import Testing
@testable import CleanAwayCore

@Suite struct AppcastTests {
    private func feed(_ items: String) -> Appcast? {
        Appcast(Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Sample</title>
        <link>https://example.com/feed.xml</link>\(items)</channel></rss>
        """.utf8))
    }

    private func newest(_ appcast: Appcast?, system: String = "15.2", isAppleSilicon: Bool = true) -> Appcast.Item? {
        appcast?.newest(system: system, isAppleSilicon: isAppleSilicon) { AppVersion($0).compared(to: AppVersion($1)) == .newer }
    }

    private let download = #"<enclosure url="https://example.com/a.zip" length="1" type="application/octet-stream"/>"#

    @Test func readsBothWaysOfWritingAVersion() {
        let appcast = feed("""
        <item><title>1</title><link> https://example.com/notes </link><sparkle:version>120</sparkle:version>
          <sparkle:shortVersionString>1.2</sparkle:shortVersionString>\(download)</item>
        <item><enclosure url="https://example.com/b.zip" sparkle:version="110" sparkle:shortVersionString="1.1"/></item>
        <item><sparkle:version>1.0</sparkle:version>\(download)</item>
        """)
        #expect(appcast?.items.map(\.version) == ["120", "110", "1.0"])
        #expect(appcast?.items.map(\.shortVersion) == ["1.2", "1.1", "1.0"])
        #expect(appcast?.items.first?.link == "https://example.com/notes")
    }

    @Test func theNewestItemThisMacCanRunIsChosen() {
        let appcast = feed("""
        <item><sparkle:version>100</sparkle:version>\(download)</item>
        <item><sparkle:version>300</sparkle:version><sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>\(download)</item>
        <item><sparkle:version>200</sparkle:version>\(download)</item>
        <item><sparkle:version>250</sparkle:version><sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>\(download)</item>
        <item><sparkle:version>400</sparkle:version><sparkle:maximumSystemVersion>14.9</sparkle:maximumSystemVersion>\(download)</item>
        """)
        #expect(newest(appcast)?.version == "250")
        #expect(newest(appcast, isAppleSilicon: false)?.version == "200")
        #expect(newest(appcast, system: "27.3")?.version == "300")
        #expect(newest(appcast, system: "14.6")?.version == "400")
    }

    @Test func aBetaChannelItemIsLeftOut() {
        let appcast = feed("""
        <item><sparkle:version>100</sparkle:version>\(download)</item>
        <item><sparkle:version>200</sparkle:version><sparkle:channel>beta</sparkle:channel>\(download)</item>
        """)
        #expect(newest(appcast)?.version == "100")
    }

    /// An update to buy on a page; one with neither a page nor a download
    /// says nothing.
    @Test func aFeedWithoutEnclosureIsOnlyALink() {
        let appcast = feed("""
        <item><sparkle:version>200</sparkle:version><link>https://example.com/buy</link></item>
        <item><sparkle:version>300</sparkle:version></item>
        """)
        let item = newest(appcast)
        #expect(item?.version == "200" && item?.hasDownload == false && item?.link == "https://example.com/buy")
    }

    @Test func aDeltaIsNotAVersionOfItsOwn() {
        let appcast = feed("""
        <item><sparkle:version>200</sparkle:version>\(download)<sparkle:deltas>
        <enclosure url="https://example.com/d.delta" sparkle:version="199" sparkle:deltaFrom="190"/></sparkle:deltas></item>
        <item><sparkle:version>150</sparkle:version><enclosure url="https://example.com/w.exe" sparkle:os="windows" sparkle:version="900"/></item>
        """)
        #expect(appcast?.items.map(\.version) == ["200", "150"])
        #expect(appcast?.items.map(\.hasDownload) == [true, false])
    }

    @Test func readsWhereTheDownloadIsAndItsSignature() {
        let appcast = feed("""
        <item><sparkle:version>200</sparkle:version><enclosure url="https://example.com/a.zip" sparkle:edSignature="c2ln"/></item>
        <item><sparkle:version>100</sparkle:version><enclosure url="https://example.com/a.pkg" sparkle:installationType="package"/></item>
        """)
        #expect(appcast?.items.map(\.url) == ["https://example.com/a.zip", "https://example.com/a.pkg"])
        #expect(appcast?.items.map(\.signature) == ["c2ln", nil] && appcast?.items.map(\.installationType) == [nil, "package"])
    }

    /// Its maker wants it read about, not installed.
    @Test func anInformationalUpdateHasNoDownload() {
        let appcast = feed("""
        <item><sparkle:version>200</sparkle:version>\(download)<sparkle:informationalUpdate><sparkle:version>150</sparkle:version></sparkle:informationalUpdate></item>
        <item><sparkle:version>100</sparkle:version>\(download)</item>
        """)
        #expect(appcast?.items.map(\.version) == ["200", "100"])
        #expect(appcast?.items.map(\.url) == [nil, "https://example.com/a.zip"])
    }

    @Test func aPageThatIsNoFeedGivesNothing() {
        #expect(Appcast(Data("<html><body>Not found</body></html>".utf8)) == nil)
        #expect(Appcast(Data("{}".utf8)) == nil)
        #expect(Appcast(Data()) == nil)
        #expect(newest(feed("")) == nil)
    }
}
