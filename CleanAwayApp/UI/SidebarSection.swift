import SwiftUI

/// The sidebar: the Overview on top, the cleaning pages in two groups, the history, and Settings
/// pinned at the bottom, which the app menu (⌘,) and the menu bar also open.
enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview, junk, projects, largeFiles, diskUsage, oldDownloads, uninstall, appUpdates, intelSoftware, backgroundItems, history, settings

    var id: Self { self }

    /// The sidebar's groups, in order, the Overview's without a title;
    /// Settings is pinned under them. A Mac with an Intel chip needs no
    /// Rosetta.
    static var groups: [(title: LocalizedStringKey?, sections: [SidebarSection])] { [
        (nil, [.overview]),
        ("Clean", [.junk, .projects, .largeFiles, .diskUsage, .oldDownloads]),
        ("Apps", [.uninstall, .appUpdates] + (AppUpdatesModel.isAppleSilicon ? [.intelSoftware] : []) + [.backgroundItems]),
        ("Activity", [.history]),
    ] }

    /// The page of `CleanupView` this section shows, if it is one.
    var cleanupTab: CleanupView.Tab? {
        switch self {
        case .overview: .overview
        case .junk: .junk
        case .projects: .projects
        case .largeFiles: .largeFiles
        case .diskUsage: .diskUsage
        case .oldDownloads: .oldDownloads
        case .uninstall: .uninstall
        case .appUpdates: .appUpdates
        case .intelSoftware: .intelSoftware
        case .backgroundItems: .backgroundItems
        case .history, .settings: nil
        }
    }

    /// `LocalizedStringKey`, not `String`: only that overload of `Text` reads
    /// the String Catalog.
    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .junk: "Junk Files"
        case .projects: "Projects"
        case .largeFiles: "Large Files"
        case .diskUsage: "Disk Usage"
        case .oldDownloads: "Old Downloads"
        case .uninstall: "Uninstall"
        case .appUpdates: "App Updates"
        case .intelSoftware: "Intel Software"
        case .backgroundItems: "Background Items"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .junk: "sparkles"
        case .projects: "hammer"
        case .largeFiles: "doc.badge.ellipsis"
        case .diskUsage: "chart.pie"
        case .oldDownloads: "arrow.down.circle"
        case .uninstall: "xmark.app"
        case .appUpdates: "arrow.triangle.2.circlepath"
        case .intelSoftware: "cpu"
        case .backgroundItems: "gearshape.2"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}
