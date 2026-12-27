// SPDX-License-Identifier: Apache-2.0

/// Reading one section with everything it needs: the sections below it, its references and its links.
extension Article {
    /// A section and all sections below it, as indices into ``sections``. The lead stands alone.
    public func sectionRange(at index: Int) -> Range<Int> {
        guard index > 0 else { return index..<index + 1 }
        let level = sections[index].level
        let end = sections[(index + 1)...].firstIndex { $0.level <= level } ?? sections.endIndex
        return index..<end
    }

    /// The section that contains this one. Nil for the lead and the main sections.
    public func parentSection(of index: Int) -> Int? {
        guard index > 0 else { return nil }
        let level = sections[index].level
        return sections[1..<index].lastIndex { $0.level < level }
    }

    /// The section with this anchor, as ``LinkTarget/anchor(_:)`` and ``LinkTarget/page(title:anchor:)`` name it.
    public func sectionIndex(anchor: String) -> Int? {
        anchor.isEmpty ? nil : sections.firstIndex { $0.anchor == anchor }
    }

    /// Identifiers of the references that these sections cite, each once, in reading order.
    /// Infoboxes count to the lead. An identifier without an entry in ``references`` has no text in the article.
    public func referenceIDs(in range: Range<Int>) -> [String] {
        var seen: Set<String> = []
        return inlines(in: range).compactMap { item in
            guard case .reference(let id, _) = item, seen.insert(id).inserted else { return nil }
            return id
        }
    }

    /// The references that these sections cite, each once, in reading order. Infoboxes count to the lead.
    public func references(in range: Range<Int>) -> [Reference] {
        let known = Dictionary(references.map { ($0.id, $0) }) { first, _ in first }
        return referenceIDs(in: range).compactMap { known[$0] }
    }

    /// Titles of the pages that these sections link to, each once, in reading order. Infoboxes count to the lead.
    ///
    /// Pages of any namespace are included, such as `Hilfe:…`, because titles of articles can have a colon too.
    /// Links to pages that don't exist are left out.
    public func linkedPages(in range: Range<Int>) -> [String] {
        var seen: Set<String> = []
        return inlines(in: range).compactMap { item in
            guard case .link(.page(let title, _), _) = item, seen.insert(title).inserted else { return nil }
            return title
        }
    }

    private func inlines(in range: Range<Int>) -> [Inline] {
        var result: [Inline] = []
        if range.contains(0) {
            for box in infoboxes {
                result += box.title.withNested
                for row in box.rows {
                    switch row {
                    case .heading(let content): result += content.withNested
                    case .field(let label, let value): result += label.withNested + value.inlines
                    case .content(let blocks): result += blocks.inlines
                    }
                }
            }
        }
        for section in sections[range] { result += section.heading.withNested + section.blocks.inlines }
        return result
    }
}

extension [Inline] {
    /// Every part of a line, also those inside others, in reading order.
    var withNested: [Inline] {
        flatMap { item -> [Inline] in
            switch item {
            case .emphasis(let content), .strong(let content), .strikethrough(let content), .subscript(let content),
                 .superscript(let content), .link(_, let content): [item] + content.withNested
            case .media(let media): [item] + media.lines.flatMap(\.withNested)
            case .text, .code, .reference, .formula, .color, .lineBreak: [item]
            }
        }
    }
}

extension [Block] {
    /// Every part of every line in these blocks, in reading order.
    var inlines: [Inline] {
        flatMap { block -> [Inline] in
            switch block {
            case .paragraph(let content), .note(let content): content.withNested
            case .list(_, let items): items.flatMap(\.inlines)
            case .descriptions(let entries): entries.flatMap { $0.term.withNested + $0.details.flatMap(\.inlines) }
            case .quote(let blocks): blocks.inlines
            case .table(let table): table.caption.withNested + table.cells.flatMap(\.blocks.inlines)
            case .media(let media): media.lines.flatMap(\.withNested)
            case .gallery(let items): items.flatMap { $0.lines.flatMap(\.withNested) }
            case .preformatted, .drawing, .diagram, .chart, .mapFrame, .references: []
            }
        }
    }
}
