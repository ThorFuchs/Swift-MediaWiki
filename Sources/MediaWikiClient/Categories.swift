// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiCategories

/// Articles that are directly in a category, a part of the list.
public struct CategoryPages: Sendable, Equatable {
    public struct Page: Sendable, Hashable {
        public var pageID: Int
        public var title: String
    }
    /// In the order of the wiki, which sorts people by surname.
    public var pages: [Page]
    /// Pass this to ``MediaWikiClient/pages(inCategory:limit:continuing:)`` for more. Nil at the end.
    public var continuation: String?
}

/// Names of categories have no namespace here: `Turm in Paris`. Hidden categories, which a wiki uses for upkeep, are left out.
extension MediaWikiClient {
    /// The categories directly in a category, for ``CategoryTree/update(_:)``. One request for each 500.
    public func subcategories(of category: String, limit: Int = 5_000) async throws -> SubcategoryList {
        let start = Date()
        let answer = try await categories([
            "generator": "categorymembers", "gcmtitle": try Self.title(category), "gcmtype": "subcat", "gcmlimit": "500",
        ], limit: limit)
        return SubcategoryList(parent: category, categories: answer.categories, readAt: start, isComplete: answer.isComplete)
    }

    /// The categories that a category is in.
    public func parentCategories(of category: String) async throws -> [WikiCategory] {
        try await categories(ofPage: try Self.title(category))
    }

    /// The categories that a page is in, by its title.
    public func categories(ofPage title: String) async throws -> [WikiCategory] {
        guard !title.isEmpty, !title.contains("|") else { throw WikiError.notFound }
        return try await categories([
            "titles": title, "redirects": "1", "generator": "categories", "gclshow": "!hidden", "gcllimit": "500",
        ], limit: 5_000).categories
    }

    /// Categories whose name begins like the text.
    public func findCategories(_ text: String, limit: Int = 20) async throws -> [WikiCategory] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let limit = min(max(limit, 1), 100)
        return try await categories([
            "generator": "prefixsearch", "gpssearch": "Category:" + text, "gpsnamespace": "14", "gpslimit": String(limit),
        ], limit: limit).categories
    }

    /// Articles directly in a category. A part can have fewer than `limit` although more follow.
    /// - Parameter continuation: ``CategoryPages/continuation`` of the part before.
    public func pages(inCategory category: String, limit: Int = 100, continuing continuation: String? = nil) async throws -> CategoryPages {
        var items = [
            "action": "query", "format": "json", "formatversion": "2", "list": "categorymembers",
            "cmtitle": try Self.title(category), "cmtype": "page", "cmnamespace": "0", "cmprop": "ids|title",
            "cmlimit": String(min(max(limit, 1), 500)),
        ]
        items["cmcontinue"] = continuation
        let answer = try decode(CategoryAnswer.self, from: await load(try address("/w/api.php", items), maximumBytes: 2_000_000))
        try answer.check()
        guard let members = answer.query?.categorymembers else { throw WikiError.unexpectedResponse }
        return CategoryPages(pages: members.map { .init(pageID: $0.pageid, title: $0.title) }, continuation: answer.next["cmcontinue"])
    }

    /// Articles in a category that contain the words, best match first. Without words, all articles in it.
    ///
    /// The search goes at most five levels down and into 256 categories, so in a large branch it can miss some.
    /// Only the wikis of Wikimedia can search below a category.
    public func searchText(_ text: String, inCategory category: String, includingSubcategories: Bool = true,
                           limit: Int = 10) async throws -> [SearchResult] {
        // Checks the name, which stands in quotes.
        _ = try Self.title(category)
        let name = category.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        return try await searchText("\(includingSubcategories ? "deepcat" : "incategory"):\"\(name)\" \(text)", limit: limit)
    }

    /// `Category` works in every wiki, whatever its language.
    private static func title(_ category: String) throws -> String {
        guard !category.isEmpty, !category.contains(where: { "|#<>[]{}\n".contains($0) }) else { throw WikiError.notFound }
        return "Category:" + category
    }

    private func categories(_ question: [String: String], limit: Int) async throws -> (categories: [WikiCategory], isComplete: Bool) {
        let items = question.merging([
            "action": "query", "format": "json", "formatversion": "2", "prop": "categoryinfo",
        ]) { $1 }
        var found: [Int: (order: Int, category: WikiCategory)] = [:], hidden: Set<Int> = [], more: [String: String] = [:]
        while true {
            let url = try address("/w/api.php", items.merging(more) { $1 })
            let answer = try decode(CategoryAnswer.self, from: await load(url, maximumBytes: 4_000_000))
            try answer.check()
            for page in answer.query?.pages ?? [] {
                // A category without a page of its own has no number, so its name stands for it.
                let key = page.pageid ?? page.title.hashValue
                if page.categoryinfo?.hidden == true { hidden.insert(key) }
                // The counts can come in a later part.
                if page.categoryinfo == nil && found[key] != nil { continue }
                found[key] = (page.index ?? found[key]?.order ?? found.count, WikiCategory(
                    name: WikiCategory.name(ofTitle: page.title),
                    pageCount: page.categoryinfo?.pages ?? 0, subcategoryCount: page.categoryinfo?.subcats ?? 0))
            }
            let next = answer.next
            let isDone = next.isEmpty || found.count >= limit
            if isDone && answer.batchcomplete == true {
                let all = found.filter { !hidden.contains($0.key) }.values
                    .sorted { ($0.order, $0.category.name) < ($1.order, $1.category.name) }.map(\.category)
                return (Array(all.prefix(limit)), next.isEmpty && all.count <= limit)
            }
            guard !next.isEmpty, next != more else { throw WikiError.unexpectedResponse }
            more = next
        }
    }
}

private struct CategoryAnswer: Decodable {
    struct Info: Decodable { let pages: Int?, subcats: Int?, hidden: Bool? }
    struct Page: Decodable { let pageid: Int?, title: String, index: Int?, categoryinfo: Info? }
    struct Member: Decodable { let pageid: Int, title: String }
    struct Query: Decodable { let pages: [Page]?, categorymembers: [Member]? }
    struct Failure: Decodable { let code: String }
    /// What to send for the next part. Its values are texts or numbers.
    struct Value: Decodable {
        let text: String
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            text = try (try? container.decode(String.self)) ?? String(container.decode(Int.self))
        }
    }
    let batchcomplete: Bool?, query: Query?, error: Failure?, `continue`: [String: Value]?

    var next: [String: String] { (`continue` ?? [:]).mapValues(\.text) }

    /// The wiki reports some errors with status 200. They must not look like an empty category.
    func check() throws {
        switch error?.code {
        case nil: break
        case "ratelimited": throw WikiError.rateLimited(retryAfter: nil)
        case "maxlag", "readonly", "cirrussearch-too-busy-error": throw WikiError.unavailable(status: 200)
        default: throw WikiError.unexpectedResponse
        }
    }
}
