import GRDB
import Testing
@testable import CleanAwayCore
@testable import CleanAway

@MainActor
private final class AuthorizationRequests {
    var count = 0
}

@MainActor
@Suite struct SettingsViewModelTests {
    private func makeModel() throws -> (SettingsViewModel, AppDatabase, AuthorizationRequests) {
        let database = try AppDatabase(inMemory: DatabaseQueue())
        let requests = AuthorizationRequests()
        let model = SettingsViewModel(database: database, requestNotificationAuthorization: { requests.count += 1 })
        model.loadIfNeeded()
        return (model, database, requests)
    }

    /// Saved as it changes, so a change made right before quitting is not
    /// lost to a pending write.
    @Test func aChangeIsSavedImmediately() throws {
        let (model, database, _) = try makeModel()

        model.settings.cleanupDayOfMonth = 12

        #expect(try SettingsRepository(dbQueue: database.dbQueue).load().cleanupDayOfMonth == 12)
    }

    /// Turning on the schedule is the moment to ask macOS; other edits,
    /// even to the schedule itself, are not.
    @Test func notificationsAreAskedForOnlyWhenSomethingStartsSendingThem() throws {
        let (model, _, requests) = try makeModel()

        model.settings.cleanupFrequency = "daily"
        model.settings.cleanupScheduleEnabled = true
        model.settings.cleanupFrequency = "monthly"
        model.settings.trashPurgeDays = 30

        #expect(requests.count == 1)
    }

    /// Nothing is asked before the saved settings are read: loading them is
    /// not the user turning something on.
    @Test func loadingSettingsThatSendNotificationsAsksForNothing() throws {
        let database = try AppDatabase(inMemory: DatabaseQueue())
        var saved = AppSettings.defaults
        saved.cleanupScheduleEnabled = true
        try SettingsRepository(dbQueue: database.dbQueue).update(saved)
        let requests = AuthorizationRequests()
        let model = SettingsViewModel(database: database, requestNotificationAuthorization: { requests.count += 1 })

        model.loadIfNeeded()

        #expect(model.settings.cleanupScheduleEnabled)
        #expect(requests.count == 0)
    }

    @Test func turningThingsOffAsksForNothing() {
        var on = AppSettings.defaults
        on.cleanupScheduleEnabled = true

        #expect(!SettingsViewModel.startsSendingNotifications(from: on, to: .defaults))
        #expect(SettingsViewModel.startsSendingNotifications(from: .defaults, to: on))
    }

    /// The removed-app alert is on by default; turning it back on asks again.
    @Test func turningRemovedAppAlertsBackOnAsks() {
        var off = AppSettings.defaults
        off.removedAppAlerts = false
        #expect(SettingsViewModel.startsSendingNotifications(from: off, to: .defaults))
        #expect(!SettingsViewModel.startsSendingNotifications(from: .defaults, to: off))
    }
}

@MainActor
@Suite struct AppNavigationStateTests {
    @Test func notificationRoutesOpenTheirPage() {
        let state = AppNavigationState.shared
        let original = state.sidebarSelection
        defer { state.sidebarSelection = original }

        state.sidebarSelection = .settings
        state.handleNotificationRoute("/junk")
        #expect(state.sidebarSelection == .junk)

        state.handleNotificationRoute("/uninstall/com.example.Gone")
        #expect(state.sidebarSelection == .uninstall)

        state.handleNotificationRoute("/unknown")
        #expect(state.sidebarSelection == .uninstall)
    }
}

/// Every page sits in exactly one sidebar group, or below them (Settings),
/// and each Cleanup page maps to its own tab.
@Suite struct SidebarSectionTests {
    @Test func everyPageIsReachableOnce() {
        let grouped = SidebarSection.groups.flatMap(\.sections)
        #expect(Set(grouped).count == grouped.count)
        #expect(Set(grouped + [.settings]) == Set(SidebarSection.allCases))
    }

    @Test func cleanupPagesHaveDistinctTabs() {
        let tabs = SidebarSection.allCases.compactMap(\.cleanupTab)
        #expect(Set(tabs).count == tabs.count)
        #expect(SidebarSection.history.cleanupTab == nil)
        #expect(SidebarSection.settings.cleanupTab == nil)
    }
}
