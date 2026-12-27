// SPDX-License-Identifier: Apache-2.0
import MediaWikiArticle  // Not @testable: an app has to be able to write this.
import Testing

@Test func anArticleCanBeBuiltByHand() {
    let picture = Media(fileTitle: "File:A.jpg")
    let table = Table(rowCount: 1, columnCount: 1, cells: [.init(row: 0, column: 0, blocks: [.media(picture)])])
    let article = Article(
        sections: [
            Section(blocks: [.paragraph([.text("Lead "), .formula(Formula(source: "x"))])]),
            Section(anchor: "A", level: 2, heading: [.text("A")], blocks: [.table(table), .descriptions([Description(term: [], details: [])])]),
        ],
        infoboxes: [Infobox(title: [.text("Box")], rows: [])], references: [Reference(id: "1", label: "1", content: [])],
        media: [MediaUse(media: picture, section: 1)], coordinates: Coordinates(latitude: 1, longitude: 2))
    #expect(article.plainText == "Box\nLead x\nA")
    #expect(article.coordinates?.globe == "earth" && !article.isDisambiguation)
    let source = ArticleSource(wiki: .wikipedia("de")!, title: "T", key: "T", pageID: 1, revisionID: 2, revisedAt: "", licenseTitle: "", licenseURL: nil)
    #expect(article.passage(at: article.locations(of: "Lead")[0], source: source)?.text == "Lead")
}
