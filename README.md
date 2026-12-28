# Swift-MediaWiki

Finds articles in Wikipedia and other wikis that run on MediaWiki, loads one fixed revision and takes it apart into a clean Swift model: outline, text with links, infobox, tables, pictures, charts, formulas, references with the works they cite, categories and coordinates. Also browses the categories of a wiki, reads facts from Wikidata and searches free pictures on Wikimedia Commons.

> Below 1.0: a minor version may change the API. `Block` and `Inline` can get new cases, so a `switch` over them needs a `default` to keep building. Every change is tested on Linux and macOS and built for iOS.

| Product | What it does | Needs the network |
| --- | --- | --- |
| `MediaWikiArticle` | The model of an article and the parser | No |
| `WikidataFacts` | The model of an entry in Wikidata and its parser: dates, amounts with unit, places, evidence | No |
| `MediaWikiCategories` | The model of the categories: down, up, find by name, keep and bring up to date | No |
| `WikipediaCategories` | The upper levels of the German and the English Wikipedia, about 11,800 categories each. Adds 0.8 MB to an app, so it is a product of its own | No |
| `MediaWikiClient` | Search in titles, texts and categories, loading, history, newest versions, pictures on Commons, author and licence of files, entries of Wikidata | Yes, only when you call it |

Storing, showing and asking the person before anything goes out are up to the app.

## Add it

```swift
.package(url: "https://github.com/ThorFuchs/Swift-MediaWiki.git", from: "0.6.0")
```

## Use

```swift
import MediaWikiArticle
import MediaWikiClient

let client = MediaWikiClient(
    wiki: .wikipedia("de")!,
    // Wikimedia wants a public contact. There is no default.
    identity: ClientIdentity(application: "MyApp", version: "1.0", contact: URL(string: "https://example.org")!)!)

let results = try await client.search("Eiffelturm")
let page = try await client.page(results[0].key)

// Keep this. It is the original, byte for byte, and names its revision and licence.
let original = page.response

let article = try page.article()
article.sections.map(\.title)
article.infoboxes.first?.rows
article.categories
article.coordinates?.latitude
article.references[0].works.first?.title   // also authors, date, identifiers["doi"], url

let files = try await client.fileInfo(article.media.map(\.media.fileTitle), width: 1280)
```

One section with everything below it, the references it cites and the pages it links to:

```swift
let part = article.sectionRange(at: 3)
article.sections[part].map(\.blocks.plainText)
article.references(in: part)
article.linkedPages(in: part)
```

A quote that can be found again, also in another version:

```swift
let place = article.locations(of: "Der Eiffelturm")[0]
let quote = article.passage(at: place, source: page.source)!   // Codable, with revision, licence and quote.url

switch article.find(quote) {
case .found(let place): article.sections[place.section].plainText[place.range]
case .several(let places): places.count
case .missing: break
}
```

Older versions of the same page:

```swift
let history = try await client.revisions(pageID: page.source.pageID)
let older = try await client.page(revision: history.revisions[1].id, pageID: history.pageID)
```

What changed between them, section by section:

```swift
let old = try older.article()
let changes = old.changes(to: article)
changes.added.map { article.sections[$0].title }
for pair in changes.pairs where pair.changes.contains(.text) {
    // Hand these to a text comparison, such as Swift-Diff.
    old.sections[pair.old].textLines
    article.sections[pair.new].textLines
}
```

Which of many kept articles have a newer version:

```swift
for (pageID, state) in try await client.pageStates(pageIDs: kept.map(\.pageID)) {
    switch state {
    case .present(let title, let revisionID, let savedAt, let isRedirect): break   // compare with the kept revision
    case .missing: break   // the page was deleted
    }
}
```

Facts about the subject of an article, from Wikidata:

```swift
import WikidataFacts

let wikidata = WikidataClient(identity: client.identity)
if let id = try await client.wikidataIDs(pageIDs: [page.source.pageID])[page.source.pageID] {
    let item = try await wikidata.item(id, language: "de").item
    let population = item.bestFacts("P1082")
    let names = try await wikidata.names(population.namedIDs, language: "de")
    for fact in population {
        guard case .quantity(let quantity) = fact.value else { continue }
        quantity.amount                          // with quantity.unit, an identifier to look up in names
        fact.pointInTime?.year                   // the day for which it holds
        fact.references.first?.url               // where it comes from
    }
}
```

Free pictures, from Wikimedia Commons:

```swift
let commons = MediaWikiClient(wiki: .commons, identity: client.identity)
let found = try await commons.searchPictures("Eiffelturm", width: 640, language: "de")
for picture in found.files {
    picture.scaledURL                            // load it with commons.file(at:maximumBytes:)
    picture.author                               // name it with picture.license and picture.licenseURL
}
if let next = found.continuation {
    let more = try await commons.searchPictures("Eiffelturm", width: 640, language: "de", continuing: next)
}
```

Browse the categories. The upper levels come with the package, the rest is asked for once and then kept:

```swift
import MediaWikiCategories
import WikipediaCategories

var tree = try kept.map { try CategoryTree($0) } ?? WikipediaCategories.tree(language: "de")!
tree.find("türme")                               // names with the word, without a network
tree.path(to: "Türme")                           // one way from the root

if tree.subcategories(of: "Türme") == nil {      // not known yet, or tree.readAt("Türme") is too long ago
    tree.update(try await client.subcategories(of: "Türme"))
    let keep = tree.data()                       // store this
}

let deeper = try await client.findCategories("Turm in")               // also those that are not in the tree
let articles = try await client.pages(inCategory: "Turm in Paris")
let hits = try await client.searchText("Eisen", inCategory: "Turm")   // also in its subcategories
```

Later, without a network: `try ArticlePage(response: original, wiki: .wikipedia("de")!).article()`.

## What to know

- **The original is the truth.** The model is derived and can be built again when the parser gets better. An encoded `Article` may not decode with another version of this package.
- **Nothing is made up.** An article without an infobox has none. A file without a known author has `nil`.
- **Nothing vanishes silently.** `Article.omitted` counts what the parser met and has no form for, such as scores of music that the wiki draws. Navigation, edit links and hidden helpers are left out on purpose.
- **Categories** come complete, with those a wiki only uses for upkeep and hides from readers. The page doesn't tell them apart.
- **The tree of categories** is none in the strict sense: a category can have several parents, and a few circles exist. Go one level at a time. Names have no namespace, `WikiCategory.name(ofTitle:)` takes it off. Hidden categories are left out, but `subcategoryCount` includes them.
- **Categories change slowly.** Of the names that come with the package, 6 went away within four weeks and 34 were new in German, 51 and 37 in English. The package brings a newer state with a release. In between, show what is known and ask only for a category the person opens. If `WikipediaCategories` has a later `date` than the kept tree, start from it again.
- **Searching below a category** goes at most five levels down and into 256 categories, so in a large branch it can miss articles. It needs a wiki of Wikimedia.
- **Coordinates** are those of the subject, read from the link to GeoHack that the article marks as its own, on earth or another body. Tried with real articles in German only. A wiki that marks them differently gives `nil`.
- **Cited works** come in fields where the page gives them to programs (COinS), in `Reference.works` and, for lists of literature, in `Article.works`. How many have them depends on the wiki: 269 of 275 references in one English article, 14 of 217 in a German one. The others stay text. Names and dates are as the wiki gives them, and the day someone last looked at a website is only in the text.
- **Infoboxes** come as `rows` to read and as a `grid` with the column and spans of every cell. `gridRows` leads from one to the other, for example to find the line below a picture.
- **Maps with dots** are one picture with `marks`: the place as shares of width and height, the label and the files of the dot. Tried with a real article in German only.
- **Drawings** are pictures and colored areas that belong together, such as a football kit. Each part has its place as shares of the whole, from the lowest to the one on top. Only boxes with places in pixels and without text are read as one, others come as single pictures.
- **Timelines** and graphs come as a `Diagram` with the text they are drawn from and the address of the finished picture, if there is one. The text is in the language of its program, which this package doesn't read. That picture is made by the wiki and is not in `Article.media`. Tried with one real timeline.
- **Charts** come as a `Chart` with their numbers, so that an app can draw them itself: bars, lines and others over named steps, and a single pie. One whose numbers are arranged differently is counted in `omitted` rather than guessed. Tried with the description of one real bar chart.
- **Maps from OpenStreetMap** come as a `MapFrame` with the address of the picture, its size and the identifiers in Wikidata. The client doesn't load that picture.
- **Tables that only arrange** are taken apart: one with a single column, without headers, caption and the class `wikitable` becomes the blocks in it. In an infobox, a table of labels and values becomes fields, and a line only in bold a heading. These are rules of thumb. `Infobox.grid` still has every cell.
- **Trees** of species become nested lists.
- **Colors** are values, never CSS: `Table.Cell.color` for the background of a cell and `Inline.color` for a small field without text, as in legends. They hold what the article says, with or without a meaning. Colors of rows and of text are left out, and comparing ignores colors of cells and fields.
- **Formulas** carry the TeX of their authors. `\begin{align}` may stand in a line of text, but many renderers want display mode for it.
- **`plainText`** is meant for search. Superscripts lose their position there, so 10¹⁵ reads 1015.
- **Quotes** are looked for by their exact words, where any run of space counts as one and soft hyphens and other characters without a shape are ignored. If the words are there more than once, the text around them decides, then the section. Similar words are never offered. Headings and infoboxes are not searched.
- **Comparing** pairs sections by heading and place or by equal content. A section with a new heading and new text counts as removed and added. Bold and italic type, the size of pictures and the numbers of references are not compared.
- **HTML versions** 2.x are read. Another version is a clear error, and the original can still be kept.
- **Waiting.** Requests go out one after the other. If the wiki asks to wait, the client does so for up to a minute, then it fails with the time that was asked for.
- **History.** Names and comments of editors are not read into `Revision`. The kept original of an older version still holds them. `source.historyURL` leads to the authors. An older version names the licence that the wiki gives today.
- **Answers without end.** `URLSessionTransport` gives up after five minutes in total, so that one answer can't hold up the others.
- **Hosts.** Requests and redirects only go to the wiki and to `upload.wikimedia.org` and `thumb.wikimedia.org`, always over https. `WikidataClient` asks `www.wikidata.org`, so an app can ask the person for that separately.
- **Facts** keep what Wikidata says, also deprecated statements. `bestFacts` gives those that count. A date is only as exact as its `precision` and may be in the Julian calendar. Values without a form here, such as formulas, are counted in `WikidataItem.omitted`. A source that is only `importedFrom` a wiki is no evidence of its own.
- **Pictures on Commons** are free, but most licences want the author named. `attribution` says how, if the author has a wish. Some have no `license` in the answer, so don't offer those as free. A picture can be wider than asked for, because Wikimedia keeps only some widths. The search is sometimes too busy and then fails with `WikiError.unavailable`. Pass on `continuation` only if it is not nil, or the search starts again.
- **Names in Wikidata** cost further requests, one for each 50. Ask only for the facts that are shown.
- **Limits.** Wikimedia may ask to wait after a few requests. In a test with seven entries, every third request had to wait for more than half a minute.
- **Pages by number.** A moved article keeps its number and is found under its new title. One that was deleted is `missing`, also if somebody writes it anew.

Only Wikipedia in German and English has been tried. Other wikis need the REST API of MediaWiki under `/w/rest.php`.

## Tests

`swift test` needs no network. The parser is tested with four real articles, see [their sources](Tests/MediaWikiArticleTests/Articles/SOURCES.md).

## Licence

The code is under [Apache 2.0](LICENSE). Facts in Wikidata are free of rights (CC0). The categories in `WikipediaCategories` are under CC BY-SA 4.0, see [their source](Sources/WikipediaCategories/SOURCES.md), so an app that shows them names Wikipedia and the licence. The articles in the tests are under CC BY-SA 4.0. The loader, the history and the reading of single sections follow the Research Explorer in [Swift-MCP-Examples](https://github.com/ThorFuchs/Swift-MCP-Examples). HTML is read with [Swift-HTML](https://github.com/ThorFuchs/Swift-HTML).

This package is not made or endorsed by the Wikimedia Foundation.
