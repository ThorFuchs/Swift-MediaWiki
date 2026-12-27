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
public struct ArticleSource: Sendable, Equatable, Codable {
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
}

/// The response of `/w/rest.php/v1/page/{title}/with_html`, read but not yet taken apart.
public struct ArticlePage: Sendable, Equatable {
    /// The response, byte for byte. This is the original to keep.
    public let response: Data
    public let source: ArticleSource
    public let html: String

    /// Reads a response that was just loaded or that was kept earlier.
    public init(response: Data, wiki: Wiki) throws(ArticleError) {
        struct Page: Decodable {
            struct Revision: Decodable { let id: Int; let timestamp: String }
            struct License: Decodable { let url: String; let title: String }
            let id: Int, key: String, title: String, latest: Revision, license: License
            let content_model: String, html: String
        }
        let page: Page
        do { page = try JSONDecoder().decode(Page.self, from: response) } catch { throw .malformedResponse }
        guard page.content_model == "wikitext" else { throw .unsupportedContent(page.content_model) }
        self.response = response
        html = page.html
        let license = page.license.url.hasPrefix("//") ? "https:" + page.license.url : page.license.url
        source = ArticleSource(
            wiki: wiki, title: page.title, key: page.key, pageID: page.id, revisionID: page.latest.id,
            revisedAt: page.latest.timestamp, licenseTitle: page.license.title,
            licenseURL: URL(string: license).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil })
    }

    /// Takes the article apart.
    public func article(limits: ArticleLimits = .init()) throws(ArticleError) -> Article {
        try ArticleParser.parse(html: html, source: source, limits: limits)
    }
}

public struct ArticleLimits: Sendable, Equatable {
    public var maximumNodes = 400_000
    public var maximumDepth = 200
    /// Cells of one table after merged cells are spread out.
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
