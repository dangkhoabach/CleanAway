import AppKit
import CleanAwayCore
import SwiftUI
import UserNotifications

/// The Settings page: the permissions the app can use, the app itself, and
/// the scheduled cleanup. Every change applies at once.
struct SettingsView: View {
    @AppStorage(ThemePreference.key) private var themeRaw = ThemePreference.system.rawValue
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue
    @State private var loginItemEnabled = LoginItemManager.shared.isEnabled
    @State private var isShowingLicenses = false
    @State private var loginItemNeedsApproval = LoginItemManager.shared.requiresApproval
    @State private var loginItemError: String?
    /// Mirrors Sparkle's own preference for display only; `onAppear` reads it
    /// again because Sparkle's prompt can change it after the view was built.
    @State private var automaticUpdateChecks = AppUpdater.automaticallyChecksForUpdates
    /// Read again whenever the page opens or the app comes forward: both are
    /// changed in System Settings, which tells the app nothing.
    @State private var fullDiskAccess = JunkCleanerService.trashIsReadable()
    @State private var notifications: UNAuthorizationStatus?
    @Bindable private var viewModel = SettingsViewModel.shared
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            permissionsSection

            Section("Appearance") {
                Picker("Theme", selection: $themeRaw) {
                    ForEach(ThemePreference.allCases) { theme in
                        Text(theme.label).tag(theme.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Language", selection: Binding(
                    get: { AppLocale(rawValue: languageRaw) ?? .systemDefault },
                    set: { languageRaw = $0.rawValue }
                )) {
                    Text(verbatim: "VI").tag(AppLocale.vi)
                    Text(verbatim: "EN").tag(AppLocale.en)
                }
                .pickerStyle(.segmented)
            }

            Section("General") {
                Toggle("Launch at Login", isOn: Binding(get: { loginItemEnabled }, set: { setLoginItem($0) }))
                if loginItemNeedsApproval {
                    Label("Waiting for your approval in System Settings › General › Login Items. Until then CleanAway won't start at login.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
                if let loginItemError {
                    Text(loginItemError).font(.caption).foregroundStyle(Theme.danger)
                }
                Text("Started at login, CleanAway waits in the menu bar to run the scheduled cleanup and to notice apps removed with files left behind. Right-click its icon for a short menu.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }

            cleanupSection

            appUpdatesSection

            Section("Updates") {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { automaticUpdateChecks },
                    set: {
                        automaticUpdateChecks = $0
                        AppUpdater.automaticallyChecksForUpdates = $0
                    }
                ))
                Text("Checks updates.dangkhoabach.vn once a day for a new version of CleanAway. Turning this off means updates only happen when you ask for them.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                HStack {
                    Spacer()
                    Button("Check Now") { AppUpdater.checkForUpdates() }
                }
            }

            thirdPartySection
        }
        .formStyle(.grouped)
        .onAppear {
            automaticUpdateChecks = AppUpdater.automaticallyChecksForUpdates
            viewModel.loadIfNeeded()
            viewModel.refreshLastRun()
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onChange(of: themeRaw) { _, _ in ThemePreference.apply() }
    }

    // MARK: - Permissions

    /// Both optional: every page works without them.
    private var permissionsSection: some View {
        Section {
            permissionRow(
                "Full Disk Access",
                detail: "Lets CleanAway look inside the Trash and measure it, list the iPhone and iPad backups, and measure the folders macOS protects in Disk Usage. Without it, emptying the Trash is left to Finder, which macOS asks you to allow the first time.",
                granted: fullDiskAccess
            ) {
                NSWorkspace.shared.open(FinderTrash.fullDiskAccessSettings)
            }
            permissionRow(
                "Notifications",
                detail: "When a scheduled cleanup finishes, when an app dragged to the Trash left files behind, and about new versions of apps if you ask for that.",
                granted: notifications == .authorized || notifications == .provisional
            ) {
                requestNotifications()
            }
        } header: {
            Text("Permissions")
        } footer: {
            Text("Both are optional. After you allow Full Disk Access, macOS may ask to quit and reopen CleanAway.")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }

    private func refreshPermissions() {
        fullDiskAccess = JunkCleanerService.trashIsReadable()
        Task { notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    }

    /// macOS asks only once; after an answer, the switch is in System Settings.
    private func requestNotifications() {
        Task {
            if notifications == .notDetermined {
                _ = await NotificationManager.shared.requestAuthorization()
            } else if let bundleID = Bundle.main.bundleIdentifier,
                      let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)") {
                NSWorkspace.shared.open(url)
            }
            refreshPermissions()
        }
    }

    private func permissionRow(
        _ title: LocalizedStringKey, detail: LocalizedStringKey, granted: Bool, request: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? Theme.good : Theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if granted {
                Text("Allowed").foregroundStyle(Theme.secondaryText)
            } else {
                Button("Allow…", action: request)
            }
        }
    }

    // MARK: - Scheduled cleanup

    private var cleanupSection: some View {
        Section {
            Toggle("Clean selected locations on a schedule", isOn: $viewModel.settings.cleanupScheduleEnabled)
            if viewModel.settings.cleanupScheduleEnabled {
                // Said plainly at the switch, not buried: this is the one
                // setting in the app that removes files while the user is
                // not looking.
                Text("Everything is moved to the Trash, never deleted outright, and you get a notification when a run finishes. The Trash itself can't be emptied on a schedule.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if let run = viewModel.lastCleanupRun {
                    let when = run.at.formatted(.relative(presentation: .named).locale(AppLocale.selected.locale))
                    let moved = ByteCountFormatter.string(fromByteCount: run.bytes, countStyle: .file)
                    if run.skipped.isEmpty {
                        Label("Last run \(when): moved \(moved) to the Trash from \(run.locations) location(s).", systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    } else {
                        Label("Last run \(when): moved \(moved) to the Trash. Not fully cleared: \(run.skipped.joined(separator: ", ")).", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.warning)
                    }
                }
                Picker("Frequency", selection: $viewModel.settings.cleanupFrequency) {
                    Text("Daily").tag("daily")
                    Text("Weekly").tag("weekly")
                    Text("Monthly").tag("monthly")
                }
                if viewModel.settings.cleanupFrequency == "weekly" {
                    Picker("Day of Week", selection: $viewModel.settings.cleanupDayOfWeek) {
                        // In the app's language, not the system's.
                        let weekdays = { () -> [String] in
                            var calendar = Calendar(identifier: .gregorian)
                            calendar.locale = locale
                            return calendar.standaloneWeekdaySymbols
                        }()
                        ForEach(0..<7, id: \.self) { daysFromMonday in
                            Text(verbatim: weekdays[(daysFromMonday + 1) % 7]).tag(daysFromMonday)
                        }
                    }
                } else if viewModel.settings.cleanupFrequency == "monthly" {
                    Stepper("Day of Month: \(viewModel.settings.cleanupDayOfMonth)", value: $viewModel.settings.cleanupDayOfMonth, in: 1...28)
                }
                cleanupTargetPicker
            }
            Picker("Delete what CleanAway moved to the Trash", selection: $viewModel.settings.trashPurgeDays) {
                Text("After 1 Day").tag(1)
                Text("After 7 Days").tag(7)
                Text("After 30 Days").tag(30)
                Text("Never").tag(0)
            }
            Text("Only what cleaning and uninstalling moved there, by hand or on the schedule. The rest of the Trash stays until you empty it.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        } header: {
            Text("Scheduled Cleanup")
        } footer: {
            if let date = viewModel.easyDockImportDate {
                Text("Settings and history imported from EasyDock on \(date.inAppLanguage(date: .abbreviated, time: .omitted)).")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    /// Only Trash-safe locations are listed. The Trash is left out by
    /// `isEligibleForScheduledCleaning` rather than by name here, so this list
    /// and what the scheduler will touch cannot drift apart.
    @ViewBuilder
    private var cleanupTargetPicker: some View {
        let selected = Set(viewModel.settings.cleanupTargetPaths.split(separator: "\n").map(String.init))
        let available = JunkTarget.defaults(homeDirectory: NSHomeDirectory(), userCacheDirectory: AppUninstaller.userCacheDirectory)
            .filter(\.isEligibleForScheduledCleaning)

        VStack(alignment: .leading, spacing: 4) {
            Text("Locations").font(.subheadline.weight(.medium))
            ForEach(available) { target in
                Toggle(isOn: Binding(
                    get: { selected.contains(target.path) },
                    set: { isOn in
                        var paths = selected
                        if isOn { paths.insert(target.path) } else { paths.remove(target.path) }
                        viewModel.settings.cleanupTargetPaths = paths.sorted().joined(separator: "\n")
                    }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(LocalizedStringKey(target.name))
                        Text(target.displayPath)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            if selected.isEmpty {
                Label("No location selected: nothing will be cleaned.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    // MARK: - App updates

    /// The same switch as the button of the App Updates page.
    private var appUpdatesSection: some View {
        Section("App Updates") {
            Toggle("Look for new versions of other apps", isOn: $viewModel.settings.updateChecksEnabled)
            Text("Downloads the public list of all Homebrew casks from formulae.brew.sh and compares it with your apps on this Mac. A new version is downloaded from its maker, only when you ask for it. The list of your apps is never sent anywhere.")
                .font(.caption).foregroundStyle(Theme.secondaryText)
            if viewModel.settings.updateChecksEnabled {
                Toggle("Read the update feeds of apps", isOn: $viewModel.settings.updateFeedsEnabled)
                Text("Asks the maker of each app that names a feed, as the app does when it checks by itself.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                Toggle("Check once a day", isOn: $viewModel.settings.updateChecksDaily)
                Toggle("Notify me about new versions", isOn: $viewModel.settings.updateAlerts)
                    .disabled(!viewModel.settings.updateChecksDaily)
            }
        }
    }

    // MARK: - Third-party software

    /// The licenses of what CleanAway is built with, which ask for their
    /// notices to travel with the app. Shown as written, in English.
    private var thirdPartySection: some View {
        Section("Third-Party Software") {
            LabeledContent("GRDB.swift", value: "MIT")
            LabeledContent("Sparkle", value: "MIT")
            LabeledContent("Purge", value: "MIT")
            HStack {
                Spacer()
                Button("Show Licenses…") { isShowingLicenses = true }
            }
        }
        .sheet(isPresented: $isShowingLicenses) {
            VStack(spacing: 0) {
                ScrollView {
                    Text(verbatim: Self.thirdPartyNotices)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { isShowingLicenses = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
            .frame(width: 620, height: 480)
            .environment(\.locale, AppLocale.selected.locale)
        }
    }

    private static let thirdPartyNotices: String = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    private func setLoginItem(_ enabled: Bool) {
        do {
            if enabled {
                loginItemNeedsApproval = try LoginItemManager.shared.enable()
            } else {
                try LoginItemManager.shared.disable()
                loginItemNeedsApproval = false
            }
            loginItemEnabled = LoginItemManager.shared.isEnabled
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
            loginItemEnabled = LoginItemManager.shared.isEnabled
        }
    }
}
