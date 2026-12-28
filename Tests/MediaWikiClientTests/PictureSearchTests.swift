// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import Synchronization
import Testing
@testable import MediaWikiClient

private final class Commons: WikiTransport {
    private let seen = Mutex<[URL]>([])
    private let answers: [String]
    init(_ answers: String...) { self.answers = answers }

    func load(_ request: WikiRequest) async throws -> WikiResponse {
        let index = seen.withLock { $0.append(request.url); return $0.count - 1 }
        return WikiResponse(status: 200, body: Data(answers[min(index, answers.count - 1)].utf8))
    }

    /// The parameters of each request.
    var asked: [[String: String]] {
        seen.withLock { $0 }.map { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
        }
    }
    var host: String? { seen.withLock { $0.first?.host() } }

    var client: MediaWikiClient {
        MediaWikiClient(wiki: .commons, identity: ClientIdentity(application: "Test", version: "1.0", contact: URL(string: "https://example.org")!)!,
                        transport: self)
    }
}

private func page(_ name: String, _ index: Int, info: String = #"{"size":5,"width":20,"height":10,"mime":"image/jpeg","url":"https://upload.wikimedia.org/a.jpg?utm_source=x","extmetadata":{"Artist":{"value":"<a href=\"//x\">Ada</a>"},"LicenseShortName":{"value":"CC BY-SA 4.0"}}}"#) -> String {
    #"{"pageid":\#(index),"ns":6,"title":"File:\#(name)","index":\#(index),"imageinfo":[\#(info)]}"#
}

@Suite struct PictureSearchTests {
    @Test func bestMatchComesFirst() async throws {
        let commons = Commons(#"{"batchcomplete":true,"continue":{"gsroffset":2,"continue":"gsroffset||"},"query":{"pages":[\#(page("B.jpg", 2)),\#(page("A.jpg", 1))]}}"#)
        let found = try await commons.client.searchPictures(" Turm & Drang ", limit: 2, width: 640, language: "de")
        #expect(found.files.map(\.fileTitle) == ["File:A.jpg", "File:B.jpg"] && found.continuation == 2)
        #expect(found.files[0].author == "Ada" && found.files[0].license == "CC BY-SA 4.0")
        #expect(found.files[0].originalURL?.absoluteString == "https://upload.wikimedia.org/a.jpg")
        let asked = commons.asked[0]
        #expect(commons.host == "commons.wikimedia.org")
        #expect(asked["gsrsearch"] == "filetype:bitmap|drawing Turm & Drang" && asked["gsrlimit"] == "2" && asked["gsrnamespace"] == "6")
        #expect(asked["iiurlwidth"] == "640" && asked["iiextmetadatalanguage"] == "de" && asked["gsroffset"] == nil)
        _ = try await commons.client.searchPictures("Turm", continuing: found.continuation)
        #expect(commons.asked[1]["gsroffset"] == "2")
    }

    @Test func detailsInPartsAreJoined() async throws {
        let commons = Commons(
            #"{"continue":{"iistart":"x","continue":"||"},"query":{"pages":[\#(page("A.jpg", 1)),{"pageid":2,"title":"File:B.jpg","index":2}]}}"#,
            #"{"batchcomplete":true,"query":{"pages":[{"pageid":1,"title":"File:A.jpg","index":1},\#(page("B.jpg", 2))]}}"#)
        let found = try await commons.client.searchPictures("Turm")
        #expect(found.files.map(\.fileTitle) == ["File:A.jpg", "File:B.jpg"] && found.continuation == nil)
        #expect(commons.asked[1]["iistart"] == "x" && commons.asked.count == 2)
    }

    @Test func nothingFoundAndNothingAsked() async throws {
        let commons = Commons(#"{"batchcomplete":true}"#)
        #expect(try await commons.client.searchPictures("  ").files.isEmpty)
        #expect(commons.asked.isEmpty)
        #expect(try await commons.client.searchPictures("xyzzy") == FileSearch(files: [], continuation: nil))
    }

    @Test func anIncompleteAnswerIsAnError() async {
        let commons = Commons(#"{"query":{"pages":[]}}"#)
        await #expect(throws: WikiError.unexpectedResponse) { try await commons.client.searchPictures("Turm") }
        let failure = Commons(#"{"error":{"code":"cirrussearch-too-busy-error"}}"#)
        await #expect(throws: WikiError.unavailable(status: 200)) { try await failure.client.searchPictures("Turm") }
    }
}
