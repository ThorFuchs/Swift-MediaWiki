// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A book, article, website or other work that an article cites, in fields.
///
/// Many citation templates put these fields into the page for programs such as reference managers. A citation without them
/// stays text; nothing is guessed from the text. The fields are as the wiki gives them, so a date can be `1994-02` or `2007`.
public struct CitedWork: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable {
        case article, book, chapter, conference, preprint, report, thesis, patent
        /// The page names no kind or one that isn't listed here. Most websites are cited this way.
        case other
    }

    /// As the page says. Wikipedia in German calls some articles in journals a part of a book, which then is a ``Kind/chapter``.
    public var kind: Kind
    /// Of the cited part, such as the chapter, if there is one, otherwise of the whole work.
    public var title: String?
    /// What the cited part is in: the book, the journal or the website.
    public var container: String?
    /// In the order of the page. Some wikis put several people into one entry, and names can be `Simpson, J. A.` or `Max von Laue`.
    public var authors: [String]
    public var publisher: String?
    public var place: String?
    public var date: String?
    public var series: String?
    public var edition: String?
    public var volume: String?
    public var issue: String?
    /// The pages, or the number of the article in a journal that has no pages.
    public var pages: String?
    public var language: String?
    public var url: URL?
    /// A stored copy of ``url``, if the page names one apart from it.
    public var archiveURL: URL?
    /// By name in lower case, such as `doi`, `isbn`, `issn`, `pmid`, `arxiv` and `bibcode`.
    public var identifiers: [String: String]

    public init(kind: Kind = .other, title: String? = nil, container: String? = nil, authors: [String] = [],
                publisher: String? = nil, place: String? = nil, date: String? = nil, series: String? = nil,
                edition: String? = nil, volume: String? = nil, issue: String? = nil, pages: String? = nil,
                language: String? = nil, url: URL? = nil, archiveURL: URL? = nil, identifiers: [String: String] = [:]) {
        self.kind = kind
        self.title = title
        self.container = container
        self.authors = authors
        self.publisher = publisher
        self.place = place
        self.date = date
        self.series = series
        self.edition = edition
        self.volume = volume
        self.issue = issue
        self.pages = pages
        self.language = language
        self.url = url
        self.archiveURL = archiveURL
        self.identifiers = identifiers
    }
}

/// A work that an article lists outside of its references, and the index of the section that lists it.
public struct WorkUse: Sendable, Equatable, Codable {
    public var work: CitedWork
    public var section: Int

    public init(work: CitedWork, section: Int) {
        self.work = work
        self.section = section
    }
}

extension CitedWork {
    /// Reads a ContextObject in Span (COinS): a query string by the standard Z39.88-2004.
    /// `nil` if it says neither what the work is called nor where it is.
    init?(contextObject: String) {
        var fields: [String: [String]] = [:]
        for pair in contextObject.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let value = String(parts[1]).replacing("+", with: " ").removingPercentEncoding else { continue }
            let clean = Self.clean(value)
            if !clean.isEmpty { fields[String(parts[0]), default: []].append(clean) }
        }
        func first(_ names: String...) -> String? { names.lazy.compactMap { fields["rft." + $0]?.first }.first }

        let part = first("atitle")
        let whole = first("btitle", "jtitle", "title")
        let format = fields["rft_val_fmt"]?.first?.split(separator: ":").last.map(String.init)
        let kind: Kind = switch (first("genre") ?? "", format ?? "") {
        case (_, "patent"): .patent
        case (_, "dissertation"), ("dissertation", _): .thesis
        case ("article", _), ("journal", _): .article
        case ("book", _): part == nil ? .book : .chapter
        case ("bookitem", _): .chapter
        case ("conference", _), ("proceeding", _): .conference
        case ("preprint", _): .preprint
        case ("report", _): .report
        default: .other
        }

        var authors: [String] = []
        // The first author can be in two parts, the others follow whole.
        if let last = first("aulast") { authors.append([last, first("aufirst")].compactMap(\.self).joined(separator: ", ")) }
        for name in ["au", "creator", "inventor"].flatMap({ fields["rft." + $0] ?? [] }) where !authors.contains(name) {
            authors.append(name)
        }

        var identifiers: [String: String] = [:]
        for name in ["doi", "isbn", "issn", "eissn", "pmid"] { identifiers[name] = first(name) }
        var addresses: [URL] = []
        for id in fields["rft_id"] ?? [] {
            if let address = Self.webAddress(id) {
                addresses.append(address)
            } else if id.hasPrefix("info:"), let slash = id.firstIndex(of: "/") {
                let name = id[id.index(id.startIndex, offsetBy: 5)..<slash].lowercased()
                if identifiers[name] == nil { identifiers[name] = String(id[id.index(after: slash)...]) }
            } else if kind == .patent {
                identifiers["patent"] = id
            }
        }
        // Wikipedia in German names the page itself as the source and its stored copy as the identifier.
        let original = first("source").flatMap(Self.webAddress)
        let named = first("identifier").flatMap(Self.webAddress)

        self.init(
            kind: kind, title: part ?? whole, container: part == nil ? nil : whole, authors: authors,
            publisher: first("pub", "publisher"), place: first("place"), date: first("date", "pubdate"), series: first("series"),
            edition: first("edition"), volume: first("volume"), issue: first("issue"), pages: first("pages", "artnum"),
            language: first("language"), url: original ?? named ?? addresses.first, archiveURL: original == nil ? nil : named,
            identifiers: identifiers)
        if title == nil, url == nil, identifiers.isEmpty { return nil }
    }

    private static func webAddress(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil
        else { return nil }
        return url
    }

    /// Some templates pass on what an author typed, such as `[[Page|Name]]` and `&nbsp;`.
    private static func clean(_ value: String) -> String {
        var text = value
        while let start = text.range(of: "[["), let end = text.range(of: "]]", range: start.upperBound..<text.endIndex) {
            let link = text[start.upperBound..<end.lowerBound]
            text.replaceSubrange(start.lowerBound..<end.upperBound, with: String(link.split(separator: "|").last ?? ""))
        }
        return text.replacing("&nbsp;", with: " ").replacing("&amp;", with: "&").replacing("\u{A0}", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
