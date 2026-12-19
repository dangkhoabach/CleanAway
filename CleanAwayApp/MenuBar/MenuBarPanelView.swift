import CleanAwayCore
import SwiftUI

/// The menu bar panel: a header, the junk locations with what each holds and
/// a button to clean the ones ticked, and a footer with the app-level
/// actions. As tall as what it shows, up to `maximumHeight`, past which the
/// locations scroll.
struct MenuBarPanelView: View {
    static let width: CGFloat = 360
    static let maximumHeight: CGFloat = 640

    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        // The panel is not part of a SwiftUI scene, so the in-app language is
        // applied here rather than inherited.
        MenuBarPanelContent()
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
            .frame(width: Self.width)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                StatusBarController.shared.fitPanel(height: height)
            }
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// How tall the panel may be on the screen it opens on, under the menu bar.
@MainActor
@Observable
final class PanelRoom {
    static let shared = PanelRoom()
    var height = MenuBarPanelView.maximumHeight
}

private struct MenuBarPanelContent: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: "CleanAway").font(.headline)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)
            Divider()
            JunkPanelContent(maximumListHeight: max(120, min(MenuBarPanelView.maximumHeight, PanelRoom.shared.height)) - 220)
            Divider()
            footer
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton("Show CleanAway", systemImage: "macwindow") { WindowPresenter.showMainWindow() }
            ForEach([SidebarSection.uninstall, .history], id: \.self) { page in
                footerButton(page.title, systemImage: page.systemImage) { WindowPresenter.show(page) }
            }
            footerButton("Settings…", systemImage: "gearshape") { WindowPresenter.showSettings() }
            footerButton("Check for Updates…", systemImage: "arrow.triangle.2.circlepath") { AppUpdater.checkForUpdates() }
            Spacer()
            footerButton("Quit CleanAway", systemImage: "power") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func footerButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// What the Junk Files page measures, by location, largest first, with the
/// ones ticked cleaned from here. It reads the same view model as the main
/// window, so both always show the same numbers.
private struct JunkPanelContent: View {
    let maximumListHeight: CGFloat

    @Bindable private var viewModel = CleanupViewModel.shared
    /// An inline question instead of a dialog: a sheet would take the focus
    /// from the panel, which closes it.
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Junk found").foregroundStyle(.secondary)
                Spacer()
                if viewModel.isMeasuring {
                    ProgressView().controlSize(.small)
                } else {
                    Text(CleanupViewModel.formatBytes(viewModel.totalJunkBytes)).font(.headline).monospacedDigit()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(targets) { target in
                        Toggle(isOn: selection(for: target)) {
                            HStack {
                                Text(LocalizedStringKey(target.name)).lineLimit(1)
                                Spacer()
                                Text(CleanupViewModel.formatBytes(viewModel.junkSizes[target.path] ?? 0))
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .frame(maxHeight: maximumListHeight)
            .fixedSize(horizontal: false, vertical: true)
            if let message = viewModel.statusMessage {
                Label(message, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if isConfirming {
                confirmation
            } else {
                HStack {
                    Button("Find Large Files…") { WindowPresenter.show(.largeFiles) }
                    Spacer()
                    Button("Move to Trash…") { isConfirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(!viewModel.hasJunkSelection || viewModel.isMeasuring || viewModel.isCleaning)
                }
            }
        }
        .padding(14)
        .task {
            await viewModel.loadTargets()
            if viewModel.junkSizes.isEmpty { await viewModel.measureJunk() }
        }
    }

    /// Largest first, and only what has something in it.
    private var targets: [JunkTarget] {
        viewModel.junkTargets
            .filter { (viewModel.junkSizes[$0.path] ?? 0) > 0 }
            .sorted { (viewModel.junkSizes[$0.path] ?? 0) > (viewModel.junkSizes[$1.path] ?? 0) }
    }

    private var emptiesTheTrash: Bool {
        viewModel.junkTargets.contains { viewModel.junkSelection.contains($0.path) && $0.deletesPermanently }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(emptiesTheTrash
                 ? "The Trash is emptied for good; everything else goes to the Trash."
                 : "Everything selected goes to the Trash.")
                .font(.caption)
                .foregroundStyle(emptiesTheTrash ? .orange : .secondary)
            HStack {
                Spacer()
                Button("Cancel") { isConfirming = false }
                Button("Clean \(CleanupViewModel.formatBytes(viewModel.selectedJunkBytes))") {
                    isConfirming = false
                    Task { await viewModel.cleanSelected() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func selection(for target: JunkTarget) -> Binding<Bool> {
        Binding(
            get: { viewModel.junkSelection.contains(target.path) },
            set: { viewModel.select($0, target: target) }
        )
    }
}
