// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import MediaWikiArticle

private let source = ArticleSource(wiki: .wikipedia("en")!, title: "Own page", key: "Own_page", pageID: 1, revisionID: 2,
                                   revisedAt: "2026-12-27T00:00:00Z", licenseTitle: "CC", licenseURL: nil)

private func parse(_ body: String, version: String = "2.8.0", revision: Int = 2, limits: ArticleLimits = .init()) throws -> Article {
    try ArticleParser.parse(html: """
        <!DOCTYPE html><html about="https://en.wikipedia.org/wiki/Special:Redirect/revision/\(revision)"><head>\
        <meta property="mw:htmlVersion" content="\(version)"/></head><body>\(body)</body></html>
        """, source: source, limits: limits)
}

private func lead(_ body: String) throws -> [Block] {
    try parse("<section data-mw-section-id='0'>\(body)</section>").sections[0].blocks
}

@Suite struct ParserTests {
    @Test func nestedSectionsBecomeAFlatOutline() throws {
        let article = try parse("""
            <section><p>Lead</p></section><section><h2 id="A">A</h2><p>a</p>\
            <section><div class="mw-heading"><h3 id="B_c">B <i>c</i></h3></div><p>b</p></section></section>
            """)
        #expect(article.sections.map(\.level) == [1, 2, 3])
        #expect(article.sections.map(\.title) == ["", "A", "B c"])
        #expect(article.sections.map(\.blocks.plainText) == ["Lead", "a", "b"])
    }

    @Test func aSectionKnowsWhatBelongsToIt() throws {
        func mark(_ id: String) -> String { "<sup typeof='mw:Extension/ref'><a href='./Own_page#\(id)'>[1]</a></sup>" }
        let article = try parse("""
            <section><table class="infobox"><tr><th>Label</th><td><a href="./Box">b</a>\(mark("box"))</td></tr></table>\
            <p>Lead <a href="./Own_page#A">down</a></p></section>\
            <section><h2 id="A">A</h2><p><a href="./One">1</a>\(mark("cite_note-1"))</p>\
            <section><h3 id="B">B</h3><ul><li><b><a href="./Two:_x#y">2</a></b> <a href="./One">1</a>\(mark("cite_note-2"))\
            \(mark("cite_note-1"))</li></ul><section><h4 id="C">C</h4></section></section></section>\
            <section><h2 id="D">D</h2><ol class="references"><li id="cite_note-1">First</li></ol></section>
            """)
        #expect(article.sections.map(\.title) == ["", "A", "B", "C", "D"])
        #expect((0..<5).map(article.sectionRange(at:)) == [0..<1, 1..<4, 2..<4, 3..<4, 4..<5])
        #expect((0..<5).map(article.parentSection(of:)) == [nil, nil, 1, 2, nil])
        #expect(article.sectionIndex(anchor: "C") == 3 && article.sectionIndex(anchor: "") == nil)
        #expect(article.linkedPages(in: 0..<1) == ["Box"])
        #expect(article.linkedPages(in: 1..<4) == ["One", "Two: x"])
        #expect(article.referenceIDs(in: 0..<1) == ["box"])
        #expect(article.referenceIDs(in: 1..<4) == ["cite_note-1", "cite_note-2"])
        // The second mark leads nowhere, so it has an identifier but no reference.
        #expect(article.references(in: 2..<3).map(\.content.plainText) == ["First"])
    }

    @Test func categoriesAreNamedOnceWithoutTheirSortingKey() throws {
        let article = try parse("""
            <section><p>Lead<link rel="mw:PageProp/Category" href="./Category:Towers_in_%C3%84gypten#Own%20page"/></p>\
            <link rel="mw:PageProp/Category" href="./Category:Why%3F"/>\
            <link rel="mw:PageProp/Category" href="./Category:Towers_in_Ägypten"/></section>
            """)
        #expect(article.categories == ["Category:Towers in Ägypten", "Category:Why?"])
        #expect(article.plainText == "Lead" && article.omitted.isEmpty)
    }

    @Test(arguments: [
        ("48.858222_N_2.2945_E_dim:250_type:building", 48.858222, 2.2945, "earth"),
        ("33_51_24_S_151_12_54_E_region:AU", -33.856667, 151.215, "earth"),
        ("22_54_S_43_12_W_", -22.9, -43.2, "earth"),
        ("43.31_S_11.36_W_globe:Moon_type:landmark", -43.31, -11.36, "moon"),
        ("18.65_N_226.2_E_globe:mars", 18.65, 226.2, "mars"),
        ("-3.5;-60.25_type:city", -3.5, -60.25, "earth"),
    ])
    func coordinatesAreReadFromTheirLink(_ params: String, latitude: Double, longitude: Double, globe: String) throws {
        let link = "https://geohack.toolforge.org/geohack.php?pagename=X&amp;params=\(params)&amp;title=Y"
        let article = try parse("<section><p><span id='coordinates'><a href='./Geo'>Coordinates</a>: <a href='\(link)'>x</a></span></p></section>")
        let found = try #require(article.coordinates)
        #expect(abs(found.latitude - latitude) < 0.000_001 && abs(found.longitude - longitude) < 0.000_001)
        #expect(found.globe == globe && article.omitted.isEmpty)
    }

    @Test(arguments: ["", "N_E", "91_N_2_E", "48_70_N_2_E", "nan;2", "48.8_N", "x_N_2_E", "1_2_3_4_N_2_E"])
    func unreadableCoordinatesAreCountedNotGuessed(_ params: String) throws {
        let article = try parse("<section><p><span id='coordinates'><a href='//geohack.toolforge.org/geohack.php?params=\(params)'>x</a></span></p></section>")
        #expect(article.coordinates == nil && article.omitted == ["coordinates": 1])
    }

    @Test func otherPlacesInTheTextAreNotTheArticle() throws {
        let article = try parse("<section><p><a href='https://geohack.toolforge.org/geohack.php?params=1_N_2_E'>x</a></p></section>")
        #expect(article.coordinates == nil && article.omitted.isEmpty)
    }

    @Test func onlyTheTitleOfACitationIsItalic() throws {
        #expect(try lead("<p><cite class='citation book cs1'>Doe: <i>Title</i>. 2001</cite> <cite style='font-style:italic'>Work</cite> <cite style='font-style: normal'>Site</cite></p>") == [.paragraph([
            .text("Doe: "), .emphasis([.text("Title")]), .text(". 2001 "), .emphasis([.text("Work")]), .text(" Site"),
        ])])
    }

    /// Several dots with links, as a map in the text has them.
    @Test func marksOnAPicture() throws {
        func image(_ name: String) -> String { "<span typeof='mw:File'><a href='./X'><img resource='./File:\(name)' src='//x.org/a' width='9' height='9'/></a></span>" }
        func dot(_ style: String, _ content: String) -> String { "<div style='\(style)'>\(content)</div>" }
        let map = """
            <div style="position: relative; width:240px">\(image("Map.png"))\
            \(dot("TOP: 25%;left:-5%", "<div>\(image("Dot.svg"))</div><div><a href='./Rome'>Rome</a></div>"))\
            \(dot("position:absolute;top:50%;left:50%", image("Dot.svg")))\(dot("top:1%;left:1%", ""))\
            \(dot("top:0;left:0", "Legend"))\(dot("top:9%;left:9%;display:none", "Hidden"))</div>
            """
        let blocks = try lead(map)
        #expect(blocks.count == 2 && blocks[1] == .paragraph([.text("Legend")]))
        guard case .media(let picture) = blocks[0] else { Issue.record("no picture"); return }
        #expect(picture.fileTitle == "File:Map.png")
        #expect(picture.marks.map(\.x) == [-0.05, 0.5] && picture.marks.map(\.y) == [0.25, 0.5])
        #expect(picture.marks.map(\.label) == [[.link(.page(title: "Rome", anchor: nil), [.text("Rome")])], []])
        #expect(picture.marks.allSatisfy { $0.symbols.map(\.fileTitle) == ["File:Dot.svg"] })
        #expect(blocks.plainText == "Rome\nLegend")
        #expect(try parse("<section>\(map)</section>").linkedPages(in: 0..<1) == ["Rome"])
        // A picture that merely stands in such a box stays as it is.
        #expect(try lead("<div style='position:relative'>\(image("Map.png"))<p>Text</p></div>").count == 2)
    }

    /// Built like the map of Berlin in English: the picture leads to a larger map and has a button on it.
    @Test func marksOnAPictureInsideALink() throws {
        func image(_ name: String) -> String { "<span typeof='mw:File'><span><img resource='./File:\(name)' src='//x.org/a'/></span></span>" }
        let article = try parse("""
            <section><div class="locmap"><div style="position:relative;width:250px">\
            <a class="mw-kartographer-maplink" href="./Special:Map/5/52/13/en">\(image("Map.svg"))\
            <div role="button" class="cdx-button" style="position:absolute;top:10px;left:10px">\(image("Icon.svg"))</div></a>\
            <div style="position:absolute;top:26%;left:80%">\(image("Dot.svg"))<div>Berlin</div></div>\
            <div style="position:absolute;right:0;bottom:0"><a href="./File:Map.svg">Map credit</a></div></div></div></section>
            """)
        let blocks = article.sections[0].blocks
        guard case .media(let picture) = blocks.first else { Issue.record("no picture"); return }
        #expect(picture.fileTitle == "File:Map.svg" && picture.marks.count == 1)
        #expect(picture.marks.first?.x == 0.8 && picture.marks.first?.y == 0.26)
        #expect(picture.marks.first?.label == [.text("Berlin")])
        #expect(blocks.count == 2 && blocks.last?.plainText == "Map credit")
        #expect(!blocks.media.contains { $0.fileTitle == "File:Icon.svg" } && article.omitted.isEmpty)
        #expect(try lead("<p><a role='button'>/dʒ/</a></p>").plainText == "/dʒ/")
    }

    /// Built like the kit in the infobox of FC Bayern in German.
    @Test func aKitIsOneDrawing() throws {
        func part(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ more: String, _ file: String) -> String {
            """
            <div style="position: absolute; left: \(x)\(x == 0 ? "" : "px"); top: \(y)px; width: \(width)px; height: \(height)px;\(more)">\
            <span typeof="mw:File"><span><img resource="./Datei:\(file)" src="//x.org/a" width="\(width)" height="\(height)"/></span></span></div>

            """
        }
        func kit(_ parts: String) -> String {
            """
            <div style="width: 100px; margin: 0 auto;">
            <div style="position: relative; left: 0; top: 0; width: 100px; height: 135px;">
            \(parts)</div></div>
            """
        }
        let red = " background: #FF0000; color:inherit;"
        let body = part(31, 0, 38, 59, red, "Kit_body.png"), socks = part(0, 95, 100, 40, " background-color:#FFF", "Kit_socks.svg")
        func cell(_ kit: String) -> String { "<section><table class='wikitable'><tr><td>\(kit)Home</td></tr></table></section>" }
        let article = try parse(cell(kit(body + part(31, 0, 38, 59, "", "Kit_body.svg") + socks)))
        guard case .table(let table) = article.sections[0].blocks.first, let blocks = table.cells.first?.blocks,
              case .drawing(let drawing) = blocks.first else { Issue.record("no drawing"); return }
        #expect(blocks.count == 2 && blocks.plainText == "Home")
        #expect(drawing.displayWidth == 100 && drawing.displayHeight == 135)
        #expect(drawing.parts.map(\.picture?.fileTitle) == ["Datei:Kit body.png", "Datei:Kit body.svg", "Datei:Kit socks.svg"])
        #expect(drawing.parts.map(\.color) == [RGBColor(red: 255, green: 0, blue: 0), nil, RGBColor(red: 255, green: 255, blue: 255)])
        let first = drawing.parts[0], last = drawing.parts[2]
        #expect(first.x == 0.31 && first.y == 0 && first.width == 0.38 && first.height == 59.0 / 135)
        #expect(last.x == 0 && last.y == 95.0 / 135 && last.width == 1)
        // The files are still found, and another color is a change.
        #expect(article.media.count == 3)
        let blue = try parse(cell(kit(body.replacing("#FF0000", with: "blue") + part(31, 0, 38, 59, "", "Kit_body.svg") + socks)))
        #expect(article.changes(to: blue).pairs.map(\.changes) == [Set([SectionChange.media])])
        // With text or a turned part it stays what it was.
        for other in [body + socks + "Text", body + socks.replacing("top:", with: "transform:rotate(9deg);top:"), body] {
            #expect(try lead(kit(other)).allSatisfy { if case .drawing = $0 { false } else { true } })
        }
    }

    /// The legend is built like the one of the parliament in the infobox of Berlin in German, revision 273158365.
    @Test func colorsWithAMeaning() throws {
        let red = RGBColor(red: 0xE3, green: 0, blue: 0x0F)
        #expect(try lead("""
            <ul><li><span style="border-left: 1.2em solid; border-left-color: #E3000F; margin-right: 0.4em" title="Farbe #E3000F">\
            <span typeof="mw:Entity">\u{FEFF}</span></span><a href="./SPD">SPD</a>: 21</li>\
            <li><span class="legend-color" style="background-color:#E3000F; color:white;">&nbsp;</span> Labour</li></ul>
            """) == [.list(ordered: false, items: [
                [.paragraph([.color(red), .link(.page(title: "SPD", anchor: nil), [.text("SPD")]), .text(": 21")])],
                [.paragraph([.color(red), .text(" Labour")])],
            ])])
        // Color behind words is only type.
        #expect(try lead("<p><span style='background:#E3000F'>Word</span></p>") == [.paragraph([.text("Word")])])
        let article = try parse("""
            <section><table><tr><td style="background:#E3000F;width:3px"></td><td>SPD</td></tr><tr><td bgcolor="#E3000F"></td>\
            <td style="background:transparent">SPD</td></tr></table></section>
            """)
        guard case .table(let table) = article.sections[0].blocks.first else { Issue.record("no table"); return }
        #expect(table.cells.map(\.color) == [red, nil, red, nil])
    }

    @Test func diagramsKeepWhatTheyAreDrawnFrom() throws {
        func timeline(_ data: String) -> String { "<div typeof='mw:Extension/timeline' data-mw='\(data)'><img src='//x.org/a.svg'/></div>" }
        func page(_ source: String) -> String { "<section><p>Text</p>\(timeline("{\"name\":\"timeline\",\"body\":{\"extsrc\":\"\\n\(source)\\n\"}}"))</section>" }
        let article = try parse(page("bar:1"))
        #expect(article.sections[0].blocks == [
            .paragraph([.text("Text")]), .diagram(Diagram(kind: "timeline", source: "bar:1", pictureURL: URL(string: "https://x.org/a.svg"))),
        ])
        #expect(article.omitted.isEmpty && article.plainText == "Text")
        #expect(article.changes(to: try parse(page("bar:2"))).pairs.map(\.changes) == [Set([SectionChange.media])])
        // Without its text, or where only a line fits, it is counted.
        #expect(try parse("<section>\(timeline("{}"))</section>").omitted == ["timeline": 1])
        #expect(try parse("<section><dl><dt><div>\(timeline("{\"body\":{\"extsrc\":\"a\"}}"))</div></dt></dl></section>").omitted == ["timeline": 1])
    }

    /// Built like the chart in the article on Apple in German, with fewer years.
    @Test func chartsKeepTheirNumbers() throws {
        func page(_ json: String) -> String {
            """
            <section><div class="dewiki-chart"><div class="dewiki-chart-info"><b>Umsatz</b></div><div class="dewiki-chart-content">\
            <wiki-chart lang="de" class="mw-chart" data-mw-chart='\(json)'><svg><style>a{}</style><text>2002</text></svg></wiki-chart></div></div></section>
            """
        }
        func json(_ series: String, _ x: String = #"{"type":"category","name":"Jahr","data":[2002,"2003"]}"#) -> String {
            ##"{"version":1,"spec":{"series":[\##(series)],"xAxis":\##(x),"yAxis":{"type":"value","name":""},"grid":{},"legend":{}},"theme":{"color":["#4b77d6","#eeb533"]},"xAxisType":"integer"}"##
        }
        let bars = json(#"{"type":"bar","name":"Umsatz","data":[5247,6207]},{"type":"line","name":"Gewinn","data":[-65.5,null]}"#)
        let article = try parse(page(bars))
        #expect(article.sections[0].blocks == [.paragraph([.strong([.text("Umsatz")])]), .chart(Chart(
            categories: ["2002", "2003"], series: [
                .init(name: "Umsatz", kind: "bar", values: [5247, 6207], color: RGBColor(red: 0x4B, green: 0x77, blue: 0xD6)),
                .init(name: "Gewinn", kind: "line", values: [-65.5, nil], color: RGBColor(red: 0xEE, green: 0xB5, blue: 0x33)),
            ], categoryAxis: "Jahr"))])
        #expect(article.omitted.isEmpty && article.plainText == "Umsatz")
        #expect(article.changes(to: try parse(page(bars.replacing("6207", with: "6208")))).pairs.map(\.changes) == [Set([SectionChange.media])])
        let pie = try #require(Chart(json: #"{"version":1,"spec":{"series":[{"type":"pie","data":[{"name":"A","value":1},{"name":"B","value":2}]}]}}"#))
        #expect(pie.categories == ["A", "B"] && pie.series.map(\.values) == [[1, 2]])
        // What is arranged in another way is counted, not guessed.
        for other in ["{}", json(""), json(#"{"type":"bar","data":[1]}"#), json(#"{"type":"line","data":[[1,2],[2,3]]}"#),
                      json(#"{"type":"bar","data":[1,2]}"#, #"{"type":"value"}"#), bars.replacing("\"version\":1", with: "\"version\":2")] {
            let article = try parse(page(other))
            #expect(article.sections[0].blocks.count == 1 && article.omitted == ["chart": 1])
        }
    }

    /// Built like the infoboxes of Einstein in English and of water in German.
    @Test func infoboxHeadingsInBoldAndLabelsBesideTwoRows() throws {
        let box = try #require(try parse("""
            <section><table class="infobox"><tr><th colspan="2">Title</th></tr>\
            <tr><td colspan="2"><b>Scientific career</b></td></tr><tr><th>Fields</th><td>Physics</td></tr>\
            <tr><td colspan="2">Not <b>all</b> bold</td></tr>\
            <tr><td colspan="2"><table><tr><td colspan="2"><b>GHS</b><table><tr><td><i>none</i></td></tr></table><p>&nbsp;</p></td></tr>\
            <tr><td rowspan="2">H and P</td><td>H: none</td></tr><tr><td>P: none</td></tr></table></td></tr>\
            <tr><td colspan="2"><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table></td></tr></table></section>
            """).infoboxes.first)
        func line(_ text: String) -> Block { .paragraph([.text(text)]) }
        // As in the article on the red fox in English.
        let fox = try #require(try parse("""
            <section><table class="infobox"><tr><th colspan="2">Red fox</th></tr><tr><th colspan="2">Binomial name</th></tr>\
            <tr><td colspan="2"><b><i>Vulpes vulpes</i></b></td></tr></table></section>
            """).infoboxes.first)
        #expect(fox.rows == [.heading([.text("Binomial name")]), .content([.paragraph([.strong([.emphasis([.text("Vulpes vulpes")])])])])])
        #expect(box.title.plainText == "Title" && box.gridRows == [1, 2, 3, 4, 4, 4, 5])
        #expect(box.rows.prefix(6) == [
            .heading([.text("Scientific career")]), .field(label: [.text("Fields")], value: [line("Physics")]),
            .content([.paragraph([.text("Not "), .strong([.text("all")]), .text(" bold")])]),
            .heading([.text("GHS")]), .content([.paragraph([.emphasis([.text("none")])])]),
            .field(label: [.text("H and P")], value: [line("H: none"), line("P: none")]),
        ])
        // A table with a row of headers holds data and stays one.
        guard case .content(let blocks) = box.rows.last, case .table = blocks.first else { Issue.record("no table"); return }
    }

    @Test func tablesThatOnlyArrangeAreTakenApart() throws {
        let inner = "<table class='wikitable'><tr><td>1</td></tr></table>"
        let blocks = try lead("<table><tr><td style='font-weight: bold'>Moons</td></tr><tr><td>\(inner)</td></tr></table>")
        #expect(blocks.count == 2 && blocks[0] == .paragraph([.strong([.text("Moons")])]))
        guard case .table(let table) = blocks.last else { Issue.record("no table"); return }
        #expect(table.cells.map(\.blocks.plainText) == ["1"])
        let picture = "<tr><td><span typeof='mw:File'><img resource='./File:A.jpg'/></span></td></tr><tr><td>Below</td></tr>"
        #expect(try lead("<table>\(picture)</table>") == [.media(Media(fileTitle: "File:A.jpg", kind: .other, caption: [.text("Below")]))])
        // Built like the map of power plants in the article on Berlin in German.
        let map = try lead("""
            <table class="float-right"><tr><td><div style="position:relative"><span typeof="mw:File"><img resource="./File:Map.svg"/></span>\
            <div style="position:absolute; top:14%; left:62%"><table style="position:absolute"><tr><td><small>Buch</small></td></tr></table></div></div></td></tr>\
            <tr><td><div>Power plants</div></td></tr></table>
            """)
        #expect(map.count == 1 && map.media.first?.marks.map(\.label) == [[.text("Buch")]] && map.media.first?.caption == [.text("Power plants")])
        // As around the moons in the article on Jupiter in English.
        let mixed = try lead("<table><tr><td>\(inner)</td></tr>\(picture)</table>")
        #expect(mixed.count == 2 && mixed.last == .media(Media(fileTitle: "File:A.jpg", kind: .other, caption: [.text("Below")])))
        for float in ["style='float:right; width:160px'", "align='right'", "class='float-right'"] {
            #expect(try lead("<table \(float)>\(picture)</table>").media.map(\.caption) == [[.text("Below")]])
            guard case .table = try lead("<table \(float)>\(picture)<tr><td>More</td></tr></table>").first else { Issue.record("taken apart: \(float)"); continue }
        }
        for kept in ["<caption>C</caption><tr><td>1</td></tr>", "<tr><th>H</th></tr><tr><td>1</td></tr>", "<tr><td>1</td><td>2</td></tr>"] {
            guard case .table = try lead("<table>\(kept)</table>").first else { Issue.record("taken apart: \(kept)"); continue }
        }
    }

    /// Built like the tree in the article on the red fox in English.
    @Test func treesAreLists() throws {
        func branch(_ name: String, _ leaf: String, below: String = "") -> String {
            "<tr><td class='clade-label'>\(name)</td><td rowspan='2' class='clade-leaf'>\(leaf)</td></tr><tr><td class='clade-slabel'>\(below)</td></tr>"
        }
        let inner = "<div><table class='clade'>\(branch("", "<p>Fennec</p>"))\(branch("", "<p>Red fox</p>", below: "2 Ma"))</table></div>"
        #expect(try lead("<table class='clade'><caption><b>Foxes</b></caption>\(branch("<i>Vulpes</i>", inner))</table>") == [
            .paragraph([.strong([.text("Foxes")])]),
            .list(ordered: false, items: [[
                .paragraph([.emphasis([.text("Vulpes")])]),
                .list(ordered: false, items: [[.paragraph([.text("Fennec")])], [.paragraph([.text("2 Ma")]), .paragraph([.text("Red fox")])]]),
            ]]),
        ])
    }

    /// Built like the map in the infobox of Berlin in English.
    @Test func mapsFromTheMapServer() throws {
        func page(_ revision: Int) -> String {
            let source = #"[\n{\"type\":\"ExternalData\",\"service\":\"geoshape\",\"ids\":\"Q64\"},\n{\"service\":\"geoline\",\"ids\":\"Q64, Q1055\"},{\"ids\":[\"Q2\",\"x\"]},{\"type\":\"Feature\"}]"#
            return """
            <section><p>Text</p><a class="mw-kartographer-map" typeof="mw:Extension/mapframe" data-mw='{"name":"mapframe","body":{"extsrc":"\(source)"}}'>\
            <img src="https://maps.wikimedia.org/img/osm-intl,a,a,a,250x200.png?lang=en&amp;revid=\(revision)" width="250" height="200"/></a>\
            <div class="infobox-caption">Interactive map</div></section>
            """
        }
        let article = try parse(page(1)), later = try parse(page(2))
        guard article.sections[0].blocks.count == 3, case .mapFrame(let map) = article.sections[0].blocks[1] else { Issue.record("no map"); return }
        #expect(map.pictureURL?.absoluteString == "https://maps.wikimedia.org/img/osm-intl,a,a,a,250x200.png?lang=en&revid=1")
        #expect(map.displayWidth == 250 && map.displayHeight == 200 && map.wikidataIDs == ["Q64", "Q1055", "Q2"] && map.source.hasPrefix("[\n{"))
        #expect(article.omitted.isEmpty && article.media.isEmpty && article.changes(to: later).isEmpty)
        #expect(MapFrame.wikidataIDs(in: #"{"ids":"Q5"}"#) == ["Q5"] && MapFrame.wikidataIDs(in: "no JSON").isEmpty)
    }

    /// Built like the notes below a table and the links below a chart in the article on Apple in German.
    @Test func notesOfATemplateAreKeptAndLinksToToolsAreNot() throws {
        let article = try parse("""
            <section><div class="fussnoten-inhalt references"><sup class="fussnoten-marke mw-cite-backlink">(GJ)</sup><span typeof="mw:Entity">&nbsp;</span>\
            <div class="reference-text">Years begin in autumn.</div></div>\
            <ul class="breadcrumb-nav-container"><li>Definition</li></ul><ol class="references"><li id="cite_note-1"><span class="mw-cite-backlink">↑</span> Book</li></ol></section>
            """)
        #expect(article.references.map(\.content) == [[.text("Book")]])
        #expect(article.sections[0].blocks == [.paragraph([.superscript([.text("(GJ)")]), .text("\u{A0}Years begin in autumn.")]), .references(["cite_note-1"])])
    }

    @Test func colorsAreReadAsNumbers() {
        #expect(RGBColor(css: "#BE3075") == RGBColor(red: 0xBE, green: 0x30, blue: 0x75) && RGBColor(css: "Navy") == RGBColor(red: 0, green: 0, blue: 128))
        for text in ["", "#", "#12", "#12345678", "#+12345", "#zzz", "transparent", "inherit", "var(--a,#fff)"] { #expect(RGBColor(css: text) == nil) }
    }

    /// Built like the infobox of Berlin in German, revision 273158365: flag and coat of arms on the left, a map on the right.
    @Test func infoboxKnowsWhatStandsBelowAPicture() throws {
        func image(_ name: String) -> String { "<figure typeof='mw:File'><a href='./X'><img resource='./File:\(name)' src='//x.org/a'/></a><figcaption>Tip</figcaption></figure>" }
        let article = try parse("""
            <section><table class="wikitable infobox"><tbody><tr><th colspan="2">Berlin</th></tr>\
            <tr><td>\(image("Flag.svg"))</td><td rowspan="4">\(image("Map.svg"))</td></tr>\
            <tr><td><a href="./Flag">Flag line</a></td></tr><tr style="display:none"><td>Hidden</td></tr>\
            <tr><td>\(image("Arms.svg"))</td></tr><tr><td>Arms line</td></tr><tr><th colspan="2">Basics</th></tr>\
            <tr><td colspan="2"><table><tr><td>Area:</td><td>1</td></tr><tr><td>People:</td><td>2</td></tr></table></td></tr>\
            </tbody></table></section>
            """)
        let box = try #require(article.infoboxes.first), grid = box.grid
        #expect(box.title.plainText == "Berlin" && grid.columnCount == 2)
        #expect(grid.cells.first?.blocks.plainText == "Berlin" && grid.cells.first?.columnSpan == 2)
        func cell(_ file: String) throws -> Table.Cell { try #require(grid.cells.first { $0.blocks.media.first?.fileTitle == file }) }
        let flag = try cell("File:Flag.svg"), map = try cell("File:Map.svg")
        #expect(flag.row == 1 && flag.column == 0)
        #expect(map.row == 1 && map.column == 1 && map.rowSpan == 4)
        let line = try #require(grid.cells.first { $0.row == 2 })
        #expect(line.column == 0 && line.columnSpan == 1)
        #expect(!grid.cells.contains { $0.blocks.plainText == "Hidden" })
        // Every entry knows its row, and the table inside a cell gives two from the same.
        #expect(box.gridRows == [1, 2, 4, 5, 6, 7, 7] && box.rows.count == 7)
        #expect(box.rows[1] == .content([.paragraph([.link(.page(title: "Flag", anchor: nil), [.text("Flag line")])])]))
        #expect(box.rows[5] == .field(label: [.text("Area")], value: [.paragraph([.text("1")])]))
    }

    @Test func spaceIsCollapsedAsInABrowser() throws {
        #expect(try lead("<p> One\n <b> two </b> three <br/> four\u{A0}five </p>") == [.paragraph([
            .text("One "), .strong([.text("two ")]), .text("three"), .lineBreak, .text("four\u{A0}five"),
        ])])
    }

    @Test func fillingWithoutAShapeIsGone() throws {
        #expect(try lead("<p>\u{FEFF}One\u{FEFF} two</p><p>\u{200B}</p><p><b> \u{200B}</b><br/>\u{FEFF}</p>") == [.paragraph([.text("One two")])])
        // Within words the place for a line break stays, as do characters that join letters or turn the direction.
        #expect(try lead("<p>Long\u{200B}word \u{200E}a\u{200C}b</p>") == [.paragraph([.text("Long\u{200B}word \u{200E}a\u{200C}b")])])
        #expect(try parse("<section><p>Long\u{200B}word</p></section>").locations(of: "\u{FEFF}Longword").count == 1)
    }

    @Test func linksKnowWhereTheyLead() throws {
        #expect(try lead("""
            <p><a href="./Caf%C3%A9_au_lait#Milk">1</a><a href="./Own_page#Here">2</a><a href="//example.org/a">3</a>\
            <a href="javascript:alert(1)">4</a><a href="./Missing?action=edit&amp;redlink=1">5</a></p>
            """) == [.paragraph([
                .link(.page(title: "Café au lait", anchor: "Milk"), [.text("1")]),
                .link(.anchor("Here"), [.text("2")]),
                .link(.external(URL(string: "https://example.org/a")!), [.text("3")]),
                .text("45"),
            ])])
    }

    @Test func hiddenPartsAndNavigationAreLeftOut() throws {
        #expect(try lead("""
            <p>Seen<span style="display: none">hidden</span><style>.a{}</style></p>\
            <div class="navbox">Navigation</div><table class="infobox"><tr><th>Label</th><td>Value</td></tr></table>
            """) == [.paragraph([.text("Seen")])])
    }

    @Test func mergedCellsMoveTheFollowing() throws {
        let blocks = try lead("""
            <table><tr><td rowspan="2">a</td><td colspan="2">b</td></tr><tr><td>c</td><td>d</td></tr>\
            <tr><td colspan="3"><table><tr><td>x</td></tr></table></td></tr></table>
            """)
        guard case .table(let table)? = blocks.first else { Issue.record("no table"); return }
        #expect(table.rowCount == 3 && table.columnCount == 3)
        #expect(table.cells.map { [$0.row, $0.column, $0.rowSpan, $0.columnSpan] }
            == [[0, 0, 2, 1], [0, 1, 1, 2], [1, 1, 1, 1], [1, 2, 1, 1], [2, 0, 1, 3]])
    }

    @Test func mergedCellsEndWithTheirPartOfTheTable() throws {
        let blocks = try lead("""
            <table><thead><tr><th rowspan="5">a</th></tr></thead><tbody><tr><td>b</td></tr></tbody></table>
            """)
        guard case .table(let table)? = blocks.first else { Issue.record("no table"); return }
        #expect(table.cells.map { [$0.row, $0.column, $0.rowSpan] } == [[0, 0, 1], [1, 0, 1]])
    }

    @Test func hugeSpansAreRefused() {
        let row = "<tr>" + String(repeating: "<td colspan='1000'>x</td>", count: 60) + "</tr>"
        #expect(throws: ArticleError.tooLarge) { try lead("<table>\(row)</table>") }
    }

    @Test func formulaWithoutSourceIsNamed() throws {
        let article = try parse("<section><p>x <math><mi>a</mi></math></p></section>")
        #expect(article.omitted == ["math": 1])
    }

    @Test func versionAndRevisionAreChecked() {
        #expect(throws: ArticleError.unsupportedHTMLVersion("3.0.0")) { try parse("<p>x</p>", version: "3.0.0") }
        #expect(throws: ArticleError.differentRevision) { try parse("<p>x</p>", revision: 3) }
    }

    @Test func tooManyOrTooDeepNodesAreRefused() {
        var limits = ArticleLimits()
        limits.maximumNodes = 50
        #expect(throws: ArticleError.tooLarge) { try parse(String(repeating: "<p>x</p>", count: 60), limits: limits) }
        #expect(throws: ArticleError.tooLarge) {
            try parse(String(repeating: "<div>", count: 300) + "x" + String(repeating: "</div>", count: 300))
        }
    }

    @Test func otherResponsesAreRefused() {
        #expect(throws: ArticleError.malformedResponse) { try ArticlePage(response: Data("<html>".utf8), wiki: source.wiki) }
    }

    @Test func pagesWithSeveralMeaningsAreMarked() throws {
        #expect(try parse("<section><ul><li>A</li></ul><meta property='mw:PageProp/disambiguation'/></section>").isDisambiguation)
        #expect(try !parse("<section><p>A</p></section>").isDisambiguation)
    }

    @Test func hostsAreCheckedStrictly() {
        #expect(Wiki(host: "DE.wikipedia.org")?.host == "de.wikipedia.org")
        for bad in ["", "localhost", "a.b/c", "user@a.b", "a.b:80", "a..b", "-a.b"] { #expect(Wiki(host: bad) == nil, "\(bad)") }
        #expect(Wiki.wikipedia("evil.example") == nil)
    }
}
