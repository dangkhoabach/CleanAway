import Foundation

/// `~/Library/Application Support/com.dangkhoabach.cleanaway/cleanaway.db`.
enum AppDatabaseLocation {
    static func productionPath() -> URL {
        if let testPath = testHostPath() { return testPath }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.dangkhoabach.cleanaway", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cleanaway.db")
    }

    /// True while the app is the unit tests' host: it launches like the real
    /// app, so it must not touch the user's database, import from EasyDock or
    /// start anything that cleans.
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Running as the tests' host, the app gets a database of its own in a
    /// temporary folder.
    private static func testHostPath() -> URL? {
        guard isTestHost else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanAwayTestHost-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cleanaway.db")
    }
}
