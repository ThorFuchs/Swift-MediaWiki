// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import MediaWikiCategories
import Synchronization
import Testing
@testable import MediaWikiClient

private final class Wikipedia: WikiTransport {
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

    var client: MediaWikiClient {
        MediaWikiClient(wiki: .wikipedia("de")!, identity: ClientIdentity(application: "Test", version: "1.0", contact: URL(string: "https://example.org")!)!,
                        transport: self)
    }
}

private func page(_ id: Int, _ name: String, _ info: String = #","categoryinfo":{"size":9,"pages":7,"files":0,"subcats":2,"hidden":false}"#) -> String {
    #"{"pageid":\#(id),"ns":14,"title":"Kategorie:\#(name)"\#(info)}"#
}
private let hidden = #","categoryinfo":{"size":1,"pages":1,"files":0,"subcats":0,"hidden":true}"#

@Suite struct CategoryTests {
    @Test func subcategoriesComeInParts() async throws {
        let wiki = Wikipedia(
            #"{"batchcomplete":true,"continue":{"gcmcontinue":"subcat|x|1","continue":"gcmcontinue||"},"query":{"pages":[\#(page(2, "Turm")),\#(page(3, "Wartung", hidden))]}}"#,
            #"{"batchcomplete":true,"query":{"pages":[\#(page(4, "Brücke", ""))]}}"#)
        let list = try await wiki.client.subcategories(of: "Bau & Werk")
        #expect(list.parent == "Bau & Werk" && list.isComplete)
        #expect(list.categories == [WikiCategory(name: "Turm", pageCount: 7, subcategoryCount: 2), WikiCategory(name: "Brücke", pageCount: 0, subcategoryCount: 0)])
        #expect(wiki.asked[0]["gcmtitle"] == "Category:Bau & Werk" && wiki.asked[0]["gcmtype"] == "subcat" && wiki.asked[0]["prop"] == "categoryinfo")
        #expect(wiki.asked[1]["gcmcontinue"] == "subcat|x|1" && wiki.asked.count == 2)
    }

    @Test func aLimitLeavesTheListOpen() async throws {
        let wiki = Wikipedia(#"{"batchcomplete":true,"continue":{"gcmcontinue":"x","continue":"||"},"query":{"pages":[\#(page(2, "A")),\#(page(3, "B"))]}}"#)
        let list = try await wiki.client.subcategories(of: "X", limit: 1)
        #expect(list.categories.map(\.name) == ["A"] && !list.isComplete && wiki.asked.count == 1)
    }

    @Test func nothingBelowIsNoError() async throws {
        let list = try await Wikipedia(#"{"batchcomplete":true}"#).client.subcategories(of: "X")
        #expect(list.categories.isEmpty && list.isComplete)
    }

    @Test func errorsWithStatus200AreNoEmptyAnswer() async throws {
        let busy = Wikipedia(#"{"error":{"code":"readonly","info":"x"}}"#)
        await #expect(throws: WikiError.unavailable(status: 200)) { try await busy.client.subcategories(of: "X") }
        let bad = Wikipedia(#"{"error":{"code":"invalidcategory","info":"x"}}"#)
        await #expect(throws: WikiError.unexpectedResponse) { try await bad.client.pages(inCategory: "X") }
        // The same part again and again.
        let circle = Wikipedia(#"{"batchcomplete":true,"continue":{"gcmcontinue":"x","continue":"||"},"query":{"pages":[]}}"#)
        await #expect(throws: WikiError.unexpectedResponse) { try await circle.client.subcategories(of: "X") }
    }

    @Test func parentsOfCategoriesAndPages() async throws {
        let wiki = Wikipedia(#"{"batchcomplete":true,"query":{"pages":[\#(page(1, "Turm nach Ort"))]}}"#)
        #expect(try await wiki.client.parentCategories(of: "Turm in Paris").map(\.name) == ["Turm nach Ort"])
        _ = try await wiki.client.categories(ofPage: "Eiffelturm")
        #expect(wiki.asked[0]["titles"] == "Category:Turm in Paris" && wiki.asked[0]["gclshow"] == "!hidden")
        #expect(wiki.asked[1]["titles"] == "Eiffelturm")
    }

    @Test func findingAsksForTheBeginning() async throws {
        let wiki = Wikipedia(#"{"batchcomplete":true,"continue":{"gpsoffset":2,"continue":"gpsoffset||"},"query":{"pages":[{"pageid":5,"ns":14,"title":"Kategorie:Turmbau","index":2},{"pageid":4,"ns":14,"title":"Kategorie:Turm","index":1}]}}"#)
        #expect(try await wiki.client.findCategories(" Turm ", limit: 2).map(\.name) == ["Turm", "Turmbau"])
        #expect(wiki.asked[0]["gpssearch"] == "Category:Turm" && wiki.asked[0]["gpsnamespace"] == "14")
        #expect(try await wiki.client.findCategories(" ").isEmpty && wiki.asked.count == 1)
    }

    @Test func pagesComeWithTheNextPart() async throws {
        let wiki = Wikipedia(#"{"batchcomplete":true,"continue":{"cmcontinue":"page|y|2","continue":"-||"},"query":{"categorymembers":[{"pageid":1329,"ns":0,"title":"Eiffelturm"}]}}"#)
        let part = try await wiki.client.pages(inCategory: "Turm in Paris", limit: 1)
        #expect(part.pages == [.init(pageID: 1329, title: "Eiffelturm")] && part.continuation == "page|y|2")
        _ = try await wiki.client.pages(inCategory: "Turm in Paris", continuing: part.continuation)
        #expect(wiki.asked[0]["cmtitle"] == "Category:Turm in Paris" && wiki.asked[0]["cmcontinue"] == nil && wiki.asked[1]["cmcontinue"] == "page|y|2")
    }

    @Test func searchingInABranch() async throws {
        let wiki = Wikipedia(#"{"pages":[]}"#)
        _ = try await wiki.client.searchText("Eisen", inCategory: #"Turm "Neu""#)
        _ = try await wiki.client.searchText("", inCategory: "Turm", includingSubcategories: false)
        #expect(wiki.asked.map { $0["q"] } == [#"deepcat:"Turm \"Neu\"" Eisen"#, #"incategory:"Turm""#])
    }

    @Test(arguments: ["", "A|B", "A#B", "[A]"]) func namesThatNoCategoryCanHave(_ name: String) async {
        let wiki = Wikipedia("{}")
        await #expect(throws: WikiError.notFound) { try await wiki.client.subcategories(of: name) }
        await #expect(throws: WikiError.notFound) { try await wiki.client.searchText("x", inCategory: name) }
        #expect(wiki.asked.isEmpty)
    }
}
