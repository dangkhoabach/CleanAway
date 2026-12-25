import CleanAwayCore
import SwiftUI

/// What each clean took and left, newest first: the cleans done by hand and
/// the ones the schedule ran unseen.
struct CleanupHistoryView: View {
    private let viewModel = CleanupViewModel.shared

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.historyRuns.isEmpty {
                ContentUnavailableView("No Cleans Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Each clean shows here with what it took and what it left.").foregroundStyle(Theme.secondaryText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.historyRuns) { run in
                    row(run)
                }
            }
            Divider()
            HStack {
                Text("The last \(CleanupHistory.limit) cleans are kept.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .onAppear { viewModel.loadHistory() }
    }

    private func row(_ run: CleanupHistory.Run) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.title(of: run.kind)).font(.callout.weight(.medium))
                Text(run.at.inAppLanguage(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                if run.bytes > 0 {
                    Text(CleanupViewModel.formatBytes(run.bytes)).monospacedDigit()
                }
            }
            if !run.items.isEmpty {
                Text(Self.names(run.items, of: run.kind))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            if !run.left.isEmpty {
                Text("Left: \(Self.names(run.left, of: run.kind))")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    static func title(of kind: CleanupHistory.Run.Kind) -> LocalizedStringKey {
        switch kind {
        case .junk: "Junk Files"
        case .scheduled: "Scheduled Cleanup"
        case .files: "Files"
        case .uninstall: "Uninstall"
        case .projects: "Project Build Folders"
        case .tool: "Developer Tools"
        case .deleted: "Deleted for Good"
        case .updates: "App Updates"
        }
    }

    /// The names in one line. Locations and tools are the app's own names,
    /// shown in the app's language; apps and files keep theirs.
    static func names(_ names: [String], of kind: CleanupHistory.Run.Kind) -> String {
        let ownNames: Set<CleanupHistory.Run.Kind> = [.junk, .scheduled, .tool]
        return names.map { name in
            ownNames.contains(kind) ? String(localized: String.LocalizationValue(name), bundle: AppLocale.bundle) : name
        }
        .joined(separator: ", ")
    }
}
