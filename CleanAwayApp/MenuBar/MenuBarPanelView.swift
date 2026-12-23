import CleanAwayCore
import SwiftUI

/// The menu bar panel: how much is ready to clean, the junk locations with
/// what each holds, a button to clean the ones ticked, and a footer with the
/// app-level actions. As tall as what it shows, up to `maximumHeight`, past which the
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
            .themed()
            .frame(width: Self.width)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                StatusBarController.shared.fitPanel(height: height)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Theme.sidebar)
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
    private let overview = OverviewModel.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "CleanAway").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                Spacer()
                if let disk = overview.disk {
                    Text("\(CleanupViewModel.formatBytes(disk.available)) free")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)
            JunkPanelContent(maximumListHeight: max(120, min(MenuBarPanelView.maximumHeight, PanelRoom.shared.height) - 320))
            Divider()
            footer
        }
        .fixedSize(horizontal: false, vertical: true)
        // The panel keeps its content between two openings.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is MenuBarPanel { overview.readDisk() }
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton("Show CleanAway", systemImage: "macwindow") { WindowPresenter.showMainWindow() }
            ForEach([SidebarSection.largeFiles, .uninstall, .history], id: \.self) { page in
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
        .foregroundStyle(Theme.secondaryText)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// What is ready to clean and every junk location with something in it,
/// largest first. The sizes are the main window's. The ticks are the panel's
/// own: they start on what is ready to clean, never on the Trash or on what
/// has to be looked at first, and nothing goes before a press and a yes.
private struct JunkPanelContent: View {
    let maximumListHeight: CGFloat

    @Bindable private var viewModel = CleanupViewModel.shared
    private let overview = OverviewModel.shared
    /// Nil until a box is changed.
    @State private var ticks: Set<String>?
    /// An inline question instead of a dialog: a sheet would take the focus
    /// from the panel, which closes it.
    @State private var isConfirming = false

    var body: some View {
        let ready = overview.ready
        let targets = targets
        let ticked = ticks ?? Set(ready.map(\.target.path))
        let bytes = OverviewModel.bytes(of: ticked, targets: targets, sizes: viewModel.junkSizes, leftAlone: OverviewModel.leftAlone(viewModel.junkItems))
        let emptiesTheTrash = targets.contains { ticked.contains($0.path) && $0.deletesPermanently }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ReadyFigure(bytes: viewModel.awaitsFigures ? nil : overview.readyBytes, size: 34)
                    Spacer(minLength: 0)
                    if viewModel.isMeasuring && !viewModel.awaitsFigures { ProgressView().controlSize(.small) }
                }
                if !ready.isEmpty { ReadyBar(ready: ready) }
            }
            .padding(16)
            .card()

            if !targets.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(targets) { target in
                            row(target, ticked: ticked)
                            if target.id != targets.last?.id { Divider() }
                        }
                    }
                }
                .frame(maxHeight: maximumListHeight)
                .fixedSize(horizontal: false, vertical: true)
                .card()
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            if let message = viewModel.statusMessage {
                Label(message, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.secondaryText)
            }
            if isConfirming {
                confirmation(ticked, bytes: bytes, emptiesTheTrash: emptiesTheTrash)
            } else {
                MainButton(viewModel.awaitsFigures ? "Clean…" : emptiesTheTrash ? "Clean \(CleanupViewModel.formatBytes(bytes))…" : "Move \(CleanupViewModel.formatBytes(bytes)) to the Trash…", systemImage: "sparkles", fillsWidth: true) {
                    isConfirming = true
                }
                .controlSize(.extraLarge)
                .disabled(bytes == 0 || viewModel.isMeasuring || viewModel.isCleaning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .task {
            overview.readDisk()
            await viewModel.loadTargets()
            if viewModel.awaitsFigures { await viewModel.measureJunk() }
        }
    }

    /// Largest first, and only what has something in it.
    private var targets: [JunkTarget] {
        viewModel.junkTargets
            .filter { (viewModel.junkSizes[$0.path] ?? 0) > 0 }
            .sorted { (viewModel.junkSizes[$0.path] ?? 0) > (viewModel.junkSizes[$1.path] ?? 0) }
    }

    private func row(_ target: JunkTarget, ticked: Set<String>) -> some View {
        let size = viewModel.junkSizes[target.path] ?? 0
        let inUse = OverviewModel.inUse(viewModel.junkItems[target.path] ?? [])
        return Toggle(isOn: Binding(
            get: { ticked.contains(target.path) },
            set: { isOn in
                ticks = isOn ? ticked.union([target.path]) : ticked.subtracting([target.path])
                isConfirming = false
            }
        )) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocalizedStringKey(target.name)).foregroundStyle(Theme.text).lineLimit(1)
                    if let inUse { InUseNote(inUse: inUse, size: size) }
                }
                if target.deletesPermanently { Text("Permanent").badge(in: Theme.danger) }
                if target.safety == .review { Text("Check first").badge(in: Theme.warning) }
                Spacer(minLength: 4)
                Text(CleanupViewModel.formatBytes(size))
                    .font(.callout).monospacedDigit().foregroundStyle(Theme.secondaryText)
            }
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 14)
        .frame(height: inUse == nil ? 34 : 46)
    }

    private func confirmation(_ ticked: Set<String>, bytes: Int64, emptiesTheTrash: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(emptiesTheTrash
                 ? "The Trash is emptied for good; everything else goes to the Trash."
                 : "Everything selected goes to the Trash.")
                .font(.caption)
                .foregroundStyle(emptiesTheTrash ? Theme.warning : Theme.secondaryText)
            HStack {
                Spacer()
                Button("Cancel") { isConfirming = false }
                MainButton("Clean \(CleanupViewModel.formatBytes(bytes))") {
                    isConfirming = false
                    Task {
                        await overview.clean(ticked)
                        ticks = nil
                    }
                }
            }
        }
    }
}

/// The largest locations ready to clean, by their share, the others together.
private struct ReadyBar: View {
    let ready: [JunkTarget.ReadyLocation]

    var body: some View {
        let largest = ready.prefix(4).map(\.bytes)
        let parts = largest + (ready.count > 4 ? [ready.dropFirst(4).reduce(0) { $0 + $1.bytes }] : [])
        let total = CGFloat(max(parts.reduce(0, +), 1))
        GeometryReader { geometry in
            let room = max(0, geometry.size.width - 3 * CGFloat(parts.count - 1))
            HStack(spacing: 3) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, bytes in
                    Theme.accent.opacity(1 - 0.17 * Double(index)).frame(width: room * CGFloat(bytes) / total)
                }
            }
        }
        .frame(height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
    }
}
