// SPDX-License-Identifier: Apache-2.0
import Foundation
import SwiftHTML

/// Reads the HTML that MediaWiki produces for its REST API (Parsoid), version 2.x.
///
/// The document stays inside one synchronous call, because its nodes are not `Sendable`.
struct ArticleParser {
    private let limits: ArticleLimits
    private let ownPage: String
    private var sections: [Section] = []
    private var infoboxes: [Infobox] = []
    private var references: [Reference] = []
    private var referenceIDs: Set<String> = []
    /// Those met since the current reference or run of blocks began.
    private var works: [CitedWork] = []
    private var listedWorks: [WorkUse] = []
    private var omitted: [String: Int] = [:]

    static func parse(html: String, source: ArticleSource, limits: ArticleLimits) throws(ArticleError) -> Article {
        do {
            let document = try HTMLDocument.parse(html)
            _ = try document.rootNode.walk(limits: HTMLTraversalLimits(
                maximumNodes: limits.maximumNodes, maximumDepth: limits.maximumDepth)) { _, _ in }
            try check(document, source: source)
            guard let body = document.body else { throw ArticleError.unreadableHTML }
            var parser = ArticleParser(limits: limits, ownPage: source.key)
            var article = try parser.article(body)
            article.isDisambiguation = try !document.select("meta[property=mw:PageProp/disambiguation]").isEmpty
            article.categories = try categories(document)
            if let link = try document.select("#coordinates a[href*=geohack]").first {
                article.coordinates = try link.attribute("href").flatMap(Coordinates.init(geoHack:))
                if article.coordinates == nil { article.omitted["coordinates", default: 0] += 1 }
            }
            return article
        } catch let error as ArticleError {
            throw error
        } catch is HTMLTableGridError {
            throw .tooLarge
        } catch let error as HTMLTraversalError {
            throw error == .nodeLimit || error == .depthLimit ? .tooLarge : .unreadableHTML
        } catch {
            throw .unreadableHTML
        }
    }

    private init(limits: ArticleLimits, ownPage: String) {
        self.limits = limits
        self.ownPage = ownPage
    }

    private static func check(_ document: HTMLDocument, source: ArticleSource) throws {
        let version = try document.select("meta[property=mw:htmlVersion]").first?.attribute("content")
        guard let version, version.hasPrefix("2.") else { throw ArticleError.unsupportedHTMLVersion(version) }
        if let about = try document.select("html").first?.attribute("about"), about.contains("/revision/"),
           !about.hasSuffix("/revision/\(source.revisionID)") {
            throw ArticleError.differentRevision
        }
    }

    private mutating func article(_ body: HTMLElement) throws -> Article {
        sections = [Section(anchor: "", level: 1, heading: [], blocks: [])]
        try read(sectionContent: body, into: 0)
        var uses: [MediaUse] = [], seen: Set<String> = []
        func add(_ found: [Media], _ section: Int) {
            for media in found where seen.insert(media.fileTitle).inserted {
                uses.append(MediaUse(media: media, section: section))
            }
        }
        for box in infoboxes {
            for row in box.rows {
                switch row {
                case .heading(let content): add(content.media, 0)
                case .field(let label, let value): add(label.media + value.media, 0)
                case .content(let blocks): add(blocks.media, 0)
                }
            }
        }
        for (index, section) in sections.enumerated() { add(section.heading.media + section.blocks.media, index) }
        return Article(isDisambiguation: false, sections: sections, infoboxes: infoboxes, references: references, works: listedWorks, media: uses,
                       categories: [], coordinates: nil, omitted: omitted)
    }

    /// Links in the page that show nothing. What follows `#` is only the key for sorting.
    private static func categories(_ document: HTMLDocument) throws -> [String] {
        var titles: [String] = [], seen: Set<String> = []
        for link in try document.select("link[rel=mw:PageProp/Category]") {
            guard let href = try link.attribute("href"), href.hasPrefix("./") else { continue }
            let path = String(href.dropFirst(2).prefix { $0 != "#" })
            let title = (path.removingPercentEncoding ?? path).replacing("_", with: " ")
            if !title.isEmpty, seen.insert(title).inserted { titles.append(title) }
        }
        return titles
    }

    // MARK: Sections

    private mutating func read(sectionContent element: HTMLElement, into index: Int) throws {
        var flow: [HTMLNode] = []
        for child in try children(element.node) {
            guard let inner = child.element, inner.tagName == "section" else { flow.append(child); continue }
            try add(flow, to: index)
            flow = []
            if let heading = try heading(of: inner) {
                let level = Int(heading.tagName.dropFirst()) ?? 2
                sections.append(Section(anchor: try heading.attribute("id") ?? "", level: level,
                                        heading: try inlines(children(heading.node)).tidy, blocks: []))
                try read(sectionContent: inner, into: sections.count - 1)
            } else {
                try read(sectionContent: inner, into: index)
            }
        }
        try add(flow, to: index)
    }

    private mutating func add(_ flow: [HTMLNode], to index: Int) throws {
        works = []
        sections[index].blocks += try blocks(flow)
        // An infobox is read twice, as rows and as a table.
        for work in works where !listedWorks.contains(where: { $0.work == work }) { listedWorks.append(WorkUse(work: work, section: index)) }
    }

    private func heading(of section: HTMLElement) throws -> HTMLElement? {
        for child in try children(section.node) {
            guard let element = child.element else { continue }
            if Self.headings.contains(element.tagName) { return element }
            if try classes(element).contains("mw-heading") {
                return try children(element.node).lazy.compactMap(\.element).first { Self.headings.contains($0.tagName) }
            }
        }
        return nil
    }

    // MARK: Blocks

    private mutating func blocks(_ nodes: [HTMLNode]) throws -> [Block] {
        var result: [Block] = [], line: [Inline] = []
        func flush() {
            let content = line.tidy
            line = []
            guard !content.isEmpty else { return }
            // A picture on a line of its own is a block.
            if content.allSatisfy({ if case .media = $0 { true } else { false } }) {
                result += content.media.map(Block.media)
            } else {
                result.append(.paragraph(content))
            }
        }
        for node in nodes {
            if let element = node.element, element.tagName == "wiki-chart",
               let chart = try element.attribute("data-mw-chart").flatMap(Chart.init(json:)) {
                flush()
                result.append(.chart(chart))
                continue
            }
            if let element = node.element, let map = try mapFrame(element) {
                flush()
                result.append(.mapFrame(map))
                continue
            }
            guard let element = node.element, try isBlock(element) else {
                line += try inlines([node])
                continue
            }
            if let diagram = try diagram(element) {
                flush()
                result.append(.diagram(diagram))
                continue
            }
            if try isSkipped(element) { continue }
            // The text of a note goes on in the line of its sign.
            if !line.isEmpty, try classes(element).contains("reference-text") {
                var text = try blocks(children(element.node))
                if case .paragraph(let first)? = text.first {
                    line += first
                    text.removeFirst()
                }
                flush()
                result += text
                continue
            }
            flush()
            result += try block(element)
        }
        flush()
        return result
    }

    private mutating func block(_ element: HTMLElement) throws -> [Block] {
        let classes = try classes(element), tag = element.tagName
        if try isInfobox(element, classes) {
            if let table = tag == "table" ? element : try element.select("table").first {
                infoboxes.append(try infobox(table))
                return []
            }
        }
        if classes.contains("mw-references-wrap") || tag == "ol" && classes.contains("references") { return try referenceList(element) }
        if !classes.isDisjoint(with: Self.notes) {
            let content = try inlines(children(element.node)).tidy
            return content.isEmpty ? [] : [.note(content)]
        }
        if tag == "ul", classes.contains("gallery") { return try gallery(element) }
        switch tag {
        case "figure":
            return try media(element).map { [.media($0)] } ?? []
        case "ul", "ol":
            var items: [[Block]] = []
            for child in try children(element.node) {
                guard let item = child.element, !(try isSkipped(item)) else { continue }
                let content = try blocks(item.tagName == "li" ? children(item.node) : [child])
                if !content.isEmpty { items.append(content) }
            }
            return items.isEmpty ? [] : [.list(ordered: tag == "ol", items: items)]
        case "dl":
            return try descriptions(element)
        case "table":
            if classes.contains("clade") { return try tree(element) }
            if let content = try stack(element) { return content }
            return try table(element).map { [.table($0)] } ?? []
        case "blockquote":
            return try quote(element)
        case "pre":
            return [.preformatted(try rawText(element.node))]
        case "hr":
            return []
        case _ where Self.headings.contains(tag):
            // The heading of a section is already in the section. Others are lines in bold.
            if element.parent?.tagName == "section" { return [] }
            let content = try inlines(children(element.node)).tidy
            return content.isEmpty ? [] : [.paragraph([.strong(content)])]
        default:
            if let map = try markedPicture(element) { return map }
            if let drawing = try drawing(element) { return [.drawing(drawing)] }
            if classes.contains("mw-heading"), element.parent?.tagName == "section" { return [] }
            return classes.contains("Vorlage_Zitat") ? try quote(element) : try blocks(children(element.node))
        }
    }

    private mutating func quote(_ element: HTMLElement) throws -> [Block] {
        let content = try blocks(children(element.node))
        if content.count == 1, case .quote = content[0] { return content }
        return content.isEmpty ? [] : [.quote(content)]
    }

    private mutating func descriptions(_ element: HTMLElement) throws -> [Block] {
        var entries: [Description] = []
        for child in try children(element.node) {
            guard let item = child.element, !(try isSkipped(item)) else { continue }
            if item.tagName == "dt" {
                entries.append(Description(term: try inlines(children(item.node)).tidy, details: []))
            } else {
                let content = try blocks(children(item.node))
                guard !content.isEmpty else { continue }
                if entries.isEmpty { entries.append(Description(term: [], details: [])) }
                entries[entries.count - 1].details.append(content)
            }
        }
        return entries.isEmpty ? [] : [.descriptions(entries)]
    }

    private mutating func gallery(_ element: HTMLElement) throws -> [Block] {
        var items: [Media] = []
        for box in try children(element.node).compactMap(\.element) {
            // The media sits in one part of the box, its caption in another.
            guard let holder = try box.select("[typeof*=mw:File]").first, var item = try media(holder) else { continue }
            if let text = try box.select(".gallerytext").first {
                item.caption = try inlines(children(text.node)).tidy
            }
            items.append(item)
        }
        return items.isEmpty ? [] : [.gallery(items)]
    }

    private mutating func referenceList(_ element: HTMLElement) throws -> [Block] {
        var ids: [String] = []
        for item in try element.select("li[id^=cite_note]") {
            guard let id = try item.attribute("id"), referenceIDs.insert(id).inserted else { continue }
            let text = try item.select(".mw-reference-text").first ?? item
            let outside = works
            works = []
            let content = try inlines(children(text.node)).tidy
            references.append(Reference(id: id, label: try item.attribute("data-mw-footnote-number") ?? "", content: content, works: works))
            works = outside
            ids.append(id)
        }
        return ids.isEmpty ? [] : [.references(ids)]
    }

    // MARK: Tables

    private mutating func table(_ element: HTMLElement) throws -> Table? {
        let grid = try element.tableGrid(maximumSlots: limits.maximumTableCells)
        var cells: [Table.Cell] = []
        for cell in grid.cells {
            cells.append(Table.Cell(row: cell.row, column: cell.column, rowSpan: cell.rowSpan, columnSpan: cell.columnSpan,
                                    isHeader: cell.isHeader, blocks: try blocks(children(cell.element.node)), color: try color(cell.element)))
        }
        guard cells.contains(where: { !$0.blocks.isEmpty }) else { return nil }
        let title = try grid.caption.map { try inlines(children($0.node)).tidy } ?? []
        return Table(caption: title, rowCount: grid.rowCount, columnCount: grid.columnCount, cells: cells)
    }

    private mutating func infobox(_ element: HTMLElement) throws -> Infobox {
        let grid = try element.tableGrid(maximumSlots: limits.maximumTableCells)
        let caption = try grid.caption.map { try inlines(children($0.node)).tidy } ?? []
        var box = Infobox(title: caption, rows: [], grid: Table(
            caption: caption, rowCount: grid.rowCount, columnCount: grid.columnCount, cells: []))
        var cells: [(cell: Table.Cell, isBold: Bool)] = []
        for cell in grid.cells {
            if try cell.element.parent.map({ try isSkipped($0) }) ?? false { continue }
            if try isSkipped(cell.element) { continue }
            cells.append((Table.Cell(row: cell.row, column: cell.column, rowSpan: cell.rowSpan, columnSpan: cell.columnSpan,
                                     isHeader: cell.isHeader, blocks: try blocks(children(cell.element.node)), color: try color(cell.element)),
                          try styles(cell.element)["font-weight"] == "bold"))
        }
        box.grid.cells = cells.map(\.cell)
        for (row, cells) in Dictionary(grouping: cells, by: \.cell.row).sorted(by: { $0.key < $1.key }) {
            let content = cells[0].cell.blocks
            if cells.count == 1 {
                guard !content.isEmpty else { continue }
                if cells[0].cell.isHeader || cells[0].isBold, content.media.isEmpty {
                    let line = content.asLine
                    if box.title.isEmpty, box.rows.isEmpty { box.title = line } else { box.rows.append(.heading(line)) }
                } else {
                    var rows = Self.rows(in: content, after: box.rows.last)
                    if box.title.isEmpty, box.rows.isEmpty, case .heading(let line)? = rows.first {
                        box.title = line
                        rows.removeFirst()
                    }
                    box.rows += rows
                }
            } else {
                var label = content.asLine
                label.dropTrailingColon()
                let value = cells.dropFirst().flatMap(\.cell.blocks)
                if label.isEmpty, value.isEmpty { continue }
                box.rows.append(label.isEmpty ? .content(value) : .field(label: label, value: value))
            }
            while box.gridRows.count < box.rows.count { box.gridRows.append(row) }
        }
        return box
    }

    /// What one cell over the whole width holds. Some infoboxes set a heading only in bold and keep a group of fields
    /// in a table of its own. A bold line right below a heading is what the heading is about, such as the name of a species.
    private static func rows(in blocks: [Block], after last: Infobox.Row?) -> [Infobox.Row] {
        var rows: [Infobox.Row] = [], others = blocks[...], content: [Block] = []
        let isBelowHeading = if case .heading? = last { true } else { false }
        if !isBelowHeading, let first = blocks.first, let heading = boldLine(first) {
            rows.append(.heading(heading))
            others = others.dropFirst()
        }
        for block in others {
            guard case .table(let table) = block, let fields = fields(table) else { content.append(block); continue }
            if !content.isEmpty { rows.append(.content(content)) }
            content = []
            rows += fields
        }
        return content.isEmpty ? rows : rows + [.content(content)]
    }

    /// Nil if the table has a row of headers or a form of its own, and so holds data.
    private static func fields(_ table: Table) -> [Infobox.Row]? {
        guard table.columnCount == 2, table.caption.isEmpty, !table.cells.contains(where: { $0.isHeader && $0.column > 0 }) else { return nil }
        var rows: [Infobox.Row] = [], covered = 0
        let cells = Dictionary(grouping: table.cells, by: \.row)
        for row in 0..<table.rowCount where row >= covered {
            guard let first = cells[row]?.first else { continue }
            // A label can stand beside several rows.
            covered = first.column == 0 && first.columnSpan == 1 ? row + max(first.rowSpan, 1) : row + 1
            let value = (row..<covered).flatMap { cells[$0] ?? [] }.filter { $0.column > 0 }.flatMap(\.blocks)
            if first.column > 0 {
                if !value.isEmpty { rows.append(.content(value)) }
            } else if value.isEmpty {
                if first.isHeader { rows.append(.heading(first.blocks.asLine)) } else { rows += Self.rows(in: first.blocks, after: rows.last) }
            } else {
                var label = first.blocks.asLine
                label.dropTrailingColon()
                rows.append(label.isEmpty ? .content(value) : .field(label: label, value: value))
            }
        }
        return rows.isEmpty ? nil : rows
    }

    /// The words of a line that is bold from end to end. Marks of references don't count.
    private static func boldLine(_ block: Block) -> [Inline]? {
        guard case .paragraph(let line) = block else { return nil }
        func isMark(_ item: Inline) -> Bool { if case .reference = item { true } else { false } }
        let words = line.filter { !isMark($0) }.tidy
        guard words.count == 1, case .strong(var heading) = words[0], heading.media.isEmpty else { return nil }
        heading.dropTrailingColon()
        return heading.isEmpty ? nil : heading + line.filter(isMark)
    }

    /// The content of a table with a single column, which only puts things below each other. Nil if it holds data
    /// or floats beside the text, as its parts would then mix with that text. A picture alone may float.
    private mutating func stack(_ element: HTMLElement) throws -> [Block]? {
        guard !(try classes(element).contains("wikitable")) else { return nil }
        let grid = try element.tableGrid(maximumSlots: limits.maximumTableCells)
        guard grid.columnCount == 1, grid.caption == nil, !grid.cells.contains(where: \.isHeader) else { return nil }
        let isFloating = try isFloating(element)
        // Reading may be in vain then, so not for tables inside of tables. Names of dots on a map are tables too, but lie on it.
        if isFloating {
            for inner in try grid.cells.flatMap({ try $0.element.select("table") }) {
                guard try styles(inner)["position"] == "absolute", !(try self.isFloating(inner)) else { return nil }
            }
        }
        let before = self
        var parts: [[Block]] = []
        for cell in grid.cells {
            if try cell.element.parent.map({ try isSkipped($0) }) ?? false { continue }
            if try isSkipped(cell.element) { continue }
            var content = try blocks(children(cell.element.node))
            if content.isEmpty { continue }
            if content.count == 1, case .paragraph(let line) = content[0], Self.boldLine(content[0]) == nil {
                if try styles(cell.element)["font-weight"] == "bold" {
                    content = [.paragraph([.strong(line)])]
                } else if let last = parts.last, last.count == 1, case .media(var picture) = last[0], picture.caption.isEmpty {
                    // A picture with a line below it, as authors build a frame by hand.
                    picture.caption = line
                    parts[parts.count - 1] = [.media(picture)]
                    continue
                }
            }
            parts.append(content)
        }
        let result = parts.flatMap(\.self)
        if isFloating {
            guard result.count == 1, case .media = result[0] else { self = before; return nil }
        }
        return result
    }

    private func isFloating(_ element: HTMLElement) throws -> Bool {
        if let float = try styles(element)["float"], float != "none" { return true }
        if try ["left", "right"].contains(element.attribute("align")?.lowercased()) { return true }
        return !(try classes(element).isDisjoint(with: ["float-left", "float-right", "floatleft", "floatright", "tleft", "tright"]))
    }

    /// A tree of species, drawn with one table inside another. Each branch is an item with its name first, if it has one.
    private mutating func tree(_ element: HTMLElement) throws -> [Block] {
        let grid = try element.tableGrid(maximumSlots: limits.maximumTableCells)
        var items: [[Block]] = []
        for leaf in grid.cells where try classes(leaf.element).contains("clade-leaf") {
            var item: [Block] = []
            // The name stands above the line to the branch or below it.
            for name in grid.cells where name.column < leaf.column && leaf.row..<leaf.row + leaf.rowSpan ~= name.row {
                item += try blocks(children(name.element.node))
            }
            item += try blocks(children(leaf.element.node))
            if !item.isEmpty { items.append(item) }
        }
        guard !items.isEmpty else { return [] }
        let title = try grid.caption.map { try inlines(children($0.node)).tidy } ?? []
        return (title.isEmpty ? [] : [.paragraph(title)]) + [.list(ordered: false, items: items)]
    }

    // MARK: Lines

    private mutating func inlines(_ nodes: [HTMLNode]) throws -> [Inline] {
        var result: [Inline] = []
        for node in nodes {
            if let text = node.wholeText { result.append(.text(text)); continue }
            guard let element = node.element, !(try isSkipped(element)) else { continue }
            result += try inline(element)
        }
        return result
    }

    private mutating func inline(_ element: HTMLElement) throws -> [Inline] {
        let types = try tokens(element, "typeof")
        if types.contains("mw:Extension/ref") { return try referenceMark(element) }
        if types.contains(where: { $0.hasPrefix("mw:File") }) { return try media(element).map { [.media($0)] } ?? [] }
        func content() throws -> [Inline] { try inlines(children(element.node)) }
        switch element.tagName {
        case "br": return [.lineBreak]
        case "b", "strong": return [.strong(try content())]
        // Wikipedia in English sets a whole reference in this and shows it upright, with the title marked on its own.
        // Wikipedia in German sets only the title in it.
        case "cite" where try classes(element).contains("citation")
            || (element.attribute("style") ?? "").replacing(" ", with: "").contains("font-style:normal"): return try content()
        case "i", "em", "cite", "dfn", "var": return [.emphasis(try content())]
        case "s", "del", "strike": return [.strikethrough(try content())]
        case "sub": return [.subscript(try content())]
        case "sup": return [.superscript(try content())]
        case "code", "tt", "kbd", "samp": return [.code(try rawText(element.node))]
        case "q": return [.text("“")] + (try content()) + [.text("”")]
        case "math": return try formula(element)
        case "a":
            let content = try content()
            guard let target = try target(element), !content.isEmpty else { return content }
            return [.link(target, content)]
        case "span" where try isColorField(element):
            return try color(element).map { [.color($0)] } ?? []
        case "img", "video", "audio":
            return try media(element).map { [.media($0)] } ?? []
        case _ where try isBlock(element):
            // A block where only a line fits, such as a list in a caption.
            let content = try blocks([element.node])
            for block in content {
                if case .diagram(let diagram) = block { omit(diagram.kind) }
                if case .chart = block { omit("chart") }
                if case .mapFrame = block { omit("mapframe") }
            }
            return [.lineBreak] + content.asLine + [.lineBreak]
        default:
            return try content()
        }
    }

    private func referenceMark(_ element: HTMLElement) throws -> [Inline] {
        guard let link = try element.select("a").first, let href = try link.attribute("href"),
              let hash = href.firstIndex(of: "#") else { return [] }
        let id = String(href[href.index(after: hash)...])
        return [.reference(id: id.removingPercentEncoding ?? id, mark: try link.text())]
    }

    /// What the authors wrote for a program of the wiki.
    private struct ExtensionData: Decodable {
        struct Body: Decodable { let extsrc: String? }
        let name: String?, body: Body?
    }

    private func extensionData(_ element: HTMLElement) throws -> ExtensionData? {
        try element.attribute("data-mw").flatMap { try? JSONDecoder().decode(ExtensionData.self, from: Data($0.utf8)) }
    }

    /// Nil if the element is something else or doesn't say what it is drawn from. Then it is counted as left out.
    private func diagram(_ element: HTMLElement) throws -> Diagram? {
        let types = try tokens(element, "typeof")
        guard let kind = ["timeline", "graph"].first(where: { types.contains("mw:Extension/" + $0) }),
              let source = try extensionData(element)?.body?.extsrc?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty
        else { return nil }
        return Diagram(kind: kind, source: source, pictureURL: try element.select("img").first?.attribute("src").flatMap(Self.pictureURL))
    }

    private func mapFrame(_ element: HTMLElement) throws -> MapFrame? {
        guard try tokens(element, "typeof").contains("mw:Extension/mapframe") else { return nil }
        let source = try extensionData(element)?.body?.extsrc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let picture = try element.select("img").first
        // The address carries what to draw behind its question mark.
        let url = try picture?.attribute("src").flatMap { URL(string: $0.hasPrefix("//") ? "https:" + $0 : $0) }.flatMap { $0.scheme == "https" ? $0 : nil }
        guard url != nil || !source.isEmpty else { return nil }
        return MapFrame(pictureURL: url, displayWidth: try picture?.attribute("width").flatMap(Int.init),
                        displayHeight: try picture?.attribute("height").flatMap(Int.init),
                        wikidataIDs: MapFrame.wikidataIDs(in: source), source: source)
    }

    private mutating func formula(_ element: HTMLElement) throws -> [Inline] {
        guard let value = try extensionData(element), let source = value.body?.extsrc else { omit("math"); return [] }
        let isDisplay = try element.attribute("display") == "block" || classes(element).contains("mwe-math-element-block")
        return [.formula(Formula(source: source.trimmingCharacters(in: .whitespacesAndNewlines),
                                 notation: value.name == "chem" || value.name == "ce" ? .chemistry : .math,
                                 isDisplay: isDisplay))]
    }

    private func target(_ link: HTMLElement) throws -> LinkTarget? {
        guard let href = try link.attribute("href"), !href.isEmpty else { return nil }
        if href.hasPrefix("./") || href.hasPrefix("#") {
            let parts = href.drop { $0 == "." || $0 == "/" }.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ text: Substring) -> String { text.removingPercentEncoding ?? String(text) }
            let anchor = parts.count > 1 && !parts[1].isEmpty ? decode(parts[1]) : nil
            // A query leads to an editor or another tool of the wiki, not to a page to read.
            let page = decode(parts[0])
            if parts[0].contains("?") { return nil }
            if page.isEmpty || page == ownPage { return anchor.map(LinkTarget.anchor) }
            return .page(title: page.replacing("_", with: " "), anchor: anchor)
        }
        let absolute = href.hasPrefix("//") ? "https:" + href : href
        guard let url = URL(string: absolute), let scheme = url.scheme?.lowercased(),
              ["https", "http", "mailto"].contains(scheme) else { return nil }
        return .external(url)
    }

    // MARK: Media

    private mutating func media(_ element: HTMLElement) throws -> Media? {
        let tags = ["img", "video", "audio"]
        let file = tags.contains(element.tagName) ? element : try element.select("img, video, audio").first
        guard let file, let resource = try file.attribute("resource"), resource.hasPrefix("./") else {
            omit("media")
            return nil
        }
        let title = String(resource.dropFirst(2).prefix { $0 != "?" && $0 != "#" })
        let isMovie = file.tagName != "img"
        func number(_ name: String) throws -> Int? { try file.attribute(name).flatMap(Int.init) }
        let kind: Media.Kind = switch (file.tagName, try file.attribute("data-file-type")) {
        case ("video", _): .video
        case ("audio", _): .audio
        case (_, "bitmap"): .bitmap
        case (_, "drawing"): .drawing
        case (_, "video"): .video
        case (_, "audio"): .audio
        default: .other
        }
        // Without a frame the caption is only a tooltip, which often repeats the file name.
        let isFramed = try tokens(element, "typeof").contains { $0 == "mw:File/Thumb" || $0 == "mw:File/Frame" }
        var caption: [Inline] = []
        if isFramed, let text = try element.select("figcaption").first { caption = try inlines(children(text.node)).tidy }
        return Media(
            fileTitle: (title.removingPercentEncoding ?? title).replacing("_", with: " "), kind: kind,
            previewURL: try file.attribute(isMovie ? "poster" : "src").flatMap(Self.pictureURL),
            originalWidth: try number("data-file-width"), originalHeight: try number("data-file-height"),
            displayWidth: try number("width"), displayHeight: try number("height"),
            alternativeText: try file.attribute("alt") ?? "", caption: caption)
    }

    /// A box with a picture and things laid over it at a share of its size, such as a map with dots.
    /// Nil if the element is something else.
    private mutating func markedPicture(_ element: HTMLElement) throws -> [Block]? {
        guard try styles(element)["position"] == "relative" else { return nil }
        let parts = try children(element.node).compactMap(\.element)
        func share(_ value: String?) -> Double? {
            guard let value, value.hasSuffix("%") else { return nil }
            return Double(value.dropLast()).flatMap { $0.isFinite ? $0 / 100 : nil }
        }
        func position(_ styles: [String: String]) -> MediaMark? {
            guard let x = share(styles["left"]), let y = share(styles["top"]) else { return nil }
            return MediaMark(x: x, y: y, width: max(share(styles["width"]) ?? share(styles["right"]).map { 1 - x - $0 } ?? 0, 0),
                             height: max(share(styles["height"]) ?? share(styles["bottom"]).map { 1 - y - $0 } ?? 0, 0))
        }
        // The picture comes first and what lies on it later. Look before reading, as reading counts what is left out.
        guard let base = parts.first, try position(styles(base)) == nil, try !base.select("img").isEmpty,
              try parts.dropFirst().contains(where: { try position(styles($0)) != nil }) else { return nil }
        let before = omitted
        let content = try blocks([base.node])
        guard content.count == 1, var picture = Self.onlyPicture(content[0]) else { omitted = before; return nil }

        var others: [HTMLNode] = []
        for part in parts.dropFirst() where !(try isSkipped(part)) {
            guard var mark = try position(styles(part)) else { others.append(part.node); continue }
            let content = try blocks(children(part.node))
            mark.symbols = content.media
            mark.label = content.withoutTables.asLine.withoutMedia.tidy
            if mark.label.isEmpty, let title = try part.attribute("title") ?? part.select("[title]").first?.attribute("title") {
                mark.label = [Inline.text(title)].tidy
            }
            if mark.label.isEmpty, mark.symbols.isEmpty, mark.width == 0 || mark.height == 0 { continue }
            picture.marks.append(mark)
        }
        return [.media(picture)] + (try blocks(others))
    }

    /// A box of a known size in which every part has its place in pixels, such as a football kit.
    /// Nil if the element is something else, also if a part holds text or is turned.
    private mutating func drawing(_ element: HTMLElement) throws -> Drawing? {
        func pixels(_ value: String?) -> Double? {
            guard let value else { return nil }
            return Double(value.hasSuffix("px") ? value.dropLast(2) : value == "0" ? "0" : "").flatMap { $0.isFinite ? $0 : nil }
        }
        let box = try styles(element)
        guard box["position"] == "relative", let width = pixels(box["width"]), let height = pixels(box["height"]),
              width > 0, height > 0, try !element.select("img").isEmpty else { return nil }
        let before = omitted
        var drawing = Drawing(displayWidth: width, displayHeight: height, parts: [])
        for child in try children(element.node) {
            if let text = child.wholeText, !text.allSatisfy(\.isWhitespace) { omitted = before; return nil }
            guard let part = child.element, !(try isSkipped(part)) else { continue }
            let style = try styles(part), content = try blocks(children(part.node))
            guard style["position"] == "absolute", style["transform"] == nil, style["z-index"] == nil,
                  let x = pixels(style["left"]), let y = pixels(style["top"]),
                  let partWidth = pixels(style["width"]), let partHeight = pixels(style["height"]), partWidth > 0, partHeight > 0
            else { omitted = before; return nil }
            let picture = content.first.flatMap(Self.onlyPicture)
            guard content.count == (picture == nil ? 0 : 1) else { omitted = before; return nil }
            let color = try color(part)
            if picture == nil, color == nil { continue }
            drawing.parts.append(.init(x: x / width, y: y / height, width: partWidth / width, height: partHeight / height,
                                       color: color, picture: picture))
        }
        guard drawing.parts.count > 1 else { omitted = before; return nil }
        return drawing
    }

    /// The picture that a block consists of, also inside a link, as maps of the English Wikipedia lead to a larger map.
    private static func onlyPicture(_ block: Block) -> Media? {
        switch block {
        case .media(let picture): return picture
        case .paragraph(var line):
            while line.count == 1, case .link(_, let content) = line[0] { line = content.tidy }
            guard line.count == 1, case .media(let picture) = line[0] else { return nil }
            return picture
        default: return nil
        }
    }

    /// The background of an element, or else its left border, which some legends use as a field of color.
    private func color(_ element: HTMLElement) throws -> RGBColor? {
        let styles = try styles(element)
        if let color = styles["background-color"] ?? styles["background"] { return RGBColor(css: color) }
        if element.tagName == "span" { return styles["border-left-color"].flatMap(RGBColor.init(css:)) }
        return try element.attribute("bgcolor").flatMap(RGBColor.init(css:))
    }

    /// A colored part of a line with nothing to read in it but space.
    private func isColorField(_ element: HTMLElement) throws -> Bool {
        guard try color(element) != nil, try styles(element)["position"] != "absolute",
              try element.select("img, video, audio, math").isEmpty else { return false }
        return try rawText(element.node).unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0 == "\u{FEFF}" || $0 == "\u{200B}" }
    }

    private func styles(_ element: HTMLElement) throws -> [String: String] {
        var styles: [String: String] = [:]
        for item in (try element.attribute("style") ?? "").split(separator: ";") {
            let parts = item.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if parts.count == 2 { styles[parts[0]] = parts[1] }
        }
        return styles
    }

    /// The address without the counters that the wiki adds to it.
    private static func pictureURL(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text.hasPrefix("//") ? "https:" + text : text),
              parts.scheme == "https" else { return nil }
        parts.query = nil
        return parts.url
    }

    // MARK: What a node is

    private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    private static let notes: Set<String> = ["hatnote", "hauptartikel", "sieheauch"]
    private static let blockTags: Set<String> = headings.union([
        "p", "div", "ul", "ol", "dl", "table", "figure", "blockquote", "pre", "hr", "center", "section", "article",
        "aside", "header", "footer", "nav", "details", "summary", "address",
    ])
    /// Carry nothing to read.
    private static let silentTags: Set<String> = ["style", "script", "noscript", "template", "link", "meta", "wbr", "col", "colgroup"]
    /// Would carry something, but have no form here.
    private static let unsupportedTags: Set<String> = ["svg", "iframe", "object", "embed", "canvas", "map", "form", "input", "button", "select", "textarea"]
    /// Pictures that a program of the wiki draws from data.
    private static let unsupportedExtensions: Set<String> = ["timeline", "graph", "chart", "score", "mapframe", "hiero", "inputbox"]
    private static let skippedClasses: Set<String> = [
        "mw-editsection", "mw-empty-elt", "navbox", "navbox-styles", "navileiste", "NavFrame",
        "metadata", "noprint", "breadcrumb-nav-container", "shortdescription", "sisterproject", "sistersitebox", "portal-bar", "authority-control",
        "normdaten-typ-p", "normdaten-typ-s", "normdaten-typ-k", "normdaten-typ-g", "normdaten-typ-u",
    ]

    private func isBlock(_ element: HTMLElement) throws -> Bool { Self.blockTags.contains(element.tagName) }

    private func isInfobox(_ element: HTMLElement, _ classes: Set<String>) throws -> Bool {
        guard element.tagName == "table" || element.tagName == "div" else { return false }
        return classes.contains { $0.lowercased() == "infobox" }
    }

    private mutating func isSkipped(_ element: HTMLElement) throws -> Bool {
        if Self.silentTags.contains(element.tagName) { return true }
        if element.tagName == "wiki-chart" { omit("chart"); return true }
        if Self.unsupportedTags.contains(element.tagName) { omit(element.tagName); return true }
        // A button that lies on a picture, such as the one of a map. Others can hold text, such as how a name is spoken.
        if try element.attribute("role") == "button", try styles(element)["position"] == "absolute" { return true }
        let classes = try classes(element)
        if !classes.isDisjoint(with: Self.skippedClasses) { return true }
        // Nothing to see for a reader, and often hidden. The fields of the citation next to it are in the title.
        if classes.contains("Z3988"), let work = try element.attribute("title").flatMap(CitedWork.init(contextObject:)), !works.contains(work) {
            works.append(work)
        }
        // The way back from a reference. Elsewhere the class marks the sign in front of a note.
        if classes.contains("mw-cite-backlink"), element.parent?.tagName == "li" { return true }
        for type in try tokens(element, "typeof") where type.hasPrefix("mw:Extension/") {
            let name = String(type.dropFirst("mw:Extension/".count))
            if Self.unsupportedExtensions.contains(name) { omit(name); return true }
        }
        guard let style = try element.attribute("style") else { return false }
        return style.replacing(" ", with: "").lowercased().contains("display:none")
    }

    private mutating func omit(_ name: String) { omitted[name, default: 0] += 1 }

    private func classes(_ element: HTMLElement) throws -> Set<String> { try tokens(element, "class") }

    private func tokens(_ element: HTMLElement, _ name: String) throws -> Set<String> {
        guard let value = try element.attribute(name) else { return [] }
        return Set(value.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private func children(_ node: HTMLNode) throws -> [HTMLNode] {
        try node.children(maximumCount: limits.maximumNodes)
    }

    private func rawText(_ node: HTMLNode) throws -> String {
        if let text = node.wholeText { return text }
        if node.element?.tagName == "br" { return "\n" }
        return try children(node).map(rawText).joined()
    }
}
