// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import MediaWikiArticle

private func line(_ text: String) -> Block { .paragraph([.text(text)]) }

private func section(_ title: String, _ level: Int = 2, _ blocks: Block...) -> Section {
    Section(anchor: title, level: level, heading: [.text(title)], blocks: blocks)
}

/// An article with an empty lead before these sections.
private func article(_ sections: Section..., references: [Reference] = []) -> Article {
    Article(isDisambiguation: false, sections: [Section(anchor: "", level: 1, heading: [], blocks: [])] + sections,
            infoboxes: [], references: references, media: [], categories: [], coordinates: nil, omitted: [:])
}

private func pairs(_ comparison: ArticleComparison) -> [[Int]] { comparison.pairs.map { [$0.old, $0.new] } }

@Suite struct ComparisonTests {
    @Test func movedAddedAndRemovedSections() {
        let old = article(section("A", 2, line("a")), section("B", 2, line("b")), section("C", 2, line("c")))
        let new = article(section("C", 2, line("c")), section("D", 2, line("d")), section("A", 2, line("a new")))
        let changes = old.changes(to: new)
        #expect(pairs(changes) == [[0, 0], [3, 1], [1, 3]])
        #expect(changes.pairs.map(\.changes) == [[], [], [.text]])
        #expect(changes.added == [2] && changes.removed == [2] && !changes.isEmpty)
        #expect(old.changes(to: old).isEmpty)
    }

    /// The same heading below different sections is not the same section.
    @Test func headingsCountOnlyInTheirPlace() {
        let old = article(section("Paris"), section("History", 3, line("p")), section("Rome"), section("History", 3, line("r")))
        let new = article(section("Rome"), section("History", 3, line("r2")), section("Paris"), section("History", 3, line("p2")))
        #expect(pairs(old.changes(to: new)) == [[0, 0], [3, 1], [4, 2], [1, 3], [2, 4]])
        let other = article(section("Oslo"), section("History", 3, line("o")))
        #expect(pairs(article(section("Paris"), section("History", 3, line("p"))).changes(to: other)) == [[0, 0]])
    }

    @Test func aNewHeadingAboveTheSameTextIsNoted() {
        let old = article(section("Old", 2, line("same")), section("Below", 3, line("x")))
        let new = article(section("New", 2, line("same")), section("Below", 3, line("y")))
        let changes = old.changes(to: new)
        #expect(pairs(changes) == [[0, 0], [1, 1], [2, 2]])
        #expect(changes.pairs.map(\.changes) == [[], [.heading], [.text]])
        // With new text too, it stays open whether it is the same section.
        let both = article(section("Old", 2, line("a"))).changes(to: article(section("New", 2, line("b"))))
        #expect(both.added == [1] && both.removed == [1])
    }

    @Test func equalHeadingsAreNotGuessed() {
        let old = article(section("X", 2, line("1")), section("X", 2, line("2")))
        #expect(pairs(old.changes(to: article(section("X", 2, line("2")), section("X", 2, line("3"))))) == [[0, 0], [2, 1], [1, 2]])
        let one = old.changes(to: article(section("X", 2, line("3"))))
        #expect(pairs(one) == [[0, 0]] && one.added == [1] && one.removed == [1, 2])
    }

    @Test func everyKindOfContentIsNamed() {
        func media(_ caption: String) -> Block {
            .media(Media(fileTitle: "File:A.jpg", kind: .bitmap, previewURL: nil, originalWidth: nil, originalHeight: nil,
                         displayWidth: nil, displayHeight: nil, alternativeText: "", caption: [.text(caption)]))
        }
        func table(_ text: String) -> Block {
            .table(Table(caption: [], rowCount: 1, columnCount: 1,
                         cells: [.init(row: 0, column: 0, rowSpan: 1, columnSpan: 1, isHeader: false, blocks: [line(text)])]))
        }
        func formula(_ source: String) -> Block { .paragraph([.formula(Formula(source: source, notation: .math, isDisplay: false))]) }
        func link(_ title: String) -> Block { .paragraph([.link(.page(title: title, anchor: nil), [.text("l")])]) }
        func compare(_ old: Block, _ new: Block) -> Set<SectionChange> {
            article(section("A", 2, old)).changes(to: article(section("A", 2, new))).pairs[1].changes
        }
        #expect(compare(media("a"), media("b")) == [.media])
        #expect(compare(table("a"), table("b")) == [.tables])
        #expect(compare(formula("a"), formula("b")) == [.text, .formulas])
        #expect(compare(link("a"), link("b")) == [.links])
        #expect(compare(.paragraph([.strong([.text("a")])]), line("a")) == [])
    }

    /// A reference further up shifts the numbers of all others, and nothing else.
    @Test func numbersOfReferencesDoNotCount() {
        func cited(_ id: String, _ text: String) -> Article {
            article(section("A", 2, .paragraph([.text("a"), .reference(id: id, mark: "[\(id)]")]), .references([id])),
                    references: [Reference(id: id, label: id, content: [.text(text)])])
        }
        #expect(cited("1", "Book").changes(to: cited("2", "Book")).isEmpty)
        #expect(cited("1", "Book").changes(to: cited("1", "Page")).pairs[1].changes == [.references])
    }

    @Test func linesAreReadyForATextComparison() {
        let blocks: [Block] = [.paragraph([.text("a"), .lineBreak, .text("b")]), .list(ordered: false, items: [[line("c")], [line("d")]]),
                               .quote([line("e")]), .preformatted("f\n  g")]
        #expect(Section(anchor: "", level: 1, heading: [], blocks: blocks).textLines == ["a b", "c", "d", "e", "f", "  g"])
    }

    @Test(arguments: Sample.allCases) func aRealArticleEqualsItself(_ sample: Sample) throws {
        let article = try sample.article()
        let changes = article.changes(to: article)
        #expect(changes.isEmpty && changes.pairs.map(\.old) == Array(article.sections.indices))
    }

    /// A real article with a few edits, as an editor would make them.
    @Test func editsInARealArticleAreFound() throws {
        let old = try Sample.eiffelturm.article()
        var new = old
        let edited = try #require(old.sections.indices.first { $0 > 5 && !old.sections[$0].textLines.isEmpty })
        new.sections[edited].blocks.append(line("Ein neuer Satz."))
        new.sections.insert(section("Ganz neu", 2, line("Text")), at: old.sections.count)
        new.infoboxes[0].rows.removeLast()
        let changes = old.changes(to: new)
        #expect(changes.pairs.filter { !$0.changes.isEmpty } == [SectionPair(old: edited, new: edited, changes: [.text])])
        #expect(changes.added == [old.sections.count] && changes.removed.isEmpty && changes.infoboxesChanged)
    }
}
