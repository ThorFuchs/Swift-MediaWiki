// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import MediaWikiArticle

@Suite struct CitedWorkTests {
    /// Counted apart from the parser: list items of references with such a span, and spans outside of them.
    @Test(arguments: [(Sample.eiffelturm, 14, 2), (.einstein, 90, 21), (.pythagoras, 15, 4), (.jupiter, 269, 2)])
    func realReferences(_ sample: Sample, cited: Int, listed: Int) throws {
        let article = try sample.article()
        #expect(article.references.filter { !$0.works.isEmpty }.count == cited)
        #expect(article.works.count == listed)
        #expect(article.references.flatMap(\.works).count == (sample == .jupiter ? 270 : cited))
        for work in article.references.flatMap(\.works) + article.works.map(\.work) {
            #expect(work.title != nil)
            for text in [work.title, work.container, work.publisher].compactMap(\.self) + work.authors {
                #expect(!text.contains("[[") && !text.contains("&nbsp;") && !text.contains("%20"))
            }
        }
    }

    @Test func aReferenceWithoutFieldsStaysText() throws {
        let reference = try #require(try Sample.eiffelturm.article().references.first { $0.works.isEmpty })
        #expect(!reference.content.plainText.isEmpty)
    }

    @Test func aListOfLiteratureNamesItsSection() throws {
        let article = try Sample.einstein.article()
        let book = try #require(article.works.first { $0.work.authors == ["Max von Laue"] })
        #expect(book.work.container == "Neue Deutsche Biographie" && book.work.identifiers["isbn"] == "3428001850")
        #expect(article.sections[book.section].blocks.plainText.contains(try #require(book.work.title)))
    }

    @Test func anArticleInAJournal() throws {
        let work = try #require(CitedWork(contextObject: """
            ctx_ver=Z39.88-2004&rft_val_fmt=info%3Aofi%2Ffmt%3Akev%3Amtx%3Ajournal&rft.genre=article&rft.jtitle=Icarus&rft.atitle=A+%26+B\
            &rft.volume=12&rft.artnum=E5&rft.date=1994-02&rft_id=info%3Adoi%2F10.1%2Fx%2By&rft_id=info%3Abibcode%2F1994Icar\
            &rft.aulast=Simpson&rft.aufirst=J.+A.&rft.au=Weiner%2C+E.&rft.au=Weiner%2C+E.&rft_id=https%3A%2F%2Fexample.org%2Fa%2520b
            """))
        #expect(work == CitedWork(
            kind: .article, title: "A & B", container: "Icarus", authors: ["Simpson, J. A.", "Weiner, E."], date: "1994-02", volume: "12",
            pages: "E5", url: URL(string: "https://example.org/a%20b"), identifiers: ["doi": "10.1/x+y", "bibcode": "1994Icar"]))
    }

    @Test func aWebsiteWithAStoredCopyAndWikitext() throws {
        let work = try #require(CitedWork(contextObject: """
            rft_val_fmt=info%3Aofi%2Ffmt%3Akev%3Amtx%3Adc&rft.title=A%26nbsp%3B%E2%80%93+B&rft.creator=%5B%5BOskar+Becker+%28X%29%7COskar+Becker%5D%5D\
            &rft.publisher=%5B%5BRadio%5D%5D&rft.source=http%3A%2F%2Fexample.org%2F&rft.identifier=https%3A%2F%2Fweb.archive.org%2Fx
            """))
        #expect(work == CitedWork(title: "A – B", authors: ["Oskar Becker"], publisher: "Radio", url: URL(string: "http://example.org/"),
                                  archiveURL: URL(string: "https://web.archive.org/x")))
    }

    @Test func aPatentAndAChapter() throws {
        let patent = try #require(CitedWork(contextObject: "rft_val_fmt=info:ofi/fmt:kev:mtx:patent&rft_id=US1781541&rft.title=Refrigeration&rft.inventor=A"))
        #expect(patent.kind == .patent && patent.identifiers == ["patent": "US1781541"] && patent.authors == ["A"])
        let chapter = try #require(CitedWork(contextObject: "rft.genre=book&rft.atitle=Part&rft.btitle=Whole&rft.isbn=1"))
        #expect(chapter.kind == .chapter && chapter.title == "Part" && chapter.container == "Whole" && chapter.identifiers["isbn"] == "1")
    }

    @Test(arguments: ["", "&&=", "rft.date=2000", "rft.title=%ZZ", "rft.title=+", "rft_id=javascript%3Aalert(1)"])
    func nothingUsable(_ text: String) { #expect(CitedWork(contextObject: text) == nil) }
}
