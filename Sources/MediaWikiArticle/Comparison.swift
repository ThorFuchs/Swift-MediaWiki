// SPDX-License-Identifier: Apache-2.0

/// What differs between two revisions of an article, section by section.
///
/// Says which sections belong together and what kind of content changed in them. For the changed words, hand
/// ``Section/textLines`` of both sections to a text comparison.
public struct ArticleComparison: Sendable, Equatable {
    /// Sections that are in both, in the order of the newer revision.
    public var pairs: [SectionPair]
    /// Sections of the newer revision without a counterpart, as indices into its ``Article/sections``.
    /// A section with a new heading and new text is here, and its old form in ``removed``.
    public var added: [Int]
    /// Sections of the older revision without a counterpart, as indices into its ``Article/sections``.
    public var removed: [Int]
    /// Text, pictures, links or references of an infobox are different, or there is another number of them.
    public var infoboxesChanged: Bool

    /// No difference was found in what is compared. See ``SectionChange`` for what that is.
    public var isEmpty: Bool {
        added.isEmpty && removed.isEmpty && !infoboxesChanged && pairs.allSatisfy(\.changes.isEmpty)
    }
}

public struct SectionPair: Sendable, Equatable {
    /// Index into ``Article/sections`` of the older revision.
    public var old: Int
    /// Index into ``Article/sections`` of the newer revision.
    public var new: Int
    /// Empty if the section itself is the same. Sections below it have pairs of their own.
    public var changes: Set<SectionChange>
}

/// A kind of content that differs. Bold and italic type, the size of pictures and the numbers of references are not compared.
public enum SectionChange: Sendable, Hashable, CaseIterable {
    case heading
    /// ``Section/textLines``.
    case text
    case tables
    /// Files, their captions, their descriptions and the marks on them.
    case media
    /// Also those inside a text or a table, where they change these too.
    case formulas
    case links
    /// The content of the references that the section cites.
    case references
}

extension Section {
    /// The text of the section, one line per paragraph or item of a list, without tables and pictures.
    /// Meant for a comparison line by line. Formulas appear as their source and reference marks not at all.
    public var textLines: [String] { blocks.textLines }
}

extension Article {
    /// Compares this revision with a newer one of the same article.
    ///
    /// Sections belong together if they have the same heading below the same section, or the same content.
    /// Where that leaves a doubt, they are not paired: a guess would show changes that nobody made.
    public func changes(to newer: Article) -> ArticleComparison {
        let before = sections.indices.map { content(ofSection: $0) }
        let after = newer.sections.indices.map { newer.content(ofSection: $0) }
        var newOf: [Int: Int] = [:], oldOf: [Int: Int] = [:]
        func pair(_ old: Int, _ new: Int) {
            newOf[old] = new
            oldOf[new] = old
        }
        /// Pairs what has the same key, if it is the only one on both sides.
        func pairUnique<Key: Hashable>(_ oldKey: (Int) -> Key?, _ newKey: (Int) -> Key?) -> Bool {
            func only(_ indices: [Int], _ key: (Int) -> Key?) -> [Key: Int] {
                Dictionary(grouping: indices.filter { key($0) != nil }) { key($0)! }.compactMapValues { $0.count == 1 ? $0[0] : nil }
            }
            let olds = only(sections.indices.filter { newOf[$0] == nil }, oldKey)
            let news = only(newer.sections.indices.filter { oldOf[$0] == nil }, newKey)
            let same = olds.compactMap { key, old in news[key].map { (old, $0) } }
            for (old, new) in same { pair(old, new) }
            return !same.isEmpty
        }
        /// The heading and the section above it, as an index of the older revision. Nil if that one has no counterpart.
        struct Place: Hashable { var parent: Int, title: String }
        func oldPlace(_ index: Int) -> Place? {
            guard let parent = parentSection(of: index) else { return Place(parent: -1, title: sections[index].title) }
            return newOf[parent] == nil ? nil : Place(parent: parent, title: sections[index].title)
        }
        func newPlace(_ index: Int) -> Place? {
            let title = newer.sections[index].title
            guard let parent = newer.parentSection(of: index) else { return Place(parent: -1, title: title) }
            return oldOf[parent].map { Place(parent: $0, title: title) }
        }

        if !sections.isEmpty, !newer.sections.isEmpty { pair(0, 0) }
        // Each new pair can bring the sections below it together.
        while pairUnique(oldPlace, newPlace) || pairUnique({ before[$0].identity }, { after[$0].identity }) {}

        return ArticleComparison(
            pairs: newer.sections.indices.compactMap { new in
                oldOf[new].map { old in
                    var changes = before[old].changes(to: after[new])
                    if sections[old].title != newer.sections[new].title { changes.insert(.heading) }
                    return SectionPair(old: old, new: new, changes: changes)
                }
            },
            added: newer.sections.indices.filter { oldOf[$0] == nil },
            removed: sections.indices.filter { newOf[$0] == nil },
            infoboxesChanged: infoboxContents != newer.infoboxContents)
    }

    private func content(ofSection index: Int) -> Content {
        Content(sections[index].blocks, citations: citations)
    }

    private var infoboxContents: [Content] {
        let citations = citations
        return infoboxes.map { box in
            var blocks: [Block] = [.paragraph(box.title)]
            for row in box.rows {
                switch row {
                case .heading(let line): blocks.append(.paragraph(line))
                case .field(let label, let value): blocks += [.paragraph(label)] + value
                case .content(let content): blocks += content
                }
            }
            return Content(blocks, citations: citations)
        }
    }

    /// The text of each reference. Its identifier holds a number that changes with every reference before it.
    private var citations: [String: String] {
        Dictionary(references.map { ($0.id, $0.content.plainText) }) { first, _ in first }
    }
}

/// The parts of some blocks that are compared.
private struct Content: Equatable {
    struct Picture: Equatable { var file: String, caption: String, description: String, marks: [MediaMark] }
    struct Identity: Hashable { var text: [String], tables: [String] }

    var text: [String]
    var tables: [Table]
    var media: [Picture]
    var drawings: [Drawing]
    var diagrams: [Block]
    var formulas: [Formula] = []
    var links: [LinkTarget] = []
    var references: [String] = []

    init(_ blocks: [Block], citations: [String: String]) {
        text = blocks.textLines
        tables = blocks.tables.map(\.onlyText)
        drawings = blocks.drawings
        diagrams = blocks.diagrams
        media = blocks.media.map { Picture(file: $0.fileTitle, caption: $0.caption.plainText, description: $0.alternativeText,
                                         marks: $0.marks.map { MediaMark(x: $0.x, y: $0.y, width: $0.width, height: $0.height, label: [.text($0.label.plainText)]) }) }
        for item in blocks.inlines {
            switch item {
            case .formula(let formula): formulas.append(formula)
            case .link(let target, _): links.append(target)
            case .reference(let id, _): references.append(citations[id] ?? "")
            default: break
            }
        }
    }

    /// What makes a section the same one under another heading. Nil if it holds no text of its own.
    var identity: Identity? {
        text.isEmpty && tables.isEmpty ? nil : Identity(text: text, tables: tables.map { [$0].map(Block.table).plainText })
    }

    func changes(to other: Content) -> Set<SectionChange> {
        var changes: Set<SectionChange> = []
        if text != other.text { changes.insert(.text) }
        if tables != other.tables { changes.insert(.tables) }
        if media != other.media || drawings != other.drawings || diagrams != other.diagrams { changes.insert(.media) }
        if formulas != other.formulas { changes.insert(.formulas) }
        if links != other.links { changes.insert(.links) }
        if references != other.references { changes.insert(.references) }
        return changes
    }
}

extension Table {
    /// The same grid with nothing but readable text in it.
    fileprivate var onlyText: Table {
        func line(_ text: String) -> [Inline] { text.isEmpty ? [] : [.text(text)] }
        var table = self
        table.caption = line(caption.plainText)
        for index in cells.indices {
            table.cells[index].blocks = [.paragraph(line(cells[index].blocks.plainText))]
            table.cells[index].color = nil
        }
        return table
    }
}

extension [Block] {
    fileprivate var textLines: [String] {
        flatMap { block -> [String] in
            switch block {
            case .paragraph(let content), .note(let content):
                [content.plainText.split(whereSeparator: \.isNewline).joined(separator: " ")]
            case .preformatted(let text): text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            case .list(_, let items): items.flatMap(\.textLines)
            case .descriptions(let entries): entries.flatMap { [$0.term.plainText] + $0.details.flatMap(\.textLines) }
            case .quote(let blocks): blocks.textLines
            case .table, .media, .drawing, .diagram, .chart, .mapFrame, .gallery, .references: []
            }
        }.filter { !$0.isEmpty }
    }

    fileprivate var tables: [Table] {
        flatMap { block -> [Table] in
            switch block {
            case .table(let table): [table]
            case .list(_, let items): items.flatMap(\.tables)
            case .descriptions(let entries): entries.flatMap { $0.details.flatMap(\.tables) }
            case .quote(let blocks): blocks.tables
            case .paragraph, .note, .preformatted, .media, .drawing, .diagram, .chart, .mapFrame, .gallery, .references: []
            }
        }
    }

    /// Diagrams with nothing but the text they are drawn from, charts and maps.
    fileprivate var diagrams: [Block] {
        flatMap { block -> [Block] in
            switch block {
            case .diagram(let diagram): [.diagram(Diagram(kind: diagram.kind, source: diagram.source))]
            case .chart: [block]
            // The address of the picture names the revision, so it always differs.
            case .mapFrame(let map): [.mapFrame(MapFrame(wikidataIDs: map.wikidataIDs, source: map.source))]
            case .table(let table): table.cells.flatMap(\.blocks.diagrams)
            case .list(_, let items): items.flatMap(\.diagrams)
            case .descriptions(let entries): entries.flatMap { $0.details.flatMap(\.diagrams) }
            case .quote(let blocks): blocks.diagrams
            case .paragraph, .note, .preformatted, .media, .drawing, .gallery, .references: []
            }
        }
    }

    /// The parts of all drawings without their pictures, which are compared with the others.
    fileprivate var drawings: [Drawing] {
        flatMap { block -> [Drawing] in
            switch block {
            case .drawing(var drawing):
                for index in drawing.parts.indices { drawing.parts[index].picture = nil }
                return [drawing]
            case .table(let table): return table.cells.flatMap(\.blocks.drawings)
            case .list(_, let items): return items.flatMap(\.drawings)
            case .descriptions(let entries): return entries.flatMap { $0.details.flatMap(\.drawings) }
            case .quote(let blocks): return blocks.drawings
            case .paragraph, .note, .preformatted, .media, .diagram, .chart, .mapFrame, .gallery, .references: return []
            }
        }
    }
}
