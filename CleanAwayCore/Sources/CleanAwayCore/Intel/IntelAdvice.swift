import Foundation

/// One thing the sources of App Updates say of an app that needs Rosetta.
/// Each names its source; where no source says anything, nothing is said.
public enum IntelAdvice: Hashable, Sendable {
    /// The app's update feed has a newer version that asks for Apple silicon.
    case newerForAppleSilicon(String)
    /// The feed has a newer version and doesn't say for which chips.
    case newerInFeed(String)
    /// Homebrew marks the newest version as one that needs Rosetta.
    case newestNeedsRosetta
    /// Homebrew has a download of its own for Apple silicon.
    case hasAppleSiliconBuild
    /// Homebrew has a newer version and doesn't mark it as needing Rosetta.
    case newerUnmarked(String)
    /// The App Store updates it.
    case fromAppStore
    /// Homebrew wrote down that no version comes after this one.
    case ended(CaskNote.Ending, on: String?, replacement: String?)
}

/// All that is known of the way on for one app.
public struct IntelOutlook: Equatable, Sendable {
    public var advice: [IntelAdvice]
    /// App Updates lists a newer version.
    public var hasUpdate: Bool
    /// The page of its maker.
    public var page: URL?

    public init(advice: [IntelAdvice] = [], hasUpdate: Bool = false, page: URL? = nil) {
        self.advice = advice
        self.hasUpdate = hasUpdate
        self.page = page
    }
}

/// Tells the outlook of an app from what App Updates already knows. It asks
/// nobody anything itself.
public struct IntelAdvisor: Sendable {
    /// What App Updates knows of an installed app.
    public struct Answer: Sendable {
        let app: InstalledAppInfo
        let feed: UpdateCheck.Feed
        let verdict: UpdateCheck.Verdict

        public init(app: InstalledAppInfo, feed: UpdateCheck.Feed, verdict: UpdateCheck.Verdict) {
            self.app = app
            self.feed = feed
            self.verdict = verdict
        }
    }

    private let answers: [String: Answer]
    private let catalogue: CaskCatalogue?

    public init(answers: [Answer], catalogue: CaskCatalogue?) {
        self.answers = Dictionary(answers.map { ($0.app.path, $0) }) { first, _ in first }
        self.catalogue = catalogue
    }

    /// The same for less work with each app. It goes through the whole
    /// catalogue once, which is nothing for the main thread.
    public func narrowed() -> IntelAdvisor {
        IntelAdvisor(answers: Array(answers.values), catalogue: catalogue?.only(for: answers.values.map(\.app)))
    }

    /// Nil when App Updates knows nothing of the app, or leaves it out as
    /// the user asked. `isForIntel` is false for an app for Apple silicon
    /// that only has parts for Intel: that a build for Apple silicon exists
    /// is no news for it, and nobody says whether those parts are gone.
    public func outlook(ofAppAt path: String, isForIntel: Bool) -> IntelOutlook? {
        guard let answer = answers[path], answer.verdict != .notChecked else { return nil }
        let match = catalogue?.note(fileName: (path as NSString).lastPathComponent, bundleID: answer.app.bundleID)
        // One matched by its name alone may be another app.
        let known = match?.match.isCertain == true ? match : nil
        var offer: UpdateCheck.Offer?
        if case .update(let found) = answer.verdict, found.isCertain { offer = found }

        var outlook = IntelOutlook(hasUpdate: offer != nil, page: page(of: answer, note: known?.match.cask, offer: offer))
        if let ending = known?.note.ending {
            outlook.advice.append(.ended(ending, on: known?.note.endedOn, replacement: known?.note.replacement))
        }
        if answer.verdict == .appStore {
            outlook.advice.append(.fromAppStore)
        } else if isForIntel, let offer, offer.source == .feed, case .newest(let item) = answer.feed, item.hardware?.contains("arm64") == true {
            outlook.advice.append(.newerForAppleSilicon(offer.version))
        } else if known?.note.needsRosetta == true {
            // Said by the line above already, for one that ended.
            if known?.note.ending == nil { outlook.advice.append(.newestNeedsRosetta) }
        } else if isForIntel, known?.note.hasAppleSiliconBuild == true {
            outlook.advice.append(.hasAppleSiliconBuild)
        } else if isForIntel, let offer {
            switch offer.source {
            case .feed: outlook.advice.append(.newerInFeed(offer.version))
            // A list kept before its notes were read marks nothing.
            case .homebrew: if catalogue?.notes != nil { outlook.advice.append(.newerUnmarked(offer.version)) }
            }
        }
        return outlook
    }

    private func page(of answer: Answer, note: Cask?, offer: UpdateCheck.Offer?) -> URL? {
        let cask = note ?? catalogue?.match(fileName: (answer.app.path as NSString).lastPathComponent, bundleID: answer.app.bundleID)
            .flatMap { $0.isCertain ? $0.cask : nil }
        if let url = (cask?.homepage).flatMap(URL.init(string:)), ["https", "http"].contains(url.scheme?.lowercased()) { return url }
        if case .openPage(let url)? = offer?.action { return url }
        return nil
    }
}

extension IntelRules {
    public enum Removal: Sendable { case uninstall, moveToTrash }

    /// How an item can be removed from its row. Nil for what belongs to
    /// something else (a part of an app, a package manager's files, a game
    /// its store keeps track of) and for what is there for every user,
    /// which takes an administrator.
    public static func removal(of item: IntelItem, home: String) -> Removal? {
        func isIn(_ folders: [String]) -> Bool { folders.contains { item.path.hasPrefix($0.replacingOccurrences(of: "~", with: home) + "/") } }
        switch item.role {
        case .app, .game:
            return item.path.hasSuffix(".app") && !isIn(IntelPlace.all.filter { $0.role == .game }.flatMap(\.folders)) ? .uninstall : nil
        case .plugin, .installer:
            return item.path.hasPrefix(home + "/") ? .moveToTrash : nil
        case .tool:
            return [home + "/bin", home + "/.local/bin"].contains((item.path as NSString).deletingLastPathComponent) ? .moveToTrash : nil
        case .part, .printer, .scanner, .backgroundItem, .runtime, .engine, .kernelExtension, .libraries, .starter:
            return nil
        }
    }
}
