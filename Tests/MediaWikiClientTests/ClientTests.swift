// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import Synchronization
import Testing
@testable import MediaWikiClient

private final class Recorded: WikiTransport {
    private struct State { var requests: [WikiRequest] = [], waits: [Duration] = [], running = 0, mostRunning = 0 }
    private let state = Mutex(State())
    var requests: [WikiRequest] { state.withLock { $0.requests } }
    var waits: [Duration] { state.withLock { $0.waits } }
    var mostRunning: Int { state.withLock { $0.mostRunning } }
    private let answer: @Sendable (Int, WikiRequest) async throws -> WikiResponse

    init(_ answer: @escaping @Sendable (Int, WikiRequest) async throws -> WikiResponse) { self.answer = answer }

    func load(_ request: WikiRequest) async throws -> WikiResponse {
        let index = state.withLock { state in
            state.requests.append(request)
            state.running += 1
            state.mostRunning = max(state.mostRunning, state.running)
            return state.requests.count - 1
        }
        defer { state.withLock { $0.running -= 1 } }
        return try await answer(index, request)
    }

    func client(_ retry: RetryPolicy = .init()) -> MediaWikiClient {
        MediaWikiClient(
            wiki: .wikipedia("de")!,
            identity: ClientIdentity(application: "Test", version: "1.0", contact: URL(string: "https://example.org")!)!,
            retry: retry, transport: self) { wait in self.state.withLock { $0.waits.append(wait) } }
    }
}

private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json")))
}

@Suite struct ClientTests {
    @Test func searchReadsARecordedAnswer() async throws {
        let body = try sample("search")
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: body) }
        let results = try await recorded.client().search(" Eiffel+1 & ä ", limit: 5)
        #expect(results.map(\.title).prefix(3) == ["Eiffel", "Eiffelturm", "Gustave Eiffel"])
        #expect(results[1].description == "Eisenfachwerkturm auf dem Champs de Mars in Paris")
        #expect(results[0].thumbnailURL == nil)
        let request = try #require(recorded.requests.first)
        #expect(request.url.absoluteString == "https://de.wikipedia.org/w/rest.php/v1/search/title?limit=5&q=Eiffel%2B1%20%26%20%C3%A4")
        #expect(request.userAgent == "Test/1.0 (https://example.org)")
    }

    @Test func emptySearchSendsNothing() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 500, body: Data()) }
        #expect(try await recorded.client().search("  ").isEmpty)
        #expect(recorded.requests.isEmpty)
    }

    @Test func textSearchShowsWhereTheWordsAre() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: Data(#"""
            {"pages":[{"id":1,"key":"A_b","title":"A b","excerpt":"the <span class=\"searchmatch\">iron</span> &amp; steel",
            "matched_title":null,"description":null,"thumbnail":null}]}
            """#.utf8)) }
        let client = recorded.client()
        #expect(try await client.searchText("iron", limit: 500).map(\.excerpt) == ["the iron & steel"])
        #expect(try await client.search("iron").map(\.excerpt) == [nil])
        #expect(recorded.requests[0].url.absoluteString == "https://de.wikipedia.org/w/rest.php/v1/search/page?limit=100&q=iron")
    }

    @Test func historyReadsARecordedAnswer() async throws {
        let body = try sample("revisions")
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: body) }
        let client = recorded.client()
        let list = try await client.revisions(pageID: 1300, limit: 3)
        #expect(list.title == "Eisenoxid" && list.pageID == 1300)
        #expect(list.revisions.map(\.id) == [270_346_460, 263_042_393, 222_947_173])
        #expect(list.revisions[1] == Revision(id: 263_042_393, parentID: 222_947_173, savedAt: "2026-01-05T04:13:07Z",
                                              byteCount: 350, isMinor: false))
        #expect(list.revisions[2].isMinor)
        _ = try await client.revisions(pageID: 1300, continuing: list.continuation)
        let queries = recorded.requests.map { $0.url.query ?? "" }
        #expect(!queries[0].contains("rvcontinue") && queries[0].contains("pageids=1300") && queries[0].contains("rvlimit=3"))
        #expect(queries[1].contains("rvcontinue=20220517094201%7C222947166"))
        // An answer about another page is not taken for this one.
        await #expect(throws: WikiError.unexpectedResponse) { try await client.revisions(pageID: 7) }
    }

    @Test func theFirstRevisionAndMissingPages() async throws {
        let first = Recorded { _, _ in WikiResponse(status: 200, body: Data(#"""
            {"query":{"pages":[{"pageid":7,"title":"A","revisions":[{"revid":9,"parentid":0,"timestamp":"t","minor":false}]}]}}
            """#.utf8)) }
        let list = try await first.client().revisions(pageID: 7)
        #expect(list.revisions[0].parentID == nil && list.revisions[0].byteCount == nil && list.continuation == nil)
        let missing = Recorded { _, _ in WikiResponse(status: 200, body: Data(#"{"query":{"pages":[{"pageid":7,"missing":true}]}}"#.utf8)) }
        await #expect(throws: WikiError.notFound) { try await missing.client().revisions(pageID: 7) }
        await #expect(throws: WikiError.notFound) { try await missing.client().revisions(pageID: 0) }
        #expect(missing.requests.count == 1)
    }

    @Test func aRevisionMustBelongToThePage() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: Data(#"""
            {"id":21,"timestamp":"2026-01-05T04:13:07Z","content_model":"wikitext","page":{"id":7,"key":"A","title":"A"},
            "license":{"url":"//example.org/l","title":"L"},"html":"<p>x</p>"}
            """#.utf8)) }
        let client = recorded.client()
        let page = try await client.page(revision: 21, pageID: 7)
        #expect(page.source.revisionID == 21 && page.source.pageID == 7 && page.source.licenseURL?.host == "example.org")
        #expect(recorded.requests[0].url.absoluteString == "https://de.wikipedia.org/w/rest.php/v1/revision/21/with_html")
        await #expect(throws: WikiError.unexpectedResponse) { try await client.page(revision: 21, pageID: 8) }
        await #expect(throws: WikiError.unexpectedResponse) { try await client.page(revision: 22, pageID: 7) }
    }

    @Test func fileInfoReadsARecordedAnswer() async throws {
        let body = try sample("files")
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: body) }
        let title = "Datei:Paris - Eiffelturm - Erste Plattform.jpg"
        let files = try await recorded.client().fileInfo(["Datei:Unknown.jpg", title, title])
        let file = try #require(files.first)
        #expect(files.count == 2 && files[0] == files[1])
        #expect(file.fileTitle == title && file.width == 3784 && file.scaledWidth == 1280 && file.byteCount == 3_099_002)
        #expect(file.author == "Taxiarchos228" && file.license == "CC BY 3.0")
        #expect(file.licenseURL?.absoluteString == "https://creativecommons.org/licenses/by/3.0")
        #expect(file.originalURL?.query == nil && file.scaledURL?.query == nil)
        #expect(file.attribution == nil)
    }

    @Test func manyFilesAreSplitAndLongAnswersContinued() async throws {
        let recorded = Recorded { index, _ in
            let more = index == 0 ? #""continue":{"iistart":"x","continue":"||"},"# : ""
            return WikiResponse(status: 200, body: Data("{\(more)\"query\":{\"pages\":[]}}".utf8))
        }
        _ = try await recorded.client().fileInfo((0..<60).map { "File:\($0).jpg" })
        let queries = recorded.requests.map { $0.url.query ?? "" }
        #expect(queries.count == 3)
        #expect(queries[1].contains("iistart=x") && !queries[2].contains("iistart"))
    }

    @Test func pagesWithSeveralMeaningsAreRecognised() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: Data(#"""
            {"query":{"normalized":[{"from":"merkur","to":"Merkur"}],"redirects":[{"from":"Alt","to":"Neu"}],
            "pages":[{"title":"Merkur","pageprops":{"disambiguation":""}},{"title":"Neu"}]}}
            """#.utf8)) }
        #expect(try await recorded.client().disambiguationPages(among: ["merkur", "Alt"]) == ["merkur"])
    }

    @Test func titlesCannotLeaveTheirPlace() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 404, body: Data()) }
        await #expect(throws: WikiError.notFound) { try await recorded.client().page("AC/DC?x#y z") }
        await #expect(throws: WikiError.notFound) { try await recorded.client().page("..") }
        #expect(recorded.requests.map(\.url.absoluteString)
            == ["https://de.wikipedia.org/w/rest.php/v1/page/AC%2FDC%3Fx%23y_z/with_html"])
    }

    @Test func waitsAsLongAsAsked() async throws {
        let recorded = Recorded { index, _ in
            index == 0 ? WikiResponse(status: 429, body: Data(), retryAfter: "28")
                : index == 1 ? WikiResponse(status: 503, body: Data())
                : WikiResponse(status: 200, body: Data(#"{"pages":[]}"#.utf8))
        }
        _ = try await recorded.client().search("x")
        #expect(recorded.waits == [.seconds(28), .seconds(10)])
    }

    @Test func waitsLongerWhenTheFirstWaitWasTooShort() async throws {
        let recorded = Recorded { index, _ in
            index < 2 ? WikiResponse(status: 429, body: Data(), retryAfter: "1") : WikiResponse(status: 200, body: Data(#"{"pages":[]}"#.utf8))
        }
        _ = try await recorded.client().search("x")
        #expect(recorded.waits == [.seconds(1), .seconds(10)])
    }

    @Test func givesUpWhenTheWaitIsTooLong() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 429, body: Data(), retryAfter: "600") }
        await #expect(throws: WikiError.rateLimited(retryAfter: .seconds(600))) { try await recorded.client().search("x") }
        #expect(recorded.requests.count == 1 && recorded.waits.isEmpty)
    }

    @Test func givesUpAfterTheLastTry() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 429, body: Data()) }
        await #expect(throws: WikiError.rateLimited(retryAfter: nil)) { try await recorded.client().search("x") }
        #expect(recorded.requests.count == 3)
    }

    @Test func requestsGoOutOneByOne() async throws {
        let recorded = Recorded { _, _ in
            try await Task.sleep(for: .milliseconds(5))
            return WikiResponse(status: 200, body: Data(#"{"pages":[]}"#.utf8))
        }
        let client = recorded.client()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<8 { group.addTask { _ = try await client.search("\(index)") } }
            try await group.waitForAll()
        }
        #expect(recorded.requests.count == 8 && recorded.mostRunning == 1)
    }

    @Test func aCancelledCallLeavesTheQueueUsable() async throws {
        let recorded = Recorded { index, _ in
            if index == 0 { try await Task.sleep(for: .milliseconds(100)) }
            return WikiResponse(status: 200, body: Data(#"{"pages":[]}"#.utf8))
        }
        let client = recorded.client()
        let first = Task { try await client.search("first") }
        while recorded.requests.isEmpty { await Task.yield() }
        let second = Task { try await client.search("second") }
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        _ = try await first.value
        _ = try await client.search("third")
        #expect(recorded.requests.count == 2)
    }

    @Test func filesComeOnlyFromKnownHosts() async throws {
        let recorded = Recorded { _, _ in WikiResponse(status: 200, body: Data([1, 2, 3])) }
        let client = recorded.client()
        for bad in ["https://example.org/a.jpg", "http://upload.wikimedia.org/a.jpg", "https://upload.wikimedia.org:8080/a",
                    "https://user@upload.wikimedia.org/a", "file:///etc/hosts"] {
            await #expect(throws: WikiError.addressNotAllowed) { try await client.file(at: URL(string: bad)!, maximumBytes: 10) }
        }
        let good = URL(string: "https://upload.wikimedia.org/a.jpg")!
        #expect(try await client.file(at: good, maximumBytes: 3).count == 3)
        await #expect(throws: WikiError.tooLarge) { try await client.file(at: good, maximumBytes: 2) }
    }

    @Test func contactIsRequiredAndStaysInTheHeader() {
        let contact = URL(string: "https://example.org/a")!
        #expect(ClientIdentity(application: "", version: "1", contact: contact) == nil)
        #expect(ClientIdentity(application: "A\r\nX: y", version: "1", contact: contact) == nil)
        #expect(ClientIdentity(application: "A", version: "1", contact: URL(string: "file:///a")!) == nil)
    }

    @Test func retryAfterAsDate() {
        let now = Date(timeIntervalSince1970: 1_798_329_600)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        #expect(MediaWikiClient.wait(format.string(from: now.addingTimeInterval(30)), now: now) == .seconds(30))
        #expect(MediaWikiClient.wait("soon", now: now) == nil)
    }
}
