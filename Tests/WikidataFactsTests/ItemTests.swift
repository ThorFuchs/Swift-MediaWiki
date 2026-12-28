// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import Testing
import WikidataFacts

private func snak(_ property: String, _ type: String, _ value: String) -> String {
    #"{"snaktype":"value","property":"\#(property)","datatype":"\#(type)","datavalue":{"value":\#(value),"type":"x"}}"#
}

private func claim(_ snak: String, rank: String = "normal", more: String = "") -> String {
    #"{"mainsnak":\#(snak),"type":"statement","id":"Q1$a","rank":"\#(rank)"\#(more)}"#
}

private func page(_ claims: String, labels: String = "[]") throws -> WikidataPage {
    try WikidataPage(response: Data(#"""
        {"entities":{"Q1":{"pageid":1,"type":"item","id":"Q1","lastrevid":7,"modified":"2026-12-01T00:00:00Z",
        "labels":\#(labels),"descriptions":[],"claims":\#(claims)}},"success":1}
        """#.utf8), language: "de")
}

private func value(_ type: String, _ json: String) throws -> FactValue? {
    try page(#"{"P1":[\#(claim(snak("P1", type, json)))]}"#).item.facts.first?.value
}

private func time(_ text: String, _ precision: Int, _ calendar: String = "Q1985727") throws -> WikidataDate? {
    let json = #"{"time":"\#(text)","timezone":0,"before":0,"after":0,"precision":\#(precision),"calendarmodel":"http://www.wikidata.org/entity/\#(calendar)"}"#
    guard case .date(let date) = try value("time", json) else { return nil }
    return date
}

private func amount(_ text: String, unit: String = "1", more: String = "") throws -> Quantity? {
    guard case .quantity(let quantity) = try value("quantity", #"{"amount":"\#(text)","unit":"\#(unit)"\#(more)}"#) else { return nil }
    return quantity
}

@Suite struct ItemTests {
    @Test func emptyMapsComeAsLists() throws {
        let item = try page("[]").item
        #expect(item.facts.isEmpty && item.label == nil && item.revisionID == 7)
        #expect(item.permanentURL?.absoluteString == "https://www.wikidata.org/w/index.php?oldid=7")
    }

    @Test func labelKeepsTheLanguageItIsIn() throws {
        let item = try page("[]", labels: #"{"de":{"language":"en","value":"Jupiter","for-language":"de"}}"#).item
        #expect(item.label == .init(text: "Jupiter", language: "en"))
    }

    @Test func datesAreOnlyAsExactAsTheirSource() throws {
        #expect(try time("+1879-03-14T00:00:00Z", 11) == WikidataDate(year: 1879, month: 3, day: 14, precision: .day))
        #expect(try time("+1879-03-00T00:00:00Z", 10) == WikidataDate(year: 1879, month: 3, precision: .month))
        // Some old entries hold a month and a day that mean nothing.
        #expect(try time("+1879-01-01T00:00:00Z", 9) == WikidataDate(year: 1879, precision: .year))
        #expect(try time("-0044-03-15T00:00:00Z", 11, "Q1985786") == WikidataDate(year: -44, month: 3, day: 15, precision: .day, calendar: .julian))
        #expect(try time("-13798000000-00-00T00:00:00Z", 3) == WikidataDate(year: -13_798_000_000, precision: .millionYears))
        #expect(WikidataDate.Precision.century < .year)
    }

    @Test func datesThatContradictThemselvesAreCounted() throws {
        #expect(try time("+1879-03-00T00:00:00Z", 11) == nil)
        #expect(try time("+1879-13-01T00:00:00Z", 10) == nil)
        #expect(try time("+0000-00-00T00:00:00Z", 9) == nil)
        #expect(try time("+2001-01-01T12:00:00Z", 12) == nil)
        #expect(try time("+2001-01-01T00:00:00Z", 11, "Q5") == nil)
        let json = #"{"time":"?","precision":11,"calendarmodel":""}"#
        #expect(try page(#"{"P1":[\#(claim(snak("P1", "time", json)))]}"#).item.omitted == ["time": 1])
    }

    @Test func quantitiesKeepUnitAndBounds() throws {
        let metre = "http://www.wikidata.org/entity/Q11573"
        #expect(try amount("+330", unit: metre) == Quantity(amount: 330, unit: "Q11573"))
        #expect(try amount("-0.10", more: #","upperBound":"+0.1","lowerBound":"-0.3""#)
            == Quantity(amount: Decimal(string: "-0.1")!, lowerBound: Decimal(string: "-0.3")!, upperBound: Decimal(string: "0.1")!))
        #expect(try amount("+1898200000000000000000000000") == Quantity(amount: Decimal(string: "1898200000000000000000000000")!))
        // The mass of the universe in Wikidata, 10 to the power of 53.
        #expect(try amount("+1" + String(repeating: "0", count: 53)) == Quantity(amount: Decimal(sign: .plus, exponent: 53, significand: 1)))
        // More digits than Decimal keeps, and something that is no number.
        #expect(try amount("+1" + String(repeating: "2", count: 38)) == nil)
        #expect(try amount("12a") == nil)
        #expect(try amount("+1", unit: "metre") == nil)
    }

    @Test func otherValues() throws {
        #expect(try value("wikibase-item", #"{"entity-type":"item","numeric-id":64,"id":"Q64"}"#) == .entity("Q64"))
        #expect(try value("string", #""BE""#) == .text("BE", language: nil))
        #expect(try value("monolingualtext", #"{"text":"Berlin","language":"de"}"#) == .text("Berlin", language: "de"))
        #expect(try value("external-id", #""4005728-8""#) == .identifier("4005728-8"))
        #expect(try value("commonsMedia", #""Berlin a.jpg""#) == .file("File:Berlin a.jpg"))
        #expect(try value("url", #""https://www.berlin.de/""#) == .link(URL(string: "https://www.berlin.de/")!))
        #expect(try value("url", #""javascript:alert(1)""#) == nil)
        #expect(try value("math", #""E=mc^2""#) == nil)
        let place = #"{"latitude":52.516666,"longitude":13.383333,"altitude":null,"precision":0.016,"globe":"http://www.wikidata.org/entity/Q2"}"#
        #expect(try value("globe-coordinate", place) == .coordinates(Coordinates(latitude: 52.516666, longitude: 13.383333), precision: 0.016))
        let far = #"{"latitude":1,"longitude":2,"precision":null,"globe":"http://www.wikidata.org/entity/Q3134"}"#
        #expect(try value("globe-coordinate", far) == .coordinates(Coordinates(latitude: 1, longitude: 2, globe: "Q3134"), precision: nil))
    }

    @Test func unknownAndNothingAreValues() throws {
        let some = #"{"snaktype":"somevalue","property":"P1","datatype":"time"}"#, none = #"{"snaktype":"novalue","property":"P1","datatype":"time"}"#
        #expect(try page(#"{"P1":[\#(claim(some)),\#(claim(none))]}"#).item.facts.map(\.value) == [.unknown, .nothing])
    }

    @Test func bestFactsArePreferredOrNormal() throws {
        func fact(_ text: String, _ rank: String) -> String { claim(snak("P1", "string", "\"\(text)\""), rank: rank) }
        let item = try page(#"{"P1":[\#(fact("a", "normal")),\#(fact("b", "deprecated")),\#(fact("c", "preferred"))]}"#).item
        #expect(item.facts.map(\.rank) == [.normal, .deprecated, .preferred])
        #expect(item.bestFacts("P1").map(\.value) == [.text("c", language: nil)])
        let plain = try page(#"{"P1":[\#(fact("a", "normal")),\#(fact("b", "deprecated"))]}"#).item
        #expect(plain.bestFacts("P1").map(\.value) == [.text("a", language: nil)])
        #expect(plain.bestFacts("P2").isEmpty)
    }

    @Test func circumstancesAndSources() throws {
        let day = #"{"time":"+2024-12-31T00:00:00Z","precision":11,"calendarmodel":"http://www.wikidata.org/entity/Q1985727"}"#
        let more = #"""
            ,"qualifiers":{"P459":[\#(snak("P459", "wikibase-item", #"{"id":"Q90"}"#))],"P585":[\#(snak("P585", "time", day))]},
            "qualifiers-order":["P585","P459"],
            "references":[{"hash":"x","snaks":{"P854":[\#(snak("P854", "url", #""https://example.org/a""#))],
            "P248":[\#(snak("P248", "wikibase-item", #"{"id":"Q91"}"#))],"P813":[\#(snak("P813", "time", day))]},"snaks-order":["P248","P854","P813"]}]
            """#
        let population = claim(snak("P1082", "quantity", #"{"amount":"+3685265","unit":"1"}"#), more: more)
        let item = try page(#"{"P1082":[\#(population)],"P31":[\#(claim(snak("P31", "wikibase-item", #"{"id":"Q515"}"#)))]}"#).item
        #expect(item.facts.map(\.property) == ["P31", "P1082"])
        let fact = item.facts[1]
        #expect(fact.pointInTime == WikidataDate(year: 2024, month: 12, day: 31, precision: .day))
        #expect(fact.start == nil && fact.end == nil)
        #expect(fact.qualifiers.map(\.property) == ["P585", "P459"])
        let source = try #require(fact.references.first)
        #expect(source.details.map(\.property) == ["P248", "P854", "P813"])
        #expect(source.statedIn == "Q91" && source.importedFrom == nil && source.title == nil)
        #expect(source.url?.absoluteString == "https://example.org/a")
        #expect(source.retrieved?.year == 2024)
        #expect([fact].namedIDs == ["P1082", "P585", "P459", "Q90", "P248", "Q91", "P854", "P813"])
        #expect(try JSONDecoder().decode(WikidataItem.self, from: JSONEncoder().encode(item)) == item)
    }

    @Test func realEntry() throws {
        let url = try #require(Bundle.module.url(forResource: "Eiffelturm", withExtension: "json"))
        let item = try WikidataPage(response: Data(contentsOf: url), language: "de").item
        #expect(item.id == "Q243" && item.revisionID == 2_589_533_602 && item.revisedAt == "2026-12-27T17:29:02Z")
        #expect(item.label == .init(text: "Eiffelturm", language: "de"))
        #expect(item.facts.map(\.property) == ["P18", "P571", "P625", "P2048", "P2048"])
        #expect(item.omitted.isEmpty)

        let height = try #require(item.bestFacts("P2048").first)
        #expect(item.bestFacts("P2048").count == 1)
        #expect(height.value == .quantity(Quantity(amount: 330, unit: "Q11573")))
        #expect(height.start == WikidataDate(year: 2022, month: 3, day: 15, precision: .day))
        #expect(height.qualifiers.last?.property == "P7452" && height.qualifiers.last?.value == .unknown)
        #expect(height.references.map(\.url?.host) == ["www.toureiffel.paris"])

        let before = try #require(item.facts.first { $0.property == "P2048" })
        #expect(before.start == WikidataDate(year: 1950, precision: .decade))
        #expect(before.references.last?.statedIn == "Q96310851")
        #expect(item.bestFacts("P571").map(\.value) == [.date(WikidataDate(year: 1887, month: 1, day: 28, precision: .day))])
        #expect(item.bestFacts("P18").map(\.value) == [.file("File:Tour Eiffel Wikimedia Commons.jpg")])
        guard case .coordinates(let place, _) = item.bestFacts("P625").first?.value else { throw CocoaError(.coderInvalidValue) }
        #expect(place == Coordinates(latitude: 48.858296, longitude: 2.294479))
    }

    @Test func missingItemsAndOtherAnswers() {
        func read(_ json: String) throws { _ = try WikidataPage(response: Data(json.utf8), language: "de") }
        #expect(throws: WikidataError.missing) { try read(#"{"entities":{"Q1":{"id":"Q1","missing":true}},"success":1}"#) }
        #expect(throws: WikidataError.missing) { try read(#"{"error":{"code":"no-such-entity","info":""}}"#) }
        #expect(throws: WikidataError.malformedResponse) { try read(#"{"error":{"code":"maxlag","info":""}}"#) }
        #expect(throws: WikidataError.malformedResponse) { try read("[]") }
    }

    @Test func namesOfMergedEntriesAreFoundUnderBothIdentifiers() throws {
        let names = try WikidataPage.names(response: Data(#"""
            {"entities":{"Q2":{"type":"item","id":"Q2","redirects":{"from":"Q1","to":"Q2"},"labels":{"de":{"language":"de","value":"Meter"}}},
            "Q3":{"type":"item","id":"Q3","labels":[]},"Q4":{"id":"Q4","missing":true}}}
            """#.utf8), language: "de")
        #expect(names.mapValues(\.text) == ["Q1": "Meter", "Q2": "Meter"])
    }
}
