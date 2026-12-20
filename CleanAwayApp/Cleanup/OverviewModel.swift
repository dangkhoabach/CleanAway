import AppKit
import CleanAwayCore
import Foundation
import Observation

/// Drives the Overview: one look at what every page would find, the first
/// time the page opens while CleanAway runs and again on Scan Again. It reads
/// the pages' own state, so a clean on any page shows here at once; only
/// what no page keeps, the disk's figures and what removed apps left, is
/// its own.
@MainActor
@Observable
final class OverviewModel {
    static let shared = OverviewModel()

    struct Disk: Equatable {
        let name: String
        let total: Int64
        let available: Int64
        var used: Int64 { max(0, total - available) }
    }

    /// Apps not opened for this long are listed. An app without a date is
    /// not: Spotlight has no date for many apps, often half of them.
    nonisolated static let unusedAppDays = 90

    private(set) var disk: Disk?
    /// Nil until looked at.
    private(set) var orphanGroups: [AppUninstaller.OrphanGroup]?
    private(set) var isScanning = false
    private(set) var hasScanned = false

    private var cleanup: CleanupViewModel { .shared }

    /// Each time the page opens: the first time a whole look, later only
    /// what no page keeps up to date.
    func appear() async {
        // The tests' host opens this window too, and must not look at the
        // user's own files; the page renders call `scan()` on sample ones.
        guard !AppDatabaseLocation.isTestHost else { return }
        // Opened at login, the window is made but hidden: the look waits
        // until it is shown.
        guard !NSApp.isHidden else { return }
        readDisk()
        cleanup.loadHistory()
        SettingsViewModel.shared.loadIfNeeded()
        if hasScanned {
            await lookAtOrphans()
        } else {
            await scan()
        }
    }

    /// Every source at once; each row fills in as its own finishes. A page
    /// already scanning carries on rather than starting again.
    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        readDisk()
        let projects = ProjectCleanupModel.shared
        await cleanup.loadTargets()
        if !projects.isScanning { projects.startScan() }
        async let junk: Void = cleanup.measureJunk()
        async let downloads: Void = scanDownloadsIfIdle()
        async let apps: Void = cleanup.loadInstalledApps()
        async let heavy: Void = cleanup.lookAtHeavyAndBackups()
        async let orphans: Void = lookAtOrphans()
        _ = await (junk, downloads, apps, heavy, orphans)
        readDisk()
        isScanning = false
        hasScanned = true
    }

    private func scanDownloadsIfIdle() async {
        if !cleanup.isScanningDownloads { await cleanup.scanDownloads() }
    }

    private func lookAtOrphans() async {
        orphanGroups = await cleanup.findOrphanGroups()
    }

    // MARK: - Ready to clean

    /// The locations cleaned with one press, with what each gives now.
    var ready: [JunkTarget.ReadyLocation] {
        JunkTarget.readyToClean(cleanup.junkTargets, sizes: cleanup.junkSizes, leftAlone: Self.leftAlone(cleanup.junkItems))
    }

    /// By location, what a clean would leave now: an open app's caches, a
    /// build cache in use. The downloads kept in cache folders are already
    /// out of the measured sizes, so they are not taken off again.
    nonisolated static func leftAlone(_ items: [String: [JunkCleanerService.Item]]) -> [String: Int64] {
        items.mapValues { items in
            items.filter { CleanupViewModel.isLeftAlone($0) && !$0.needsReview }.reduce(0) { $0 + $1.bytes }
        }
    }

    var readyBytes: Int64 { ready.reduce(0) { $0 + $1.bytes } }

    /// Called only after the view's confirmation dialog is accepted. The
    /// ticks on the Junk Files page stay as they are.
    func cleanReady() async {
        await cleanup.clean(paths: Set(ready.map(\.target.path)), picked: [])
        readDisk()
    }

    // MARK: - Worth a look

    var unusedApps: [AppUninstaller.InstalledApp] {
        let now = Date()
        return cleanup.installedApps.filter { Self.isUnused(lastUsed: $0.lastUsed, now: now) }
    }

    /// Not opened for `unusedAppDays`. Without a date it is not known, and
    /// not counted.
    nonisolated static func isUnused(lastUsed: Date?, now: Date) -> Bool {
        guard let lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) > Double(unusedAppDays) * 86_400
    }

    /// The groups the Uninstall page ticks at first: sure to belong to
    /// nothing on the Mac.
    var certainOrphans: [AppUninstaller.OrphanGroup] { (orphanGroups ?? []).filter(\.isCertain) }

    var lastClean: CleanupHistory.Run? { cleanup.historyRuns.first { $0.kind != .deleted } }

    private func readDisk() {
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacityForImportantUsage
        else { return }
        disk = Disk(name: values.volumeLocalizedName ?? "Macintosh HD", total: Int64(total), available: available)
    }
}
