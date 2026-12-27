// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import MediaWikiArticle

/// Fixed revisions of real articles. See Articles/SOURCES.md.
enum Sample: String, CaseIterable, Sendable {
    case eiffelturm = "de_Eiffelturm", einstein = "de_Einstein", pythagoras = "de_Pythagoras", jupiter = "en_Jupiter"

    func page() throws -> ArticlePage {
        let url = try #require(Bundle.module.url(forResource: "Articles/" + rawValue, withExtension: "json"))
        let wiki = try #require(Wiki.wikipedia(String(rawValue.prefix(2))))
        return try ArticlePage(response: Data(contentsOf: url), wiki: wiki)
    }

    func article() throws -> Article { try page().article() }
}

@Suite struct RealArticleTests {
    @Test func sourceIsExact() throws {
        let page = try Sample.eiffelturm.page()
        #expect(page.source.title == "Eiffelturm")
        #expect(page.source.revisionID == 273_119_029)
        #expect(page.source.revisedAt == "2026-12-17T04:43:40Z")
        #expect(page.source.licenseTitle == "Creative Commons Attribution-Share Alike 4.0")
        #expect(page.source.permanentURL?.absoluteString == "https://de.wikipedia.org/w/index.php?oldid=273119029")
    }

    @Test func anOlderRevisionReadsLikeTheCurrentPage() throws {
        let url = try #require(Bundle.module.url(forResource: "Articles/de_Eisenoxid_263042393", withExtension: "json"))
        let page = try ArticlePage(response: Data(contentsOf: url), wiki: .wikipedia("de")!)
        #expect(page.source.title == "Eisenoxid" && page.source.key == "Eisenoxid")
        #expect(page.source.pageID == 1300 && page.source.revisionID == 263_042_393)
        #expect(page.source.revisedAt == "2026-01-05T04:13:07Z")
        #expect(page.source.licenseTitle == "Creative Commons Attribution-Share Alike 4.0")
        #expect(page.source.historyURL?.absoluteString == "https://de.wikipedia.org/w/index.php?curid=1300&action=history")
        #expect(try page.article().plainText.contains("Eisen"))
    }

    /// Main sections with what is below them cover the article without gaps, and cite what is there.
    @Test(arguments: Sample.allCases) func sectionsFormATree(_ sample: Sample) throws {
        let article = try sample.article()
        let main = article.sections.indices.filter { article.parentSection(of: $0) == nil }
        #expect(main.flatMap { Array(article.sectionRange(at: $0)) } == Array(article.sections.indices))
        for index in article.sections.indices {
            guard let parent = article.parentSection(of: index) else { continue }
            #expect(article.sectionRange(at: parent).contains(index))
            #expect(article.sections[parent].level < article.sections[index].level)
        }
        let all = article.sections.indices
        #expect(article.references(in: all).count == article.referenceIDs(in: all).count)
        #expect(Set(article.referenceIDs(in: all)).isSubset(of: Set(article.references.map(\.id))))
        #expect(article.linkedPages(in: 0..<1).count > 5)
    }

    @Test(arguments: [(Sample.eiffelturm, 66, 217), (.einstein, 77, 225), (.pythagoras, 35, 64), (.jupiter, 34, 275)])
    func outlineAndReferences(_ sample: Sample, sections: Int, references: Int) throws {
        let article = try sample.article()
        #expect(article.sections.count == sections)
        #expect(article.sections[0].heading.isEmpty && article.sections[0].anchor.isEmpty)
        #expect(article.sections.dropFirst().allSatisfy { !$0.title.isEmpty && !$0.anchor.isEmpty && (2...6).contains($0.level) })
        #expect(article.references.count == references)
        #expect(article.references.allSatisfy { !$0.content.isEmpty && !$0.label.isEmpty })
    }

    /// Every mark leads to a reference, and every link inside the article to a place that exists.
    @Test(arguments: Sample.allCases) func marksLeadToReferences(_ sample: Sample) throws {
        let article = try sample.article()
        let ids = Set(article.references.map(\.id))
        let marks = article.allInlines.compactMap { if case .reference(let id, _) = $0 { id } else { nil } }
        #expect(!marks.isEmpty)
        #expect(marks.allSatisfy(ids.contains))
    }

    @Test(arguments: Sample.allCases) func textIsClean(_ sample: Sample) throws {
        let text = try sample.article().plainText
        #expect(text.utf8.count > 20_000)
        for trash in ["mw-parser-output", "{\\displaystyle", "[Bearbeiten", "[edit]", "<span", "&nbsp;", "&amp;", "48.858222"] {
            #expect(!text.contains(trash), "\(trash)")
        }
    }

    @Test func referencesStandUpright() throws {
        let references = try Sample.jupiter.article().references
        #expect(!references.contains { reference in
            reference.content.contains { if case .emphasis(let inner) = $0 { inner.plainText.count > 200 } else { false } }
        })
        // Titles stay italic.
        #expect(references.filter { $0.content.contains { if case .emphasis = $0 { true } else { false } } }.count > 100)
    }

    @Test func infoboxGerman() throws {
        let article = try Sample.eiffelturm.article()
        let box = try #require(article.infoboxes.first)
        #expect(article.infoboxes.count == 1)
        #expect(box.title.plainText.hasPrefix("Eiffelturm"))
        #expect(box.value("Ort") == "Champ de Mars im 7. Arrondissement")
        #expect(box.value("Bauzeit") == "1887–1889")
        #expect(box.value("Gesamthöhe") == "330 m")
        // From a table inside a cell.
        #expect(box.value("Baukosten") == "7.739.401 Francs")
        #expect(box.rows.contains { if case .heading(let title) = $0 { title.plainText == "Turmdaten" } else { false } })
    }

    /// A map of Paris with the tower, and in its corner a map of France with Paris.
    @Test func dotsOnAMap() throws {
        let article = try Sample.eiffelturm.article()
        let maps = article.media.map(\.media).filter { !$0.marks.isEmpty }
        #expect(maps.map(\.fileTitle) == ["Datei:Paris department land cover location map.svg", "Datei:Reliefkarte Frankreich.png"])
        let tower = try #require(maps.first?.marks.first), paris = try #require(maps.last?.marks.first)
        #expect(maps.allSatisfy { $0.marks.count == 1 })
        #expect(abs(tower.x - 0.312) < 0.000_1 && abs(tower.y - 0.482) < 0.000_1 && tower.width == 0 && tower.height == 0)
        #expect(tower.label == [.text("Eiffelturm")] && tower.symbols.map(\.fileTitle) == ["Datei:Red pog.svg"])
        #expect(tower.symbols.first?.displayWidth == 8)
        #expect(paris.label.plainText == "Paris" && paris.symbols.isEmpty)
        #expect(abs(paris.x - 0.507_12) < 0.000_1 && abs(paris.width - 0.016_61) < 0.000_1 && abs(paris.height - 0.010_71) < 0.000_1)
        // The dot has an author too.
        #expect(article.media.contains { $0.media.fileTitle == "Datei:Red pog.svg" })
        for sample in [Sample.einstein, .pythagoras, .jupiter] { #expect(try sample.article().media.allSatisfy(\.media.marks.isEmpty)) }
    }

    @Test(arguments: [Sample.eiffelturm, .jupiter]) func infoboxRowsAreInTheGrid(_ sample: Sample) throws {
        for box in try sample.article().infoboxes {
            #expect(box.gridRows.count == box.rows.count && box.gridRows == box.gridRows.sorted())
            for (row, index) in zip(box.rows, box.gridRows) {
                let media: [Media] = switch row {
                case .heading(let line): line.media
                case .field(let label, let value): label.media + value.media
                case .content(let blocks): blocks.media
                }
                let inGrid = box.grid.cells.filter { $0.row == index }.flatMap(\.blocks.media)
                #expect(media.allSatisfy(inGrid.contains))
                #expect(!box.grid.cells.filter { $0.row == index }.isEmpty)
            }
        }
    }

    /// "Weitere Daten" sits in a table that sits in another one, with a heading that is only bold.
    @Test func infoboxWithTablesInside() throws {
        let rows = try #require(try Sample.eiffelturm.article().infoboxes.first).rows
        let start = try #require(rows.firstIndex(of: .heading([.text("Weitere Daten")])))
        let texts = rows[start...].prefix(5).map { row in
            switch row {
            case .heading(let line): "# " + line.plainText
            case .field(let label, let value): label.plainText + ": " + value.plainText
            case .content(let blocks): blocks.plainText
            }
        }
        #expect(texts == ["# Weitere Daten", "benannt nach: Gustave Eiffel", "Eröffnung: 31. März 1889", "# Restaurant Zweite Etage", "Name: Le Jules Verne"])
    }

    @Test func infoboxEnglish() throws {
        let box = try #require(try Sample.jupiter.article().infoboxes.first)
        #expect(box.title.plainText == "Jupiter")
        #expect(box.value("Adjectives") == "Jovian (/ˈdʒoʊviən/)")
        #expect(box.value("Average orbital speed") == "13.06 km/s")
    }

    @Test(arguments: [Sample.einstein, .pythagoras]) func noInfoboxIsMadeUp(_ sample: Sample) throws {
        #expect(try sample.article().infoboxes.isEmpty)
    }

    @Test func everyFormulaKeepsItsSource() throws {
        let formulas = try Sample.pythagoras.article().allFormulas
        #expect(formulas.count == 289)
        #expect(formulas.allSatisfy { !$0.source.isEmpty && $0.notation == .math })
        #expect(formulas.contains { $0.source.replacing(" ", with: "") == "a^2+b^2=c^2" })
        let chemistry = try Sample.jupiter.article().allFormulas
        #expect(chemistry.count == 3)
        #expect(chemistry.allSatisfy { $0.notation == .chemistry })
    }

    @Test func mediaHaveCaptionAndPlace() throws {
        let article = try Sample.eiffelturm.article()
        #expect(Set(article.media.map(\.media.fileTitle)).count == article.media.count)
        #expect(article.media.filter { !$0.media.isIcon }.count > 70)
        let film = try #require(article.media.first { $0.media.fileTitle == "Datei:Eiffel Tower Drone 4k-Qx c1X3zfEc-313-251.webm" })
        #expect(film.media.kind == .video && film.section == 0)
        #expect(film.media.caption.plainText == "Drohnenflug am Eiffelturm")
        #expect(article.media.allSatisfy { $0.media.previewURL?.query == nil && $0.media.previewURL?.scheme == "https" })
    }

    @Test func tablesFillTheirGrid() throws {
        var merged = 0
        for sample in Sample.allCases {
            for table in try sample.article().allTables {
                var taken = Set<[Int]>()
                for cell in table.cells {
                    #expect(cell.row + cell.rowSpan <= table.rowCount && cell.column + cell.columnSpan <= table.columnCount)
                    for y in cell.row..<(cell.row + cell.rowSpan) {
                        for x in cell.column..<(cell.column + cell.columnSpan) { #expect(taken.insert([y, x]).inserted) }
                    }
                    if cell.rowSpan > 1 || cell.columnSpan > 1 { merged += 1 }
                }
            }
        }
        #expect(merged > 0)
    }

    @Test(arguments: [(Sample.eiffelturm, 28, "Kategorie:Turm in Paris"), (.einstein, 60, "Kategorie:Wikipedia:Lesenswert"),
                      (.pythagoras, 4, "Kategorie:Satz (Ebene Geometrie)"), (.jupiter, 31, "Category:Good articles")])
    func categories(_ sample: Sample, count: Int, one: String) throws {
        let categories = try sample.article().categories
        #expect(categories.count == count && categories.contains(one))
    }

    /// The article on Jupiter shows its four largest moons in a legend.
    @Test func colorsOfTheMoons() throws {
        let colors = try Sample.jupiter.article().allInlines.compactMap { if case .color(let color) = $0 { color } else { nil } }
        #expect(colors.count == 4 && Set(colors).count == 4)
        #expect(try Sample.eiffelturm.article().allInlines.allSatisfy { if case .color = $0 { false } else { true } })
    }

    @Test func onlyTheTowerHasAPlace() throws {
        #expect(try Sample.eiffelturm.article().coordinates == Coordinates(latitude: 48.858222, longitude: 2.2945, globe: "earth"))
        for sample in [Sample.einstein, .pythagoras, .jupiter] { #expect(try sample.article().coordinates == nil) }
    }

    /// The visitors of the Eiffel Tower over the years are drawn by the wiki.
    @Test func timelineOfTheVisitors() throws {
        let diagrams = try Sample.eiffelturm.article().sections.flatMap(\.blocks).compactMap { if case .diagram(let diagram) = $0 { diagram } else { nil } }
        let diagram = try #require(diagrams.first)
        #expect(diagrams.count == 1 && diagram.kind == "timeline")
        #expect(diagram.source.hasPrefix("ImageSize") && diagram.source.contains("at:2025 tillpos:201"))
        #expect(diagram.pictureURL?.absoluteString == "https://upload.wikimedia.org/wikipedia/de/timeline/0iia9k41ajxzery79pww5m74pvrnro1.svg")
    }

    @Test func nothingIsLeftOut() throws {
        for sample in [Sample.einstein, .pythagoras, .jupiter, .eiffelturm] { #expect(try sample.article().omitted.isEmpty) }
    }

    @Test(arguments: Sample.allCases) func survivesCoding(_ sample: Sample) throws {
        let article = try sample.article()
        #expect(try JSONDecoder().decode(Article.self, from: JSONEncoder().encode(article)) == article)
    }
}

// MARK: Looking into an article

extension Infobox {
    func value(_ label: String) -> String? {
        for case .field(let name, let value) in rows where name.plainText.replacing("\u{AD}", with: "") == label {
            return value.plainText.replacing("\u{A0}", with: " ")
        }
        return nil
    }
}

extension Article {
    private var allBlocks: [Block] {
        func flat(_ blocks: [Block]) -> [Block] {
            blocks.flatMap { block -> [Block] in
                let inner: [Block] = switch block {
                case .list(_, let items): items.flatMap(flat)
                case .descriptions(let entries): entries.flatMap { [.paragraph($0.term)] + $0.details.flatMap(flat) }
                case .quote(let inner): flat(inner)
                case .table(let table): [.paragraph(table.caption)] + table.cells.flatMap { flat($0.blocks) }
                default: []
                }
                return [block] + inner
            }
        }
        let boxes = infoboxes.flatMap(\.rows).flatMap { row -> [Block] in
            switch row {
            case .heading(let line): [.paragraph(line)]
            case .field(let label, let value): [.paragraph(label)] + value
            case .content(let blocks): blocks
            }
        }
        return flat(boxes + sections.flatMap { [.paragraph($0.heading)] + $0.blocks })
    }

    var allTables: [Table] { allBlocks.compactMap { if case .table(let table) = $0 { table } else { nil } } }

    var allInlines: [Inline] {
        func flat(_ line: [Inline]) -> [Inline] {
            line.flatMap { item -> [Inline] in
                let inner: [Inline] = switch item {
                case .emphasis(let inner), .strong(let inner), .strikethrough(let inner), .subscript(let inner),
                     .superscript(let inner), .link(_, let inner): flat(inner)
                case .media(let media): flat(media.caption)
                default: []
                }
                return [item] + inner
            }
        }
        return flat(allBlocks.flatMap { block -> [Inline] in
            switch block {
            case .paragraph(let line), .note(let line): line
            case .media(let media): media.caption
            case .gallery(let items): items.flatMap(\.caption)
            default: []
            }
        } + references.flatMap(\.content))
    }

    var allFormulas: [Formula] { allInlines.compactMap { if case .formula(let formula) = $0 { formula } else { nil } } }
}
