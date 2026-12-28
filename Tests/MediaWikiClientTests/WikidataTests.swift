// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import Synchronization
import Testing
import WikidataFacts
@testable import MediaWikiClient

private final class Answers: WikiTransport {
    private let seen = Mutex<[URL]>([])
    var urls: [URL] { seen.withLock { $0 } }
    private let answer: @Sendable (URL) -> String
    init(_ answer: @escaping @Sendable (URL) -> String) { self.answer = answer }

    func load(_ request: WikiRequest) async throws -> WikiResponse {
        seen.withLock { $0.append(request.url) }
        return WikiResponse(status: 200, body: Data(answer(request.url).utf8))
    }

    static let identity = ClientIdentity(application: "Test", version: "1.0", contact: URL(string: "https://example.org")!)!
    var wiki: MediaWikiClient { MediaWikiClient(wiki: .wikipedia("de")!, identity: Self.identity, transport: self) }
    var wikidata: WikidataClient { WikidataClient(identity: Self.identity, transport: self) }
}

private func value(_ name: String, in url: URL) -> String {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value ?? ""
}

@Suite struct WikidataTests {
    @Test func manyPagesAreAskedForInParts() async throws {
        let answers = Answers { url in
            let pages = value("pageids", in: url).split(separator: "|").map { id in
                switch id {
                case "7": #"{"pageid":7,"missing":true}"#
                case "8": #"{"pageid":8,"ns":0,"title":"Alt","redirect":true,"revisions":[{"revid":80,"parentid":1,"timestamp":"2026-01-02T00:00:00Z"}]}"#
                default: #"{"pageid":\#(id),"ns":0,"title":"T\#(id)","revisions":[{"revid":1,"parentid":0,"timestamp":"2026-01-01T00:00:00Z"}]}"#
                }
            }
            return #"{"batchcomplete":true,"query":{"pages":[\#(pages.joined(separator: ","))]}}"#
        }
        let states = try await answers.wiki.pageStates(pageIDs: Array(1...60) + [1])
        #expect(states.count == 60 && answers.urls.count == 2)
        #expect(states[7] == .missing)
        #expect(states[8] == .present(title: "Alt", revisionID: 80, savedAt: "2026-01-02T00:00:00Z", isRedirect: true))
        #expect(states[60] == .present(title: "T60", revisionID: 1, savedAt: "2026-01-01T00:00:00Z", isRedirect: false))
        #expect(try await answers.wiki.pageStates(pageIDs: []).isEmpty)
        #expect(answers.urls.count == 2)
    }

    @Test func aPageWithoutAnAnswerIsAnError() async {
        let answers = Answers { _ in #"{"query":{"pages":[{"pageid":1,"title":"A","revisions":[{"revid":1,"timestamp":""}]}]}}"# }
        await #expect(throws: WikiError.unexpectedResponse) { try await answers.wiki.pageStates(pageIDs: [1, 2]) }
        await #expect(throws: WikiError.notFound) { try await answers.wiki.pageStates(pageIDs: [0]) }
    }

    @Test func articlesLeadToTheirItems() async throws {
        let answers = Answers { _ in
            #"{"query":{"pages":[{"pageid":1,"title":"A","pageprops":{"wikibase_item":"Q64"}},{"pageid":2,"title":"B"}]}}"#
        }
        #expect(try await answers.wiki.wikidataIDs(pageIDs: [2, 1]) == [1: "Q64"])
        #expect(value("pageids", in: answers.urls[0]) == "1|2" && answers.urls[0].host() == "de.wikipedia.org")
    }

    @Test func itemsComeFromWikidataOnly() async throws {
        let answers = Answers { _ in
            #"{"entities":{"Q64":{"type":"item","id":"Q64","lastrevid":5,"modified":"","labels":{"de":{"language":"de","value":"Berlin"}},"claims":[]}}}"#
        }
        let page = try await answers.wikidata.item("Q64", language: "de")
        #expect(page.item.label?.text == "Berlin")
        #expect(try WikidataPage(response: page.response, language: "de") == page)
        #expect(answers.urls[0].host() == "www.wikidata.org")
        #expect(value("languages", in: answers.urls[0]) == "de" && value("ids", in: answers.urls[0]) == "Q64")
        for id in ["P31", "Q", "Q1|Q2", ""] {
            await #expect(throws: WikiError.notFound) { try await answers.wikidata.item(id, language: "de") }
        }
        await #expect(throws: WikiError.unexpectedResponse) { try await answers.wikidata.item("Q64", language: "de|en") }
        #expect(answers.urls.count == 1)
    }

    @Test func aMissingItemIsNotFound() async {
        let answers = Answers { _ in #"{"error":{"code":"no-such-entity","info":""}}"# }
        await #expect(throws: WikiError.notFound) { try await answers.wikidata.item("Q64", language: "de") }
    }

    @Test func namesAreAskedForInParts() async throws {
        let answers = Answers { url in
            let entries = value("ids", in: url).split(separator: "|").map { #""\#($0)":{"id":"\#($0)","labels":{"de":{"language":"de","value":"N\#($0)"}}}"# }
            return #"{"entities":{\#(entries.joined(separator: ","))}}"#
        }
        let names = try await answers.wikidata.names((1...51).map { "Q\($0)" } + ["Q1", "P2", "L5"], language: "de")
        #expect(names.count == 52 && names["P2"]?.text == "NP2" && answers.urls.count == 2)
    }
}
