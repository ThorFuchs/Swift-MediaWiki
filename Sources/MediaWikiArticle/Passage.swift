// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A quote and where it stands: enough to find it again in the same article, and to name its source and licence.
///
/// Works on the readable text of a section, ``Section/plainText``. Formulas stand there as their source and
/// reference marks not at all. Headings and infoboxes are not part of it.
public struct Passage: Sendable, Hashable, Codable {
    /// Wiki, page, revision and licence.
    public var source: ArticleSource
    /// The anchor of the section. Empty for the lead.
    public var anchor: String
    /// The exact words, as the article has them.
    public var text: String
    /// Some text of the same section before and after. Tells apart places with the same words.
    public var before: String
    public var after: String

    /// The address of the section in exactly this revision.
    public var url: URL? {
        guard let page = source.permanentURL, !anchor.isEmpty else { return source.permanentURL }
        guard let fragment = anchor.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(.init(charactersIn: "\0"..."\u{7F}"))
            .union(.init(charactersIn: "-._~"))) else { return page }
        return URL(string: page.absoluteString + "#" + fragment)
    }
}

/// A place in the text of an article.
public struct TextLocation: Sendable, Hashable {
    /// Index into ``Article/sections``.
    public var section: Int
    /// In ``Section/plainText`` of that section.
    public var range: Range<String.Index>

    public init(section: Int, range: Range<String.Index>) {
        self.section = section
        self.range = range
    }
}

public enum PassageMatch: Sendable, Equatable {
    case found(TextLocation)
    /// The words are there more than once, and the text around them doesn't decide.
    case several([TextLocation])
    case missing
}

extension Article {
    /// Every place where a section has exactly these words, in reading order.
    /// Spaces, line breaks and protected spaces count as the same, however many there are.
    /// Soft hyphens and other characters without a shape are ignored.
    public func locations(of text: String) -> [TextLocation] {
        locations(of: FoldedText(text).trimmed, in: sections.map { FoldedText($0.plainText) })
    }

    /// The quote at this place, without space around it. Nil if there is nothing else.
    /// - Parameter source: ``ArticlePage/source`` of the page that this article was read from.
    public func passage(at location: TextLocation, source: ArticleSource) -> Passage? {
        let section = sections[location.section], text = section.plainText
        guard let start = text[location.range].firstIndex(where: { !$0.isWhitespace }),
              let last = text[location.range].lastIndex(where: { !$0.isWhitespace }) else { return nil }
        let range = start..<text.index(after: last), folded = sections.map { FoldedText($0.plainText) }
        var passage = Passage(source: source, anchor: section.anchor, text: String(text[range]), before: "", after: "")
        // Most quotes need little around them. Rows of a table can need more.
        for length in [32, 64, 128, 256] {
            passage.before = String(text[..<range.lowerBound].suffix(length))
            passage.after = String(text[range.upperBound...].prefix(length))
            if case .found = find(passage, in: folded) { break }
        }
        return passage
    }

    /// Looks for a quote, also in another revision of its article. Only the exact words count, similar ones are not offered.
    ///
    /// If the words are there more than once, the text around them decides, then the section.
    public func find(_ passage: Passage) -> PassageMatch {
        find(passage, in: sections.map { FoldedText($0.plainText) })
    }

    private func find(_ passage: Passage, in folded: [FoldedText]) -> PassageMatch {
        let all = locations(of: FoldedText(passage.text).trimmed, in: folded)
        guard all.count > 1 else { return all.first.map(PassageMatch.found) ?? .missing }
        let before = FoldedText(passage.before).trimmed, after = FoldedText(passage.after).trimmed
        let around = all.map { location -> (before: Bool, after: Bool) in
            let text = sections[location.section].plainText
            // Twice the length, because space can take more room here. It is folded away.
            let start = text[..<location.range.lowerBound].suffix(2 * passage.before.count + 16)
            let end = text[location.range.upperBound...].prefix(2 * passage.after.count + 16)
            return (FoldedText(String(start)).trimmed.reversed().starts(with: before.reversed()),
                    FoldedText(String(end)).trimmed.starts(with: after))
        }
        var left = all.indices.filter { around[$0].before && around[$0].after }
        if left.isEmpty {
            left = all.indices.filter { (around[$0].before && !before.isEmpty) || (around[$0].after && !after.isEmpty) }
        }
        if left.count > 1 {
            let same = left.filter { sections[all[$0].section].anchor == passage.anchor }
            if !same.isEmpty { left = same }
        }
        if left.count == 1 { return .found(all[left[0]]) }
        return .several(left.isEmpty ? all : left.map { all[$0] })
    }

    private func locations(of words: [Character], in folded: [FoldedText]) -> [TextLocation] {
        guard let first = words.first else { return [] }
        return folded.enumerated().flatMap { index, text -> [TextLocation] in
            var found: [TextLocation] = [], start = 0
            while start + words.count <= text.characters.count {
                if text.characters[start] == first, text.characters[start..<start + words.count].elementsEqual(words) {
                    found.append(TextLocation(section: index, range: text.starts[start]..<text.ends[start + words.count - 1]))
                    start += words.count
                } else { start += 1 }
            }
            return found
        }
    }
}

/// Text in which every run of space is one plain space and characters without a shape are gone, with the way back to the original.
private struct FoldedText {
    var characters: [Character] = []
    var starts: [String.Index] = []
    var ends: [String.Index] = []

    init(_ text: String) {
        for index in text.indices {
            let character = text[index]
            // Two marks where a word may break, and a byte order mark that versions up to 0.3 left in the text.
            if character == "\u{AD}" || character == "\u{200B}" || character == "\u{FEFF}" { continue }
            if character.isWhitespace, characters.last == " " { continue }
            characters.append(character.isWhitespace ? " " : character)
            starts.append(index)
            ends.append(text.index(after: index))
        }
    }

    var trimmed: [Character] {
        Array(characters.drop { $0 == " " }.reversed().drop { $0 == " " }.reversed())
    }
}
