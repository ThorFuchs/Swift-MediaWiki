// SPDX-License-Identifier: Apache-2.0

extension [Inline] {
    /// White space as a browser shows it: runs become one space, none at the edges or around line breaks,
    /// neighbouring texts are joined and empty parts are gone. So are byte order marks, which some templates use as filling,
    /// and a line of nothing but places for a line break and protected spaces.
    var tidy: [Inline] {
        var state = Spacing()
        var result = collapsed(&state)
        result.trimEnd()
        return result.isInvisible ? [] : result
    }

    private var isInvisible: Bool {
        allSatisfy { item in
            switch item {
            case .text(let text): text.unicodeScalars.allSatisfy { $0 == "\u{200B}" || $0 == "\u{A0}" || $0 == " " }
            case .emphasis(let content), .strong(let content), .strikethrough(let content), .subscript(let content),
                 .superscript(let content), .link(_, let content): content.isInvisible
            case .lineBreak: true
            case .code, .reference, .formula, .media, .color: false
            }
        }
    }

    private struct Spacing { var afterSpace = true }

    private func collapsed(_ state: inout Spacing) -> [Inline] {
        var result: [Inline] = []
        func wrap(_ content: [Inline], _ make: ([Inline]) -> Inline) -> [Inline] {
            let inner = content.collapsed(&state)
            return inner.isEmpty ? [] : [make(inner)]
        }
        for item in self {
            switch item {
            case .text(let text):
                var kept = ""
                for scalar in text.unicodeScalars where scalar != "\u{FEFF}" {
                    if scalar == " " || scalar == "\n" || scalar == "\t" || scalar == "\r" {
                        if !state.afterSpace { kept.unicodeScalars.append(" "); state.afterSpace = true }
                    } else { kept.unicodeScalars.append(scalar); state.afterSpace = false }
                }
                if kept.isEmpty { continue }
                if case .text(let last)? = result.last { result[result.count - 1] = .text(last + kept) }
                else { result.append(.text(kept)) }
            case .emphasis(let content): result += wrap(content, Inline.emphasis)
            case .strong(let content): result += wrap(content, Inline.strong)
            case .strikethrough(let content): result += wrap(content, Inline.strikethrough)
            case .subscript(let content): result += wrap(content, Inline.subscript)
            case .superscript(let content): result += wrap(content, Inline.superscript)
            case .link(let target, let content): result += wrap(content) { .link(target, $0) }
            case .lineBreak:
                result.trimEnd(breaks: false)
                if result.isEmpty { state.afterSpace = true; continue }
                result.append(.lineBreak)
                state.afterSpace = true
            case .code, .reference, .formula, .media, .color:
                result.append(item)
                state.afterSpace = false
            }
        }
        return result
    }

    private mutating func trimEnd(breaks: Bool = true) {
        while let last = last {
            func inside(_ content: [Inline], _ make: ([Inline]) -> Inline) -> Bool {
                var content = content
                content.trimEnd(breaks: breaks)
                removeLast()
                if content.isEmpty { return false }
                append(make(content))
                return true
            }
            switch last {
            case .text(let text):
                let end = text.unicodeScalars.last == " " ? String(text.unicodeScalars.dropLast()) : text
                removeLast()
                if !end.isEmpty { append(.text(end)); return }
            case .lineBreak:
                guard breaks else { return }
                removeLast()
            case .emphasis(let content): if inside(content, Inline.emphasis) { return }
            case .strong(let content): if inside(content, Inline.strong) { return }
            case .strikethrough(let content): if inside(content, Inline.strikethrough) { return }
            case .subscript(let content): if inside(content, Inline.subscript) { return }
            case .superscript(let content): if inside(content, Inline.superscript) { return }
            case .link(let target, let content): if inside(content, { .link(target, $0) }) { return }
            default: return
            }
        }
    }

    /// Drops the colon that some wikis write after the label of a field.
    mutating func dropTrailingColon() {
        guard case .text(let text)? = last, text.last == ":" else { return }
        removeLast()
        if text.count > 1 { append(.text(String(text.dropLast()))) }
    }

    var media: [Media] {
        flatMap { item -> [Media] in
            switch item {
            case .media(let media): media.withNested
            case .emphasis(let content), .strong(let content), .strikethrough(let content),
                 .subscript(let content), .superscript(let content), .link(_, let content): content.media
            default: []
            }
        }
    }
}

extension Media {
    /// The file with those in its caption and on top of it.
    var withNested: [Media] { [self] + caption.media + marks.flatMap { $0.symbols + $0.label.media } }

    /// Its caption, then the labels on it.
    var lines: [[Inline]] { [caption] + marks.map(\.label) }
}

extension [Block] {
    var media: [Media] {
        flatMap { block -> [Media] in
            switch block {
            case .paragraph(let content), .note(let content): content.media
            case .list(_, let items): items.flatMap(\.media)
            case .descriptions(let entries): entries.flatMap { $0.term.media + $0.details.flatMap(\.media) }
            case .quote(let blocks): blocks.media
            case .table(let table): table.caption.media + table.cells.flatMap(\.blocks.media)
            case .media(let media): media.withNested
            case .drawing(let drawing): drawing.parts.compactMap(\.picture)
            case .gallery(let items): items.flatMap(\.withNested)
            case .preformatted, .diagram, .chart, .mapFrame, .references: []
            }
        }
    }

    /// The content as one line, for places that hold no blocks. Paragraphs are separated by a line break.
    var asLine: [Inline] {
        let lines = map { block -> [Inline] in
            switch block {
            case .paragraph(let content), .note(let content): content
            case .media(let media): [.media(media)]
            case .drawing(let drawing): drawing.parts.compactMap { $0.picture.map(Inline.media) }
            default: block.plainText.isEmpty ? [] : [.text(block.plainText)]
            }
        }.filter { !$0.isEmpty }
        return Array<Inline>(lines.joined(separator: [.lineBreak]))
    }
}

extension [Block] {
    /// Tables that only arrange a label, taken apart into what is in them.
    var withoutTables: [Block] {
        flatMap { block -> [Block] in
            guard case .table(let table) = block else { return [block] }
            return table.cells.flatMap(\.blocks.withoutTables)
        }
    }
}

extension [Inline] {
    /// The line without pictures and fields of color.
    var withoutMedia: [Inline] {
        compactMap { item in
            switch item {
            case .media, .color: nil
            case .link(let target, let content): content.withoutMedia.isEmpty ? nil : .link(target, content.withoutMedia)
            default: item
            }
        }
    }
}
