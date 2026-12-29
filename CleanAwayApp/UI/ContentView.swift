import SwiftUI

/// Sidebar + content, styled like the sibling apps: unselected row icons
/// dimmed, and focus handed back to the sidebar after every switch so its
/// selection keeps the accent colour instead of the inactive grey.
struct ContentView: View {
    @Bindable private var navigationState = AppNavigationState.shared
    @FocusState private var sidebarFocused: Bool
    private let overview = OverviewModel.shared
    private let updates = AppUpdatesModel.shared
    private let intel = IntelSoftwareModel.shared

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(
                get: { navigationState.sidebarSelection },
                set: { if let newValue = $0 { navigationState.sidebarSelection = newValue } }
            )) {
                ForEach(SidebarSection.groups, id: \.sections) { group in
                    if let title = group.title {
                        Section { rows(group.sections) } header: { Text(title).foregroundStyle(Theme.secondaryText) }
                    } else {
                        Section { rows(group.sections) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarSettingsRow(isSelected: navigationState.sidebarSelection == .settings) {
                    navigationState.sidebarSelection = .settings
                }
                // In a small window the list scrolls under it.
                .background(Theme.sidebar)
            }
            .background(Theme.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .focused($sidebarFocused)
        } detail: {
            // One branch for every cleaning page, so moving between them keeps
            // the same view and a scan in progress carries on, as it does
            // when only the page changes.
            Group {
                if let tab = navigationState.sidebarSelection.cleanupTab {
                    CleanupView(tab: tab)
                } else if navigationState.sidebarSelection == .history {
                    CleanupHistoryView()
                } else {
                    SettingsView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { EasyDockReminder() }
            // The title bar is clear: without this, what scrolls under it
            // runs through the title.
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(Theme.window, ignoresSafeAreaEdges: .top)
            }
            .background(Theme.window)
            .toolbar {
                PlainToolbarItem(placement: .navigation) {
                    Text(navigationState.sidebarSelection.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .fixedSize()
                        .padding(.leading, 8)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .themed()
        .frame(minWidth: 760, minHeight: 480)
        .onAppear { sidebarFocused = true }
        // For the number beside App Updates: what the last check found.
        .task {
            guard !AppDatabaseLocation.isTestHost else { return }
            SettingsViewModel.shared.loadIfNeeded()
            await updates.reload()
        }
        .onChange(of: navigationState.sidebarSelection) { _, _ in sidebarFocused = true }
    }

    private func rows(_ sections: [SidebarSection]) -> some View {
        ForEach(sections) { section in
            let isSelected = section == navigationState.sidebarSelection
            Label {
                HStack {
                    Text(section.title).fontWeight(isSelected ? .semibold : .regular)
                    Spacer(minLength: 4)
                    figure(section)
                }
            } icon: {
                Image(systemName: section.systemImage)
                    .foregroundStyle(isSelected ? Theme.accentText : Theme.secondaryText)
            }
            .foregroundStyle(Theme.text)
            .tag(section)
            .selectionBackground(isSelected)
        }
    }

    /// What the last look found: what Junk Files can clean at once, the
    /// apps not opened for months, those with a newer version, and what
    /// needs Rosetta.
    @ViewBuilder
    private func figure(_ section: SidebarSection) -> some View {
        switch section {
        case .junk where overview.readyBytes > 0:
            Text(CleanupViewModel.formatBytes(overview.readyBytes))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.accentText)
        case .uninstall where !overview.unusedApps.isEmpty:
            Text(overview.unusedApps.count, format: .number)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
                .accessibilityLabel(Text("\(overview.unusedApps.count) not opened for 3 months"))
        case .appUpdates where !updates.updates.isEmpty:
            Text(updates.updates.count, format: .number)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
                .accessibilityLabel(Text("Updates available: \(updates.updates.count)"))
        case .intelSoftware where intel.needed > 0:
            Text(intel.needed, format: .number)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
                .accessibilityLabel(Text("Intel software that needs Rosetta: \(intel.needed)"))
        default:
            EmptyView()
        }
    }
}
