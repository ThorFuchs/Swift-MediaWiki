// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle

/// What Wikidata holds about one thing: a place, a person, a book.
///
/// Properties and other items are named by identifier, such as `P1082` for the population or `Q64` for Berlin.
/// Their names are not part of the item. ``Swift/Collection/namedIDs`` tells which ones to ask for.
public struct WikidataItem: Sendable, Equatable, Codable {
    public var id: String
    public var revisionID: Int
    /// When this revision was saved, as Wikidata gives it (ISO 8601).
    public var revisedAt: String
    /// The name in the language that was asked for, or in the next one that has it.
    public var label: Name?
    public var description: Name?
    /// All facts, sorted by property. Those of one property keep the order of Wikidata, also the deprecated ones.
    public var facts: [Fact]
    /// Values that this package has no form for, counted by their type in Wikidata.
    public var omitted: [String: Int]

    public struct Name: Sendable, Hashable, Codable {
        public var text: String
        /// The language the text is in. It can differ from the one that was asked for.
        public var language: String

        public init(text: String, language: String) {
            self.text = text
            self.language = language
        }
    }

    /// The facts of a property that count: the preferred ones, or the normal ones if none is preferred.
    /// Deprecated ones are never among them.
    public func bestFacts(_ property: String) -> [Fact] {
        let all = facts.filter { $0.property == property }
        let preferred = all.filter { $0.rank == .preferred }
        return preferred.isEmpty ? all.filter { $0.rank == .normal } : preferred
    }

    /// The address of exactly this revision.
    public var permanentURL: URL? {
        URL(string: "https://www.wikidata.org/w/index.php?oldid=\(revisionID)")
    }

    /// Facts, names and descriptions in Wikidata are free of rights.
    public static let licenseTitle = "Creative Commons CC0 1.0"
    public static let licenseURL = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
}

/// One statement about an item, with its circumstances and its evidence.
public struct Fact: Sendable, Hashable, Codable {
    public enum Rank: String, Sendable, Hashable, Codable { case preferred, normal, deprecated }

    /// The identifier of the statement itself.
    public var id: String
    public var property: String
    public var value: FactValue
    public var rank: Rank
    /// What narrows the statement, such as the day it was measured.
    public var qualifiers: [FactDetail]
    /// Each one is a source on its own.
    public var references: [FactReference]

    /// The day for which the value holds, if the statement names one.
    public var pointInTime: WikidataDate? { qualifiers.date("P585") }
    public var start: WikidataDate? { qualifiers.date("P580") }
    public var end: WikidataDate? { qualifiers.date("P582") }
}

/// A property with a value, as part of a statement or of a source.
public struct FactDetail: Sendable, Hashable, Codable {
    public var property: String
    public var value: FactValue
}

/// Where a statement comes from. ``details`` has everything, the rest reads the usual parts of it.
public struct FactReference: Sendable, Hashable, Codable {
    public var details: [FactDetail]

    public var url: URL? {
        details.lazy.compactMap { if $0.property == "P854", case .link(let url) = $0.value { url } else { nil } }.first
    }
    /// The item of the work or database that says so.
    public var statedIn: String? { item("P248") }
    /// The item of the wiki it was only copied from. That is not evidence of its own.
    public var importedFrom: String? { item("P143") }
    public var title: String? {
        details.lazy.compactMap { if $0.property == "P1476", case .text(let text, _) = $0.value { text } else { nil } }.first
    }
    public var retrieved: WikidataDate? { details.date("P813") }

    private func item(_ property: String) -> String? {
        details.lazy.compactMap { if $0.property == property, case .entity(let id) = $0.value { id } else { nil } }.first
    }
}

public enum FactValue: Sendable, Hashable, Codable {
    /// Another entry of Wikidata, by its identifier.
    case entity(String)
    /// `language` is nil where the text belongs to none.
    case text(String, language: String?)
    /// A key in another catalogue, such as a library.
    case identifier(String)
    case link(URL)
    /// A file on Wikimedia Commons, with namespace, ready for `MediaWikiClient.fileInfo`.
    case file(String)
    case quantity(Quantity)
    case date(WikidataDate)
    /// The precision is in degrees, if it is known.
    case coordinates(Coordinates, precision: Double?)
    /// There is a value, but nobody knows it.
    case unknown
    /// It is known that there is none, such as no children.
    case nothing
}

/// A number with its unit.
public struct Quantity: Sendable, Hashable, Codable {
    public var amount: Decimal
    /// The item of the unit. Nil for a plain number.
    public var unit: String?
    /// The range the true value is in, if the source gives one.
    public var lowerBound: Decimal?
    public var upperBound: Decimal?

    public init(amount: Decimal, unit: String? = nil, lowerBound: Decimal? = nil, upperBound: Decimal? = nil) {
        self.amount = amount
        self.unit = unit
        self.lowerBound = lowerBound
        self.upperBound = upperBound
    }
}

/// A date that is only as exact as its source.
public struct WikidataDate: Sendable, Hashable, Codable {
    /// From coarse to fine.
    public enum Precision: Int, Sendable, Hashable, Codable, Comparable {
        case billionYears, hundredMillionYears, tenMillionYears, millionYears, hundredThousandYears, tenThousandYears
        case millennium, century, decade, year, month, day

        public static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
    }
    public enum Calendar: String, Sendable, Hashable, Codable { case gregorian, julian }

    /// Negative before our era: -44 is 44 BCE. There is no year 0.
    /// With a precision coarser than a year, this is some year within the span.
    public var year: Int
    /// Only set if the precision allows it.
    public var month: Int?
    public var day: Int?
    public var precision: Precision
    /// The calendar that year, month and day are given in.
    public var calendar: Calendar

    public init(year: Int, month: Int? = nil, day: Int? = nil, precision: Precision, calendar: Calendar = .gregorian) {
        self.year = year
        self.month = month
        self.day = day
        self.precision = precision
        self.calendar = calendar
    }
}

extension [FactDetail] {
    fileprivate func date(_ property: String) -> WikidataDate? {
        lazy.compactMap { if $0.property == property, case .date(let date) = $0.value { date } else { nil } }.first
    }
}

extension Collection<Fact> {
    /// The identifiers whose names a reader needs: properties, items and units, each once, in order.
    /// Sources come last, so that a part of them can be left out.
    public var namedIDs: [String] {
        var known: Set<String> = [], ids: [String] = []
        func add(_ property: String, _ value: FactValue) {
            var found = [property]
            switch value {
            case .entity(let id): found.append(id)
            case .quantity(let quantity): if let unit = quantity.unit { found.append(unit) }
            default: break
            }
            for id in found where known.insert(id).inserted { ids.append(id) }
        }
        for fact in self {
            add(fact.property, fact.value)
            for detail in fact.qualifiers { add(detail.property, detail.value) }
        }
        for fact in self { for reference in fact.references { for detail in reference.details { add(detail.property, detail.value) } } }
        return ids
    }
}
