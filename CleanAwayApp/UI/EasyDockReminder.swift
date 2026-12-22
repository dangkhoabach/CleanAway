import AppKit
import CleanAwayCore
import SwiftUI

/// Says so while an EasyDock that still has Cleanup is set to clean on its
/// own schedule: both apps would then clean the same locations in the same
/// period. Harmless, since the second finds little left, but one app is
/// enough. Gone once EasyDock is updated or its schedule turned off.
struct EasyDockReminder: View {
    /// The installed EasyDock's version, when it still cleans on a schedule.
    @State private var version: String?

    var body: some View {
        Group {
            if let version {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                    Text("EasyDock \(version) still cleans on its own schedule, so both apps clean. Update EasyDock to \(EasyDockOverlap.versionWithoutCleanup) or later, or turn off its scheduled cleanup.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Open EasyDock") { Self.open() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.warning.opacity(0.12))
                .overlay(alignment: .bottom) { Divider() }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    static let bundleID = "com.dangkhoabach.easydock"

    private func refresh() {
        version = Self.versionStillCleaning()
    }

    /// Read from the installed app's Info.plist and EasyDock's own database,
    /// both read-only.
    static func versionStillCleaning() -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let version = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              EasyDockOverlap.stillHasCleanup(version: version),
              EasyDockOverlap.scheduleIsOn(at: EasyDockImporter.defaultSourcePath())
        else { return nil }
        return version
    }

    private static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
