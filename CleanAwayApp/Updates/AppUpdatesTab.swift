import AppKit
import CleanAwayCore
import SwiftUI

/// Which apps have a newer version, and the way to it: from here, when
/// CleanAway can prove that the download is the maker's; else the app's own
/// updater, the command of Homebrew or the maker's page. Until the user
/// turns the page on, it only says what it would ask the network for.
struct AppUpdatesTab: View {
    private let model: AppUpdatesModel
    @Bindable private var settings = SettingsViewModel.shared
    @State private var opened: Set<Group>
    /// The app whose command was just copied.
    @State private var copied: String?
    @State private var confirming: AppUpdatesModel.Row?
    @State private var confirmingAll: [AppUpdatesModel.Row]?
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
        // Deleted for good from the bar below the page: past going back.
        .onChange(of: CleanupViewModel.shared.movedToTrashBytes) { Task { await model.reload() } }
        .confirmationDialog(
            "Update \(confirming?.app.name ?? "") to \(confirming?.offer?.version ?? "")?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { row in
            Button("Update") { model.install(row) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            confirmation(row)
        }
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
                Text("CleanAway can tell you, and update many of them when you ask, one at a time. The others it takes to their own way of updating. To find out, it goes online:")
                    .foregroundStyle(Theme.secondaryText)
                VStack(alignment: .leading, spacing: 12) {
                    point("list.bullet.rectangle", "It downloads the public list of all Homebrew casks from formulae.brew.sh and compares it with your apps on this Mac.")
                    point("dot.radiowaves.left.and.right", "For an app that names its own update feed, it reads that feed from the app's maker, as the app does when it checks by itself.")
                    point("arrow.down.circle", "When you press Update, it downloads that app's new version from its maker.")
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
                    HStack {
                        Text("Updates available: \(model.updates.count)")
                        Spacer(minLength: 8)
                        updateAll.padding(.vertical, 4)
                    }
                }
                if !model.replaced.isEmpty {
                    Section {
                        ForEach(model.replaced) { replacedRow($0) }
                    } header: {
                        Text("Updated by CleanAway")
                    }
                }
                ForEach(Group.allCases, id: \.self) { group in
                    let rows = model.rows.filter { Self.group(of: $0.verdict) == group }
                    if !rows.isEmpty { section(group, rows: rows) }
                }
            }
        }
    }

    @ViewBuilder
    private var updateAll: some View {
        if !model.waiting.isEmpty {
            Button("Stop") { model.stopInstalling() }.controlSize(.small).fixedSize()
        } else if model.updatable.count > 1 {
            Button("Update All…") { confirmingAll = model.updatable }
                .controlSize(.small)
                .fixedSize()
                .disabled(model.installing != nil)
                .confirmationDialog(
                    "Update \(confirmingAll?.count ?? 0) apps?",
                    isPresented: Binding(get: { confirmingAll != nil }, set: { if !$0 { confirmingAll = nil } }),
                    titleVisibility: .visible,
                    presenting: confirmingAll
                ) { rows in
                    Button("Update All") { model.installAll(rows) }
                    Button("Cancel", role: .cancel) {}
                } message: { rows in
                    confirmation(ofAll: rows)
                }
        }
    }

    private func confirmation(ofAll rows: [AppUpdatesModel.Row]) -> Text {
        let names = CleanupViewModel.listed(rows.map(\.app.name)).joined(separator: ", ")
        let text = Text(verbatim: names + "\n\n")
            + Text("One after the other, CleanAway downloads each from its maker, checks it and puts it in place. The versions before go to the Trash. An app that is open is left as it is, so quit those first.")
        return model.updates.contains { $0.offer?.isMajor == true }
            ? text + Text(verbatim: "\n\n") + Text("New major versions aren't included, as they may have to be paid for.") : text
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
                failure(row.app.path)
            }
            Spacer(minLength: 8)
            if let installing = model.installing, installing.path == row.app.path {
                progress(installing.step)
            } else if model.waiting.contains(row.app.path) {
                Text("Waiting…").font(.caption).foregroundStyle(Theme.secondaryText).fixedSize()
            } else if row.offer?.download != nil {
                Button("Update…") { confirming = row }.controlSize(.small).fixedSize().disabled(model.installing != nil)
            } else if let offer = row.offer {
                button(offer, for: row.app)
            }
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

    private func confirmation(_ row: AppUpdatesModel.Row) -> Text {
        let text = Text("CleanAway downloads it from \(row.offer?.download?.url.host() ?? ""), checks that it comes from the maker of the app you have, and puts it in its place. Version \(row.app.shownVersion) goes to the Trash.")
        return row.offer?.isMajor == true ? text + Text(verbatim: "\n\n") + Text("This is a new major version. It may have to be paid for.") : text
    }

    private func progress(_ step: AppInstaller.Step) -> some View {
        HStack(spacing: 8) {
            switch step {
            case .downloading(let part):
                if let part {
                    Text(part, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    ProgressView(value: part).frame(width: 90)
                } else {
                    Text("Downloading…")
                    ProgressView().controlSize(.small)
                }
            case .checking:
                Text("Checking…")
                ProgressView().controlSize(.small)
            case .replacing:
                Text("Replacing…")
                ProgressView().controlSize(.small)
            }
            if step != .replacing {
                Button { model.cancelInstall() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Cancel")
                    .accessibilityLabel(Text("Cancel"))
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.secondaryText)
        .fixedSize()
    }

    @ViewBuilder
    private func failure(_ path: String) -> some View {
        if let failure = model.failures[path] {
            Text(Self.reason(failure)).font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func reason(_ failure: AppInstaller.Failure) -> LocalizedStringKey {
        switch failure {
        case .isRunning: "The app is open. Quit it, then try again."
        case .download: "Not updated: the download didn't finish."
        case .notTheFile: "Not updated: the download isn't the file its maker published."
        case .cannotUnpack: "Not updated: the download couldn't be opened."
        case .notTheApp: "Not updated: the download doesn't hold this app in the version offered."
        case .anotherMaker: "Not updated: the new version isn't signed by the maker of the one you have."
        case .notAccepted: "Not updated: macOS doesn't accept the new version."
        case .wontRun: "Not updated: the new version doesn't run on this Mac."
        case .changedMeanwhile: "Not updated: the app changed in the meantime. Check again."
        case .cannotReplace: "macOS didn't let CleanAway replace the app, which is as it was. You can allow it in System Settings › Privacy & Security › App Management."
        case .placeTaken: "Not updated: something else took the app's place. Your version is in the Trash."
        case .notInTrash: "The version before is no longer in the Trash."
        }
    }

    private func replacedRow(_ app: ReplacedApp) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: app.name).lineLimit(1).truncationMode(.middle)
                Text("\(app.oldVersion) → \(app.newVersion) · Version \(app.oldVersion) is in the Trash")
                    .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                failure(app.path)
            }
            Spacer(minLength: 8)
            if let installing = model.installing, installing.path == app.path {
                progress(installing.step)
            } else {
                Button("Put Back \(app.oldVersion)") { Task { await model.putBack(app) } }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.installing != nil)
            }
        }
        .padding(.vertical, 2)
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
        if let offer = row.offer {
            if offer.download != nil { button(offer, for: row.app) }
            Button("Ignore This Version") { model.ignore(row) }
        }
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
