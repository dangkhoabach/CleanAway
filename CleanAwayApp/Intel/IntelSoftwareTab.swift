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
    @Environment(\.locale) private var locale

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
            if model.facts.isRosettaInstalled {
                note(Text("Rosetta is installed on this Mac."), systemImage: "checkmark", color: Theme.good)
            } else {
                note(Text("Rosetta isn't installed: nothing below can run until it is. macOS offers to install it when an Intel app is opened."),
                     systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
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
        Text(count == 1
            ? "macOS 28, the next major version of macOS, will no longer run it. Apple has not said when it arrives; it is expected in autumn 2027."
            : "macOS 28, the next major version of macOS, will no longer run them. Apple has not said when it arrives; it is expected in autumn 2027.")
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
            if let row = row(ids) { show(row) }
        }
    }

    private func row(_ ids: Set<Row.ID>) -> Row? {
        model.sections.lazy.flatMap(\.rows).first { ids.contains($0.id) }
    }

    private func section(_ section: IntelSoftwareModel.Section) -> some View {
        let isOpen = !closed.contains(section.group)
        return SwiftUI.Section {
            if isOpen {
                if let detail = Self.detail(of: section.group) {
                    Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).selectionDisabled()
                }
                ForEach(section.rows) { row in
                    IntelSoftwareRow(row: row, group: section.group, isRunning: row.things.contains { model.facts.running.contains($0.id) },
                                     show: { show(row) }, menu: { menu(row) })
                        .selectionBackground(selection == row.id)
                }
            }
        } header: {
            header(Self.title(of: section.group), count: section.count, isOpen: isOpen) { closed.formSymmetricDifference([section.group]) }
        }
    }

    private func header(_ title: LocalizedStringKey, count: Int?, isOpen: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 10)
                Text(title)
                if let count { Text(count, format: .number).monospacedDigit().foregroundStyle(Theme.secondaryText) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(isOpen ? "Open" : "Closed"))
    }

    static func title(of group: Group) -> LocalizedStringKey {
        switch group {
        case .stops: "Stops working with macOS 28"
        case .needsRosettaToLoad: "Plug-ins that need Rosetta to load"
        case .mayKeepWorking: "Games: may keep working"
        case .check: "To check"
        case .noLongerOfUse: "No longer of use"
        case .kept: "Kept for now"
        }
    }

    static func detail(of group: Group) -> LocalizedStringKey? {
        switch group {
        case .stops, .needsRosettaToLoad: nil
        case .mayKeepWorking: "Apple says older games keep running in macOS 28, without saying which."
        case .check: "CleanAway can't tell whether macOS 28 ends these."
        case .noLongerOfUse: "This Mac doesn't use these, with Rosetta or without."
        case .kept: "You chose to keep these for now, so they aren't counted."
        }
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
        Button("Show in Finder") { show(row) }
    }

    private func show(_ row: Row) {
        NSWorkspace.shared.activateFileViewerSelecting(row.paths.map { URL(fileURLWithPath: $0) })
    }

    // MARK: - Below the list

    private var footer: some View {
        SwiftUI.Section {
            if isFooterOpen {
                VStack(alignment: .leading, spacing: 8) {
                    Text("iPhone and iPad apps, Windows programs, what belongs to macOS itself, disk images, what is inside installer packages, other disks, the Trash, apps in Documents, Desktop, Downloads and iCloud Drive, and what is inside virtual machines.")
                    if model.facts.runsLinux {
                        Text("Linux containers and virtual machines aren't affected: macOS 27 translates Intel code for them by itself.")
                    }
                    if model.facts.isSpotlightMissing {
                        Text("Spotlight named no app: it is turned off or still indexing. Only apps in the Applications folders were looked at.")
                    }
                    if !model.facts.unread.isEmpty {
                        Text("macOS didn't let CleanAway look for installers in: \(model.facts.unread.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))")
                    }
                    if !model.facts.partlyLookedAt.isEmpty {
                        Text("So large that only a part of their files was looked at: \(model.facts.partlyLookedAt.map(IntelSoftwareModel.name).joined(separator: ", "))")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .selectionDisabled()
            }
        } header: {
            header("What this page doesn't look at", count: nil, isOpen: isFooterOpen) { isFooterOpen.toggle() }
        }
    }
}
