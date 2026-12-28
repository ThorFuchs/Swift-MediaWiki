// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle
import WikidataFacts

/// Loads facts from Wikidata. It asks a server of its own, `www.wikidata.org`, and nothing else.
///
/// ``MediaWikiClient/wikidataIDs(pageIDs:)`` leads from an article to its item.
public struct WikidataClient: Sendable {
    private let client: MediaWikiClient

    public init(identity: ClientIdentity, retry: RetryPolicy = .init(), transport: any WikiTransport = URLSessionTransport()) {
        self.init(MediaWikiClient(wiki: Wiki(host: "www.wikidata.org")!, identity: identity, retry: retry, transport: transport))
    }

    init(_ client: MediaWikiClient) { self.client = client }

    /// An item with all its facts. One that was merged leads to its target, so ``WikidataItem/id`` can differ.
    /// - Parameter language: For label and description, such as `de`. Wikidata falls back to related languages.
    public func item(_ id: String, language: String) async throws -> WikidataPage {
        guard Self.isIdentifier(id), id.hasPrefix("Q") else { throw WikiError.notFound }
        let data = try await load([id], "info|labels|descriptions|claims", language, maximumBytes: 32_000_000)
        do { return try WikidataPage(response: data, language: language) }
        catch { throw error == .missing ? WikiError.notFound : WikiError.unexpectedResponse }
    }

    /// The names of properties, items and units, such as those from `namedIDs`. What has no name is left out.
    /// Asks once for each 50 identifiers.
    public func names(_ ids: [String], language: String) async throws -> [String: WikidataItem.Name] {
        var seen: Set<String> = [], names: [String: WikidataItem.Name] = [:]
        // Lexemes and the like have no label.
        let unique = ids.filter { Self.isIdentifier($0) && seen.insert($0).inserted }
        for part in MediaWikiClient.parts(unique) {
            let data = try await load(part, "labels", language, maximumBytes: 2_000_000)
            do { names.merge(try WikidataPage.names(response: data, language: language)) { $1 } }
            catch { throw WikiError.unexpectedResponse }
        }
        return names
    }

    private func load(_ ids: [String], _ parts: String, _ language: String, maximumBytes: Int) async throws -> Data {
        guard !language.isEmpty, language.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
            throw WikiError.unexpectedResponse
        }
        return try await client.load(try client.address("/w/api.php", [
            "action": "wbgetentities", "format": "json", "formatversion": "2", "ids": ids.joined(separator: "|"),
            "props": parts, "languages": language, "languagefallback": "1",
        ]), maximumBytes: maximumBytes)
    }

    private static func isIdentifier(_ id: String) -> Bool {
        (id.first == "Q" || id.first == "P") && id.utf8.count > 1 && id.utf8.dropFirst().allSatisfy { (48...57).contains($0) }
    }
}
