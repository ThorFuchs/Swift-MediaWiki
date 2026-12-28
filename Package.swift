// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "Swift-MediaWiki",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MediaWikiArticle", targets: ["MediaWikiArticle"]),
        .library(name: "WikidataFacts", targets: ["WikidataFacts"]),
        .library(name: "MediaWikiCategories", targets: ["MediaWikiCategories"]),
        .library(name: "WikipediaCategories", targets: ["WikipediaCategories"]),
        .library(name: "MediaWikiClient", targets: ["MediaWikiClient"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ThorFuchs/Swift-HTML.git", from: "0.4.0"),
    ],
    targets: [
        .target(name: "MediaWikiArticle", dependencies: [.product(name: "SwiftHTML", package: "swift-html")]),
        .target(name: "WikidataFacts", dependencies: ["MediaWikiArticle"]),
        .target(name: "MediaWikiClient", dependencies: ["MediaWikiArticle", "MediaWikiCategories", "WikidataFacts"]),
        .target(name: "MediaWikiCategories"),
        // On its own, because the files make an app larger.
        .target(name: "WikipediaCategories", dependencies: ["MediaWikiCategories"], exclude: ["SOURCES.md"],
                resources: [.copy("de.txt"), .copy("en.txt")]),
        .testTarget(name: "MediaWikiArticleTests", dependencies: ["MediaWikiArticle"], resources: [.copy("Articles")]),
        .testTarget(name: "WikidataFactsTests", dependencies: ["WikidataFacts"], resources: [.copy("Eiffelturm.json")]),
        .testTarget(name: "MediaWikiCategoriesTests", dependencies: ["MediaWikiCategories", "WikipediaCategories"]),
        .testTarget(name: "MediaWikiClientTests", dependencies: ["MediaWikiClient"],
                    resources: [.copy("search.json"), .copy("files.json"), .copy("revisions.json")]),
    ],
    swiftLanguageModes: [.v6]
)
