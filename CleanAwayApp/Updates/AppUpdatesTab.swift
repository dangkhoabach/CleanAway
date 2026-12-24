import AppKit
import CleanAwayCore
import SwiftUI

/// Which apps have a newer version, and the way to it: the app's own
/// updater, the command of Homebrew or the maker's page. Nothing is
/// installed from here. Until the user turns the page on, it only says what
/// it would ask the network for.
struct AppUpdatesTab: View {
    private let model: AppUpdatesModel
    @Bindable private var settings = SettingsViewModel.shared
    @State private var opened: Set<Group>
    /// The app whose command was just copied.
    @State private var copied: String?
    @State private var isNarrow = false
    @Environment(\.locale) private var locale

    init(model: AppUpdatesModel = .shared, opened: Set<Group> = []) {
        self.model = model
        _opened = State(initialValue: opened)
    }

    /// The groups under the updates, closed at first.
    enum Group: String, CaseIterable {
        case possible, current, appStore, unknown, ignored

        var title: LocalizedStringKey {
            switch self {
            case .possible: "Possibly Newer"
            case .current: "Up to Date"
            case .appStore: "From the App Store"
            case .unknown: "No Update Source"
            case .ignored: "Ignored"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .possible: "Matched by name alone, so the newer version may be another app's."
            case .current: "The newest version their makers offer for this Mac."
            case .appStore: "The App Store updates these by itself."
            case .unknown: "These name no feed and aren't in the catalogue of Homebrew. Look for updates in the app itself."
            case .ignored: "You chose not to hear about these."
            }
        }
    }

    static func group(of verdict: UpdateCheck.Verdict) -> Group? {
        switch verdict {
        case .update(let offer): offer.isCertain ? nil : .possible
        case .current: .current
        case .appStore: .appStore
        case .unknown: .unknown
        case .ignored, .notChecked: .ignored
        }
    }

    /// What the page shows.
    enum Phase: Equatable { case off, checking, noAnswer, list }

    static func phase(isEnabled: Bool, hasChecked: Bool, isChecking: Bool, hasNoAnswer: Bool) -> Phase {
        !isEnabled ? .off : hasChecked ? .list : hasNoAnswer && !isChecking ? .noAnswer : .checking
    }

    private var phase: Phase {
        Self.phase(isEnabled: settings.settings.updateChecksEnabled, hasChecked: model.checkedAt != nil,
                   isChecking: model.isChecking, hasNoAnswer: model.hasNoAnswer)
    }

    var body: some View {
        SwiftUI.Group {
            switch phase {
            case .off: introduction
            case .checking:
                VStack(spacing: 0) {
                    note(Text("Asking for the newest versions…"), isBusy: true)
                    Divider()
                    SkeletonList(hasCheckbox: false, icon: 28, lines: [.body, .caption]) { SkeletonBlock(width: 90, height: 18) }
                }
            case .noAnswer:
                ContentUnavailableView {
                    Label("No Answer", systemImage: "wifi.slash")
                } description: {
                    Text("Neither the catalogue of Homebrew nor any app's feed could be read. Check the network connection and try again.")
                        .foregroundStyle(Theme.secondaryText)
                } actions: {
                    MainButton("Check Now") { check() }.controlSize(.large)
                }
            case .list: list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { isNarrow = $0 }
        .toolbar { controls }
        .task {
            settings.loadIfNeeded()
            await model.reload()
            // Turned on in Settings: the first look at the page asks.
            if model.isEnabled, model.checkedAt == nil, !model.hasNoAnswer { await model.check() }
        }
    }

    private func check() { Task { await model.check() } }

    @ToolbarContentBuilder
    private var controls: some ToolbarContent {
        ToolbarGap()
        if phase == .list || phase == .checking {
            PlainToolbarItem(placement: .primaryAction) { checkedAt }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    check()
                } label: {
                    Label("Check Now", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon).padding(.horizontal, 6)
                }
                .disabled(model.isChecking)
            }
        }
    }

    @ViewBuilder
    private var checkedAt: some View {
        if model.isChecking {
            ProgressView().controlSize(.small)
        } else if let date = model.checkedAt, !isNarrow {
            TimelineView(.everyMinute) { context in
                if context.date.timeIntervalSince(date) < 60 {
                    Text("Checked just now")
                } else {
                    Text("Checked \(date.formatted(.relative(presentation: .named).locale(locale)))")
                }
            }
            .font(.callout)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize()
            .padding(.trailing, 6)
        }
    }

    // MARK: - Before it is turned on

    private var introduction: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.accentText)
                    .accessibilityHidden(true)
                Text("Which apps have a new version?")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("CleanAway can tell you, and take you to each app's own way of updating. It installs nothing. To find out, it goes online:")
                    .foregroundStyle(Theme.secondaryText)
                VStack(alignment: .leading, spacing: 12) {
                    point("list.bullet.rectangle", "It downloads the public list of all Homebrew casks from formulae.brew.sh and compares it with your apps on this Mac.")
                    point("dot.radiowaves.left.and.right", "For an app that names its own update feed, it reads that feed from the app's maker, as the app does when it checks by itself.")
                    point("hand.raised", "The list of your apps is never sent anywhere.")
                }
                MainButton("Turn On and Check") {
                    settings.settings.updateChecksEnabled = true
                    check()
                }
                .controlSize(.extraLarge)
                .padding(.top, 4)
                Text("You can turn it off again in Settings.").font(.caption).foregroundStyle(Theme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .card()
            .padding(22)
            .frame(maxWidth: .infinity)
        }
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accentText).frame(width: 22)
            Text(text).foregroundStyle(Theme.text)
        }
    }

    // MARK: - The list

    private var list: some View {
        VStack(spacing: 0) {
            if model.isCatalogueMissing {
                note(Text("The catalogue of Homebrew couldn't be downloaded, so its answers are from an earlier check or missing."), isWarning: true)
            }
            Divider()
            List {
                Section {
                    if model.updates.isEmpty {
                        Label("No app with a newer version was found.", systemImage: "checkmark.circle")
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.vertical, 6)
                    }
                    ForEach(model.updates) { row($0) }
                } header: {
                    Text("Updates available: \(model.updates.count)")
                }
                ForEach(Group.allCases, id: \.self) { group in
                    let rows = model.rows.filter { Self.group(of: $0.verdict) == group }
                    if !rows.isEmpty { section(group, rows: rows) }
                }
            }
        }
    }

    private func section(_ group: Group, rows: [AppUpdatesModel.Row]) -> some View {
        let isOpen = opened.contains(group)
        return Section {
            if isOpen {
                HStack(spacing: 12) {
                    Text(group.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                    if group == .appStore {
                        Button("Open App Store") { NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!) }.controlSize(.small)
                    }
                }
                ForEach(rows) { row($0) }
            }
        } header: {
            Button {
                opened.formSymmetricDifference([group])
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 10)
                    Text(group.title)
                    Text(rows.count, format: .number).monospacedDigit().foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(Text(isOpen ? "Open" : "Closed"))
        }
    }

    private func row(_ row: AppUpdatesModel.Row) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: row.app.path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: row.app.name).lineLimit(1).truncationMode(.middle)
                    if row.offer?.isMajor == true {
                        Text("Major version").badge(in: Theme.warning).fixedSize().help("The first number of the version is higher. It may have to be paid for.")
                    }
                }
                caption(row).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let offer = row.offer { button(offer, for: row.app) }
            Menu {
                menu(row)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text("More about \(row.app.name)"))
        }
        .padding(.vertical, 2)
        .contextMenu { menu(row) }
    }

    /// "2.3 → 2.4 · Homebrew catalogue", or why there is no answer.
    private func caption(_ row: AppUpdatesModel.Row) -> Text {
        switch row.verdict {
        case .update(let offer), .ignored(let offer):
            Text(verbatim: "\(row.app.shownVersion) → \(offer.version) · ")
                + (offer.source == .feed ? Text("From the app's own feed") : Text("Homebrew catalogue"))
        case .unknown(.feedNotSecure): Text("\(row.app.shownVersion) · Its feed isn't sent over a secure connection")
        case .unknown(.feedUnreadable): Text("\(row.app.shownVersion) · Its feed couldn't be read")
        case .unknown(.notComparable): Text("\(row.app.shownVersion) · The versions can't be compared")
        case .notChecked: Text("\(row.app.shownVersion) · Not checked")
        case .unknown(.noSource), .current, .appStore: Text(verbatim: row.app.shownVersion)
        }
    }

    @ViewBuilder
    private func button(_ offer: UpdateCheck.Offer, for app: InstalledAppInfo) -> some View {
        SwiftUI.Group {
            switch offer.action {
            case .openApp:
                Button("Open App") { model.perform(offer.action, for: app) }.help("The app has an updater of its own.")
            case .copyCommand(let command):
                Button(copied == app.path ? "Copied" : "Copy Command") {
                    model.perform(offer.action, for: app)
                    copied = app.path
                }
                .help(Text(verbatim: command))
            case .openPage(let url):
                Button("Open Download Page") { model.perform(offer.action, for: app) }.help(Text(verbatim: url.absoluteString))
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    @ViewBuilder
    private func menu(_ row: AppUpdatesModel.Row) -> some View {
        if row.offer != nil { Button("Ignore This Version") { model.ignore(row) } }
        switch row.verdict {
        case .ignored: Button("Stop Ignoring This Version") { model.stopIgnoring(row) }
        case .notChecked: Button("Check This App Again") { model.setExcluded(false, row) }
        case .appStore: EmptyView()
        default: Button("Don't Check This App") { model.setExcluded(true, row) }
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.app.path)]) }
    }

    private func note(_ text: Text, isBusy: Bool = false, isWarning: Bool = false) -> some View {
        HStack(spacing: 8) {
            if isBusy { ProgressView().controlSize(.small) }
            if isWarning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning) }
            text.font(.caption).foregroundStyle(isWarning ? Theme.warning : Theme.secondaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }
}
