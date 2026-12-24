import AppKit
import CleanAwayCore
import SwiftUI

/// What fills a folder, each folder opened in place: as a map, where a tile
/// takes as much room as its item takes of the folder, or as a list, largest
/// first. This Mac can also be sorted into kinds. All of them show the sizes
/// of the same scan. Only the
/// user's own things outside `~/Library` go to the Trash from here; an app's
/// data, caches, build folders and device backups point to the page that
/// cleans them, and the rest is only looked at. What is in iCloud Drive can
/// also lose its download and stay in iCloud.
struct DiskUsageTab: View {
    typealias Node = DiskUsage.Node

    private enum Display: String { case map, list, kinds }

    @Bindable var model = DiskUsageModel.shared
    @AppStorage("diskUsageDisplay") private var chosenDisplay = Display.map
    @State private var confirming: Node?
    /// The item whose details show beside the map; the largest until one is picked.
    @State private var picked: String?
    /// Too narrow for every control with its words, which macOS would then
    /// move into a menu.
    @State private var isNarrow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    /// Kinds are for This Mac only; any other folder shows its map.
    private var display: Display { chosenDisplay == .kinds && model.breakdown == nil ? .map : chosenDisplay }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { isNarrow = $0 }
            .toolbar { controls }
            .onChange(of: model.trail) { picked = nil }
            .onChange(of: model.rootPath) { picked = nil }
        .confirmationDialog(
            "Move \(confirming?.name ?? "") to the Trash?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { node in
            Button("Move to Trash", role: .destructive) { Task { await model.moveToTrash(node) } }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text("\(CleanupViewModel.formatBytes(node.bytes)). It stays recoverable from the Trash until you empty it.")
        }
    }

    @ToolbarContentBuilder
    private var controls: some ToolbarContent {
        ToolbarGap()
        ToolbarItem(placement: .primaryAction) {
            Picker("Folder", selection: $model.rootPath) {
                ForEach(model.roots) { Text(LocalizedStringKey($0.title)).tag($0.path) }
            }
            .padding(.horizontal, 6)
            .disabled(model.isScanning)
            .help("Folder")
        }
        if model.folder != nil {
            ToolbarItem(placement: .primaryAction) {
                Picker("Show as", selection: Binding(get: { display }, set: { chosenDisplay = $0 })) {
                    Text("Map").tag(Display.map)
                    Text("List").tag(Display.list)
                    if model.breakdown != nil { Text("Categories").tag(Display.kinds) }
                }
                .pickerStyle(.segmented)
                .help("Show as")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            if model.isScanning {
                Button {
                    model.cancelScan()
                } label: {
                    Text("Stop").padding(.horizontal, 6)
                }
            } else {
                Button {
                    model.startScan()
                } label: {
                    let label = Label(model.hasScanned ? "Scan Again" : "Scan", systemImage: "arrow.clockwise")
                    if isNarrow, model.hasScanned {
                        label.labelStyle(.iconOnly)
                    } else {
                        label.labelStyle(.titleAndIcon).padding(.horizontal, 6)
                    }
                }
                .help(model.hasScanned ? "Scan Again" : "Scan")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            measuring
        } else if !model.hasScanned {
            ContentUnavailableView {
                Label("No scan yet", systemImage: "chart.pie")
            } description: {
                Text("Shows what fills the folder, largest first, and opens each folder inside it. Press Scan.").foregroundStyle(Theme.secondaryText)
            } actions: {
                MainButton("Scan") { model.startScan() }.controlSize(.large)
            }
        } else if display == .kinds, let breakdown = model.breakdown {
            VStack(spacing: 0) {
                snapshots.padding(.top, 4)
                StorageKindsView(model: model, breakdown: breakdown) { path in
                    model.reveal(path)
                    chosenDisplay = .map
                }
            }
        } else if let folder = model.folder {
            VStack(spacing: 0) {
                breadcrumb(folder)
                snapshots
                if folder.children.isEmpty, folder.smallerCount == 0 || display == .map && folder.bytes == 0 {
                    ContentUnavailableView("Empty", systemImage: "folder", description: Text("Nothing in this folder takes space.").foregroundStyle(Theme.secondaryText))
                        .frame(maxHeight: .infinity)
                } else if display == .map {
                    mapPage(folder)
                } else {
                    Divider()
                    List {
                        ForEach(folder.children, id: \.name) { row($0, in: folder) }
                        if folder.smallerCount > 0 { smallerRow(folder) }
                    }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Needs Full Disk Access", systemImage: "lock")
            } description: {
                Text("macOS doesn't let CleanAway read this folder. With Full Disk Access it can.").foregroundStyle(Theme.secondaryText)
            } actions: {
                Button("Open Settings…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
            }
        }
    }

    /// The items of the root as they are measured, largest first.
    private var measuring: some View {
        let rows = model.measured.sorted(by: Node.largestFirst)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Measuring… \(CleanupViewModel.formatBytes(rows.reduce(0) { $0 + $1.bytes })) so far")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            Divider()
            List(rows, id: \.name) { node in
                HStack(spacing: 10) {
                    icon(node)
                    Text(verbatim: node.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    size(node)
                }
            }
        }
    }

    private func breadcrumb(_ folder: Node) -> some View {
        HStack(spacing: 4) {
            crumb(Text(LocalizedStringKey(model.rootTitle)), depth: 0)
            ForEach(Array(model.trail.enumerated()), id: \.offset) { index, name in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.tertiaryText)
                crumb(Text(verbatim: name), depth: index + 1)
            }
            Spacer(minLength: 12)
            Text(folder.itemCount == 1
                 ? "\(CleanupViewModel.formatBytes(folder.bytes)) in 1 item"
                 : "\(CleanupViewModel.formatBytes(folder.bytes)) in \(folder.itemCount) items")
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    /// With This Mac: they take space the folders don't show.
    @ViewBuilder
    private var snapshots: some View {
        if model.rootPath == DiskUsageModel.thisMac.path, let dates = model.snapshotDates {
            Group {
                if let oldest = dates.first {
                    Text("Time Machine local snapshots: \(dates.count), the oldest from \(oldest, format: .dateTime.day().month().year()). macOS removes them by itself when it needs the space.")
                } else {
                    Text("Time Machine local snapshots: none")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
    }

    /// A folder above the one shown goes back to it; the one shown is only named.
    @ViewBuilder
    private func crumb(_ title: Text, depth: Int) -> some View {
        if depth < model.trail.count {
            Button { model.goUp(to: depth) } label: { title }
                .linkButton()
        } else {
            title.fontWeight(.semibold).foregroundStyle(Theme.accentText)
        }
    }

    private func row(_ node: Node, in folder: Node) -> some View {
        let action = model.action(for: node)
        let app = model.app(for: node)
        let path = model.path(of: node)
        let isInICloud = model.inICloud.contains(path)
        let share = folder.share(of: node.bytes)
        let opens = opens(node)
        return HStack(spacing: 10) {
            icon(node)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: app?.name ?? node.name).lineLimit(1).truncationMode(.middle)
                    if isInICloud {
                        Image(systemName: "icloud").foregroundStyle(Theme.secondaryText).help("In iCloud Drive")
                    }
                    if let app, app.name != node.name {
                        Text(verbatim: node.name).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1).truncationMode(.middle)
                    }
                }
                // One width on every row, whatever buttons it has, so the bars compare.
                ShareBar(share: share).frame(width: 180)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            pageButton(action, app: app).controlSize(.small)
            size(node)
            Text(verbatim: percent(share))
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 40, alignment: .trailing)
            .opacity(node.isReadable ? 1 : 0)
            Button { model.open(node) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .help("Show what is inside")
                .opacity(opens ? 1 : 0)
                .disabled(!opens)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if opens { model.open(node) } }
        .help(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu { menu(node) }
    }

    private func opens(_ node: Node) -> Bool {
        node.kind == .folder && node.isReadable && node.itemCount > 0
    }

    private func percent(_ share: Double) -> String { Self.percent(share, locale: locale) }

    static func percent(_ share: Double, locale: Locale) -> String {
        // Rounded down to 0% it would read as taking nothing.
        share > 0 && share < 0.005 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    private func showInFinder(_ node: Node) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.path(of: node))])
    }

    @ViewBuilder
    private func menu(_ node: Node) -> some View {
        if opens(node) { Button("Open") { model.open(node) } }
        Button("Show in Finder") { showInFinder(node) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.path(of: node), forType: .string)
        }
        if model.inICloud.contains(model.path(of: node)) {
            Divider()
            Button("Remove Download") { Task { await model.removeDownload(node) } }
                .disabled(model.isMoving)
        }
        if model.action(for: node) == .moveToTrash {
            Divider()
            Button("Move to Trash…") { confirming = node }
                .disabled(model.isMoving)
        }
    }

    // MARK: - Map

    /// The map, with the details and the list beside it where there is room.
    private func mapPage(_ folder: Node) -> some View {
        let selected = folder.children.first { $0.name == picked }
        return GeometryReader { geometry in
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 12) {
                    map(folder, selected: geometry.size.width >= 800 ? selected ?? folder.children.first : selected)
                    unreadableNote(folder)
                    if geometry.size.width < 800, let selected { details(selected) }
                }
                if geometry.size.width >= 800 {
                    VStack(spacing: 14) {
                        if let node = selected ?? folder.children.first { details(node) }
                        sideList(folder, selected: selected ?? folder.children.first)
                    }
                    .frame(width: 320)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private func map(_ folder: Node, selected: Node?) -> some View {
        // One that can't be read has no size to draw; the note under the map names them.
        let nodes = folder.children.filter { $0.bytes > 0 }
        let ready = OverviewModel.shared.ready
        // The fade needs a container that stays while the map in it is replaced.
        return ZStack {
            GeometryReader { geometry in
                let frame = CGRect(origin: .zero, size: geometry.size).insetBy(dx: -Tile.gap / 2, dy: -Tile.gap / 2)
                let map = TreemapLayout.map(of: nodes.map(\.bytes), restBytes: folder.smallerBytes, in: frame, minimum: Tile.legible)
                ForEach(Array(zip(nodes, map.items).enumerated()), id: \.element.0.name) { index, item in
                    tile(item.0, frame: item.1, color: TileColor.cycle[index % TileColor.cycle.count], ready: ready, isSelected: item.0 == selected)
                }
                // Thinner than this it is only a line; the list has its items.
                if let rest = map.rest, min(rest.width, rest.height) >= 14 {
                    Tile(title: Text("\(nodes.count - map.items.count + folder.smallerCount) smaller items"), systemImage: "ellipsis",
                         amount: CleanupViewModel.formatBytes(map.restBytes), color: .rest, frame: rest) { chosenDisplay = .list }
                }
            }
            .id(model.trail)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.trail)
    }

    private func readyBytes(_ node: Node, of ready: [JunkTarget.ReadyLocation]) -> Int64 {
        min(OverviewModel.readyBytes(in: model.path(of: node), of: ready), node.bytes)
    }

    /// A press opens a folder; anything else is picked, to show its details.
    private func tile(_ node: Node, frame: CGRect, color: TileColor, ready: [JunkTarget.ReadyLocation], isSelected: Bool) -> some View {
        let readyBytes = readyBytes(node, of: ready)
        let detail: Text? = readyBytes > 0 ? Text("\(CleanupViewModel.formatBytes(readyBytes)) ready to clean")
            : node.itemCount > 1 ? Text("\(node.itemCount) items") : node.itemCount == 1 ? Text("1 item") : nil
        return Tile(title: Text(verbatim: model.app(for: node)?.name ?? node.name), systemImage: symbol(node),
                    amount: CleanupViewModel.formatBytes(node.bytes), detail: detail,
                    color: readyBytes > 0 && readyBytes >= node.bytes / 2 ? .ready : color,
                    frame: frame, isSelected: isSelected) {
            if opens(node) { model.open(node) } else { picked = node.name }
        }
        .contextMenu { menu(node) }
    }

    @ViewBuilder
    private func unreadableNote(_ folder: Node) -> some View {
        let count = folder.children.filter { !$0.isReadable }.count
        if count > 0 {
            HStack(spacing: 8) {
                Label("\(count) folders here need Full Disk Access to be measured.", systemImage: "lock")
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Open Settings…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
                    .controlSize(.small)
            }
            .font(.callout)
        }
    }

    /// What the item is, and what can be done with it.
    private func details(_ node: Node) -> some View {
        let action = model.action(for: node)
        let app = model.app(for: node)
        let ready = readyBytes(node, of: OverviewModel.shared.ready)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: symbol(node)).foregroundStyle(Theme.accentText)
                    Text(verbatim: app?.name ?? node.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if model.inICloud.contains(model.path(of: node)) {
                        Image(systemName: "icloud").foregroundStyle(Theme.secondaryText).help("In iCloud Drive")
                            .accessibilityLabel(Text("In iCloud Drive"))
                    }
                }
                Text(explanation(node, action: action, app: app, ready: ready))
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(6)
            }
            // What cleans it goes under the other two where one line is too short.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    lookButtons(node)
                    cleanButton(node, action: action, app: app, ready: ready)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { lookButtons(node) }
                    cleanButton(node, action: action, app: app, ready: ready)
                }
            }
            .controlSize(.large)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder
    private func lookButtons(_ node: Node) -> some View {
        if opens(node) { Button("Open") { model.open(node) }.sideButton() }
        Button("Show in Finder") { showInFinder(node) }.sideButton()
    }

    @ViewBuilder
    private func cleanButton(_ node: Node, action: DiskUsage.Action, app: AppFootprint?, ready: Int64) -> some View {
        if action == .moveToTrash {
            Button("Move to Trash…") { confirming = node }.sideButton().disabled(model.isMoving)
        } else {
            // A folder that is only looked at can still hold what Junk Files cleans.
            pageButton(action == .lookOnly && ready > 0 ? .open(.junkFiles) : action, app: app).sideButton()
        }
    }

    private func explanation(_ node: Node, action: DiskUsage.Action, app: AppFootprint?, ready: Int64) -> LocalizedStringKey {
        guard node.isReadable else { return "macOS doesn't let CleanAway read this folder. With Full Disk Access it can." }
        switch action {
        case .moveToTrash: return "Your own files. Nothing goes to the Trash until you confirm it."
        case .open(.junkFiles): return "Files apps make again as they need them. Junk Files cleans them and leaves what is in use."
        case .open(.projects): return "Holds a git repository. Projects finds the build folders in it that can go."
        case .open(.deviceBackups): return "iPhone and iPad backups. Device Backups shows each one with its date."
        case .open(.uninstall): return app == nil
            ? "What an app keeps: settings, saved data, offline copies. Remove it from the app itself, not from here."
            : "An app or what it keeps. Uninstall removes the app together with its files."
        case .lookOnly where ready > 0:
            return "Junk Files can clean \(CleanupViewModel.formatBytes(ready)) of it. The rest is kept by macOS or by apps, and is only shown here."
        case .lookOnly: return "Kept by macOS or by apps. It is only shown here: remove things from the app that made them."
        }
    }

    /// Every item kept, the same sizes as the tiles.
    private func sideList(_ folder: Node, selected: Node?) -> some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(folder.children, id: \.name) { node in
                    SideRow(symbol: symbol(node), name: Text(verbatim: node.name), amount: node.isReadable ? CleanupViewModel.formatBytes(node.bytes) : "–",
                            percent: node.isReadable ? percent(folder.share(of: node.bytes)) : "", isSelected: node == selected) { picked = node.name }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { if opens(node) { model.open(node) } })
                        .contextMenu { menu(node) }
                }
                if folder.smallerCount > 0 {
                    SideRow(symbol: "ellipsis", name: Text("\(folder.smallerCount) smaller items"), amount: CleanupViewModel.formatBytes(folder.smallerBytes),
                            percent: percent(folder.share(of: folder.smallerBytes)), isSelected: false) { chosenDisplay = .list }
                }
            }
            .padding(8)
        }
        .frame(maxHeight: .infinity)
        .card()
    }

    /// The page that cleans what the row holds, when another page does.
    @ViewBuilder
    private func pageButton(_ action: DiskUsage.Action, app: AppFootprint?) -> some View {
        switch action {
        case .open(.uninstall):
            if let app {
                Button("Uninstall…") { openUninstall(app) }
            }
        case .open(.junkFiles):
            Button("Open in Junk Files") { AppNavigationState.shared.sidebarSelection = .junk }
        case .open(.projects):
            Button("Open in Projects") { AppNavigationState.shared.sidebarSelection = .projects }
        case .open(.deviceBackups):
            Button("Open in Device Backups") {
                CleanupViewModel.shared.largeFilesMode = .backups
                AppNavigationState.shared.sidebarSelection = .largeFiles
            }
        case .moveToTrash, .lookOnly:
            EmptyView()
        }
    }

    private func openUninstall(_ app: AppFootprint) {
        AppNavigationState.shared.sidebarSelection = .uninstall
        Task { await CleanupViewModel.shared.prepareUninstall(URL(fileURLWithPath: app.path)) }
    }

    private func smallerRow(_ folder: Node) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "ellipsis").foregroundStyle(Theme.secondaryText).frame(width: 20)
            Text("\(folder.smallerCount) smaller items").foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(CleanupViewModel.formatBytes(folder.smallerBytes))
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 80, alignment: .trailing)
            // Lines up with the rows' percent and arrow.
            Color.clear.frame(width: 40 + 10 + 16, height: 1)
        }
    }

    private func symbol(_ node: Node) -> String {
        switch node.kind {
        case .file: "doc"
        case .folder: node.isReadable ? "folder" : "lock"
        case .package: node.name.hasSuffix(".app") ? "app" : "shippingbox"
        }
    }

    private func icon(_ node: Node) -> some View {
        Image(systemName: symbol(node)).foregroundStyle(Theme.secondaryText).frame(width: 20)
    }

    @ViewBuilder
    private func size(_ node: Node) -> some View {
        if node.isReadable {
            Text(CleanupViewModel.formatBytes(node.bytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        } else {
            Button("Needs Full Disk Access") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
                .linkButton()
                .font(.caption)
                .help("Open Settings…")
        }
    }
}

private extension DiskUsage.Node {
    /// The items right in the folder, the smaller ones counted too.
    var itemCount: Int { children.count + smallerCount }

    func share(of part: Int64) -> Double { bytes > 0 ? Double(part) / Double(bytes) : 0 }
}

/// A line of the list beside the map.
private struct SideRow: View {
    let symbol: String
    let name: Text
    let amount: String
    let percent: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(isSelected ? Theme.accentText : Theme.secondaryText)
                    .frame(width: 18)
                name.fontWeight(isSelected ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(verbatim: amount).fontWeight(.medium).fixedSize()
                Text(verbatim: percent).font(.callout).foregroundStyle(Theme.secondaryText).frame(width: 34, alignment: .trailing)
            }
            .monospacedDigit()
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .background(isSelected ? Theme.selection : isHovered ? Theme.text.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// How much of its folder an item takes.
struct ShareBar: View {
    let share: Double

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(Theme.accent).frame(width: geometry.size.width * min(max(share, 0), 1))
                }
            }
            .accessibilityHidden(true)
    }
}
