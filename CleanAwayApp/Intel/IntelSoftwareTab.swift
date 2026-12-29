import AppKit
import CleanAwayCore
import SwiftUI

/// What on this Mac still needs Rosetta, and so ends with macOS 28: apps,
/// their parts, plug-ins, printer software, tools, sorted by how sure that
/// is. Each row says what it rests on.
struct IntelSoftwareTab: View {
    typealias Group = IntelSoftwareModel.Group
    typealias Row = IntelSoftwareModel.Row

    private let model: IntelSoftwareModel
    @State private var closed: Set<Group>
    @State private var isFooterOpen: Bool
    @State private var selection: Row.ID?
    @State private var isNarrow = false
    /// The things about to go to the Trash.
    @State private var confirming: Row?
    @State private var isExporting = false
    @Environment(\.locale) private var locale

    private var words: IntelWords { IntelWords(locale: locale) }

    init(model: IntelSoftwareModel = .shared, closed: Set<Group> = [.noLongerOfUse, .kept], isFooterOpen: Bool = false) {
        self.model = model
        _closed = State(initialValue: closed)
        _isFooterOpen = State(initialValue: isFooterOpen)
    }

    var body: some View {
        SwiftUI.Group {
            if model.awaitsFigures, model.isScanning || model.lookedAt == nil && !model.wasStopped {
                waiting
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { isNarrow = $0 }
        .toolbar { controls }
        .confirmationDialog(
            "Move \(confirming?.name ?? "") to the Trash?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { row in
            Button("Move to Trash", role: .destructive) { Task { await model.moveToTrash(row.things) } }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(verbatim: row.paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n") + "\n\n")
                + Text("They stay recoverable from the Trash until you empty it.")
        }
        .confirmationDialog("Export the list", isPresented: $isExporting, titleVisibility: .visible) {
            Button("Save as a Table (CSV)…") { exporter.save(.csv) }
            Button("Save as Text (Markdown)…") { exporter.save(.markdown) }
            Button("Copy") { exporter.copy() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It names the software found and where on this Mac it is. It stays where you put it: CleanAway sends it nowhere.")
        }
        .onAppear { model.appear() }
        // Nothing runs for a list nobody looks at.
        .onDisappear { model.stop() }
    }

    @ToolbarContentBuilder
    private var controls: some ToolbarContent {
        ToolbarGap()
        PlainToolbarItem(placement: .primaryAction) { lookedAt }
        ToolbarItem(placement: .primaryAction) {
            if model.isScanning {
                button("Stop", systemImage: "xmark") { model.stop() }.keyboardShortcut(.cancelAction)
            } else {
                button("Scan Again", systemImage: "arrow.clockwise") { model.scan(isFresh: true) }.keyboardShortcut("r")
            }
        }
        PlainToolbarItem(placement: .primaryAction) {
            MainButton("Export…", systemImage: "square.and.arrow.up") { isExporting = true }
                .controlSize(.large)
                .keyboardShortcut("e")
                // Half a list would pass for the whole.
                .disabled(model.sections.isEmpty || model.isScanning)
        }
    }

    @ViewBuilder
    private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isNarrow {
                Label(title, systemImage: systemImage).labelStyle(.iconOnly)
            } else {
                Label(title, systemImage: systemImage).labelStyle(.titleAndIcon).padding(.horizontal, 6)
            }
        }
        .help(title)
    }

    @ViewBuilder
    private var lookedAt: some View {
        if model.isScanning {
            ProgressView().controlSize(.small)
        } else if let date = model.lookedAt, !model.wasStopped, !isNarrow {
            TimelineView(.everyMinute) { context in
                if context.date.timeIntervalSince(date) < 60 {
                    Text("Looked just now")
                } else {
                    Text("Looked \(date.formatted(.relative(presentation: .named).locale(locale)))")
                }
            }
            .font(.callout)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize()
            .padding(.trailing, 6)
        }
    }

    private var exporter: IntelReportExporter { IntelReportExporter(model: model, words: words) }

    // MARK: - Above the list

    private var waiting: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
                figure(12).skeletonFigure()
                due(12)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            // Where the list puts the card.
            .padding(.horizontal, 16)
            .padding(.top, 20)
            SkeletonList(hasCheckbox: false, icon: 28, lines: [.body, .caption]) { SkeletonBlock(width: 90, height: 18) }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            figure(model.needed)
            due(model.needed)
            if let rosetta = words.rosetta(model.facts, isPast: model.isPast) {
                note(Text(verbatim: rosetta), systemImage: model.facts.isRosettaInstalled ? "checkmark" : "exclamationmark.triangle.fill",
                     color: model.facts.isRosettaInstalled ? Theme.good : Theme.warning)
            }
            if model.updatesAreOff {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.accentText).accessibilityHidden(true)
                    Button("Turn on App Updates to see which of these have a newer version") { AppNavigationState.shared.sidebarSelection = .appUpdates }
                        .linkButton()
                }
                .font(.caption)
            }
            progress
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func figure(_ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(count, format: .number)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Text(count == 1 ? "thing on this Mac needs Rosetta" : "things on this Mac need Rosetta")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private func due(_ count: Int) -> some View {
        Text(verbatim: words.due(count, isPast: model.isPast))
            .font(.callout)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 640, alignment: .leading)
    }

    private func note(_ text: Text, systemImage: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: systemImage).accessibilityHidden(true)
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(color)
    }

    /// How far the look inside the apps is, or that it was stopped.
    @ViewBuilder
    private var progress: some View {
        if model.isScanning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Looking inside apps: \(model.facts.appsDone) of \(model.facts.apps)").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
        } else if model.wasStopped {
            note(Text("Stopped before the look was finished."), systemImage: "stop.circle", color: Theme.secondaryText)
        }
    }

    private var nothing: some View {
        ContentUnavailableView {
            Label(model.isScanning || model.wasStopped ? "Nothing so far"
                : model.keepsWhatNeedsRosetta ? "Nothing else on this Mac needs Rosetta" : "Nothing on this Mac needs Rosetta", systemImage: "cpu")
        } description: {
            if model.isScanning || model.wasStopped {
                progress
            } else {
                Text("\(model.facts.apps) apps, their parts, plug-ins, printers, background items and command-line tools were looked at.")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    // MARK: - The list

    private var list: some View {
        List(selection: $selection) {
            SwiftUI.Group {
                if model.needed > 0 { card } else { nothing }
            }
            .padding(.vertical, 6)
            .listRowSeparator(.hidden)
            .selectionDisabled()
            ForEach(model.sections) { section($0) }
            footer
        }
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            if let row = row(ids) { menu(row) }
        } primaryAction: { ids in
            if let row = row(ids) { perform(.showInFinder, row) }
        }
    }

    private func row(_ ids: Set<Row.ID>) -> Row? {
        model.sections.lazy.flatMap(\.rows).first { ids.contains($0.id) }
    }

    private func section(_ section: IntelSoftwareModel.Section) -> some View {
        let isOpen = !closed.contains(section.group)
        return SwiftUI.Section {
            if isOpen {
                if let detail = words.detail(of: section.group) {
                    Text(verbatim: detail).font(.caption).foregroundStyle(Theme.secondaryText).selectionDisabled()
                }
                ForEach(section.rows) { row in
                    let deed = model.deeds(for: row)[0]
                    IntelSoftwareRow(row: row, certainty: words.title(of: section.group, isPast: model.isPast), facts: model.facts, button: Self.title(of: deed),
                                     press: { perform(deed, row) }, menu: { menu(row) })
                        .selectionBackground(selection == row.id)
                }
            }
        } header: {
            header(words.title(of: section.group, isPast: model.isPast), count: section.count, isOpen: isOpen) { closed.formSymmetricDifference([section.group]) }
        }
    }

    private func header(_ title: String, count: Int?, isOpen: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 10)
                Text(verbatim: title)
                if let count { Text(count, format: .number).monospacedDigit().foregroundStyle(Theme.secondaryText) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(isOpen ? "Open" : "Closed"))
    }

    @ViewBuilder
    private func menu(_ row: Row) -> some View {
        if !row.things.isEmpty {
            if model.isKept(row.things) {
                Button("Stop Keeping") { Task { await model.setKept(false, row.things) } }
            } else {
                Button("Keep for Now") { Task { await model.setKept(true, row.things) } }
            }
        }
        if let page = row.outlook?.page { Button("Open Maker's Page") { NSWorkspace.shared.open(page) } }
        ForEach(model.deeds(for: row), id: \.self) { deed in
            Button(Self.title(of: deed)) { perform(deed, row) }.disabled(deed == .moveToTrash && model.isMoving)
        }
    }

    static func title(of deed: IntelSoftwareModel.Deed) -> LocalizedStringKey {
        switch deed {
        case .seeUpdate: "See in App Updates"
        case .uninstall: "Uninstall…"
        case .moveToTrash: "Move to Trash…"
        case .showInFinder: "Show in Finder"
        }
    }

    private func perform(_ deed: IntelSoftwareModel.Deed, _ row: Row) {
        switch deed {
        case .seeUpdate: AppNavigationState.shared.sidebarSelection = .appUpdates
        case .uninstall:
            AppNavigationState.shared.sidebarSelection = .uninstall
            Task { await CleanupViewModel.shared.prepareUninstall(URL(fileURLWithPath: row.paths[0])) }
        case .moveToTrash: confirming = row
        case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting(row.paths.map { URL(fileURLWithPath: $0) })
        }
    }

    // MARK: - Below the list

    private var footer: some View {
        SwiftUI.Section {
            if isFooterOpen {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(words.notLookedAt(model.facts), id: \.self) { Text(verbatim: $0) }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .selectionDisabled()
            }
        } header: {
            header(words("What this page doesn't look at"), count: nil, isOpen: isFooterOpen) { isFooterOpen.toggle() }
        }
    }
}
