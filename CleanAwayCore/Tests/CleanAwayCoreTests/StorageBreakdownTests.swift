import Foundation
import Testing
@testable import CleanAwayCore

/// The kinds of This Mac, on made-up sizes and folders.
@Suite struct StorageBreakdownTests {
    private typealias Kind = StorageBreakdown.Kind
    private let home = "/Users/sample"

    /// A container as `diskutil apfs list -plist` prints it, sizes in bytes.
    private func plist(dataBytes: Int64 = 600, free: Int64 = 100) -> Data {
        func volume(_ device: String, _ role: String?, _ bytes: Int64) -> [String: Any] {
            ["DeviceIdentifier": device, "Roles": role.map { [$0] } ?? [String](), "CapacityInUse": bytes, "Name": "Sample"]
        }
        let list: [String: Any] = ["Containers": [
            ["ContainerReference": "disk1", "CapacityCeiling": 50, "CapacityFree": 40, "Volumes": [volume("disk1s1", "Preboot", 5)]],
            ["ContainerReference": "disk3", "CapacityCeiling": 1000, "CapacityFree": free, "Volumes": [
                volume("disk3s1", "Data", dataBytes), volume("disk3s2", "Update", 10), volume("disk3s3", "System", 100),
                volume("disk3s4", "Preboot", 40), volume("disk3s5", "Recovery", 10), volume("disk3s6", "VM", 30), volume("disk3s7", nil, 20),
            ]],
        ]]
        return try! PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
    }

    private func container(dataBytes: Int64 = 600, free: Int64 = 100) throws -> ApfsContainer {
        try #require(ApfsContainer(plist: plist(dataBytes: dataBytes, free: free), holding: "/dev/disk3s3s1"))
    }

    private func breakdown(_ marked: [String: Int64], measured: Int64, free: Int64 = 100) throws -> StorageBreakdown {
        StorageBreakdown(marked: marked, measured: measured, homeDirectory: home, container: try container(free: free),
                         system: "/dev/disk3s3s1", data: "/dev/disk3s1")
    }

    @Test func readsTheVolumesOfTheContainerHoldingTheRoot() throws {
        let container = try container()
        #expect(container.capacity == 1000)
        #expect(container.used == 900)
        #expect(container.volumes.map(\.device) == (1...7).map { "disk3s\($0)" })
        #expect(container.volume(of: "/dev/disk3s3s1")?.roles == ["System"])
        #expect(container.volume(of: "/dev/disk3s1")?.bytes == 600)
        #expect(ApfsContainer(plist: plist(), holding: "/dev/disk9s1") == nil)
        #expect(ApfsContainer(plist: Data("no list".utf8), holding: "/dev/disk3s1") == nil)
    }

    @Test func everyAnchorPathFallsInOneCategory() {
        for (path, kind) in StorageBreakdown.folders(homeDirectory: home) {
            #expect(StorageBreakdown.kind(of: path, homeDirectory: home) == kind)
            #expect(StorageBreakdown.kind(of: path + "/inside/deeper", homeDirectory: home) == kind)
        }
    }

    @Test(arguments: [
        ("/Applications/Sample.app", StorageBreakdown.Kind.applications),
        ("/Users/sample/Documents/report.pdf", .documents),
        ("/Users/sample/Movies/trip.mov", .documents),
        ("/Users/sample/Movies/TV/Media.localized", .media),
        ("/Users/other/Documents", .otherUsers),
        ("/Users/Shared", .otherUsers),
        ("/Users/sample/Library/Preferences", .other),
        ("/Users/sample/Library/Application Support/Sample", .appData),
        ("/Users/sample/Library/Application Support/MobileSync/Backup", .iosFiles),
        ("/Users/sample/Library/Containers/com.apple.mail/Data", .mail),
        ("/System/Library/AssetsV2/com_apple_MobileAsset_VoiceServices", .systemAssets),
        ("/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/x", .developer),
        ("/private/var/db/diagnostics", .logs),
        ("/private/var/db/other", .other),
        ("/opt/homebrew", .other),
    ])
    func sortsAPath(_ path: String, _ kind: StorageBreakdown.Kind) {
        #expect(StorageBreakdown.kind(of: path, homeDirectory: home) == kind)
    }

    @Test func theCategoriesAddUpToWhatWasMeasured() throws {
        let library = home + "/Library"
        let result = try breakdown([
            "/Applications": 100, "/Users": 400, home: 380, library: 200, library + "/Application Support": 90,
            library + "/Application Support/MobileSync": 50, library + "/Caches": 30, home + "/Pictures": 60, "/private/var/folders": 25,
        ], measured: 580)

        #expect(result.bytes[.applications] == 100)
        #expect(result.bytes[.otherUsers] == 20)
        #expect(result.bytes[.documents] == 120)
        #expect(result.bytes[.photos] == 60)
        #expect(result.bytes[.appData] == 40)
        #expect(result.bytes[.iosFiles] == 50)
        #expect(result.bytes[.caches] == 55)
        // The rest of the Library, and what is in no folder of the list.
        #expect(result.bytes[.other] == 135)
        #expect(result.folders[.other]?.map(\.path) == [library, "/"])
        #expect(result.folders[.appData] == [.init(path: library + "/Application Support", bytes: 40)])
        #expect(result.folders[.caches]?.map(\.bytes) == [30, 25])
        for (kind, folders) in result.folders { #expect(folders.reduce(0) { $0 + $1.bytes } == result.bytes[kind]) }
        #expect(result.folders[.macOS] == nil)
        #expect(result.bytes[.macOS] == 100)
        #expect(result.bytes[.virtualMemory] == 30)
        #expect(result.bytes[.startup] == 60)
        #expect(result.bytes[.otherVolumes] == 20)
        #expect(result.bytes.values.reduce(0, +) == 790)
        #expect(result.notAccountedFor == 110)
        #expect(result.bytes.values.reduce(0, +) + result.notAccountedFor == result.used)
    }

    /// Clones in iCloud Drive count in full, so the folders can add up to
    /// more than the disk holds.
    @Test func whatIsNotAccountedForIsNeverNegative() throws {
        let result = try breakdown(["/Applications": 100], measured: 5000)
        #expect(result.notAccountedFor == 0)
        #expect(result.bytes[.other] == 4900)
    }

    @Test func aFolderThatIsMissingTakesNothing() throws {
        let result = try breakdown([:], measured: 0)
        #expect(result.bytes[.photos] == nil)
        #expect(result.bytes[.other] == nil)
        #expect(result.notAccountedFor == 690)
    }
}
