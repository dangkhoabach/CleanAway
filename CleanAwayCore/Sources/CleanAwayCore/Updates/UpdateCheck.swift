import Foundation

/// What App Updates knows of an app on this Mac, read from its bundle.
public struct InstalledAppInfo: Sendable, Equatable, Identifiable {
    public var path: String
    public var name: String
    public var bundleID: String
    /// `CFBundleShortVersionString`, the version people see; some apps have none.
    public var shortVersion: String
    /// `CFBundleVersion`.
    public var build: String
    /// The Sparkle feed its Info.plist names.
    public var feedURL: String?
    /// It has Sparkle in it, whether or not Info.plist names the feed.
    public var hasSparkle: Bool
    public var isFromAppStore: Bool
    /// Its name in Homebrew, when Homebrew installed it.
    public var homebrewToken: String?

    public var id: String { path }
    public var shownVersion: String { shortVersion.isEmpty ? build : shortVersion }

    public init(path: String, name: String, bundleID: String, shortVersion: String, build: String, feedURL: String? = nil,
                hasSparkle: Bool = false, isFromAppStore: Bool = false, homebrewToken: String? = nil) {
        self.path = path
        self.name = name
        self.bundleID = bundleID
        self.shortVersion = shortVersion
        self.build = build
        self.feedURL = feedURL
        self.hasSparkle = hasSparkle
        self.isFromAppStore = isFromAppStore
        self.homebrewToken = homebrewToken
    }

    /// The feed, when it can be read safely: over `https` only.
    public var secureFeed: URL? {
        feedURL.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" && $0.host != nil ? $0 : nil }
    }
}

/// Decides, from what the sources said, whether an app has a newer version.
public enum UpdateCheck {
    public enum Source: Sendable, Equatable { case feed, homebrew }

    public struct Offer: Sendable, Equatable {
        /// The version people see.
        public var version: String
        public var source: Source
        /// Its first number is higher: it may have to be paid for.
        public var isMajor: Bool
        /// False when the app was matched by its name alone.
        public var isCertain: Bool
        public var action: Action
    }

    public enum Action: Sendable, Equatable {
        /// The app has an updater of its own.
        case openApp
        /// Homebrew installed it: the command that updates it.
        case copyCommand(String)
        case openPage(URL)
    }

    public enum Reason: Sendable, Equatable {
        /// It names no feed and isn't in the catalogue.
        case noSource
        case feedNotSecure, feedUnreadable
        /// The source gives no version, or one that can't be compared.
        case notComparable
    }

    public enum Verdict: Sendable, Equatable {
        case update(Offer)
        /// A newer version the user chose not to hear about.
        case ignored(Offer)
        case current
        /// The App Store updates it.
        case appStore
        case unknown(Reason)
        /// The user turned the check off for it.
        case notChecked
    }

    /// What the user decided about one app.
    public struct Choice: Sendable, Equatable {
        public var ignoredVersion: String?
        public var isExcluded: Bool

        public init(ignoredVersion: String? = nil, isExcluded: Bool = false) {
            self.ignoredVersion = ignoredVersion
            self.isExcluded = isExcluded
        }
    }

    /// What came back from an app's feed.
    public enum Feed: Sendable, Equatable {
        /// It has none, or feeds aren't read.
        case notRead
        case unreadable
        case newest(Appcast.Item)
    }

    /// - Parameters:
    ///   - catalogue: nil when it couldn't be downloaded yet.
    ///   - system: this Mac's version of macOS.
    ///   - isNewer: Sparkle's comparison of two `CFBundleVersion`s.
    public static func verdict(
        for app: InstalledAppInfo, feed: Feed, catalogue: CaskCatalogue?, choice: Choice = Choice(), system: String,
        isNewer: (String, String) -> Bool
    ) -> Verdict {
        if choice.isExcluded { return .notChecked }
        if app.isFromAppStore { return .appStore }
        let match = catalogue?.match(fileName: (app.path as NSString).lastPathComponent, bundleID: app.bundleID)

        // The maker's own word goes first.
        if case .newest(let item) = feed {
            guard isNewer(item.version, app.build.isEmpty ? app.shortVersion : app.build) else { return .current }
            return offer(item.shortVersion, from: .feed, page: item.link ?? match?.cask.homepage, isCertain: true, for: app, cask: match?.cask, choice: choice)
        }
        guard let match else {
            if feed == .unreadable { return .unknown(.feedUnreadable) }
            return .unknown(app.feedURL != nil && app.secureFeed == nil ? .feedNotSecure : .noSource)
        }
        switch match.cask.compared(toShort: app.shortVersion, build: app.build) {
        case .same, .older: return .current
        case .unknown: return .unknown(.notComparable)
        case .newer:
            // One this Mac can't run is not an update for it.
            if let minimum = match.cask.minimumSystem, AppVersion(system).compared(to: AppVersion(minimum)) == .older { return .current }
            return offer(match.cask.shownVersion, from: .homebrew, page: match.cask.homepage, isCertain: match.isCertain, for: app, cask: match.cask, choice: choice)
        }
    }

    private static func offer(
        _ version: String, from source: Source, page: String?, isCertain: Bool, for app: InstalledAppInfo, cask: Cask?, choice: Choice
    ) -> Verdict {
        let installed = AppVersion(app.shownVersion).major, offered = AppVersion(version).major
        let offer = Offer(version: version, source: source, isMajor: installed != nil && offered != nil && offered! > installed!,
                          isCertain: isCertain, action: action(for: app, cask: cask, page: page))
        if let ignored = choice.ignoredVersion, AppVersion(version).compared(to: AppVersion(ignored)) != .newer { return .ignored(offer) }
        return .update(offer)
    }

    private static func action(for app: InstalledAppInfo, cask: Cask?, page: String?) -> Action {
        if app.hasSparkle || app.feedURL != nil || cask?.updatesItself == true { return .openApp }
        if let token = app.homebrewToken { return .copyCommand("brew upgrade --cask " + token) }
        if let url = page.flatMap(URL.init(string:)), ["https", "http"].contains(url.scheme?.lowercased()) { return .openPage(url) }
        return .openApp
    }
}
