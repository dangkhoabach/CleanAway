import AppKit
import CleanAwayCore
import SwiftUI

/// What is on This Mac, sorted into kinds: what System Settings shows as one
/// figure, "System Data", taken apart, and the kinds it names. Each kind
/// opens into the folders behind it, and points to the page that deals with
/// it, when one does. Nothing is removed from here.
struct StorageKindsView: View {
    let model: DiskUsageModel
    let breakdown: StorageBreakdown
    /// Shows a folder in the map.
    let showInMap: (String) -> Void
    @State private var expanded: Set<StorageBreakdown.Kind> = []
    @State private var hasFullDiskAccess = JunkCleanerService.trashIsReadable()
    @Environment(\.locale) private var locale

    private typealias Kind = StorageBreakdown.Kind

    private func kinds(isSystemData: Bool) -> [Kind] {
        Kind.allCases.filter { $0.isSystemData == isSystemData && breakdown.bytes[$0] != nil }
            .sorted { breakdown.bytes[$0]! > breakdown.bytes[$1]! }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sorted by CleanAway's own rules. Apple doesn't publish how Storage in System Settings counts, so its figures differ from these.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                systemData
                named
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 22)
        }
    }

    private var systemData: some View {
        let kinds = kinds(isSystemData: true)
        return card("System Data", bytes: kinds.reduce(breakdown.notAccountedFor) { $0 + breakdown.bytes[$1]! }) {
            ForEach(kinds, id: \.self) { kind in
                row(kind)
                Divider()
            }
            line(symbol: "questionmark.folder", title: "Not Accounted For", bytes: breakdown.notAccountedFor,
                 detail: "Used on the disk, but in no folder that could be measured: folders CleanAway can't read, local snapshots, and what the file system keeps for itself.") {}
            notes
        }
    }

    private var named: some View {
        let kinds = kinds(isSystemData: false)
        return card("Everything Storage Names", bytes: kinds.reduce(0) { $0 + breakdown.bytes[$1]! }) {
            ForEach(kinds, id: \.self) { kind in
                row(kind)
                if kind != kinds.last { Divider() }
            }
        }
    }

    private func card(_ title: LocalizedStringKey, bytes: Int64, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.headline).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Text(verbatim: CleanupViewModel.formatBytes(bytes))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 6)
            rows()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(_ kind: Kind) -> some View {
        let folders = breakdown.folders[kind] ?? []
        line(symbol: kind.symbol, title: kind.title, bytes: breakdown.bytes[kind]!, detail: kind.detail) {
            if let page = kind.page {
                Button(page.buttonTitle) { page.open() }.controlSize(.small)
            }
            if !folders.isEmpty {
                let isExpanded = expanded.contains(kind)
                Button {
                    expanded.formSymmetricDifference([kind])
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right").frame(width: 12)
                }
                .buttonStyle(.borderless)
                .help(isExpanded ? "Hide the folders" : "Show the folders")
                .accessibilityLabel(Text(isExpanded ? "Hide the folders" : "Show the folders"))
            }
        }
        if expanded.contains(kind) {
            ForEach(folders, id: \.path) { folder($0) }
        }
    }

    private func line(symbol: String, title: LocalizedStringKey, bytes: Int64, detail: LocalizedStringKey,
                      @ViewBuilder buttons: () -> some View) -> some View {
        let share = breakdown.capacity > 0 ? Double(bytes) / Double(breakdown.capacity) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.accentText).frame(width: 22)
                Text(title).fontWeight(.medium).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(verbatim: CleanupViewModel.formatBytes(bytes)).monospacedDigit().foregroundStyle(Theme.text).fixedSize()
                Text(verbatim: DiskUsageTab.percent(share, locale: locale))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 40, alignment: .trailing)
            }
            // As wide in every row, buttons or not, so the bars compare.
            ShareBar(share: share).padding(.leading, 32)
            HStack(spacing: 10) {
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                buttons()
            }
            .padding(.leading, 32)
        }
        .padding(.vertical, 10)
    }

    private func folder(_ folder: StorageBreakdown.Folder) -> some View {
        HStack(spacing: 10) {
            // What of the disk is in no folder of the list has no one name.
            Group {
                if folder.path == "/" {
                    Text("Other folders of the disk")
                } else {
                    Text(verbatim: (folder.path as NSString).abbreviatingWithTildeInPath)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(Theme.secondaryText)
            .help(folder.path)
            Spacer(minLength: 4)
            Text(verbatim: CleanupViewModel.formatBytes(folder.bytes)).monospacedDigit().foregroundStyle(Theme.secondaryText).fixedSize()
            Button("Show in Map") { showInMap(folder.path) }
                .controlSize(.small)
                // A small folder isn't kept in the map.
                .disabled(model.trail(to: folder.path) == nil)
        }
        .font(.callout)
        .padding(.leading, 32)
        .padding(.bottom, 8)
    }

    /// Why part of the disk stays unknown, and what would change it.
    private var notes: some View {
        let own = hasFullDiskAccess ? 0 : model.unreadable.filter(\.isUsersOwn).count
        let closed = model.unreadable.count - own
        return VStack(alignment: .leading, spacing: 6) {
            if own > 0 {
                HStack(spacing: 8) {
                    Label("\(own) folders here need Full Disk Access to be measured.", systemImage: "lock").foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                    Button("Open Settings…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }.controlSize(.small)
                }
            }
            if closed > 0 { Label("Folders only macOS itself can read: \(closed)", systemImage: "lock.shield").foregroundStyle(Theme.secondaryText) }
            if model.purgeableBytes > 0 {
                Label("macOS can free \(CleanupViewModel.formatBytes(model.purgeableBytes)) of the disk by itself when it needs the space.", systemImage: "arrow.3.trianglepath")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .font(.caption)
        .padding(.leading, 32)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = JunkCleanerService.trashIsReadable()
        }
    }
}

extension StorageBreakdown.Kind {
    /// The page that deals with a kind.
    enum Page {
        case junkFiles, uninstall, deviceBackups

        var buttonTitle: LocalizedStringKey {
            switch self {
            case .junkFiles: "Open in Junk Files"
            case .uninstall: "Open in Uninstall"
            case .deviceBackups: "Open in Device Backups"
            }
        }

        @MainActor func open() {
            switch self {
            case .junkFiles: AppNavigationState.shared.sidebarSelection = .junk
            case .uninstall: AppNavigationState.shared.sidebarSelection = .uninstall
            case .deviceBackups:
                CleanupViewModel.shared.largeFilesMode = .backups
                AppNavigationState.shared.sidebarSelection = .largeFiles
            }
        }
    }

    var page: Page? {
        switch self {
        case .applications: .uninstall
        case .iosFiles: .deviceBackups
        case .developer, .trash, .caches, .logs: .junkFiles
        case .documents, .iCloudDrive, .photos, .media, .mail, .messages, .otherUsers, .macOS, .appData, .virtualMemory, .startup,
             .systemAssets, .otherVolumes, .other: nil
        }
    }

    var title: LocalizedStringKey {
        switch self {
        // Keys of their own: the folders of these names keep them in every language.
        case .applications: "kind.applications"
        case .documents: "kind.documents"
        case .iCloudDrive: "iCloud Drive"
        case .photos: "Photos"
        case .media: "Music, TV, Books and Podcasts"
        case .mail: "Mail"
        case .messages: "Messages"
        case .iosFiles: "iOS Files"
        case .developer: "Developer"
        case .trash: "Trash"
        case .otherUsers: "Other Users and Shared"
        case .macOS: "macOS"
        case .appData: "App Data"
        case .caches: "Caches and Temporary Files"
        case .logs: "Logs and Diagnostics"
        case .virtualMemory: "Virtual Memory"
        case .startup: "Startup and Recovery"
        case .systemAssets: "Downloads of macOS"
        case .otherVolumes: "Other Volumes"
        case .other: "Everything Else"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .applications: "The apps in the Applications folders."
        case .documents: "Your home folder, without its Library and the kinds listed here."
        case .iCloudDrive: "What iCloud Drive keeps on this Mac."
        case .photos: "The Pictures folder, with the Photos library in it."
        case .media: "The Music folder, and what TV, Books and Podcasts downloaded."
        case .mail: "Messages and attachments of the Mail app."
        case .messages: "Conversations and their attachments."
        case .iosFiles: "Backups of iPhones and iPads."
        case .developer: "Build folders, simulators and documentation of Xcode."
        case .trash: "Takes space until the Trash is emptied."
        case .otherUsers: "The home folders of other people on this Mac, and the Shared folder."
        case .macOS: "The system itself. It can't be made smaller."
        case .appData: "Settings, libraries and offline copies that apps keep. They go with the app, through Uninstall."
        case .caches: "Made again as they are needed. Junk Files cleans the part that is safe to clean."
        case .logs: "What apps and macOS write down about their work."
        case .virtualMemory: "Memory macOS moved to the disk. Most of it goes when the Mac restarts."
        case .startup: "What the Mac starts from, macOS Recovery and prepared updates."
        case .systemAssets: "Voices, dictionaries, fonts and the models of Apple Intelligence. macOS manages them."
        case .otherVolumes: "Volumes on the same disk with a file system of their own."
        case .other: "The rest of the Library, tools installed outside Applications, and folders of macOS."
        }
    }

    var symbol: String {
        switch self {
        case .applications: "app.badge"
        case .documents: "doc"
        case .iCloudDrive: "icloud"
        case .photos: "photo"
        case .media: "music.note"
        case .mail: "envelope"
        case .messages: "message"
        case .iosFiles: "iphone"
        case .developer: "hammer"
        case .trash: "trash"
        case .otherUsers: "person.2"
        case .macOS: "macwindow"
        case .appData: "shippingbox"
        case .caches: "clock.arrow.2.circlepath"
        case .logs: "doc.plaintext"
        case .virtualMemory: "memorychip"
        case .startup: "power"
        case .systemAssets: "arrow.down.circle"
        case .otherVolumes: "internaldrive"
        case .other: "ellipsis.circle"
        }
    }
}
