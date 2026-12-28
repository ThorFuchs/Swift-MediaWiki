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
    /// Works that the article lists outside of its references, such as under "Literature". Every work once, and only those
    /// that the page describes in fields. The text of the list is in the section either way.
    public var works: [WorkUse]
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

    public init(isDisambiguation: Bool = false, sections: [Section], infoboxes: [Infobox] = [], references: [Reference] = [],
                works: [WorkUse] = [], media: [MediaUse] = [], categories: [String] = [], coordinates: Coordinates? = nil, omitted: [String: Int] = [:]) {
        self.isDisambiguation = isDisambiguation
        self.sections = sections
        self.infoboxes = infoboxes
        self.references = references
        self.works = works
        self.media = media
        self.categories = categories
        self.coordinates = coordinates
        self.omitted = omitted
    }
}

/// A position in decimal degrees. South and west are negative.
public struct Coordinates: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double
    /// The celestial body in lower case, as the article names it: `earth` unless it says otherwise, such as `moon`.
    public var globe: String

    public init(latitude: Double, longitude: Double, globe: String = "earth") {
        self.latitude = latitude
        self.longitude = longitude
        self.globe = globe
    }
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

    /// Without an anchor, level and heading it is the lead.
    public init(anchor: String = "", level: Int = 1, heading: [Inline] = [], blocks: [Block]) {
        self.anchor = anchor
        self.level = level
        self.heading = heading
        self.blocks = blocks
    }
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
    /// Pictures that lie on each other and belong together.
    case drawing(Drawing)
    /// A picture made from a text, such as a timeline.
    case diagram(Diagram)
    case chart(Chart)
    /// A map from OpenStreetMap. Maps made of a picture with dots are ``media(_:)``.
    case mapFrame(MapFrame)
    case gallery([Media])
    /// The place where the references with these identifiers are listed.
    case references([String])
}

public struct Description: Sendable, Equatable, Codable {
    public var term: [Inline]
    public var details: [[Block]]

    public init(term: [Inline], details: [[Block]]) {
        self.term = term
        self.details = details
    }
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
    /// A small field of color without text, such as in front of an entry of a legend.
    case color(RGBColor)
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

    public init(source: String, notation: Notation = .math, isDisplay: Bool = false) {
        self.source = source
        self.notation = notation
        self.isDisplay = isDisplay
    }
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
    /// What the article lays over the picture, such as the dots on a map. Empty for most.
    public var marks: [MediaMark]

    /// Flags and other small signs that belong to the text rather than into a gallery.
    public var isIcon: Bool {
        guard kind != .audio, kind != .video else { return false }
        return max(displayWidth ?? .max, displayHeight ?? 0) <= 48
    }

    public init(fileTitle: String, kind: Kind = .bitmap, previewURL: URL? = nil, originalWidth: Int? = nil, originalHeight: Int? = nil,
                displayWidth: Int? = nil, displayHeight: Int? = nil, alternativeText: String = "", caption: [Inline] = [], marks: [MediaMark] = []) {
        self.fileTitle = fileTitle
        self.kind = kind
        self.previewURL = previewURL
        self.originalWidth = originalWidth
        self.originalHeight = originalHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.alternativeText = alternativeText
        self.caption = caption
        self.marks = marks
    }
}

/// A point or an area on a picture, as shares of its width and height from the upper left corner.
/// 0.5 and 0.5 is the middle. Below 0 and above 1 is outside of the picture.
public struct MediaMark: Sendable, Equatable, Codable {
    public var x: Double
    public var y: Double
    /// Zero for a point. For an area, ``x`` and ``y`` are its upper left corner.
    public var width: Double
    public var height: Double
    /// What stands next to it, or else its tooltip. Empty if there is neither.
    public var label: [Inline]
    /// The files of the dot or sign, in the middle of a point. Has a size in ``Media/displayWidth``.
    public var symbols: [Media]

    public init(x: Double, y: Double, width: Double = 0, height: Double = 0, label: [Inline] = [], symbols: [Media] = []) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.label = label
        self.symbols = symbols
    }
}

/// A file and the first place where the article uses it.
public struct MediaUse: Sendable, Equatable, Codable {
    public var media: Media
    /// Index into ``Article/sections``.
    public var section: Int

    public init(media: Media, section: Int) {
        self.media = media
        self.section = section
    }
}

public struct Reference: Sendable, Equatable, Codable {
    public var id: String
    /// The number or letter the article shows.
    public var label: String
    public var content: [Inline]
    /// What the reference cites, in fields. Empty if the page gives only text. A reference can cite several works.
    public var works: [CitedWork]

    public init(id: String, label: String, content: [Inline], works: [CitedWork] = []) {
        self.id = id
        self.label = label
        self.content = content
        self.works = works
    }
}

public struct Infobox: Sendable, Equatable, Codable {
    public enum Row: Sendable, Equatable, Codable {
        case heading([Inline])
        case field(label: [Inline], value: [Block])
        case content([Block])
    }
    public var title: [Inline]
    public var rows: [Row]
    /// The same infobox as a table, with the column and the spans of every cell. Says which line stands below which picture.
    /// The title is in it too, unless it is the caption of the table.
    public var grid: Table
    /// For each of ``rows`` the row of ``grid`` that it comes from. Several can come from the same one,
    /// if it holds a table of its own.
    public var gridRows: [Int]

    public init(title: [Inline], rows: [Row], grid: Table = Table(rowCount: 0, columnCount: 0, cells: []), gridRows: [Int] = []) {
        self.title = title
        self.rows = rows
        self.grid = grid
        self.gridRows = gridRows
    }
}

/// A table whose merged cells are resolved to positions in a grid.
public struct Table: Sendable, Equatable, Codable {
    public struct Cell: Sendable, Equatable, Codable {
        public var row, column, rowSpan, columnSpan: Int
        public var isHeader: Bool
        public var blocks: [Block]
        /// The background that the article gives this very cell. It can carry a meaning, such as the color of a party.
        /// Colors of whole rows are not here.
        public var color: RGBColor?

        public init(row: Int, column: Int, rowSpan: Int = 1, columnSpan: Int = 1, isHeader: Bool = false, blocks: [Block], color: RGBColor? = nil) {
            self.row = row
            self.column = column
            self.rowSpan = rowSpan
            self.columnSpan = columnSpan
            self.isHeader = isHeader
            self.blocks = blocks
            self.color = color
        }
    }
    public var caption: [Inline]
    public var rowCount, columnCount: Int
    /// By row, then column. Each cell once, at its upper left position.
    public var cells: [Cell]

    public init(caption: [Inline] = [], rowCount: Int, columnCount: Int, cells: [Cell]) {
        self.caption = caption
        self.rowCount = rowCount
        self.columnCount = columnCount
        self.cells = cells
    }
}
