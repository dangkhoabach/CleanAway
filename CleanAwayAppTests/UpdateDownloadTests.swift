import Foundation
import Testing
@testable import CleanAway

/// Downloading a new version of an app, from a made-up server that answers
/// in the test itself: nothing reaches the network.
@Suite(.serialized) struct UpdateDownloadTests {
    /// Sends 12 MB. The first connection is slow, as on a bad route.
    private final class Server: URLProtocol, @unchecked Sendable {
        struct Setting {
            var sendsParts = true, tag = "\"one\""
            /// Seconds between two pieces of 64 KB, on the first connection.
            var pause = 0.02
            /// What the connections after the first get instead of a part.
            var refusal: Int?
            /// Connections that end early, by their number.
            var broken: Set<Int> = []
            var finalAddress: URL?
        }

        static let lock = NSLock()
        nonisolated(unsafe) static var setting = Setting()
        nonisolated(unsafe) static var requests: [URLRequest] = []
        static let file = Data((0 ..< 3 * 1_048_576).flatMap { withUnsafeBytes(of: UInt32($0)) { Array($0) } })
        private let stop = NSLock()
        private var isStopped = false

        static func start(_ setting: Setting) { lock.withLock { (self.setting, requests) = (setting, []) } }
        static var asked: [URLRequest] { lock.withLock { requests } }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() { stop.withLock { isStopped = true } }

        override func startLoading() {
            let (setting, number) = Self.lock.withLock {
                Self.requests.append(request)
                return (Self.setting, Self.requests.count - 1)
            }
            let thread = Thread { self.answer(setting, number: number) }
            thread.start()
        }

        private func answer(_ setting: Setting, number: Int) {
            let size = Self.file.count
            var headers = ["ETag": setting.tag, "Content-Length": "\(size)"], status = 200, range = 0 ..< size
            if setting.sendsParts { headers["Accept-Ranges"] = "bytes" }
            if let asked = request.value(forHTTPHeaderField: "Range")?.dropFirst(6).split(separator: "-").compactMap({ Int($0) }), asked.count == 2 {
                range = asked[0] ..< asked[1] + 1
                status = setting.refusal ?? 206
                headers["Content-Range"] = "bytes \(asked[0])-\(asked[1])/\(size)"
                headers["Content-Length"] = "\(range.count)"
            }
            let response = HTTPURLResponse(url: setting.finalAddress ?? request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            var sent = range.lowerBound
            while sent < range.upperBound {
                if stop.withLock({ isStopped }) { return }
                if setting.broken.contains(number), sent > range.lowerBound + 200_000 {
                    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                    return
                }
                let end = min(sent + 65_536, range.upperBound)
                client?.urlProtocol(self, didLoad: Self.file.subdata(in: sent ..< end))
                sent = end
                Thread.sleep(forTimeInterval: number == 0 ? setting.pause : 0.01)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private final class Shares: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Double] = []
        func add(_ share: Double) { lock.withLock { list.append(share) } }
        var all: [Double] { lock.withLock { list } }
    }

    private let address = URL(string: "https://planner.example/Planner.dmg")!

    private func download(_ setting: Server.Setting, patience: TimeInterval = 0.1) async throws -> (file: Data, shares: [Double]) {
        Server.start(setting)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Server.self]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateDownloadTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let shares = Shares()
        try await UpdateNetwork.download(UpdateNetwork.request(address), to: file, configuration: configuration, patience: patience) { shares.add($0) }
        return (try Data(contentsOf: file), shares.all)
    }

    @Test func aSlowDownloadIsSpreadOverMoreConnections() async throws {
        // One connection would need 19 seconds.
        let start = Date()
        let (file, shares) = try await download(.init(pause: 0.1, finalAddress: URL(string: "https://mirror.example/Planner.dmg")))
        #expect(file == Server.file)
        #expect(Date().timeIntervalSince(start) < 8)
        #expect(shares == shares.sorted() && (shares.last ?? 0) > 0.98)
        let others = Server.asked.dropFirst()
        #expect(others.count >= 5)
        // The address is asked again, since it may lead to another server now.
        #expect(others.first?.url == address)
        #expect(others.allSatisfy { $0.value(forHTTPHeaderField: "If-Range") == "\"one\"" })
        #expect(Server.asked.first?.value(forHTTPHeaderField: "Range") == nil)
    }

    @Test func aFastDownloadKeepsItsOneConnection() async throws {
        #expect(try await download(.init(pause: 0)).file == Server.file)
        #expect(Server.asked.count == 1)
    }

    @Test func aServerWithoutPartsIsAskedOnce() async throws {
        #expect(try await download(.init(sendsParts: false, pause: 0.01), patience: 0).file == Server.file)
        #expect(Server.asked.count == 1)
    }

    /// Too many connections, no right to a part, or another file by now.
    @Test(arguments: [429, 403, 200]) func aRefusedConnectionChangesNothing(status: Int) async throws {
        #expect(try await download(.init(pause: 0.01, refusal: status), patience: 0.1).file == Server.file)
        #expect(Server.asked.count == 4)
    }

    @Test func aLostConnectionGoesOnWhereItStopped() async throws {
        #expect(try await download(.init(broken: [0, 2])).file == Server.file)
    }

    @Test func aServerThatKeepsFailingIsGivenUp() async throws {
        await #expect(throws: (any Error).self) { try await download(.init(sendsParts: false, broken: [0])) }
        #expect(Server.asked.count == 1)
    }

    @Test func cancellingEndsEveryConnection() async throws {
        let task = Task { try await download(.init(pause: 0.1), patience: 0) }
        try await Task.sleep(for: .seconds(0.5))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        let asked = Server.asked.count
        try await Task.sleep(for: .seconds(0.5))
        #expect(Server.asked.count == asked)
    }
}
