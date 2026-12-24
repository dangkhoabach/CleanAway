import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

/// The daily look for newer versions, with a made-up checker.
@Suite struct ScheduledUpdateCheckTests {
    private final class Checker: UpdateChecking, @unchecked Sendable {
        private let lock = NSLock()
        private var _count = 0
        private var _found: [(app: String, version: String)]? = [("Sketchbook", "2.4")]

        var count: Int { lock.withLock { _count } }
        func find(_ found: [(app: String, version: String)]?) { lock.withLock { _found = found } }

        func check() async -> [(app: String, version: String)]? {
            lock.withLock {
                _count += 1
                return _found
            }
        }
    }

    private final class Notifier: NotificationSending, @unchecked Sendable {
        private let lock = NSLock()
        private var _sent: [(title: String, body: String, route: String?)] = []
        var sent: [(title: String, body: String, route: String?)] { lock.withLock { _sent } }
        func notify(title: String, body: String, route: String?) async { lock.withLock { _sent.append((title, body, route)) } }
    }

    private struct Setup {
        let scheduler: CleanupScheduler
        let checker = Checker()
        let notifier = Notifier()
        let settings: SettingsRepository
        let store: UpdateStore

        init(enabled: Bool = true, daily: Bool = true, alerts: Bool = true) throws {
            let database = try AppDatabase(inMemory: DatabaseQueue())
            settings = SettingsRepository(dbQueue: database.dbQueue)
            store = UpdateStore(dbQueue: database.dbQueue)
            var values = AppSettings.defaults
            values.updateChecksEnabled = enabled
            values.updateChecksDaily = daily
            values.updateAlerts = alerts
            try settings.update(values)
            scheduler = CleanupScheduler(dbQueue: database.dbQueue, notifier: notifier, updateChecker: checker)
        }

        func tick(_ hours: Double) async {
            await scheduler.tick(now: Date(timeIntervalSince1970: 1_800_000_000 + hours * 3600))
            await scheduler.waitForBackgroundWork()
        }
    }

    @Test func theDailyCheckRunsAtMostOnceADay() async throws {
        let setup = try Setup()
        for hours in [0, 0.25, 12, 23.9] { await setup.tick(hours) }
        #expect(setup.checker.count == 1)
        await setup.tick(24)
        #expect(setup.checker.count == 2)
        // One made by hand counts too.
        try setup.store.setLastCheck(Date(timeIntervalSince1970: 1_800_000_000 + 40 * 3600))
        await setup.tick(49)
        #expect(setup.checker.count == 2)
        await setup.tick(64)
        #expect(setup.checker.count == 3)
    }

    /// Without a network the next try is a day later too.
    @Test func aFailedCheckIsNotRepeatedAtOnce() async throws {
        let setup = try Setup()
        setup.checker.find(nil)
        for hours in [0, 0.25, 1] { await setup.tick(hours) }
        #expect(setup.checker.count == 1 && setup.notifier.sent.isEmpty)
    }

    @Test func noNotificationWhenNothingIsNew() async throws {
        let setup = try Setup()
        await setup.tick(0)
        #expect(setup.notifier.sent.map(\.body) == ["Sketchbook"])
        #expect(setup.notifier.sent.first?.route == "/updates")
        // The same version the next day, then one more app, then nothing.
        await setup.tick(24)
        #expect(setup.notifier.sent.count == 1)
        setup.checker.find([("Sketchbook", "2.4"), ("Atlas", "9.0")])
        await setup.tick(48)
        #expect(setup.notifier.sent.map(\.body) == ["Sketchbook", "Atlas"])
        setup.checker.find([])
        await setup.tick(72)
        #expect(setup.notifier.sent.count == 2)
    }

    @Test func noNotificationWithoutItsSwitch() async throws {
        let setup = try Setup(alerts: false)
        await setup.tick(0)
        #expect(setup.checker.count == 1 && setup.notifier.sent.isEmpty)
    }

    @Test func turningTheFeatureOffStopsTheDailyCheck() async throws {
        for (enabled, daily) in [(false, true), (true, false), (false, false)] {
            let setup = try Setup(enabled: enabled, daily: daily)
            await setup.tick(0)
            #expect(setup.checker.count == 0)
        }
        let setup = try Setup()
        await setup.tick(0)
        var values = try setup.settings.load()
        values.updateChecksEnabled = false
        try setup.settings.update(values)
        await setup.tick(48)
        #expect(setup.checker.count == 1)
    }
}
