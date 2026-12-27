// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import MediaWikiArticle

private let source = ArticleSource(wiki: .wikipedia("de")!, title: "Turm", key: "Turm", pageID: 1, revisionID: 2,
                                   revisedAt: "2026-12-27T00:00:00Z", licenseTitle: "CC", licenseURL: nil)

/// An article with a lead and sections "A", "B" and so on.
private func article(_ texts: [Block]...) -> Article {
    Article(isDisambiguation: false, sections: texts.enumerated().map { index, blocks in
        let name = index == 0 ? "" : String(UnicodeScalar(UInt8(64 + index)))
        return Section(anchor: name, level: index == 0 ? 1 : 2, heading: [.text(name)], blocks: blocks)
    }, infoboxes: [], references: [], media: [], categories: [], coordinates: nil, omitted: [:])
}

private func line(_ text: String) -> Block { .paragraph([.text(text)]) }

private func words(_ article: Article, _ match: PassageMatch) -> String? {
    guard case .found(let place) = match else { return nil }
    return String(article.sections[place.section].plainText[place.range])
}

@Suite struct PassageTests {
    @Test func aQuoteNamesItsPlace() throws {
        let turm = article([line("Vorn.")], [line("Der Turm ist hoch. Er steht in Paris.")])
        let place = try #require(turm.locations(of: " steht in ").first)
        let quote = try #require(turm.passage(at: place, source: source))
        #expect(quote == Passage(source: source, anchor: "A", text: "steht in", before: "Der Turm ist hoch. Er ", after: " Paris."))
        #expect(turm.find(quote) == .found(place))
        #expect(try JSONDecoder().decode(Passage.self, from: JSONEncoder().encode(quote)) == quote)
    }

    /// What the readable text holds, and so what a quote holds.
    @Test func formulasReferencesAndSpaces() throws {
        let turm = article([.paragraph([
            .text("Etwa 330\u{A0}m"), .reference(id: "cite_note-1", mark: "[1]"), .text(" hoch, "),
            .formula(Formula(source: "h = 330", notation: .math, isDisplay: false)), .text(".")]), line("Neu.")])
        #expect(turm.sections[0].plainText == "Etwa 330\u{A0}m hoch, h = 330.\nNeu.")
        let place = try #require(turm.locations(of: "330 m  hoch,\nh = 330. Neu").first)
        let quote = try #require(turm.passage(at: place, source: source))
        #expect(quote.text == "330\u{A0}m hoch, h = 330.\nNeu")
        // Another revision without the protected space.
        let plain = article([line("Etwa 330 m hoch, h = 330. Neu.")])
        #expect(words(plain, plain.find(quote)) == "330 m hoch, h = 330. Neu")
    }

    /// They only mark where a word may break, and an editor can add or remove them at any time.
    @Test func softHyphensDoNotCount() throws {
        let soft = article([line("Die Aus\u{AD}sichts\u{AD}platt\u{AD}form\u{AD} ist oben, die Aussichtsplattform unten.")])
        let places = soft.locations(of: "Aussichtsplattform")
        #expect(places.map { String(soft.sections[0].plainText[$0.range]) } == ["Aus\u{AD}sichts\u{AD}platt\u{AD}form", "Aussichtsplattform"])
        #expect(soft.locations(of: "Aussichts\u{AD}plattform") == places && soft.locations(of: "\u{AD}").isEmpty)
        let plain = article([line("Die Aussichtsplattform ist oben, die Aussichtsplattform unten.")])
        for (place, other) in zip(places, plain.locations(of: "Aussichtsplattform")) {
            #expect(plain.find(try #require(soft.passage(at: place, source: source))) == .found(other))
            #expect(soft.find(try #require(plain.passage(at: other, source: source))) == .found(place))
        }
    }

    @Test func theTextAroundDecides() throws {
        let old = article([line("Der Turm ist alt. Das Haus ist alt.")], [line("Der Baum ist alt.")])
        let quotes = old.locations(of: "ist alt").compactMap { old.passage(at: $0, source: source) }
        #expect(quotes.count == 3)
        // Everything has moved, and one place is new.
        let new = article([line("Neu ist alt.")], [line("Der Baum ist alt.")], [line("Der Turm ist alt. Das Haus ist alt.")])
        let places = new.locations(of: "ist alt")
        #expect(quotes.map(new.find) == [.found(places[2]), .found(places[3]), .found(places[1])])
    }

    @Test func theSectionDecidesIfTheTextAroundIsTheSame() throws {
        let turm = article([line("Er ist alt.")], [line("Er ist alt.")])
        let places = turm.locations(of: "ist")
        for place in places { #expect(turm.find(try #require(turm.passage(at: place, source: source))) == .found(place)) }
    }

    @Test func nothingIsGuessed() throws {
        let turm = article([line("Der Turm ist alt.")])
        let quote = try #require(turm.passage(at: turm.locations(of: "ist alt")[0], source: source))
        #expect(article([line("Der Turm ist sehr alt.")]).find(quote) == .missing)
        let twice = article([line("Er ist alt, sie ist alt?")])
        #expect(twice.find(quote) == .several(twice.locations(of: "ist alt")))
        #expect(turm.locations(of: " \n").isEmpty && turm.locations(of: "TURM").isEmpty)
        let text = turm.sections[0].plainText, space = text.firstIndex(of: " ")!
        #expect(turm.passage(at: TextLocation(section: 0, range: space..<text.index(after: space)), source: source) == nil)
    }

    @Test func theAddressLeadsToTheSection() {
        var quote = Passage(source: source, anchor: "Höhe_(neu)", text: "x", before: "", after: "")
        #expect(quote.url?.absoluteString == "https://de.wikipedia.org/w/index.php?oldid=2#H%C3%B6he_%28neu%29")
        quote.anchor = ""
        #expect(quote.url == source.permanentURL)
    }

    /// A line from every section of real articles leads back to where it was taken from.
    @Test(arguments: Sample.allCases) func realQuotesAreFoundAgain(_ sample: Sample) throws {
        let page = try sample.page(), article = try page.article()
        var tried = 0
        for (index, section) in article.sections.enumerated() where index % 5 == 0 {
            let text = section.plainText
            let lines: [Substring] = text.split(separator: "\n")
            guard let long = lines.first(where: { $0.count > 40 }) else { continue }
            let place = TextLocation(section: index, range: long.startIndex..<long.index(long.startIndex, offsetBy: 40))
            let quote = try #require(article.passage(at: place, source: page.source))
            #expect(words(article, article.find(quote)) == quote.text)
            tried += 1
        }
        #expect(tried > 2)
    }
}
