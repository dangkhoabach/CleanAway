import CleanAwayCore
import SwiftUI

/// The first page: how much comes back with one press, the disk it is on,
/// and what is worth a look on the other pages. "Worth a look" is the user's
/// own data: it has no button to clean it, only the way to its page, with
/// what was found there.
struct OverviewTab: View {
    @Bindable private var model = OverviewModel.shared
    @Bindable private var cleanup = CleanupViewModel.shared
    @Bindable private var projects = ProjectCleanupModel.shared
    @Bindable private var settings = SettingsViewModel.shared
    private let intel: IntelSoftwareModel
    @State private var isConfirmingClean = false
    @State private var isNarrow = false
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(intel: IntelSoftwareModel = .shared) { self.intel = intel }

    private func format(_ bytes: Int64) -> String { CleanupViewModel.formatBytes(bytes) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                readyCard
                lookSection
                footer
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 22)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 700 } action: { isNarrow = $0 }
        .toolbar {
            ToolbarGap()
            PlainToolbarItem(placement: .primaryAction) { lookedAt }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.scan() }
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon).padding(.horizontal, 6)
                }
                .disabled(model.isScanning)
            }
        }
        .task { await model.appear() }
        // Opened at login, the page was made while hidden.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.hasScanned { Task { await model.appear() } }
        }
    }

    @ViewBuilder
    private var lookedAt: some View {
        if model.isScanning {
            ProgressView().controlSize(.small)
        } else if let date = model.lookedAt {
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

    // MARK: - Ready to clean

    private var readyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The buttons go under the figure when the window is narrow.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    readyFigure
                    Spacer(minLength: 0)
                    readyButtons
                }
                VStack(alignment: .leading, spacing: 14) {
                    readyFigure
                    readyButtons
                }
            }
            Text(readySummary)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let disk = model.disk {
                DiskBar(disk: disk, shares: disk.shares(ready: model.readyBytes, look: findings.reduce(0) { $0 + $1.bytes }),
                        isMeasuring: cleanup.awaitsFigures || !model.hasScanned) {
                    open(.diskUsage)
                }
                .padding(.top, 22)
            }
            if intel.needed > 0 { intelLine }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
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

    /// Counted, not measured, so it is no tile below.
    private var intelLine: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            Button {
                open(.intelSoftware)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "cpu").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                    Text(intel.isPast ? "\(intel.needed) things for Intel no longer run" : "\(intel.needed) things need Rosetta, which macOS 28 ends")
                        .fontWeight(.medium)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
            }
            .linkButton()
        }
        .padding(.top, 16)
    }

    private var readyFigure: some View {
        ReadyFigure(bytes: cleanup.awaitsFigures ? nil : model.readyBytes, size: 50)
    }

    private var readyButtons: some View {
        HStack(spacing: 12) {
            Button("Review") { open(.junk) }
                .sideButton()
            MainButton(cleanup.awaitsFigures ? "Clean…" : "Clean \(format(model.readyBytes))…", systemImage: "sparkles") { isConfirmingClean = true }
                .disabled(model.ready.isEmpty || cleanup.isMeasuring || cleanup.isCleaning)
        }
        .controlSize(.extraLarge)
        .fixedSize()
    }

    /// "App caches, Logs. Apps and tools make them again as they need them."
    private var readySummary: LocalizedStringKey {
        let names = model.ready.prefix(4).map { String(localized: String.LocalizationValue($0.target.name), bundle: AppLocale.bundle) }
        guard !names.isEmpty else { return "Caches, logs and build files. Apps and tools make them again as they need them." }
        let list = names.joined(separator: ", ")
        return model.ready.count > names.count
            ? "\(list) and \(model.ready.count - names.count) more. Apps and tools make them again as they need them."
            : "\(list). Apps and tools make them again as they need them."
    }

    /// "App caches 9.1 GB · Logs 300 MB", in the app's language.
    private func readyList(_ locations: ArraySlice<JunkTarget.ReadyLocation>) -> Text {
        let parts = locations.map { Text(LocalizedStringKey($0.target.name)) + Text(verbatim: " " + format($0.bytes)) }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { $0 + Text(verbatim: " · ") + $1 }
    }

    // MARK: - Worth a look

    /// What another page would show: a tile once it has a size, a row until
    /// then or when there is nothing to measure.
    private struct Finding: Identifiable {
        let title: LocalizedStringKey
        let systemImage: String
        let detail: Text
        let value: Value
        let color: TileColor
        let action: () -> Void

        /// Each has an icon of its own.
        var id: String { systemImage }
        var bytes: Int64 { if case .bytes(let bytes) = value { bytes } else { 0 } }
    }

    private var findings: [Finding] {
        [projectsRow, backupsRow, heavyRow, downloadsRow, appsRow, orphansRow, trashRow,
         row("Large and duplicate files", systemImage: "doc.badge.ellipsis", color: .rest,
             detail: Text("Looked for in a folder you choose"), value: .notMeasured) {
             if !cleanup.isScanning { cleanup.largeFilesMode = .largest }
             open(.largeFiles)
         }]
    }

    private var lookSection: some View {
        let findings = findings
        let tiles = findings.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let rows = findings.filter { $0.bytes == 0 }
        return VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Worth a look").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Your own files and apps. A bigger tile takes more space, and nothing goes without you.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            if !tiles.isEmpty { tileMap(tiles) }
            GroupBox {
                VStack(spacing: 0) {
                    ForEach(rows) { finding in
                        rowView(finding)
                        if finding.id != rows.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
    }

    private func tileMap(_ tiles: [Finding]) -> some View {
        GeometryReader { geometry in
            let frame = CGRect(origin: .zero, size: geometry.size).insetBy(dx: -Tile.gap / 2, dy: -Tile.gap / 2)
            let rects = TreemapLayout.readableRects(for: tiles.map(\.bytes), in: frame, minimum: Tile.roomy)
            ForEach(Array(zip(tiles, rects)), id: \.0.id) { finding, rect in
                Tile(title: Text(finding.title), systemImage: finding.systemImage, amount: format(finding.bytes),
                     detail: finding.detail, color: finding.color, frame: rect, action: finding.action)
            }
        }
        // A narrow window with many tiles needs the height instead.
        .frame(height: tiles.count == 1 ? 130 : tiles.count == 2 ? 220 : isNarrow && tiles.count > 4 ? 460 : 340)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: tiles.map(\.id))
    }

    private var projectsRow: Finding {
        let shown = projects.visibleProjects
        return row("Projects", systemImage: "hammer", color: .amber,
                   detail: shown.isEmpty ? Text("Idle projects and their build folders")
                       : Text("\(shown.count) idle projects, their build folders"),
                   value: !projects.hasScanned ? (projects.isScanning ? .busy : .notMeasured) : amount(of: shown.flatMap(\.artifacts).map(\.bytes))) {
            open(.projects)
        }
    }

    private var backupsRow: Finding {
        let rows = cleanup.backupRows
        let older = rows.filter(\.backup.isOlderOfDevice).count
        let detail: Text = cleanup.backupsNeedFullDiskAccess
            ? Text("Needs Full Disk Access")
            : rows.isEmpty ? Text("iPhone and iPad backups on this Mac")
            : older > 0 ? Text("\(rows.count) iPhone and iPad backups, \(older) older") : Text("\(rows.count) iPhone and iPad backups")
        return row("Device Backups", systemImage: "iphone", color: .teal, detail: detail,
                   value: !cleanup.hasScannedBackups ? .busy : cleanup.backupsNeedFullDiskAccess ? .notMeasured
                       : amount(rows.isEmpty ? nil : rows.reduce(0) { $0 + $1.bytes })) {
            if !cleanup.isScanning { cleanup.largeFilesMode = .backups }
            open(.largeFiles)
        }
    }

    private var heavyRow: Finding {
        let rows = cleanup.heavyRows
        return row("VMs and Models", systemImage: "shippingbox", color: .blue, detail: rows.isEmpty ? Text("Virtual machines and AI models") : Text("\(rows.count) items"),
                   value: !cleanup.hasScannedHeavy ? .busy : amount(rows.isEmpty ? nil : rows.reduce(0) { $0 + $1.bytes })) {
            if !cleanup.isScanning { cleanup.largeFilesMode = .heavy }
            open(.largeFiles)
        }
    }

    private var downloadsRow: Finding {
        let entries = cleanup.oldDownloads
        return row("Old Downloads", systemImage: "arrow.down.circle", color: .purple,
                   detail: entries.isEmpty ? Text("Added more than \(cleanup.downloadsAge) days ago")
                       : Text("\(entries.count) items added more than \(cleanup.downloadsAge) days ago"),
                   value: !cleanup.hasScannedDownloads ? .busy
                       : amount(entries.isEmpty ? nil : entries.reduce(0) { $0 + $1.sizeBytes })) {
            open(.oldDownloads)
        }
    }

    private var appsRow: Finding {
        let apps = model.unusedApps
        return row("Apps", systemImage: "xmark.app", color: .indigo,
                   detail: apps.isEmpty ? Text("Not opened for 3 months") : Text("\(apps.count) not opened for 3 months"),
                   value: cleanup.installedApps.isEmpty && model.isScanning ? .busy
                       : amount(of: apps.map(\.totalBytes))) {
            cleanup.clearOrphans()
            cleanup.appSort = .lastUsed
            open(.uninstall)
        }
    }

    private var orphansRow: Finding {
        let groups = model.orphanGroups ?? []
        let certain = model.certainOrphans
        return row("Left by removed apps", systemImage: "trash.slash", color: .rest,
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

    private var trashRow: Finding {
        let trash = cleanup.junkTargets.first(where: \.deletesPermanently)
        let bytes = trash.flatMap { cleanup.junkSizes[$0.path] }
        return row("Trash", systemImage: "trash", color: .slate,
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

    /// Sizes that come one by one: nothing to show until one has.
    private func amount(of sizes: [Int64?]) -> Value {
        guard !sizes.isEmpty else { return .nothing }
        let bytes = sizes.reduce(0) { $0 + ($1 ?? 0) }
        return bytes == 0 && sizes.contains(nil) ? .busy : .bytes(bytes)
    }

    private func row(_ title: LocalizedStringKey, systemImage: String, color: TileColor, detail: Text, value: Value,
                     action: @escaping () -> Void) -> Finding {
        Finding(title: title, systemImage: systemImage, detail: detail, value: value, color: color, action: action)
    }

    private func rowView(_ finding: Finding) -> some View {
        Button(action: finding.action) {
            HStack(spacing: 10) {
                Image(systemName: finding.systemImage)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(finding.title).font(.callout)
                    finding.detail.font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
                Spacer()
                switch finding.value {
                case .busy: SkeletonAmount()
                case .nothing: Text("None").font(.callout).foregroundStyle(Theme.secondaryText)
                case .bytes, .notMeasured: EmptyView()
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.vertical, 7)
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
                .linkButton()
            }
            Spacer()
            Button {
                open(.settings)
            } label: {
                Text(scheduleText)
            }
            .linkButton()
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

/// "37.9 GB ready to clean", the number large.
struct ReadyFigure: View {
    /// nil while it is being measured.
    let bytes: Int64?
    let size: CGFloat

    var body: some View {
        if let bytes {
            figure(bytes)
        } else {
            figure(SkeletonFigure.bytes).skeletonFigure()
        }
    }

    private func figure(_ bytes: Int64) -> some View {
        let amount = CleanupViewModel.formatBytes(bytes)
        let split = amount.lastIndex(where: \.isWhitespace) ?? amount.endIndex
        return HStack(alignment: .firstTextBaseline, spacing: size / 7) {
            Text(verbatim: String(amount[..<split]))
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Text("\(amount[split...].trimmingCharacters(in: .whitespaces)) ready to clean")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// The disk in four parts, with what each takes. The stripes are what one
/// press takes away.
private struct DiskBar: View {
    let disk: OverviewModel.Disk
    let shares: OverviewModel.Disk.Shares
    /// The first look isn't over: what it found so far is not the figure.
    let isMeasuring: Bool
    let showUsage: () -> Void

    private static let look = Theme.color(light: 0x5CB3C7, dark: 0x2A7F92)
    private static let other = Theme.color(light: 0xA9BBBB, dark: 0x4A5E61)
    private static let free = Theme.color(light: 0xD8E4E3, dark: 0x323E3D)

    private func format(_ bytes: Int64) -> String { CleanupViewModel.formatBytes(bytes) }
    /// Under a tenth free is what macOS itself starts to warn about.
    private var isAlmostFull: Bool { disk.available < disk.total / 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geometry in
                // A part under a point wide would only leave its gap.
                let parts = [shares.ready, shares.look, shares.other, shares.free]
                    .map { geometry.size.width * CGFloat($0) / CGFloat(max(disk.total, 1)) < 1 ? 0 : $0 }
                let room = max(0, geometry.size.width - 3 * CGFloat(parts.filter { $0 > 0 }.count - 1))
                HStack(spacing: 3) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, bytes in
                        if bytes > 0 {
                            Group {
                                if index == 0 { Stripes() } else { [Self.other, Self.look, Self.other, Self.free][index] }
                            }
                            .frame(width: room * CGFloat(bytes) / CGFloat(max(disk.total, 1)))
                        }
                    }
                }
            }
            .frame(height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityElement()
            .accessibilityLabel(isMeasuring ? Text("Loading") : Text("\(disk.name): \(format(shares.ready)) ready to clean, \(format(shares.look)) worth a look, \(format(shares.other)) everything else, \(format(shares.free)) free"))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { legend; Spacer(minLength: 0); diskName }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 20) { legend }
                    diskName
                }
                VStack(alignment: .leading, spacing: 8) {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                        GridRow { readyEntry; lookEntry }
                        GridRow { otherEntry; freeEntry }
                    }
                    diskName
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private var legend: some View { readyEntry; lookEntry; otherEntry; freeEntry }
    private var readyEntry: some View { entry("Ready to clean", isMeasuring ? nil : shares.ready, Theme.accent) }
    private var lookEntry: some View { entry("Worth a look", isMeasuring ? nil : shares.look, Self.look) }
    private var otherEntry: some View { entry("Everything else", isMeasuring ? nil : shares.other, Self.other) }
    private var freeEntry: some View { entry("Free", shares.free, Self.free, warns: isAlmostFull) }

    private func entry(_ title: LocalizedStringKey, _ bytes: Int64?, _ color: Color, warns: Bool = false) -> some View {
        HStack(spacing: 7) {
            if warns {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .help("The disk is almost full.")
                    .accessibilityLabel(Text("The disk is almost full."))
            } else {
                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 11, height: 11)
            }
            Text(title).foregroundStyle(Theme.secondaryText)
            if let bytes {
                Text(verbatim: format(bytes)).fontWeight(.semibold).monospacedDigit()
            } else {
                SkeletonAmount()
            }
        }
        .fixedSize()
    }

    private var diskName: some View {
        Button(action: showUsage) {
            HStack(spacing: 5) {
                Text(verbatim: "\(disk.name), \(format(disk.total))").monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
        }
        .linkButton()
        .fixedSize()
        .help("See what's using space")
        .accessibilityHint(Text("See what's using space"))
    }

    private struct Stripes: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.accent))
                var lines = Path()
                for x in stride(from: -size.height, to: size.width, by: 20) {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                context.stroke(lines, with: .color(Theme.color(light: 0x7FE5D6, dark: 0x1FA897)), lineWidth: 7)
            }
        }
    }
}
