import Foundation

/// Everything App Updates asks of the network. No other file of CleanAway
/// makes a request; its own updates are Sparkle's.
///
/// Three kinds of request leave the Mac, and none says which apps are on it:
///
/// - the list of all Homebrew casks, always the whole file;
/// - the feed an app names in its Info.plist, from the address given there;
/// - a new version of an app, when the user presses Update for it.
///
/// Only over `https`, redirects included; without cookies, and with nothing
/// about the Mac or the version installed.
struct UpdateNetwork: Sendable {
    enum Failure: Error { case notAllowed, badAnswer }

    enum CatalogueAnswer: Sendable {
        /// The same as the copy whose tag was sent.
        case unchanged
        case new(Data, tag: String?)
    }

    static let catalogue = URL(string: "https://formulae.brew.sh/api/cask.json")!
    /// About three times what the list is in 2026, and thirty times the
    /// largest feed seen.
    private static let largestCatalogue = 64 * 1_048_576, largestFeed = 10 * 1_048_576, largestApp = 16 * 1_073_741_824

    private let session: URLSession

    init() {
        let configuration = Self.configuration()
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 90
        session = URLSession(configuration: configuration)
    }

    private static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 2
        return configuration
    }

    /// The list of all casks, unless it is still the one with this tag.
    func catalogue(tag: String?) async throws -> CatalogueAnswer {
        let (data, response) = try await load(Self.request(Self.catalogue, tag: tag), limit: Self.largestCatalogue)
        switch response.statusCode {
        case 304 where tag != nil: return .unchanged
        case 200: return .new(data, tag: response.value(forHTTPHeaderField: "ETag"))
        default: throw Failure.badAnswer
        }
    }

    /// What an app's feed says; nil when it couldn't be read.
    func feed(_ url: URL) async -> Data? {
        guard let (data, response) = try? await load(Self.request(url), limit: Self.largestFeed), response.statusCode == 200 else { return nil }
        return data
    }

    /// Saves the new version of an app in `file`, telling how much of it has
    /// arrived, from 0 to 1, when the server says how large it is.
    func download(_ url: URL, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard Self.isAllowed(url), !AppDatabaseLocation.isTestHost else { throw Failure.notAllowed }
        let configuration = Self.configuration()
        // The time a large app needs.
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 6 * 3600
        try await Self.download(Self.request(url), to: file, configuration: configuration, progress: progress)
    }

    /// Tests give a configuration that answers without the network.
    static func download(_ request: URLRequest, to file: URL, configuration: URLSessionConfiguration, patience: TimeInterval = 2,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try await Download(request, to: handle, configuration: configuration, limit: largestApp, patience: patience, progress: progress).run()
    }

    static func request(_ url: URL, tag: String? = nil) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        request.setValue("CleanAway/\(version)", forHTTPHeaderField: "User-Agent")
        // In place of the languages set on this Mac.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    static func isAllowed(_ url: URL?) -> Bool { url?.scheme?.lowercased() == "https" }

    private func load(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard Self.isAllowed(request.url), !AppDatabaseLocation.isTestHost else { throw Failure.notAllowed }
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                task.delegate = Receiver(limit: limit, continuation: continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// Collects an answer as it arrives, stops one that is too large, and
    /// follows a redirect only to another `https` address. The session calls
    /// it on one queue, never twice at once.
    private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>
        private var data = Data()

        init(limit: Int, continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>) {
            self.limit = limit
            self.continuation = continuation
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(UpdateNetwork.isAllowed(request.url) ? request : nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            guard data.count + chunk.count <= limit else { return dataTask.cancel() }
            data.append(chunk)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error {
                continuation.resume(throwing: error)
            } else if let response = task.response as? HTTPURLResponse {
                continuation.resume(returning: (data, response))
            } else {
                continuation.resume(throwing: Failure.badAnswer)
            }
        }
    }

    /// Saves one large file. A server may give one connection a hundredth of
    /// what the next one gets, and an address may lead to a busy server now
    /// and to a free one a moment later. So a download that would take long
    /// is spread over a few connections, each with its own part of the file.
    /// When one is done, the part that would take longest is shared again, by
    /// how fast each is, so that no slow one is waited for. A fast download
    /// keeps its one connection, and so does one from a server that doesn't
    /// send parts.
    ///
    /// Everything happens on `queue`.
    private final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        /// The bytes one connection fetches: from `next` up to `end`.
        private final class Part: @unchecked Sendable {
            var task: URLSessionTask?
            var address: URL?
            var next: Int, end: Int
            /// The part this one takes its bytes from once the server agrees.
            var source: Part?
            var opened = Date(), arrived = 0
            private var measured = Date(), before = 0, last: Double?

            init(address: URL?, next: Int, end: Int, source: Part? = nil) {
                self.address = address
                self.next = next
                self.end = end
                self.source = source
            }

            var left: Int { end - next }

            /// Bytes a second, over the last second or two; nil in the first.
            func speed(at now: Date) -> Double? {
                let time = now.timeIntervalSince(measured)
                guard time >= 1 else { return last }
                last = Double(arrived - before) / time
                (measured, before) = (now, arrived)
                return last
            }

            func begin() {
                (opened, measured) = (Date(), Date())
                (arrived, before, last) = (0, 0, nil)
            }
        }

        private static let mostConnections = 6, mostFailures = 5, mostRefusals = 3
        /// Less than this isn't worth another connection.
        private static let smallestShare = 512 * 1024

        private let queue = DispatchQueue(label: "CleanAway.Download")
        private let callbacks = OperationQueue()
        private let configuration: URLSessionConfiguration
        private let file: FileHandle
        private let limit: Int
        /// How long one connection is given to show that it is fast.
        private let patience: TimeInterval
        private let progress: @Sendable (Double) -> Void
        private let request: URLRequest
        private var continuation: CheckedContinuation<Void, any Error>?
        private var isOver = false
        private var parts: [Part] = []
        /// Nil until the server has said it.
        private var size: Int?
        /// The mark of this very file, when the server sends parts of it.
        private var mark: String?
        /// Where the first connection was led to.
        private var firstAddress: URL?
        /// Where the last part that was done came from, and how fast.
        private var good: (address: URL, speed: Double)?
        private var isSpreading = false, mayAskAgain = true
        private var started = Date.distantPast
        private var received = 0, failures = 0, refusals = 0, told = 0.0

        init(_ request: URLRequest, to file: FileHandle, configuration: URLSessionConfiguration, limit: Int, patience: TimeInterval,
             progress: @escaping @Sendable (Double) -> Void) {
            self.request = request
            self.file = file
            self.configuration = configuration
            self.limit = limit
            self.patience = patience
            self.progress = progress
            callbacks.underlyingQueue = queue
            callbacks.maxConcurrentOperationCount = 1
        }

        func run() async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    queue.async { self.start(continuation) }
                }
            } onCancel: {
                queue.async { self.finish(CancellationError()) }
            }
        }

        private func start(_ continuation: CheckedContinuation<Void, any Error>) {
            guard !isOver else { return continuation.resume(throwing: CancellationError()) }
            self.continuation = continuation
            let whole = Part(address: request.url, next: 0, end: .max)
            parts = [whole]
            open(whole)
        }

        private func finish(_ error: (any Error)? = nil) {
            guard !isOver else { return }
            isOver = true
            for part in parts { part.task?.cancel() }
            parts = []
            if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
            continuation = nil
        }

        /// Each in a session of its own: requests of one session to the same
        /// server share a connection.
        private func open(_ part: Part) {
            var request = request
            request.url = part.address
            if let mark {
                request.setValue("bytes=\(part.next)-\(part.end - 1)", forHTTPHeaderField: "Range")
                request.setValue(mark, forHTTPHeaderField: "If-Range")
            }
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: callbacks)
            part.begin()
            part.task = session.dataTask(with: request)
            part.task?.resume()
            session.finishTasksAndInvalidate()
        }

        private func close(_ part: Part) {
            parts.removeAll { $0 === part }
            part.task?.cancel()
        }

        private func part(of task: URLSessionTask) -> Part? { parts.first { $0.task === task } }

        /// One more connection, when the rest would take long. One at a time:
        /// the next is opened when the server has answered this one.
        private func addConnection() {
            guard refusals < Self.mostRefusals, mark != nil, let size, parts.count < Self.mostConnections, !parts.contains(where: { $0.source != nil })
            else { return }
            let now = Date(), time = now.timeIntervalSince(started), average = Double(received) / max(time, 0.001) / Double(max(parts.count, 1))
            if !isSpreading {
                guard time >= patience, Double(size - received) > average * patience * 2.5 else { return }
                isSpreading = true
            }
            // A new connection counts as an average one until it has shown its speed.
            let waits = parts.map { (part: $0, speed: max($0.speed(at: now) ?? good?.speed ?? average, 1)) }
            guard let slowest = waits.max(by: { Double($0.part.left) / $0.speed < Double($1.part.left) / $1.speed }),
                  slowest.part.left >= Self.smallestShare, Double(slowest.part.left) > slowest.speed * min(patience, 1)
            else { return }
            let kept = Double(slowest.part.left) * slowest.speed / (slowest.speed + (good?.speed ?? slowest.speed))
            let part = Part(address: good?.address ?? (mayAskAgain ? request.url : firstAddress), next: slowest.part.next + Int(kept),
                            end: slowest.part.end, source: slowest.part)
            parts.append(part)
            open(part)
        }

        /// Fetches the rest of a part again, a moment later, or gives up.
        private func failed(_ part: Part, _ error: any Error) {
            guard part.source == nil else {
                // Nothing was taken from the other part yet. The next one asks elsewhere.
                if good != nil { good = nil } else { mayAskAgain = false }
                refusals += 1
                return close(part)
            }
            failures += 1
            guard mark != nil, failures <= Self.mostFailures else { return finish(error) }
            part.task?.cancel()
            part.task = nil
            queue.asyncAfter(deadline: .now() + 1) {
                guard self.parts.contains(where: { $0 === part }) else { return }
                self.open(part)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(UpdateNetwork.isAllowed(request.url) ? request : nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let part = part(of: dataTask), let response = response as? HTTPURLResponse else { return completionHandler(.cancel) }
            if mark == nil { readFirst(response, for: part) } else { readPart(response, for: part) }
            completionHandler(self.part(of: dataTask) == nil ? .cancel : .allow)
        }

        private func readFirst(_ response: HTTPURLResponse, for part: Part) {
            guard response.statusCode == 200, response.expectedContentLength <= Int64(limit) else { return finish(Failure.badAnswer) }
            started = Date()
            // A compressed answer has another size than the file.
            guard response.expectedContentLength > 0, response.value(forHTTPHeaderField: "Content-Encoding") == nil else { return }
            size = Int(response.expectedContentLength)
            part.end = Int(response.expectedContentLength)
            let tag = response.value(forHTTPHeaderField: "ETag").flatMap { $0.hasPrefix("\"") ? $0 : nil }
            guard response.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes", let url = response.url,
                  let mark = tag ?? response.value(forHTTPHeaderField: "Last-Modified")
            else { return }
            self.mark = mark
            firstAddress = url
            part.address = url
        }

        private func readPart(_ response: HTTPURLResponse, for part: Part) {
            guard let size, response.statusCode == 206, response.value(forHTTPHeaderField: "Content-Encoding") == nil,
                  let range = response.value(forHTTPHeaderField: "Content-Range")?.lowercased(),
                  range.hasPrefix("bytes \(part.next)-"), range.hasSuffix("/\(size)")
            else { return failed(part, Failure.badAnswer) }
            part.address = response.url
            guard let source = part.source else { return }
            guard parts.contains(where: { $0 === source }) else { return close(part) }
            // The other one may have come this far while the server answered;
            // the few bytes then arrive twice.
            received -= max(source.next - part.next, 0)
            if source.next < part.next { source.end = part.next } else { close(source) }
            part.source = nil
            addConnection()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            guard let part = part(of: dataTask) else { return }
            let wanted = chunk.prefix(part.end - part.next)
            guard received + wanted.count <= limit else { return finish(Failure.badAnswer) }
            do {
                try file.seek(toOffset: UInt64(part.next))
                try file.write(contentsOf: wanted)
            } catch { return finish(error) }
            part.next += wanted.count
            part.arrived += wanted.count
            received += wanted.count
            // In steps of one percent, not at each of the thousands of pieces.
            if let size, case let share = Double(received) / Double(size), share >= told + 0.01 {
                told = share
                progress(share)
            }
            if part.next == part.end {
                if let address = part.address { good = (address, Double(part.arrived) / max(Date().timeIntervalSince(part.opened), 0.001)) }
                close(part)
            }
            if received == size { finish() } else { addConnection() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            guard let part = part(of: task) else { return }
            if error == nil, size == nil { finish() } else { failed(part, error ?? Failure.badAnswer) }
        }
    }
}
