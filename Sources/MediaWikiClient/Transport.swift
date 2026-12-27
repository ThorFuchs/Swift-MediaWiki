// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

/// One request. Transports send it as it is, without cookies or stored credentials.
public struct WikiRequest: Sendable, Equatable {
    public var url: URL
    public var userAgent: String
    public var accept: String
    /// A transport stops loading beyond this size.
    public var maximumBytes: Int
    /// Hosts that a redirect may lead to. Always over https.
    public var allowedHosts: Set<String>

    /// Whether the request, or a redirect of it, may go to this address.
    public func allows(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return parts.scheme == "https" && parts.port == nil && parts.user == nil && parts.password == nil
            && allowedHosts.contains(parts.host ?? "")
    }
}

public struct WikiResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data
    public var contentType: String?
    /// The `Retry-After` header as it came.
    public var retryAfter: String?

    public init(status: Int, body: Data, contentType: String? = nil, retryAfter: String? = nil) {
        self.status = status
        self.body = body
        self.contentType = contentType
        self.retryAfter = retryAfter
    }
}

/// Loads one request. Tests and hosts can bring their own.
public protocol WikiTransport: Sendable {
    func load(_ request: WikiRequest) async throws -> WikiResponse
}

/// Loads over `URLSession` without cache, cookies or credentials.
public struct URLSessionTransport: WikiTransport {
    private let timeout: TimeInterval
    private let totalTimeout: TimeInterval
    private let protocolClasses: [URLProtocol.Type]?

    /// - Parameters:
    ///   - timeout: Seconds without any data before a request fails.
    ///   - totalTimeout: Seconds for a whole answer, however steadily it comes. The next request waits for this one,
    ///     so an answer that never ends must not hold up the others.
    ///
    /// Both fail with `URLError.timedOut`.
    public init(timeout: TimeInterval = 30, totalTimeout: TimeInterval = 300) {
        self.init(timeout: timeout, totalTimeout: totalTimeout, protocolClasses: nil)
    }

    init(timeout: TimeInterval, totalTimeout: TimeInterval, protocolClasses: [URLProtocol.Type]?) {
        self.timeout = timeout
        self.totalTimeout = totalTimeout
        self.protocolClasses = protocolClasses
    }

    public func load(_ request: WikiRequest) async throws -> WikiResponse {
        guard request.allows(request.url) else { throw WikiError.addressNotAllowed }
        var urlRequest = URLRequest(url: request.url)
        urlRequest.setValue(request.userAgent, forHTTPHeaderField: "User-Agent")
        urlRequest.setValue(request.accept, forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        let loader = Loader(request: request)
        let session = URLSession(configuration: configuration, delegate: loader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let totalTimeout = totalTimeout
        let clock = Task {
            try await Task.sleep(for: .seconds(totalTimeout))
            loader.stop(URLError(.timedOut))
        }
        defer { clock.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { loader.start(session.dataTask(with: urlRequest), $0) }
        } onCancel: {
            loader.stop(CancellationError())
        }
    }
}

private final class Loader: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<WikiResponse, any Error>?
        var response: HTTPURLResponse?
        var body = Data()
        var failure: (any Error)?
    }
    private let state = Mutex(State())
    private let request: WikiRequest

    init(request: WikiRequest) { self.request = request }

    func start(_ task: URLSessionDataTask, _ continuation: CheckedContinuation<WikiResponse, any Error>) {
        let isStopped = state.withLock { state in
            state.task = task
            state.continuation = continuation
            return state.failure != nil
        }
        // A cancelled task still reports its end, which resumes the continuation.
        task.resume()
        if isStopped { task.cancel() }
    }

    func stop(_ failure: any Error) {
        let task = state.withLock { state in
            if state.failure == nil { state.failure = failure }
            return state.task
        }
        task?.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        if let url = newRequest.url, request.allows(url) { return completionHandler(newRequest) }
        completionHandler(nil)
        stop(WikiError.addressNotAllowed)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let fits = response.expectedContentLength <= Int64(request.maximumBytes)
        state.withLock { $0.response = response as? HTTPURLResponse }
        completionHandler(fits ? .allow : .cancel)
        if !fits { stop(WikiError.tooLarge) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let fits = state.withLock { state in
            guard state.failure == nil, state.body.count + data.count <= request.maximumBytes else { return false }
            state.body.append(data)
            return true
        }
        if !fits { stop(WikiError.tooLarge) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result) = state.withLock { state in
            let continuation = state.continuation
            state.continuation = nil
            state.task = nil
            let result: Result<WikiResponse, any Error> =
                if let failure = state.failure { .failure(failure) }
                else if let error { .failure(error) }
                else if let response = state.response {
                    .success(WikiResponse(status: response.statusCode, body: state.body,
                                          contentType: response.value(forHTTPHeaderField: "Content-Type"),
                                          retryAfter: response.value(forHTTPHeaderField: "Retry-After")))
                } else { .failure(WikiError.unexpectedResponse) }
            return (continuation, result)
        }
        continuation?.resume(with: result)
    }
}
