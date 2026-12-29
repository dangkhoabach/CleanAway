import CleanAwayCore
import Foundation

/// What Intel Software says of a row, in the language of the page: for the
/// row itself and for the file it is exported to.
struct IntelWords {
    typealias Row = IntelSoftwareModel.Row

    let locale: Locale
    private let bundle: Bundle

    init(locale: Locale) {
        self.locale = locale
        bundle = AppLocale(rawValue: locale.language.languageCode?.identifier ?? "")?.words ?? AppLocale.bundle
    }

    func callAsFunction(_ words: String.LocalizationValue) -> String { String(localized: words, bundle: bundle, locale: locale) }

    func day(_ date: Date) -> String { date.formatted(.dateTime.day().month().year().locale(locale)) }

    // MARK: - The page

    func title(of group: IntelSoftwareModel.Group, isPast: Bool) -> String {
        switch group {
        case .stops: isPast ? self("No longer runs") : self("Stops working with macOS 28")
        case .needsRosettaToLoad: self("Plug-ins that need Rosetta to load")
        case .mayKeepWorking: self("Games: may keep working")
        case .check: self("To check")
        case .noLongerOfUse: self("No longer of use")
        case .kept: self("Kept for now")
        }
    }

    func detail(of group: IntelSoftwareModel.Group) -> String? {
        switch group {
        case .stops, .needsRosettaToLoad: nil
        case .mayKeepWorking: self("Apple says older games keep running in macOS 28, without saying which.")
        case .check: self("CleanAway can't tell whether macOS 28 ends these.")
        case .noLongerOfUse: self("This Mac doesn't use these, with Rosetta or without.")
        case .kept: self("You chose to keep these for now, so they aren't counted.")
        }
    }

    func due(_ count: Int, isPast: Bool) -> String {
        if isPast { return self("This version of macOS no longer runs most Intel software. What is listed here is still on this Mac.") }
        return count == 1
            ? self("macOS 28, the next major version of macOS, will no longer run it. Apple has not said when it arrives; it is expected in autumn 2027.")
            : self("macOS 28, the next major version of macOS, will no longer run them. Apple has not said when it arrives; it is expected in autumn 2027.")
    }

    /// Nil from macOS 28 on, where having it changes little.
    func rosetta(_ facts: IntelSoftwareModel.Facts, isPast: Bool) -> String? {
        guard !isPast else { return nil }
        return facts.isRosettaInstalled ? self("Rosetta is installed on this Mac.")
            : self("Rosetta isn't installed: nothing below can run until it is. macOS offers to install it when an Intel app is opened.")
    }

    func notLookedAt(_ facts: IntelSoftwareModel.Facts) -> [String] {
        func list(_ paths: [String]) -> String { paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ") }
        var notes = [self("iPhone and iPad apps, Windows programs, what belongs to macOS itself, disk images, what is inside installer packages, other disks, the Trash, apps in Documents, Desktop, Downloads and iCloud Drive, and what is inside virtual machines.")]
        if facts.runsLinux { notes.append(self("Linux containers and virtual machines aren't affected: macOS 27 translates Intel code for them by itself.")) }
        if facts.isSpotlightMissing {
            notes.append(self("Spotlight named no app: it is turned off or still indexing. Only apps in the Applications folders were looked at."))
        }
        if !facts.unread.isEmpty { notes.append(self("macOS didn't let CleanAway look for installers in: \(list(facts.unread))")) }
        if !facts.partlyLookedAt.isEmpty {
            notes.append(self("So large that only a part of their files was looked at: \(facts.partlyLookedAt.map(IntelSoftwareModel.name).joined(separator: ", "))"))
        }
        return notes
    }

    // MARK: - A row

    /// "App", "Plug-in".
    func kind(_ row: Row) -> String { self(row.things.first?.role.title ?? "App") }

    // MARK: - What it rests on

    /// "Intel only · 4.2 · Mar 12, 2020 · Ran through Rosetta 21 times, last on Dec 14, 2026"
    func caption(_ row: Row, facts: IntelSoftwareModel.Facts) -> String {
        guard case .thing(let things, _, _) = row, let item = things.first else {
            guard case .app(_, let version, let parts, _) = row else { return "" }
            return joined([self("Apple silicon, with \(parts) Intel parts"), version])
        }
        return joined([
            kinds(of: things),
            item.role == .part || item.role == .engine ? item.owner.map { self("Part of \(IntelSoftwareModel.name(of: $0))") } : nil,
            item.role == .installer ? place(of: item) : nil,
            reason(item),
            count(item),
            item.version,
            item.role == .installer ? nil : item.modified.map(day),
            item.printers.isEmpty ? nil : self("Printer \(item.printers.joined(separator: ", ")) uses it"),
            things.contains { facts.running.contains($0.id) } ? self("Running now through Rosetta")
                : use(things) ?? facts.lastOpened[item.path].map { self("Last opened \(day($0))") },
        ])
    }

    private func joined(_ texts: [String?]) -> String { texts.compactMap { $0 }.joined(separator: " · ") }

    /// "Audio Unit, VST3": what the plug-in is for.
    func kinds(of things: [IntelItem]) -> String? {
        let kinds = things.compactMap { if case .plugin(let kind) = $0.role { kind } else { nil } }
        guard let first = kinds.first else { return nil }
        let others = Set(kinds).subtracting([first]).sorted { $0.rawValue < $1.rawValue }
        return ([first] + others).map { self($0.title) }.joined(separator: ", ")
    }

    private func place(of installer: IntelItem) -> String {
        installer.path.contains("/Desktop/") ? self("On the Desktop") : self("In Downloads")
    }

    private func reason(_ item: IntelItem) -> String? {
        if item.role == .engine, item.reason == .intelOnly { return self("Runs Windows programs through Rosetta. Ask its maker.") }
        return switch item.reason {
        case .intelOnly: self("Intel only")
        case .prefersIntel: self("Has Apple silicon code, but asks to run as Intel")
        case .hasAppleSiliconTwin: self("For Intel Macs: the same for Apple silicon lies beside it")
        case .legacyCode: self("32-bit or PowerPC code, which macOS no longer runs")
        case .kernelExtension: self("Intel only, and Rosetta doesn't run kernel extensions")
        case .neverLoaded: nil
        case .saysIntel: self("The installer says it is for Intel.")
        case .startedIntel: self("Has started Intel code that it unpacks when it runs")
        }
    }

    func count(_ item: IntelItem) -> String? {
        guard let count = item.count else { return nil }
        return switch item.role {
        case .libraries: self("\(count) libraries for Intel, which an app for Apple silicon can't load")
        case _ where item.name == "Homebrew": self("\(count) packages")
        case _ where count == 0: nil
        default: self("\(count) binary modules to install again with it")
        }
    }

    private func use(_ things: [IntelItem]) -> String? {
        let uses = things.compactMap(\.use)
        let launches = uses.reduce(0) { $0 + $1.launches }
        guard launches > 0 else { return nil }
        guard let last = uses.compactMap(\.last).max() else { return self("Ran through Rosetta \(launches) times") }
        return self("Ran through Rosetta \(launches) times, last on \(day(last))")
    }

    // MARK: - The way on

    /// Each names its source.
    func advice(_ advice: IntelAdvice) -> String {
        switch advice {
        case .newerForAppleSilicon(let version): return self("Version \(version) is for Apple silicon (its update feed).")
        case .newerInFeed(let version): return self("Version \(version) exists (its update feed).")
        case .newestNeedsRosetta: return self("Its newest version still needs Rosetta (Homebrew).")
        case .hasAppleSiliconBuild: return self("An Apple silicon build exists (Homebrew). Install it again from its maker.")
        case .newerUnmarked(let version): return self("Version \(version) exists; Homebrew doesn't mark it as needing Rosetta.")
        case .fromAppStore: return self("Updated by the App Store.")
        case .ended(let ending, let date, let replacement):
            let source = ["Homebrew", date.flatMap(day(written:))].compactMap { $0 }.joined(separator: ", ")
            let end = switch ending {
            case .discontinued: self("Discontinued by its maker (\(source)).")
            case .unmaintained: self("No longer maintained (\(source)).")
            case .noLongerAvailable: self("No longer offered by its maker (\(source)).")
            }
            return replacement.map { end + " " + self("Homebrew names \($0) in its place.") } ?? end
        }
    }

    /// "2024-05-10" as people write it; the day is the same in every time zone.
    private func day(written date: String) -> String? {
        var style = Date.ISO8601FormatStyle().year().month().day(), shown = Date.FormatStyle.dateTime.day().month().year().locale(locale)
        style.timeZone = .gmt
        shown.timeZone = .gmt
        return (try? Date(date, strategy: style)).map { $0.formatted(shown) }
    }
}
