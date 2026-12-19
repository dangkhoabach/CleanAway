import SwiftUI

/// The sidebar: the cleaning pages in two groups, the history, and Settings
/// pinned at the bottom, which the app menu (⌘,) and the menu bar also open.
enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case junk, projects, largeFiles, oldDownloads, uninstall, backgroundItems, history, settings

    var id: Self { self }

    /// The sidebar's groups, in order; Settings is pinned under them.
    static var groups: [(title: LocalizedStringKey, sections: [SidebarSection])] { [
        ("Clean", [.junk, .projects, .largeFiles, .oldDownloads]),
        ("Apps", [.uninstall, .backgroundItems]),
        ("Activity", [.history]),
    ] }

    /// The page of `CleanupView` this section shows, if it is one.
    var cleanupTab: CleanupView.Tab? {
        switch self {
        case .junk: .junk
        case .projects: .projects
        case .largeFiles: .largeFiles
        case .oldDownloads: .oldDownloads
        case .uninstall: .uninstall
        case .backgroundItems: .backgroundItems
        case .history, .settings: nil
        }
    }

    /// `LocalizedStringKey`, not `String`: only that overload of `Text` reads
    /// the String Catalog.
    var title: LocalizedStringKey {
        switch self {
        case .junk: "Junk Files"
        case .projects: "Projects"
        case .largeFiles: "Large Files"
        case .oldDownloads: "Old Downloads"
        case .uninstall: "Uninstall"
        case .backgroundItems: "Background Items"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .junk: "sparkles"
        case .projects: "hammer"
        case .largeFiles: "doc.badge.ellipsis"
        case .oldDownloads: "arrow.down.circle"
        case .uninstall: "xmark.app"
        case .backgroundItems: "gearshape.2"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}
