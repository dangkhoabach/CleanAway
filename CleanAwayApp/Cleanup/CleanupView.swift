import CleanAwayCore
import SwiftUI

/// The cleaning pages: the Overview, known junk locations, project build folders, a
/// size-ranked large-file scan, what fills each folder, old downloads, the
/// uninstaller, the updates of apps, the software for Intel and the background items. The sidebar picks which one is shown.
///
/// Every page deletes only through the Trash (the Trash target itself aside)
/// and puts a confirmation dialog in front of every deletion — these pages
/// destroy user data, so neither is optional.
struct CleanupView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case junk = "Junk Files"
        case projects = "Projects"
        case largeFiles = "Large Files"
        case diskUsage = "Disk Usage"
        case oldDownloads = "Old Downloads"
        case uninstall = "Uninstall"
        case appUpdates = "App Updates"
        case intelSoftware = "Intel Software"
        case backgroundItems = "Background Items"
        var id: Self { self }
    }

    @Bindable private var viewModel = CleanupViewModel.shared
    let tab: Tab

    @State private var isConfirmingJunkClean = false
    @State private var isConfirmingTrash = false
    @State private var isConfirmingDuplicates = false
    @State private var isConfirmingHeavy = false
    @State private var isConfirmingBackups = false
    @State private var isConfirmingDeleteMoved = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .overview: OverviewTab()
                case .junk: junkTab
                case .projects: ProjectsTab()
                case .largeFiles: largeFilesTab
                case .diskUsage: DiskUsageTab()
                case .oldDownloads: OldDownloadsTab()
                case .uninstall: UninstallTab()
                case .appUpdates: AppUpdatesTab()
                case .intelSoftware: IntelSoftwareTab()
                case .backgroundItems: BackgroundItemsTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.statusMessage != nil || viewModel.movedToTrashBytes > 0 {
                Divider()
                HStack(spacing: 12) {
                    if let message = viewModel.statusMessage {
                        Label(message, systemImage: "checkmark.circle")
                    }
                    Spacer(minLength: 0)
                    if viewModel.movedToTrashBytes > 0 {
                        Text("Moved to the Trash by CleanAway: \(CleanupViewModel.formatBytes(viewModel.movedToTrashBytes))")
                            .monospacedDigit()
                            .fixedSize()
                        Button("Delete for Good…") { isConfirmingDeleteMoved = true }
                            .controlSize(.small)
                            .disabled(viewModel.isDeletingMoved)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
        }
        .confirmationDialog(
            "Delete \(CleanupViewModel.formatBytes(viewModel.movedToTrashBytes)) for good?",
            isPresented: $isConfirmingDeleteMoved,
            titleVisibility: .visible
        ) {
            Button("Delete for Good", role: .destructive) { Task { await viewModel.deleteMovedForGood() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only what CleanAway moved to the Trash while cleaning and uninstalling is deleted; the rest of the Trash stays. This can't be undone.")
        }
        .task {
            await viewModel.loadTargets()
            viewModel.loadScanRoots()
            if viewModel.awaitsFigures { await viewModel.measureJunk() }
            await viewModel.refreshMovedToTrash()
        }
        .onDisappear {
            // The view model is a singleton, so leaving the pane doesn't tear
            // the scan down on its own — without this, walking a whole home
            // directory carries on in the background for a result list nobody
            // is looking at any more.
            viewModel.cancelScan()
            // Entries are picked while looking at them: the menu bar panel
            // lists locations only, and must not clean a pick it can't show.
            viewModel.clearJunkItemSelection()
        }
    }

    // MARK: - Junk

    private var junkTab: some View {
        ScrollView { junkContent }
    }

    private var junkContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            junkHeader
            GroupBox {
                VStack(spacing: 0) {
                    ForEach(viewModel.junkTargets) { target in
                        junkRow(target)
                        if viewModel.expandedJunk.contains(target.path) { junkItemRows(target) }
                        if target.id != viewModel.junkTargets.last?.id { Divider() }
                    }
                }
                .padding(10)
            }
            Text("Left alone: the caches that sign-in, iCloud and password apps depend on, AI models and test browsers kept in cache folders, the caches of open apps, and build caches while a build is running.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            DeveloperToolsSection()
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private func junkFigures(ready: Int64) -> some View {
        Text("Reclaimable space").font(.headline)
        if !viewModel.awaitsFigures, ready < viewModel.totalJunkBytes {
            Text("\(CleanupViewModel.formatBytes(ready)) ready to clean now")
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accentText)
                .help("Not counted as ready: the Trash, what to check first and what is in use.")
        }
    }

    private func junkTotal(_ bytes: Int64) -> some View {
        Text(CleanupViewModel.formatBytes(bytes))
            .font(.system(size: 34, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Theme.text)
    }

    private var junkHeader: some View {
        let ready = OverviewModel.shared.readyBytes
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                if viewModel.awaitsFigures {
                    junkTotal(SkeletonFigure.bytes).skeletonFigure()
                } else {
                    junkTotal(viewModel.totalJunkBytes)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { junkFigures(ready: ready) }
                    VStack(alignment: .leading, spacing: 2) { junkFigures(ready: ready) }
                }
                Text("Everything is moved to the Trash — except the Trash itself, which is emptied permanently.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            HStack(spacing: 8) {
                if viewModel.isMeasuring && !viewModel.awaitsFigures {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Re-measure") { Task { await viewModel.measureJunk() } }.sideButton()
                        .disabled(viewModel.awaitsFigures)
                }
                MainButton("Clean Selected") { isConfirmingJunkClean = true }
                    .disabled(!viewModel.canCleanSelection || viewModel.isMeasuring || viewModel.isCleaning)
            }
            .controlSize(.large)
            .fixedSize()
        }
        .confirmationDialog(
            "Clean \(CleanupViewModel.formatBytes(viewModel.selectedJunkBytes))?",
            isPresented: $isConfirmingJunkClean,
            titleVisibility: .visible
        ) {
            Button("Clean", role: .destructive) { Task { await viewModel.cleanSelected() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Selected caches move to the Trash. If the Trash is selected, it is emptied last and permanently, with what was just moved there, and cannot be undone.")
        }
    }

    /// A location made of several entries opens to show them; one that is
    /// a single item, and the Trash, have nothing to open.
    private func opens(_ target: JunkTarget) -> Bool {
        target.mode != .item && !(viewModel.junkItems[target.path] ?? []).isEmpty
    }

    private func junkRow(_ target: JunkTarget) -> some View {
        HStack(spacing: 10) {
            Button {
                if viewModel.expandedJunk.remove(target.path) == nil { viewModel.expandedJunk.insert(target.path) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .rotationEffect(.degrees(viewModel.expandedJunk.contains(target.path) ? 90 : 0))
                    .frame(width: 12, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(opens(target) ? 1 : 0)
            .disabled(!opens(target))
            .accessibilityLabel(Text("Show what is inside"))

            Toggle("", isOn: Binding(
                get: { viewModel.junkSelection.contains(target.path) },
                set: { viewModel.select($0, target: target) }
            ))
            .labelsHidden()
            .accessibilityLabel(Text(LocalizedStringKey(target.name)))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(target.name)).font(.callout)
                    if target.deletesPermanently {
                        Text("Permanent").badge(in: Theme.danger)
                    }
                    if target.safety == .review {
                        Text("Check first").badge(in: Theme.warning)
                    }
                }
                Text(LocalizedStringKey(target.detail)).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                if let inUse = OverviewModel.inUse(viewModel.junkItems[target.path] ?? []) {
                    InUseNote(inUse: inUse, size: viewModel.junkSizes[target.path] ?? 0)
                }
            }

            Spacer()

            Group {
                if target.deletesPermanently && !viewModel.trashIsReadable {
                    // macOS shows the Trash only to apps with Full Disk Access.
                    HStack(spacing: 8) {
                        Text("Needs permission to measure")
                        Button("Allow…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
                            .controlSize(.small)
                    }
                    .help("Without Full Disk Access, CleanAway can't see what's in the Trash; emptying it asks Finder instead.")
                } else if let bytes = viewModel.junkSizes[target.path] {
                    Text(CleanupViewModel.formatBytes(bytes))
                } else {
                    SkeletonAmount()
                }
            }
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .help(target.displayPath)
    }

    /// Entries under this size are shown as one row: a cache folder has
    /// dozens of them, and none is worth a decision.
    private static let smallItemBytes: Int64 = 1_000_000

    /// The entries of an opened location, largest first, the small ones
    /// together in a last row.
    private func junkItemRows(_ target: JunkTarget) -> some View {
        let items = viewModel.junkItems[target.path] ?? []
        let small = items.filter { $0.bytes < Self.smallItemBytes && !$0.needsReview }
        let shown = small.count > 1 ? items.filter { $0.bytes >= Self.smallItemBytes || $0.needsReview } : items
        return VStack(spacing: 0) {
            ForEach(shown) { junkItemRow($0, in: target) }
            if small.count > 1 { smallItemsRow(small, in: target) }
        }
        .padding(.leading, 22)
        .padding(.bottom, 4)
    }

    private func junkItemRow(_ item: JunkCleanerService.Item, in target: JunkTarget) -> some View {
        let leftAlone = CleanupViewModel.isLeftAlone(item)
        let title = viewModel.title(of: item, in: target)
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { viewModel.isSelected(item, in: target) },
                set: { viewModel.select($0, items: [item], in: target) }
            ))
            .labelsHidden()
            .controlSize(.small)
            .disabled(leftAlone)
            .accessibilityLabel(Text(verbatim: title))

            Image(nsImage: NSWorkspace.shared.icon(forFile: viewModel.junkItemApps[item.id]?.path ?? item.id))
                .resizable()
                .frame(width: 16, height: 16).accessibilityHidden(true)
            Text(verbatim: title).font(.caption).lineLimit(1).truncationMode(.middle)
            // Two folders of one app read the same without their own names.
            if viewModel.junkItemApps[item.id] != nil, title != item.name {
                Text(verbatim: item.name).font(.caption2).foregroundStyle(Theme.tertiaryText).lineLimit(1).truncationMode(.middle)
            }
            if item.needsReview {
                Text("Check first").badge(in: Theme.warning)
            }
            if let app = item.openApp {
                Text("\(app) is open: left alone").font(.caption2).foregroundStyle(Theme.secondaryText).lineLimit(1)
            } else if item.isBuilding {
                Text("A build is running: left alone").font(.caption2).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(CleanupViewModel.formatBytes(item.bytes))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 3)
        .opacity(leftAlone ? 0.55 : 1)
        .contentShape(Rectangle())
        .help(item.needsReview
              ? String(localized: "Not a cache: a download that has to be fetched again. It goes only when ticked here.", bundle: AppLocale.bundle)
              : item.id.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.id)]) }
        }
    }

    private func smallItemsRow(_ items: [JunkCleanerService.Item], in target: JunkTarget) -> some View {
        let pickable = items.filter { !CleanupViewModel.isLeftAlone($0) }
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { !pickable.isEmpty && pickable.allSatisfy { viewModel.isSelected($0, in: target) } },
                set: { viewModel.select($0, items: pickable, in: target) }
            ))
            .labelsHidden()
            .controlSize(.small)
            .disabled(pickable.isEmpty)
            .accessibilityLabel(Text("\(items.count) smaller items"))

            Image(systemName: "square.stack.3d.up")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 16, height: 16)
            Text("\(items.count) smaller items").font(.caption).foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 8)
            Text(CleanupViewModel.formatBytes(items.reduce(0) { $0 + $1.bytes }))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Large files

    private var largeFilesTab: some View {
        VStack(spacing: 0) {
            scanControls
            Divider()
            // Takes the rest of the height: the empty state does not grow on
            // its own, and without this the whole stack was centred in the
            // pane, leaving the controls halfway down.
            scanResults
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var scanControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // Four modes fill the width there is: at the window's smallest,
                // their natural width pushed the Scan button out.
                Picker("", selection: $viewModel.largeFilesMode) {
                    ForEach(CleanupViewModel.LargeFilesMode.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(viewModel.isScanning)

                if viewModel.isScanning {
                    ProgressView().controlSize(.small)
                    Button("Stop") { viewModel.cancelScan() }
                } else {
                    MainButton("Scan") {
                        switch viewModel.largeFilesMode {
                        case .largest: viewModel.startScan()
                        case .duplicates: viewModel.startDuplicateScan()
                        case .heavy: viewModel.startHeavyScan()
                        case .backups: viewModel.startBackupScan()
                        }
                    }
                    .disabled(viewModel.largeFilesMode.usesFolder && viewModel.selectedRootPath.isEmpty)
                }
            }

            if viewModel.largeFilesMode == .heavy {
                // Looked for where their apps keep them, not in a chosen folder.
                Text("Virtual machines, and the models kept by Ollama, LM Studio and Hugging Face.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            } else if viewModel.largeFilesMode == .backups {
                Text("The iPhone and iPad backups Finder keeps on this Mac.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                // One line when the window is wide enough, two when it isn't.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { folderPicker; largestFilters; hiddenToggle; Spacer(minLength: 0) }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) { folderPicker; if viewModel.largeFilesMode == .largest { sizePicker } }
                        HStack(spacing: 16) { if viewModel.largeFilesMode == .largest { kindPicker }; hiddenToggle }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private var folderPicker: some View {
        Picker("Folder", selection: $viewModel.selectedRootPath) {
            ForEach(viewModel.scanRoots) { Text(LocalizedStringKey($0.title)).tag($0.path) }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var largestFilters: some View {
        if viewModel.largeFilesMode == .largest {
            sizePicker
            kindPicker
        }
    }

    private var sizePicker: some View {
        Picker("Larger than", selection: $viewModel.minimumMB) {
            Text("20 MB").tag(20)
            Text("50 MB").tag(50)
            Text("100 MB").tag(100)
            Text("500 MB").tag(500)
            Text("1 GB").tag(1024)
        }
        .fixedSize()
    }

    private var kindPicker: some View {
        Picker("Kind", selection: $viewModel.kindFilter) {
            Text("All kinds").tag(FileKind?.none)
            Divider()
            ForEach(FileKind.allCases) { Text(LocalizedStringKey($0.rawValue)).tag(FileKind?.some($0)) }
        }
        .fixedSize()
    }

    private var hiddenToggle: some View {
        Toggle("Hidden files", isOn: $viewModel.includeHidden).fixedSize()
    }

    @ViewBuilder
    private var scanResults: some View {
        if viewModel.isScanning {
            scanProgress
        } else if let error = viewModel.scanErrorMessage {
            ContentUnavailableView {
                Label("Could not scan", systemImage: "folder.badge.questionmark")
            } description: {
                Text("\(error) macOS asks for permission the first time an app reads Desktop, Documents or Downloads — grant it in System Settings › Privacy & Security › Files and Folders.").foregroundStyle(Theme.secondaryText)
            }
        } else if viewModel.largeFilesMode == .heavy {
            if viewModel.heavyRows.isEmpty {
                ContentUnavailableView(
                    viewModel.hasScannedHeavy ? "None found" : "No scan yet",
                    systemImage: "shippingbox",
                    description: Text(viewModel.hasScannedHeavy
                        ? "No virtual machine or model was found where their apps keep them. A machine whose app is open is not listed."
                        : "Lists each virtual machine and each model with its size. Press Scan.").foregroundStyle(Theme.secondaryText)
                )
            } else {
                heavyList
            }
        } else if viewModel.largeFilesMode == .backups {
            if viewModel.backupsNeedFullDiskAccess {
                ContentUnavailableView {
                    Label("Needs Full Disk Access", systemImage: "lock")
                } description: {
                    Text("macOS shows device backups only to apps with Full Disk Access. Finder can show and delete them too: select the device in the sidebar, then Manage Backups.").foregroundStyle(Theme.secondaryText)
                } actions: {
                    Button("Open Settings…") { NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings) }
                }
            } else if viewModel.backupRows.isEmpty {
                ContentUnavailableView(
                    viewModel.hasScannedBackups ? "None found" : "No scan yet",
                    systemImage: "iphone",
                    description: Text(viewModel.hasScannedBackups
                        ? "Finder keeps no iPhone or iPad backup on this Mac. A backup being made now is not listed."
                        : "Lists each iPhone and iPad backup with its device, its date and its size. Press Scan.").foregroundStyle(Theme.secondaryText)
                )
            } else {
                backupsList
            }
        } else if viewModel.largeFilesMode == .duplicates {
            if viewModel.duplicateGroups.isEmpty {
                ContentUnavailableView(
                    viewModel.hasScannedDuplicates ? "No copies found" : "No scan yet",
                    systemImage: "doc.on.doc",
                    description: Text(viewModel.hasScannedDuplicates
                        ? "No two files of 1 MB or more in that folder have the same contents."
                        : "Finds files of 1 MB or more with exactly the same contents, whatever their names. Pick a folder, then press Scan.").foregroundStyle(Theme.secondaryText)
                )
            } else {
                duplicatesList
            }
        } else if viewModel.scanResults.isEmpty {
            ContentUnavailableView(
                viewModel.hasScanned ? "No files that large" : "No scan yet",
                systemImage: "doc.text.magnifyingglass",
                description: Text(viewModel.hasScanned
                    ? "Nothing in that folder is above the size threshold. Try a lower one."
                    : "Pick a folder and a size threshold, then press Scan.").foregroundStyle(Theme.secondaryText)
            )
        } else if viewModel.visibleScanResults.isEmpty {
            ContentUnavailableView(
                "No files of that kind",
                systemImage: "doc.text.magnifyingglass",
                description: Text("The largest files found are of other kinds. Choose another kind, or all of them.").foregroundStyle(Theme.secondaryText)
            )
        } else {
            resultsList
        }
    }

    private var heavyList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(viewModel.heavyRows.count) items · \(CleanupViewModel.formatBytes(viewModel.heavyRows.reduce(0) { $0 + $1.bytes }))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Move to Trash") { isConfirmingHeavy = true }
                    .disabled(viewModel.heavySelection.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)

            List(viewModel.heavyRows) { row in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.heavySelection.contains(row.id) },
                        set: { isOn in
                            if isOn { viewModel.heavySelection.insert(row.id) } else { viewModel.heavySelection.remove(row.id) }
                        }
                    ))
                    .labelsHidden()
                    .accessibilityLabel(Text(verbatim: row.item.name))
                    Image(systemName: row.item.kind == .virtualMachine ? "desktopcomputer" : "cube")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(verbatim: row.item.name).lineLimit(1).truncationMode(.middle)
                            Text("Check first").badge(in: Theme.warning)
                        }
                        (Text(LocalizedStringKey(row.item.kind.rawValue)) + Text(verbatim: " · " + row.item.tool))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Text(CleanupViewModel.formatBytes(row.bytes))
                        .monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
                .help(row.item.paths.first?.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "")
                .contextMenu {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(row.item.paths.prefix(1).map { URL(fileURLWithPath: $0) })
                    }
                }
            }
        }
        .confirmationDialog(
            "Move \(CleanupViewModel.formatBytes(viewModel.selectedHeavyBytes)) to the Trash?",
            isPresented: $isConfirmingHeavy,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { Task { await viewModel.trashSelectedHeavy() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A virtual machine holds a whole system and the files in it: nothing makes it again. A model has to be downloaded again. They stay recoverable from the Trash until you empty it.")
        }
    }

    private var backupsList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(viewModel.backupRows.count) backups · \(CleanupViewModel.formatBytes(viewModel.backupRows.reduce(0) { $0 + $1.bytes }))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Move to Trash") { isConfirmingBackups = true }
                    .disabled(viewModel.backupSelection.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)

            List(viewModel.backupRows) { row in backupRow(row) }
        }
        .confirmationDialog(
            "Move \(CleanupViewModel.formatBytes(viewModel.selectedBackupBytes)) to the Trash?",
            isPresented: $isConfirmingBackups,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { Task { await viewModel.trashSelectedBackups() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A backup can be the only copy of what was on the device: if it is lost, or not backed up to iCloud, nothing makes it again. Backups stay recoverable from the Trash until you empty it.")
        }
    }

    private func backupRow(_ row: CleanupViewModel.BackupRow) -> some View {
        let backup = row.backup
        let name = backup.deviceName ?? backup.product ?? (backup.path as NSString).lastPathComponent
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { viewModel.backupSelection.contains(row.id) },
                set: { isOn in
                    if isOn { viewModel.backupSelection.insert(row.id) } else { viewModel.backupSelection.remove(row.id) }
                }
            ))
            .labelsHidden()
            .accessibilityLabel(Text(verbatim: name))
            Image(systemName: backup.isPad ? "ipad" : "iphone")
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                    Text("Check first").badge(in: Theme.warning)
                    if backup.isOlderOfDevice {
                        Text("Older backup of this device").badge(in: Theme.secondaryText)
                    }
                }
                backupDetail(backup)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Text(CleanupViewModel.formatBytes(row.bytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .help(backup.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: backup.path)]) }
        }
    }

    /// "iPhone 15 Pro · iOS 18.2 · Backed up Dec 12, 2026 · Encrypted", with what the backup says.
    private func backupDetail(_ backup: DeviceBackups.Backup) -> Text {
        var parts = [backup.product, backup.systemVersion.map { (backup.isPad ? "iPadOS " : "iOS ") + $0 }]
            .compactMap { $0.map { Text(verbatim: $0) } }
        if let date = backup.date { parts.append(Text("Backed up \(date.inAppLanguage(date: .abbreviated, time: .omitted))")) }
        if backup.isEncrypted { parts.append(Text("Encrypted")) }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { $0 + Text(verbatim: " · ") + $1 }
    }

    private var duplicatesList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(viewModel.duplicateGroups.count) sets of copies · \(CleanupViewModel.formatBytes(viewModel.reclaimableDuplicateBytes)) to get back")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Select All but the Oldest") { viewModel.selectAllButOldest() }
                Button("Move to Trash") { isConfirmingDuplicates = true }
                    .disabled(viewModel.duplicateSelection.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)

            List {
                ForEach(viewModel.duplicateGroups) { group in
                    Section {
                        ForEach(group.files) { file in duplicateRow(file, isOldest: file.path == group.files.first?.path) }
                    } header: {
                        HStack(spacing: 8) {
                            Text("\(group.files.count) copies · \(CleanupViewModel.formatBytes(group.size)) each")
                            if group.sharesStorage {
                                Text("Stored once: deleting copies frees almost nothing")
                                    .foregroundStyle(Theme.warning)
                                    .help("These copies are clones: macOS keeps their contents once on this disk.")
                            }
                            Spacer()
                            Button("All but the Oldest") { viewModel.selectAllButOldest(in: group) }
                                .linkButton()
                                .font(.caption)
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "Move \(viewModel.duplicateSelection.count) file(s) to the Trash?",
            isPresented: $isConfirmingDuplicates,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { Task { await viewModel.trashSelectedDuplicates() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if viewModel.setsLosingEveryCopy > 0 {
                Text("Every copy is ticked in \(viewModel.setsLosingEveryCopy) set(s): none of those files will be left outside the Trash. They stay recoverable from the Trash until you empty it.")
            } else {
                Text("One copy of each file stays where it is. The others stay recoverable from the Trash until you empty it.")
            }
        }
    }

    private func duplicateRow(_ file: DuplicateFinder.File, isOldest: Bool) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { viewModel.duplicateSelection.contains(file.path) },
                set: { isOn in
                    if isOn { viewModel.duplicateSelection.insert(file.path) } else { viewModel.duplicateSelection.remove(file.path) }
                }
            ))
            .labelsHidden()
            .accessibilityLabel(Text(verbatim: file.name))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
                    if isOldest {
                        Text("Oldest").badge(in: Theme.secondaryText)
                    }
                }
                Text(verbatim: (file.path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(file.modified.inAppLanguage(date: .abbreviated, time: .omitted))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
        }
    }

    private var scanProgress: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("\(viewModel.scannedFiles) items scanned").font(.callout)
            Text(viewModel.currentFolder)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultsList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(viewModel.visibleScanResults.count) files · \(CleanupViewModel.formatBytes(viewModel.visibleScanBytes))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Show in Finder") { viewModel.revealSelectedFiles() }
                    .disabled(viewModel.fileSelection.isEmpty)
                Button("Move to Trash") { isConfirmingTrash = true }
                    .disabled(viewModel.fileSelection.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)

            List(viewModel.visibleScanResults, selection: $viewModel.fileSelection) { entry in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).lineLimit(1)
                        Text(entry.folder)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Changed \(entry.modified.inAppLanguage(date: .abbreviated, time: .omitted))")
                        // Spotlight's record: missing for a file never opened from Finder or an app.
                        if let opened = entry.lastOpened {
                            Text("Opened \(opened.inAppLanguage(date: .abbreviated, time: .omitted))")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    Text(CleanupViewModel.formatBytes(entry.sizeBytes))
                        .monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
                .tag(entry.path)
                .selectionBackground(viewModel.fileSelection.contains(entry.path))
            }
        }
        .confirmationDialog(
            "Move \(viewModel.fileSelection.count) file(s) to the Trash?",
            isPresented: $isConfirmingTrash,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { Task { await viewModel.trashSelectedFiles() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They stay recoverable from the Trash until you empty it.")
        }
    }
}
