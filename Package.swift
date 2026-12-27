// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "Swift-MediaWiki",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MediaWikiArticle", targets: ["MediaWikiArticle"]),
        .library(name: "MediaWikiClient", targets: ["MediaWikiClient"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ThorFuchs/Swift-HTML.git", .upToNextMinor(from: "0.3.0")),
    ],
    targets: [
        .target(name: "MediaWikiArticle", dependencies: [.product(name: "SwiftHTML", package: "swift-html")]),
        .target(name: "MediaWikiClient", dependencies: ["MediaWikiArticle"]),
        .testTarget(name: "MediaWikiArticleTests", dependencies: ["MediaWikiArticle"], resources: [.copy("Articles")]),
        .testTarget(name: "MediaWikiClientTests", dependencies: ["MediaWikiClient"],
                    resources: [.copy("search.json"), .copy("files.json"), .copy("revisions.json")]),
    ],
    swiftLanguageModes: [.v6]
)
