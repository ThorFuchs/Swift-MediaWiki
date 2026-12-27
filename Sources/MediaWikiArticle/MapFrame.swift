// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A map that a program of the wiki draws from OpenStreetMap. A caption next to it stays text of its own.
public struct MapFrame: Sendable, Equatable, Codable {
    /// The finished picture on the map server of Wikimedia. It shows data of OpenStreetMap, whose licence asks for a credit.
    /// `MediaWikiClient` doesn't load from there.
    public var pictureURL: URL?
    /// The size at which the article shows it.
    public var displayWidth, displayHeight: Int?
    /// Identifiers in Wikidata of the areas and lines on the map, such as `Q64`, each once.
    public var wikidataIDs: [String]
    /// What lies on the map, as GeoJSON of the authors. Can name data elsewhere instead of holding it.
    public var source: String

    public init(pictureURL: URL? = nil, displayWidth: Int? = nil, displayHeight: Int? = nil, wikidataIDs: [String] = [], source: String = "") {
        self.pictureURL = pictureURL
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.wikidataIDs = wikidataIDs
        self.source = source
    }

    /// The identifiers in some GeoJSON, which has one entry or several and separates identifiers by a comma or lists them.
    static func wikidataIDs(in source: String) -> [String] {
        struct Entry: Decodable {
            enum Key: CodingKey { case ids }
            let ids: [String]
            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: Key.self)
                if let text = try? values.decode(String.self, forKey: .ids) { ids = text.split(separator: ",").map(String.init) }
                else { ids = (try? values.decode([String].self, forKey: .ids)) ?? [] }
            }
        }
        let data = Data(source.utf8), decoder = JSONDecoder()
        let entries = (try? decoder.decode([Entry].self, from: data)) ?? (try? decoder.decode(Entry.self, from: data)).map { [$0] } ?? []
        var seen: Set<String> = []
        return entries.flatMap(\.ids).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.first == "Q" && $0.dropFirst().allSatisfy(\.isNumber) && $0.count > 1 && seen.insert($0).inserted }
    }
}
