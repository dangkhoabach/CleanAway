import Foundation

/// Everything App Updates asks of the network. No other file of CleanAway
/// makes a request; its own updates are Sparkle's.
///
/// Two kinds of request leave the Mac, and neither says which apps are on it:
///
/// - the list of all Homebrew casks, always the whole file;
/// - the feed an app names in its Info.plist, from the address given there.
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
    private static let largestCatalogue = 64 * 1_048_576, largestFeed = 10 * 1_048_576

    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 90
        configuration.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: configuration)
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
            if data.count + chunk.count > limit { dataTask.cancel() } else { data.append(chunk) }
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
}
