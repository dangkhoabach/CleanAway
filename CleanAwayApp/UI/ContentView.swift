import SwiftUI

/// Sidebar + content, styled like the sibling apps: unselected row icons
/// dimmed, and focus handed back to the sidebar after every switch so its
/// selection keeps the accent colour instead of the inactive grey.
struct ContentView: View {
    @Bindable private var navigationState = AppNavigationState.shared
    @FocusState private var sidebarFocused: Bool

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(
                get: { navigationState.sidebarSelection },
                set: { if let newValue = $0 { navigationState.sidebarSelection = newValue } }
            )) {
                ForEach(SidebarSection.groups, id: \.sections) { group in
                    if let title = group.title {
                        Section { rows(group.sections) } header: { Text(title) }
                    } else {
                        Section { rows(group.sections) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarSettingsRow(isSelected: navigationState.sidebarSelection == .settings) {
                    navigationState.sidebarSelection = .settings
                }
            }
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
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear { sidebarFocused = true }
        .onChange(of: navigationState.sidebarSelection) { _, _ in sidebarFocused = true }
    }

    private func rows(_ sections: [SidebarSection]) -> some View {
        ForEach(sections) { section in
            Label {
                Text(section.title)
            } icon: {
                Image(systemName: section.systemImage)
                    .foregroundStyle(section == navigationState.sidebarSelection ? Color.primary : Color.secondary)
            }
            .tag(section)
        }
    }
}
