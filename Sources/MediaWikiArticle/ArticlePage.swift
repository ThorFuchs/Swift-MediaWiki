// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A wiki, named by its host.
public struct Wiki: Sendable, Hashable, Codable {
    public let host: String

    /// Accepts a plain host name such as `de.wikipedia.org`, without scheme, port or path.
    public init?(host: String) {
        let host = host.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.count >= 2, labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return nil }
        self.host = host
    }

    /// Wikipedia in a language, by its code, such as `de` or `en`.
    public static func wikipedia(_ language: String) -> Wiki? {
        language.contains(".") ? nil : Wiki(host: language + ".wikipedia.org")
    }

    /// Wikimedia Commons, the collection of free pictures and other files.
    public static let commons = Wiki(host: "commons.wikimedia.org")!

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let wiki = Wiki(host: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a host name")
        }
        self = wiki
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(host)
    }
}

/// Where an article comes from: one fixed revision.
public struct ArticleSource: Sendable, Hashable, Codable {
    public var wiki: Wiki
    public var title: String
    /// The title as it stands in addresses.
    public var key: String
    public var pageID: Int
    public var revisionID: Int
    /// When this revision was saved, as the wiki gives it (ISO 8601).
    public var revisedAt: String
    public var licenseTitle: String
    public var licenseURL: URL?

    /// The address of exactly this revision.
    public var permanentURL: URL? {
        URL(string: "https://\(wiki.host)/w/index.php?oldid=\(revisionID)")
    }

    /// The list of everyone who worked on the article. Name it with the licence when text is reused.
    public var historyURL: URL? {
        URL(string: "https://\(wiki.host)/w/index.php?curid=\(pageID)&action=history")
    }

    public init(wiki: Wiki, title: String, key: String, pageID: Int, revisionID: Int, revisedAt: String,
                licenseTitle: String, licenseURL: URL?) {
        self.wiki = wiki
        self.title = title
        self.key = key
        self.pageID = pageID
        self.revisionID = revisionID
        self.revisedAt = revisedAt
        self.licenseTitle = licenseTitle
        self.licenseURL = licenseURL
    }
}

/// The response of `/w/rest.php/v1/page/{title}/with_html` or `/w/rest.php/v1/revision/{id}/with_html`,
/// read but not yet taken apart.
public struct ArticlePage: Sendable, Equatable {
    /// The response, byte for byte. This is the original to keep.
    public let response: Data
    public let source: ArticleSource
    public let html: String

    /// Reads a response that was just loaded or that was kept earlier.
    public init(response: Data, wiki: Wiki) throws(ArticleError) {
        struct License: Decodable { let url: String; let title: String }
        struct Content: Decodable { let id: Int, license: License, content_model: String, html: String }
        /// What only the answer for a page has. There `id` is the page.
        struct Current: Decodable {
            struct Latest: Decodable { let id: Int; let timestamp: String }
            let key: String, title: String, latest: Latest
        }
        /// What only the answer for a revision has. There `id` is the revision.
        struct Fixed: Decodable {
            struct Page: Decodable { let id: Int; let key: String; let title: String }
            let page: Page, timestamp: String
        }
        let decoder = JSONDecoder()
        guard let content = try? decoder.decode(Content.self, from: response) else { throw .malformedResponse }
        let license = content.license.url.hasPrefix("//") ? "https:" + content.license.url : content.license.url
        func source(title: String, key: String, page: Int, revision: Int, revisedAt: String) -> ArticleSource {
            ArticleSource(
                wiki: wiki, title: title, key: key, pageID: page, revisionID: revision, revisedAt: revisedAt,
                licenseTitle: content.license.title,
                licenseURL: URL(string: license).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil })
        }
        if let current = try? decoder.decode(Current.self, from: response) {
            self.source = source(title: current.title, key: current.key, page: content.id, revision: current.latest.id,
                                 revisedAt: current.latest.timestamp)
        } else if let fixed = try? decoder.decode(Fixed.self, from: response) {
            self.source = source(title: fixed.page.title, key: fixed.page.key, page: fixed.page.id, revision: content.id,
                                 revisedAt: fixed.timestamp)
        } else { throw .malformedResponse }
        guard content.content_model == "wikitext" else { throw .unsupportedContent(content.content_model) }
        self.response = response
        html = content.html
    }

    /// Takes the article apart.
    public func article(limits: ArticleLimits = .init()) throws(ArticleError) -> Article {
        try ArticleParser.parse(html: html, source: source, limits: limits)
    }
}

public struct ArticleLimits: Sendable, Equatable {
    public var maximumNodes = 400_000
    public var maximumDepth = 200
    /// Rows times columns of one table.
    public var maximumTableCells = 50_000
    public init() {}
}

public enum ArticleError: Error, Sendable, Equatable {
    /// The response is not the JSON this package knows.
    case malformedResponse
    /// The page is not an article, but a script or data.
    case unsupportedContent(String)
    /// The HTML has a version this package doesn't know. The original is still worth keeping.
    case unsupportedHTMLVersion(String?)
    /// The HTML belongs to another revision than the response says.
    case differentRevision
    /// The page is larger than the limits allow.
    case tooLarge
    case unreadableHTML
}
