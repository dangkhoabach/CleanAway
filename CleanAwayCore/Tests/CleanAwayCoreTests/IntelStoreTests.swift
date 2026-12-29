import Foundation
import GRDB
import Testing
@testable import CleanAwayCore

@Suite struct IntelStoreTests {
    private func store() throws -> IntelStore { IntelStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue) }

    private func kept(_ stamp: String, _ names: [String] = [], isComplete: Bool = true) -> IntelStore.Kept {
        .init(stamp: stamp, inside: .init(items: names.map {
            IntelItem(path: "/Applications/Lark.app/" + $0, name: $0, role: .part, certainty: .stops, reason: .intelOnly,
                      owner: "/Applications/Lark.app", modified: Date(timeIntervalSince1970: 1000), printers: ["Studio LX"], count: 2,
                      use: .init(launches: 3, last: Date(timeIntervalSince1970: 2000)))
        }, isComplete: isComplete))
    }

    @Test func keepsWhatWasFoundAlsoWhenItWasNothing() throws {
        let store = try store()
        let found = ["/Applications/Lark.app": kept("1", ["lark-index"], isComplete: false), "/Applications/Quill.app": kept("2")]
        try store.setInsides(found, apps: Set(found.keys), at: Date())
        #expect(try store.insides() == found)
    }

    @Test func anAppLookedThroughAgainTakesItsOwnPlace() throws {
        let store = try store(), apps: Set = ["/Applications/Lark.app", "/Applications/Quill.app"]
        try store.setInsides(["/Applications/Lark.app": kept("1", ["old"]), "/Applications/Quill.app": kept("2")], apps: apps, at: Date())
        try store.setInsides(["/Applications/Lark.app": kept("3", ["new"])], apps: apps, at: Date())
        #expect(try store.insides() == ["/Applications/Lark.app": kept("3", ["new"]), "/Applications/Quill.app": kept("2")])
    }

    @Test func letsGoOfAppsThatAreGone() throws {
        let store = try store()
        try store.setInsides(["/Applications/Lark.app": kept("1"), "/Applications/Quill.app": kept("2")],
                             apps: ["/Applications/Lark.app", "/Applications/Quill.app"], at: Date())
        try store.setInsides([:], apps: ["/Applications/Quill.app"], at: Date())
        #expect(try store.insides().keys.sorted() == ["/Applications/Quill.app"])
    }

    /// Of a later version, or damaged: looked through again, not an error.
    @Test func aRowItCannotReadIsNoRow() throws {
        let store = try store()
        try store.dbQueue.write { try $0.execute(sql: "INSERT INTO intel_scan VALUES ('/Applications/Lark.app', '1', '{}', 1000)") }
        #expect(try store.insides().isEmpty)
    }

    @Test func remembersWhatIsKeptForNow() throws {
        let store = try store()
        try store.setKeptForNow(true, "/Applications/Lark.app", at: Date())
        try store.setKeptForNow(true, "/Applications/Lark.app", at: Date())
        try store.setKeptForNow(true, "/Library/Extensions/Old.kext", at: Date())
        try store.setKeptForNow(false, "/Library/Extensions/Old.kext", at: Date())
        #expect(try store.keptForNow() == ["/Applications/Lark.app"])
    }
}
