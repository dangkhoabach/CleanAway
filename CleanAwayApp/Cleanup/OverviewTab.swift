import CleanAwayCore
import SwiftUI

/// The first page: the disk, one figure for what comes back on its own and
/// can go with one press, and what is worth a look on the other pages.
/// "Worth a look" is the user's own data: it has no total and no button,
/// only the way to its page, with what was found there.
struct OverviewTab: View {
    @Bindable private var model = OverviewModel.shared
    @Bindable private var cleanup = CleanupViewModel.shared
    @Bindable private var projects = ProjectCleanupModel.shared
    @Bindable private var settings = SettingsViewModel.shared
    @State private var isConfirmingClean = false

    private func format(_ bytes: Int64) -> String { CleanupViewModel.formatBytes(bytes) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                diskHeader
                readySection
                lookSection
                footer
            }
            .padding(24)
        }
        .task { await model.appear() }
        // Opened at login, the page was made while hidden.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.hasScanned { Task { await model.appear() } }
        }
    }

    // MARK: - Disk

    private var diskHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                if let disk = model.disk {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: disk.name).font(.headline)
                        Spacer()
                        Text("\(format(disk.used)) of \(format(disk.total)) used")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    // Orange under a tenth free: what macOS itself starts to warn about.
                    ProgressView(value: Double(disk.used), total: Double(max(disk.total, 1)))
                        .tint(disk.available < disk.total / 10 ? .orange : .accentColor)
                    HStack {
                        Text("\(format(disk.available)) available")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("See what's using space") { open(.diskUsage) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }
            if model.isScanning {
                ProgressView().controlSize(.small)
            } else {
                Button("Scan Again") { Task { await model.scan() } }
            }
        }
    }

    // MARK: - Ready to clean

    private var readySection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to clean").font(.headline)
                        Text("Caches, logs and build files. Apps and tools make them again as they need them.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(format(model.readyBytes))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .redacted(reason: cleanup.isMeasuring ? .placeholder : [])
                    Button("Clean…") { isConfirmingClean = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.ready.isEmpty || cleanup.isMeasuring || cleanup.isCleaning)
                }
                if !model.ready.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        readyList(model.ready.prefix(4))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Junk Files") { open(.junk) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }
            .padding(10)
        }
        .confirmationDialog(
            "Clean \(format(model.readyBytes))?",
            isPresented: $isConfirmingClean,
            titleVisibility: .visible
        ) {
            Button("Clean", role: .destructive) { Task { await model.cleanReady() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(readyList(model.ready[...])) go to the Trash; apps and tools make them again as they need them. The caches of open apps and of builds that are running are left.")
        }
    }

    /// "App caches 9.1 GB · Logs 300 MB", in the app's language.
    private func readyList(_ locations: ArraySlice<JunkTarget.ReadyLocation>) -> Text {
        let parts = locations.map { Text(LocalizedStringKey($0.target.name)) + Text(verbatim: " " + format($0.bytes)) }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { $0 + Text(verbatim: " · ") + $1 }
    }

    // MARK: - Worth a look

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Worth a look").font(.headline)
            Text("Your own files and apps: nothing here is ticked for you. Each opens its page with what was found.")
                .font(.caption)
                .foregroundStyle(.secondary)
            GroupBox {
                VStack(spacing: 0) {
                    projectsRow
                    Divider()
                    backupsRow
                    Divider()
                    heavyRow
                    Divider()
                    downloadsRow
                    Divider()
                    appsRow
                    Divider()
                    orphansRow
                    Divider()
                    trashRow
                    Divider()
                    row("Large and duplicate files", systemImage: "doc.badge.ellipsis",
                        detail: Text("Looked for in a folder you choose"), value: .notMeasured) {
                        if !cleanup.isScanning { cleanup.largeFilesMode = .largest }
                        open(.largeFiles)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
        }
    }

    private var projectsRow: some View {
        let shown = projects.visibleProjects
        return row("Projects", systemImage: "hammer",
                   detail: shown.isEmpty ? Text("Idle projects and their build folders")
                       : Text("\(shown.count) idle projects, their build folders"),
                   value: projects.isScanning || !projects.hasScanned ? .busy : amount(shown.isEmpty ? nil : projects.visibleBytes)) {
            open(.projects)
        }
    }

    private var backupsRow: some View {
        let rows = cleanup.backupRows
        let older = rows.filter(\.backup.isOlderOfDevice).count
        let detail: Text = cleanup.backupsNeedFullDiskAccess
            ? Text("Needs Full Disk Access")
            : rows.isEmpty ? Text("iPhone and iPad backups on this Mac")
            : older > 0 ? Text("\(rows.count) iPhone and iPad backups, \(older) older") : Text("\(rows.count) iPhone and iPad backups")
        return row("Device Backups", systemImage: "iphone", detail: detail,
                   value: !cleanup.hasScannedBackups ? .busy : cleanup.backupsNeedFullDiskAccess ? .notMeasured
                       : amount(rows.isEmpty ? nil : rows.reduce(0) { $0 + $1.bytes })) {
            if !cleanup.isScanning { cleanup.largeFilesMode = .backups }
            open(.largeFiles)
        }
    }

    private var heavyRow: some View {
        let rows = cleanup.heavyRows
        return row("VMs and Models", systemImage: "shippingbox", detail: rows.isEmpty ? Text("Virtual machines and AI models") : Text("\(rows.count) items"),
                   value: !cleanup.hasScannedHeavy ? .busy : amount(rows.isEmpty ? nil : rows.reduce(0) { $0 + $1.bytes })) {
            if !cleanup.isScanning { cleanup.largeFilesMode = .heavy }
            open(.largeFiles)
        }
    }

    private var downloadsRow: some View {
        let entries = cleanup.oldDownloads
        return row("Old Downloads", systemImage: "arrow.down.circle",
                   detail: entries.isEmpty ? Text("Added more than \(cleanup.downloadsAge) days ago")
                       : Text("\(entries.count) items added more than \(cleanup.downloadsAge) days ago"),
                   value: cleanup.isScanningDownloads || !cleanup.hasScannedDownloads ? .busy
                       : amount(entries.isEmpty ? nil : entries.reduce(0) { $0 + $1.sizeBytes })) {
            open(.oldDownloads)
        }
    }

    private var appsRow: some View {
        let apps = model.unusedApps
        return row("Apps", systemImage: "xmark.app",
                   detail: apps.isEmpty ? Text("Not opened for 3 months") : Text("\(apps.count) not opened for 3 months"),
                   value: cleanup.installedApps.isEmpty && model.isScanning ? .busy
                       : amount(apps.isEmpty ? nil : apps.reduce(0) { $0 + ($1.totalBytes ?? 0) })) {
            cleanup.clearOrphans()
            cleanup.appSort = .lastUsed
            open(.uninstall)
        }
    }

    private var orphansRow: some View {
        let groups = model.orphanGroups ?? []
        let certain = model.certainOrphans
        return row("Left by removed apps", systemImage: "trash.slash",
                   detail: orphansDetail(certain: certain.count, toCheck: groups.count - certain.count),
                   // "None" only when there is nothing at all: groups to check have no sure figure.
                   value: model.orphanGroups == nil ? .busy : !certain.isEmpty ? .bytes(certain.reduce(0) { $0 + $1.bytes })
                       : groups.isEmpty ? .nothing : .notMeasured) {
            if let groups = model.orphanGroups { cleanup.show(orphans: groups) }
            open(.uninstall)
        }
    }

    /// Says only the counts there are: an empty row says what it looks for.
    private func orphansDetail(certain: Int, toCheck: Int) -> Text {
        switch (certain, toCheck) {
        case (0, 0): Text("Files of apps that are no longer here")
        case (0, _): Text("\(toCheck) to check")
        case (_, 0): Text("\(certain) sure")
        default: Text("\(certain) sure, \(toCheck) to check")
        }
    }

    private var trashRow: some View {
        let trash = cleanup.junkTargets.first(where: \.deletesPermanently)
        let bytes = trash.flatMap { cleanup.junkSizes[$0.path] }
        return row("Trash", systemImage: "trash",
                   detail: cleanup.trashIsReadable ? Text("Emptied for good, from Junk Files") : Text("Needs Full Disk Access"),
                   value: !cleanup.trashIsReadable ? .notMeasured : bytes == nil ? .busy : amount(bytes == 0 ? nil : bytes)) {
            open(.junk)
        }
    }

    // MARK: - Rows

    private enum Value: Equatable {
        case busy
        /// Nothing found.
        case nothing
        case bytes(Int64)
        /// Not measured here.
        case notMeasured
    }

    private func amount(_ bytes: Int64?) -> Value { bytes.map(Value.bytes) ?? .nothing }

    private func row(_ title: LocalizedStringKey, systemImage: String, detail: Text, value: Value,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout)
                    detail.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Group {
                    switch value {
                    case .busy: ProgressView().controlSize(.small)
                    case .nothing: Text("None").foregroundStyle(.tertiary)
                    case .bytes(let bytes): Text(format(bytes)).monospacedDigit().foregroundStyle(.secondary)
                    case .notMeasured: EmptyView()
                    }
                }
                .font(.callout)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let run = model.lastClean {
                Button {
                    open(.history)
                } label: {
                    Text("Last clean: \(run.at.inAppLanguage(date: .abbreviated, time: .omitted)), \(format(run.bytes))")
                }
                .buttonStyle(.link)
            }
            Spacer()
            Button {
                open(.settings)
            } label: {
                Text(scheduleText)
            }
            .buttonStyle(.link)
        }
        .font(.caption)
    }

    private var scheduleText: LocalizedStringKey {
        guard settings.settings.cleanupScheduleEnabled else { return "Scheduled cleanup: off" }
        switch settings.settings.cleanupFrequency {
        case "daily": return "Scheduled cleanup: daily"
        case "monthly": return "Scheduled cleanup: monthly"
        default: return "Scheduled cleanup: weekly"
        }
    }

    private func open(_ section: SidebarSection) {
        AppNavigationState.shared.sidebarSelection = section
    }
}
