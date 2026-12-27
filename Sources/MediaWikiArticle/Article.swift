// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A MediaWiki article, taken apart into sections, infoboxes, media and references.
///
/// The model is derived. Keep the response it came from (``ArticlePage/response``) as the original,
/// and parse it again when a newer version of this package reads more.
public struct Article: Sendable, Equatable, Codable {
    /// The page only lists several meanings of a word. Offer its links as a choice instead of keeping it.
    public var isDisambiguation: Bool
    /// In reading order. The first section is the lead and has no heading.
    public var sections: [Section]
    /// Empty when the article has none. Nothing is made up from the text.
    public var infoboxes: [Infobox]
    public var references: [Reference]
    /// Every file once, in reading order, infobox included.
    public var media: [MediaUse]
    /// Every category once, in the order of the page, with its namespace, such as `Kategorie:Turm in Paris`.
    /// Includes those that only serve upkeep. The page doesn't tell which ones a wiki hides.
    public var categories: [String]
    /// Where the subject of the article is, if the article says so. Other places it mentions stay links in the text.
    public var coordinates: Coordinates?
    /// What the parser met and could not represent, by element name. Empty means nothing was left out
    /// except navigation, hidden helpers and maintenance marks.
    public var omitted: [String: Int]
}

/// A position in decimal degrees. South and west are negative.
public struct Coordinates: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double
    /// The celestial body in lower case, as the article names it: `earth` unless it says otherwise, such as `moon`.
    public var globe: String
}

/// A section. Sections are a flat list; ``level`` gives the outline.
public struct Section: Sendable, Equatable, Codable {
    /// The anchor that links in the article use. Empty for the lead.
    public var anchor: String
    /// 1 for the lead, 2 for a main section, up to 6.
    public var level: Int
    public var heading: [Inline]
    public var blocks: [Block]

    public var title: String { heading.plainText }
}

public indirect enum Block: Sendable, Equatable, Codable {
    case paragraph([Inline])
    /// A hint such as "Main article: …".
    case note([Inline])
    case list(ordered: Bool, items: [[Block]])
    /// Terms and descriptions. MediaWiki also uses this for indented text, which then has no terms.
    case descriptions([Description])
    case quote([Block])
    case preformatted(String)
    case table(Table)
    case media(Media)
    case gallery([Media])
    /// The place where the references with these identifiers are listed.
    case references([String])
}

public struct Description: Sendable, Equatable, Codable {
    public var term: [Inline]
    public var details: [[Block]]
}

public indirect enum Inline: Sendable, Equatable, Codable {
    case text(String)
    case emphasis([Inline])
    case strong([Inline])
    case strikethrough([Inline])
    case `subscript`([Inline])
    case superscript([Inline])
    case code(String)
    case link(LinkTarget, [Inline])
    /// The mark of a reference, with the identifier of a ``Reference`` and the text that is shown.
    case reference(id: String, mark: String)
    case formula(Formula)
    case media(Media)
    case lineBreak
}

public enum LinkTarget: Sendable, Hashable, Codable {
    /// Another page of the same wiki.
    case page(title: String, anchor: String?)
    /// A place in this article.
    case anchor(String)
    case external(URL)
}

public struct Formula: Sendable, Hashable, Codable {
    public enum Notation: String, Sendable, Codable { case math, chemistry }
    /// The source as the authors wrote it: TeX, or the content of `\ce{…}` for chemistry.
    public var source: String
    public var notation: Notation
    public var isDisplay: Bool
}

public struct Media: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case bitmap, drawing, video, audio, other }
    /// The page of the file, with its namespace, such as `Datei:Eiffelturm.jpg`.
    public var fileTitle: String
    public var kind: Kind
    /// The small picture the article shows.
    public var previewURL: URL?
    /// The size of the original in pixels.
    public var originalWidth: Int?
    public var originalHeight: Int?
    /// The size at which the article shows it.
    public var displayWidth: Int?
    public var displayHeight: Int?
    public var alternativeText: String
    public var caption: [Inline]

    /// Flags and other small signs that belong to the text rather than into a gallery.
    public var isIcon: Bool {
        guard kind != .audio, kind != .video else { return false }
        return max(displayWidth ?? .max, displayHeight ?? 0) <= 48
    }
}

/// A file and the first place where the article uses it.
public struct MediaUse: Sendable, Equatable, Codable {
    public var media: Media
    /// Index into ``Article/sections``.
    public var section: Int
}

public struct Reference: Sendable, Equatable, Codable {
    public var id: String
    /// The number or letter the article shows.
    public var label: String
    public var content: [Inline]
}

public struct Infobox: Sendable, Equatable, Codable {
    public enum Row: Sendable, Equatable, Codable {
        case heading([Inline])
        case field(label: [Inline], value: [Block])
        case content([Block])
    }
    public var title: [Inline]
    public var rows: [Row]
}

/// A table whose merged cells are resolved to positions in a grid.
public struct Table: Sendable, Equatable, Codable {
    public struct Cell: Sendable, Equatable, Codable {
        public var row, column, rowSpan, columnSpan: Int
        public var isHeader: Bool
        public var blocks: [Block]
    }
    public var caption: [Inline]
    public var rowCount, columnCount: Int
    /// By row, then column. Each cell once, at its upper left position.
    public var cells: [Cell]
}
