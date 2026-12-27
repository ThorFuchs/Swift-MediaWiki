// SPDX-License-Identifier: Apache-2.0

extension Sequence where Element == Inline {
    /// Readable text without reference marks. Formulas appear as their source.
    public var plainText: String { map(\.plainText).joined() }
}

extension Inline {
    public var plainText: String {
        switch self {
        case .text(let text), .code(let text): text
        case .emphasis(let content), .strong(let content), .strikethrough(let content),
             .subscript(let content), .superscript(let content), .link(_, let content): content.plainText
        case .formula(let formula): formula.source
        case .lineBreak: "\n"
        case .reference, .media, .color: ""
        }
    }
}

extension Sequence where Element == Block {
    public var plainText: String { map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n") }
}

extension Block {
    /// Readable text, captions and labels on pictures included, one line per paragraph, item or cell.
    public var plainText: String {
        switch self {
        case .paragraph(let content), .note(let content): content.plainText
        case .list(_, let items): items.map(\.plainText).joined(separator: "\n")
        case .descriptions(let entries):
            entries.flatMap { [$0.term.plainText] + $0.details.map(\.plainText) }.filter { !$0.isEmpty }.joined(separator: "\n")
        case .quote(let blocks): blocks.plainText
        case .preformatted(let text): text
        case .table(let table):
            ([table.caption.plainText] + table.cells.map(\.blocks.plainText)).filter { !$0.isEmpty }.joined(separator: "\n")
        case .media(let media): media.lines.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n")
        case .gallery(let items): items.map(\.caption.plainText).filter { !$0.isEmpty }.joined(separator: "\n")
        case .drawing, .diagram, .chart, .mapFrame, .references: ""
        }
    }
}

extension Section {
    /// Readable text of the section itself, without its heading. The text that a ``Passage`` is taken from.
    ///
    /// Formulas appear as their source and reference marks not at all. Protected spaces stay as they are.
    public var plainText: String { blocks.plainText }
}

extension Infobox {
    public var plainText: String {
        ([title.plainText] + rows.map { row in
            switch row {
            case .heading(let content): content.plainText
            case .field(let label, let value): label.plainText + ": " + value.plainText
            case .content(let blocks): blocks.plainText
            }
        }).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension Article {
    /// Readable text of the infoboxes and all sections, for a search index. Without references.
    public var plainText: String {
        (infoboxes.map(\.plainText) + sections.flatMap { [$0.title, $0.blocks.plainText] })
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
