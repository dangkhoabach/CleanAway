import Foundation

/// A Sparkle feed: the versions an app's maker offers.
public struct Appcast: Sendable {
    public struct Item: Codable, Sendable, Equatable {
        /// The `CFBundleVersion` of the update: what Sparkle compares.
        public var version = ""
        /// The version people see; the same as `version` when the feed has none.
        public var shortVersion = ""
        /// The page about this version.
        public var link: String?
        public var minimumSystem: String?
        public var maximumSystem: String?
        /// Set for a version offered only to those who ask for its channel.
        public var channel: String?
        public var hardware: String?
        public var hasDownload = false
        /// The address of the download, as the feed writes it.
        public var url: String?
        /// The maker's EdDSA signature of the download.
        public var signature: String?
        /// `package` when the download is an installer; an app otherwise.
        public var installationType: String?

        public init() {}
    }

    public let items: [Item]

    /// Nil for something that isn't a feed.
    public init?(_ data: Data) {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { return nil }
        items = reader.items
    }

    /// The newest finished version this Mac can run.
    ///
    /// - Parameters:
    ///   - system: this Mac's version of macOS, "14.7.2".
    ///   - isNewer: whether the first `CFBundleVersion` is newer than the
    ///     second, by Sparkle's own rules.
    public func newest(system: String, isAppleSilicon: Bool, isNewer: (String, String) -> Bool) -> Item? {
        let system = AppVersion(system)
        return items.filter { item in
            guard !item.version.isEmpty, item.hasDownload || item.link != nil, item.channel == nil else { return false }
            if let minimum = item.minimumSystem, system.compared(to: AppVersion(minimum)) == .older { return false }
            if let maximum = item.maximumSystem, system.compared(to: AppVersion(maximum)) == .newer { return false }
            return isAppleSilicon || item.hardware?.contains("arm64") != true
        }
        .reduce(nil) { best, item in best.map { isNewer(item.version, $0.version) ? item : $0 } ?? item }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var items: [Item] = []
        var isFeed = false
        private var item: Item?
        private var text = ""
        /// The downloads in `sparkle:deltas` bring an older version up to
        /// date, and the versions in `sparkle:informationalUpdate` are those
        /// that can only read about this one: neither says anything of the
        /// item's own.
        private var isAside = false
        private var isOnlyRead = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            text = ""
            switch name {
            case "rss": isFeed = true
            case "item": item = Item()
            case "sparkle:deltas", "sparkle:informationalUpdate": isAside = true
            case "enclosure" where !isAside:
                // One feed can serve Windows too.
                if let system = attributes["sparkle:os"], system != "macos", system != "osx" { return }
                item?.hasDownload = attributes["url"] != nil
                item?.url = attributes["url"]
                item?.signature = attributes["sparkle:edSignature"]
                item?.installationType = attributes["sparkle:installationType"]
                if let version = attributes["sparkle:version"] { item?.version = version }
                if let version = attributes["sparkle:shortVersionString"] { item?.shortVersion = version }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(data: block, encoding: .utf8) ?? "" }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            text = ""
            if name == "sparkle:deltas" { isAside = false }
            if name == "sparkle:informationalUpdate" {
                isAside = false
                isOnlyRead = true
            }
            if name == "item", var done = item {
                if done.shortVersion.isEmpty { done.shortVersion = done.version }
                if isOnlyRead { done.url = nil }
                isOnlyRead = false
                items.append(done)
                item = nil
            }
            guard !value.isEmpty, !isAside else { return }
            switch name {
            case "sparkle:version": item?.version = value
            case "sparkle:shortVersionString": item?.shortVersion = value
            case "sparkle:minimumSystemVersion": item?.minimumSystem = value
            case "sparkle:maximumSystemVersion": item?.maximumSystem = value
            case "sparkle:channel": item?.channel = value
            case "sparkle:hardwareRequirements": item?.hardware = value
            case "link": item?.link = value
            default: break
            }
        }
    }
}
