// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
import Testing
@testable import MediaWikiClient

/// Sends the start of an answer and then never ends it.
private final class EndlessAnswer: URLProtocol {
    static let started = Mutex(0), stopped = Mutex(0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": "1024"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{".utf8))
        Self.started.withLock { $0 += 1 }
    }
    override func stopLoading() { Self.stopped.withLock { $0 += 1 } }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct TransportTests {
    private let request = WikiRequest(url: URL(string: "https://de.wikipedia.org/x")!, userAgent: "Test/1.0", accept: "*/*",
                                      maximumBytes: 2_000, allowedHosts: ["de.wikipedia.org"])

    init() {
        EndlessAnswer.started.withLock { $0 = 0 }
        EndlessAnswer.stopped.withLock { $0 = 0 }
    }

    private func isStopped() async throws -> Bool {
        for _ in 0..<200 where EndlessAnswer.stopped.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        return EndlessAnswer.stopped.withLock { $0 } == 1
    }

    @Test func anAnswerWithoutEndIsGivenUp() async throws {
        let transport = URLSessionTransport(timeout: 60, totalTimeout: 0.3, protocolClasses: [EndlessAnswer.self])
        let error = await #expect(throws: URLError.self) { try await transport.load(request) }
        #expect(error?.code == .timedOut)
        #expect(try await isStopped())
    }

    @Test func cancellingStopsTheRequest() async throws {
        let transport = URLSessionTransport(timeout: 60, totalTimeout: 60, protocolClasses: [EndlessAnswer.self])
        let request = request
        let call = Task { try await transport.load(request) }
        while EndlessAnswer.started.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        call.cancel()
        await #expect(throws: CancellationError.self) { try await call.value }
        #expect(try await isStopped())
    }
}
