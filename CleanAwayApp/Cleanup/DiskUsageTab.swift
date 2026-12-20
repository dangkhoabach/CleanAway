import AppKit
import CleanAwayCore
import SwiftUI

/// What fills a folder, largest first, each folder opened in place. Only the
/// user's own things outside `~/Library` go to the Trash from here; an app's
/// data, caches, build folders and device backups point to the page that
/// cleans them, and the rest is only looked at. What is in iCloud Drive can
/// also lose its download and stay in iCloud.
struct DiskUsageTab: View {
    typealias Node = DiskUsage.Node

    @Bindable var model = DiskUsageModel.shared
    @State private var confirming: Node?

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Folder", selection: $model.rootPath) {
                ForEach(model.roots) { Text(LocalizedStringKey($0.title)).tag($0.path) }
            }
            .fixedSize()
            .disabled(model.isScanning)

            Spacer()

            if model.isScanning {
                ProgressView().controlSize(.small)
                Button("Stop") { model.cancelScan() }
            } else {
                Button("Scan") { model.startScan() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            measuring
        } else if !model.hasScanned {
            ContentUnavailableView(
                "No scan yet",
                systemImage: "chart.pie",
                description: Text("Shows what fills the folder, largest first, and opens each folder inside it. Press Scan.")
            )
        } else if let folder = model.folder {
            VStack(spacing: 0) {
                breadcrumb(folder)
                snapshots
                Divider()
                if folder.children.isEmpty, folder.smallerCount == 0 {
                    ContentUnavailableView("Empty", systemImage: "folder", description: Text("Nothing in this folder takes space."))
                } else {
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
                Text("macOS doesn't let CleanAway read this folder. With Full Disk Access it can.")
            } actions: {
                Button("Open Settings…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
            }
        }
    }

    /// The items of the root as they are measured, largest first.
    private var measuring: some View {
        let rows = model.measured.sorted(by: Node.largestFirst)
        return VStack(spacing: 0) {
            HStack {
                Text("Measuring… \(CleanupViewModel.formatBytes(rows.reduce(0) { $0 + $1.bytes })) so far")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                crumb(Text(verbatim: name), depth: index + 1)
            }
            Spacer(minLength: 12)
            Text(CleanupViewModel.formatBytes(folder.bytes))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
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
            .foregroundStyle(.secondary)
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
                .buttonStyle(.link)
        } else {
            title.fontWeight(.semibold)
        }
    }

    private func row(_ node: Node, in folder: Node) -> some View {
        let action = model.action(for: node)
        let app = model.app(for: node)
        let path = model.path(of: node)
        let isInICloud = model.inICloud.contains(path)
        let share = folder.bytes > 0 ? Double(node.bytes) / Double(folder.bytes) : 0
        let opens = node.kind == .folder && node.isReadable && (!node.children.isEmpty || node.smallerCount > 0)
        return HStack(spacing: 10) {
            icon(node)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: app?.name ?? node.name).lineLimit(1).truncationMode(.middle)
                    if isInICloud {
                        Image(systemName: "icloud").foregroundStyle(.secondary).help("In iCloud Drive")
                    }
                    if let app, app.name != node.name {
                        Text(verbatim: node.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                // One width on every row, whatever buttons it has, so the bars compare.
                ShareBar(share: share).frame(width: 180)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            pageButton(action, app: app)
            size(node)
            Group {
                // Rounded down to 0% it would read as taking nothing.
                if share > 0, share < 0.005 {
                    Text(verbatim: "<1%")
                } else {
                    Text(share, format: .percent.precision(.fractionLength(0)))
                }
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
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
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
            if isInICloud {
                Divider()
                Button("Remove Download") { Task { await model.removeDownload(node) } }
                    .disabled(model.isMoving)
            }
            if action == .moveToTrash {
                Divider()
                Button("Move to Trash…") { confirming = node }
                    .disabled(model.isMoving)
            }
        }
    }

    /// The page that cleans what the row holds, when another page does.
    @ViewBuilder
    private func pageButton(_ action: DiskUsage.Action, app: AppFootprint?) -> some View {
        switch action {
        case .open(.uninstall):
            if let app {
                Button("Uninstall…") { openUninstall(app) }.controlSize(.small)
            }
        case .open(.junkFiles):
            Button("Open in Junk Files") { AppNavigationState.shared.sidebarSelection = .junk }.controlSize(.small)
        case .open(.projects):
            Button("Open in Projects") { AppNavigationState.shared.sidebarSelection = .projects }.controlSize(.small)
        case .open(.deviceBackups):
            Button("Open in Device Backups") {
                CleanupViewModel.shared.largeFilesMode = .backups
                AppNavigationState.shared.sidebarSelection = .largeFiles
            }
            .controlSize(.small)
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
            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 20)
            Text("\(folder.smallerCount) smaller items").foregroundStyle(.secondary)
            Spacer()
            Text(CleanupViewModel.formatBytes(folder.smallerBytes))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
            // Lines up with the rows' percent and arrow.
            Color.clear.frame(width: 40 + 10 + 16, height: 1)
        }
    }

    private func icon(_ node: Node) -> some View {
        let name = switch node.kind {
        case .file: "doc"
        case .folder: node.isReadable ? "folder" : "lock"
        case .package: node.name.hasSuffix(".app") ? "app" : "shippingbox"
        }
        return Image(systemName: name).foregroundStyle(.secondary).frame(width: 20)
    }

    @ViewBuilder
    private func size(_ node: Node) -> some View {
        if node.isReadable {
            Text(CleanupViewModel.formatBytes(node.bytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        } else {
            Button("Needs Full Disk Access") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
                .buttonStyle(.link)
                .font(.caption)
                .help("Open Settings…")
        }
    }
}

/// How much of its folder an item takes.
private struct ShareBar: View {
    let share: Double

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(Color.accentColor).frame(width: geometry.size.width * min(max(share, 0), 1))
                }
            }
            .accessibilityHidden(true)
    }
}
