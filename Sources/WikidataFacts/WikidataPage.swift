// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle

public enum WikidataError: Error, Sendable, Equatable {
    /// The response is not the JSON this package knows.
    case malformedResponse
    /// Wikidata has no item with this identifier.
    case missing
}

/// The response of `action=wbgetentities` for one item, read but not yet taken apart.
public struct WikidataPage: Sendable, Equatable {
    /// The response, byte for byte. This is the original to keep.
    public let response: Data
    public let item: WikidataItem

    /// Reads a response that was just loaded or that was kept earlier.
    /// - Parameter language: The language to take label and description from. Without it in the response,
    ///   any other that is there is not guessed: they are nil.
    public init(response: Data, language: String) throws(WikidataError) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: response) else { throw .malformedResponse }
        if let code = answer.error?.code { throw code == "no-such-entity" ? .missing : .malformedResponse }
        guard let entities = answer.entities?.values, entities.count == 1, let entity = entities.values.first else { throw .malformedResponse }
        if entity.isMissing { throw .missing }
        guard entity.type == "item", let revision = entity.lastrevid, let modified = entity.modified, let claims = entity.claims else {
            throw .malformedResponse
        }
        var omitted: [String: Int] = [:]
        func details(_ snaks: Map<[Snak]>?, order: [String]?) -> [FactDetail] {
            let snaks = snaks?.values ?? [:]
            let order = order ?? []
            let properties = order.filter { snaks[$0] != nil } + snaks.keys.filter { !order.contains($0) }.sorted(by: Self.isBefore)
            return properties.flatMap { snaks[$0] ?? [] }.compactMap { snak in
                read(snak).map { FactDetail(property: snak.property, value: $0) }
            }
        }
        func read(_ snak: Snak) -> FactValue? {
            if let value = snak.value { return value }
            omitted[snak.datatype ?? "unknown", default: 0] += 1
            return nil
        }
        var facts: [Fact] = []
        for property in claims.values.keys.sorted(by: Self.isBefore) {
            for claim in claims.values[property] ?? [] {
                guard let rank = Fact.Rank(rawValue: claim.rank) else { throw .malformedResponse }
                guard let value = read(claim.mainsnak) else { continue }
                facts.append(Fact(
                    id: claim.id, property: property, value: value, rank: rank,
                    qualifiers: details(claim.qualifiers, order: claim.qualifiersOrder),
                    references: (claim.references ?? []).map { FactReference(details: details($0.snaks, order: $0.snaksOrder)) }))
            }
        }
        self.response = response
        item = WikidataItem(
            id: entity.id, revisionID: revision, revisedAt: modified, label: entity.labels?.values[language]?.name,
            description: entity.descriptions?.values[language]?.name, facts: facts, omitted: omitted)
    }

    /// Names by identifier, from a response with `props=labels`. Entries without a name are left out.
    public static func names(response: Data, language: String) throws(WikidataError) -> [String: WikidataItem.Name] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: response) else { throw .malformedResponse }
        if let code = answer.error?.code { throw code == "no-such-entity" ? .missing : .malformedResponse }
        guard let entities = answer.entities?.values else { throw .malformedResponse }
        var names: [String: WikidataItem.Name] = [:]
        for (key, entity) in entities {
            guard let name = entity.labels?.values[language]?.name else { continue }
            names[key] = name
            // A merged entry answers under its new identifier. The old one is what was asked for.
            if let from = entity.redirects?.from { names[from] = name }
        }
        return names
    }

    /// `P2` stands before `P10`.
    private static func isBefore(_ left: String, _ right: String) -> Bool {
        (left.utf8.count, left) < (right.utf8.count, right)
    }
}

// MARK: The JSON of Wikibase

/// An object. PHP writes an empty one as an empty list.
private struct Map<Value: Decodable>: Decodable {
    let values: [String: Value]
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let list = try? container.decode([Bool].self), list.isEmpty { values = [:] }
        else { values = try container.decode([String: Value].self) }
    }
}

private struct Answer: Decodable {
    struct Failure: Decodable { let code: String }
    struct Text: Decodable {
        let language: String, value: String
        var name: WikidataItem.Name { .init(text: value, language: language) }
    }
    struct Redirect: Decodable { let from: String }
    struct Reference: Decodable {
        let snaks: Map<[Snak]>, snaksOrder: [String]?
        enum CodingKeys: String, CodingKey { case snaks, snaksOrder = "snaks-order" }
    }
    struct Claim: Decodable {
        let id: String, rank: String, mainsnak: Snak
        let qualifiers: Map<[Snak]>?, qualifiersOrder: [String]?, references: [Reference]?
        enum CodingKeys: String, CodingKey { case id, rank, mainsnak, qualifiers, qualifiersOrder = "qualifiers-order", references }
    }
    struct Entity: Decodable {
        let id: String, type: String?, lastrevid: Int?, modified: String?
        let labels: Map<Text>?, descriptions: Map<Text>?, claims: Map<[Claim]>?, redirects: Redirect?
        let isMissing: Bool
        enum CodingKeys: CodingKey { case id, type, lastrevid, modified, labels, descriptions, claims, redirects, missing }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            type = try container.decodeIfPresent(String.self, forKey: .type)
            lastrevid = try container.decodeIfPresent(Int.self, forKey: .lastrevid)
            modified = try container.decodeIfPresent(String.self, forKey: .modified)
            labels = try container.decodeIfPresent(Map<Text>.self, forKey: .labels)
            descriptions = try container.decodeIfPresent(Map<Text>.self, forKey: .descriptions)
            claims = try container.decodeIfPresent(Map<[Claim]>.self, forKey: .claims)
            redirects = try container.decodeIfPresent(Redirect.self, forKey: .redirects)
            isMissing = container.contains(.missing)
        }
    }
    let entities: Map<Entity>?, error: Failure?
}

/// A property with a value. ``value`` is nil for what has no form here.
private struct Snak: Decodable {
    struct Entity: Decodable { let id: String }
    struct Text: Decodable { let text: String; let language: String }
    struct Time: Decodable { let time: String, precision: Int, calendarmodel: String }
    struct Amount: Decodable { let amount: String, unit: String, upperBound: String?, lowerBound: String? }
    struct Place: Decodable { let latitude: Double, longitude: Double, precision: Double?, globe: String }

    let property: String, datatype: String?, value: FactValue?

    private enum Key: CodingKey { case property, datatype, snaktype, datavalue, value }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        property = try container.decode(String.self, forKey: .property)
        datatype = try container.decodeIfPresent(String.self, forKey: .datatype)
        switch try container.decode(String.self, forKey: .snaktype) {
        case "somevalue": value = .unknown
        case "novalue": value = .nothing
        case "value":
            let data = try container.nestedContainer(keyedBy: Key.self, forKey: .datavalue)
            value = Self.value(datatype ?? "", data)
        default: value = nil
        }
    }

    private static func value(_ type: String, _ data: KeyedDecodingContainer<Key>) -> FactValue? {
        func read<Value: Decodable>(_ type: Value.Type) -> Value? { try? data.decode(type, forKey: .value) }
        switch type {
        case "wikibase-item", "wikibase-property", "wikibase-lexeme", "wikibase-form", "wikibase-sense", "entity-schema":
            return read(Entity.self).map { .entity($0.id) }
        case "string": return read(String.self).map { .text($0, language: nil) }
        case "monolingualtext": return read(Text.self).map { .text($0.text, language: $0.language) }
        case "external-id": return read(String.self).map { .identifier($0) }
        case "url":
            return read(String.self).flatMap { URL(string: $0) }.flatMap { ["https", "http"].contains($0.scheme?.lowercased()) ? .link($0) : nil }
        case "commonsMedia": return read(String.self).map { .file("File:" + $0) }
        case "time": return read(Time.self).flatMap(date).map { .date($0) }
        case "quantity": return read(Amount.self).flatMap(quantity).map { .quantity($0) }
        case "globe-coordinate": return read(Place.self).flatMap(place)
        default: return nil
        }
    }

    /// `+1879-03-14T00:00:00Z`. Parts that are not known are `00`.
    private static func date(_ time: Time) -> WikidataDate? {
        guard let precision = WikidataDate.Precision(rawValue: time.precision),
              let calendar = switch entity(time.calendarmodel) {
              case "Q1985727": WikidataDate.Calendar.gregorian
              case "Q1985786": WikidataDate.Calendar.julian
              default: nil as WikidataDate.Calendar?
              },
              let sign = time.time.first, sign == "+" || sign == "-" else { return nil }
        let parts = time.time.dropFirst().prefix { $0 != "T" }.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let year = Int(parts[0]), year > 0, let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        // A date that claims to be more exact than its parts is not repaired.
        if precision >= .month, !(1...12).contains(month) { return nil }
        if precision == .day, !(1...31).contains(day) { return nil }
        return WikidataDate(year: sign == "-" ? -year : year, month: precision >= .month ? month : nil,
                            day: precision == .day ? day : nil, precision: precision, calendar: calendar)
    }

    private static func quantity(_ value: Amount) -> Quantity? {
        guard let amount = decimal(value.amount) else { return nil }
        var result = Quantity(amount: amount)
        if value.unit != "1" {
            guard let unit = entity(value.unit) else { return nil }
            result.unit = unit
        }
        if let lower = value.lowerBound, let upper = value.upperBound {
            guard let lower = decimal(lower), let upper = decimal(upper) else { return nil }
            (result.lowerBound, result.upperBound) = (lower, upper)
        }
        return result
    }

    /// Nil also for what `Decimal` can't hold exactly, because it would round without a word.
    private static func decimal(_ text: String) -> Decimal? {
        let digits = text.drop { $0 == "+" || $0 == "-" }
        // Zeros at either end cost no precision, as in the mass of the universe.
        var exact = digits.filter { $0 != "." }.drop { $0 == "0" }
        while exact.last == "0" { exact.removeLast() }
        guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) || $0 == "." }),
              exact.count <= 38, digits.count <= 120 else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func place(_ value: Place) -> FactValue? {
        // Other bodies also count longitude from 0 to 360.
        guard let globe = entity(value.globe), abs(value.latitude) <= 90, abs(value.longitude) <= 360 else { return nil }
        let names = ["Q2": "earth", "Q405": "moon", "Q111": "mars", "Q308": "mercury", "Q313": "venus"]
        return .coordinates(Coordinates(latitude: value.latitude, longitude: value.longitude, globe: names[globe] ?? globe),
                            precision: value.precision)
    }

    /// The identifier at the end of an address such as `http://www.wikidata.org/entity/Q11573`.
    private static func entity(_ address: String) -> String? {
        guard let id = address.split(separator: "/").last, id.first == "Q", id.dropFirst().allSatisfy(\.isNumber), id.count > 1,
              address.contains("/entity/") else { return nil }
        return String(id)
    }
}
