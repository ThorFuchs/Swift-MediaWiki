// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiCategories
import Testing
import WikipediaCategories

private func category(_ name: String, _ pages: Int = 0, _ subcategories: Int = 0) -> WikiCategory {
    WikiCategory(name: name, pageCount: pages, subcategoryCount: subcategories)
}

private let day = Date(timeIntervalSince1970: 1_798_000_000)

@Suite struct CategoryTreeTests {
    /// Root > Bauwerk, Ort. Bauwerk > Turm, Ort > Turm. Turm is not read.
    private func sample() -> CategoryTree {
        var tree = CategoryTree(root: "Root", date: day)
        tree.update(SubcategoryList(parent: "Root", categories: [category("Ort", 1, 1), category("Bauwerk", 2, 1)], readAt: day))
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Turm", 7, 2)], readAt: day))
        tree.update(SubcategoryList(parent: "Ort", categories: [category("Turm", 7, 2)], readAt: day))
        return tree
    }

    @Test func goesDownAndUp() {
        let tree = sample()
        #expect(tree.root == "Root" && tree.count == 4)
        #expect(tree.subcategories(of: "Root")?.map(\.name) == ["Bauwerk", "Ort"])
        #expect(tree.subcategories(of: "Turm") == nil && tree.subcategories(of: "Unknown") == nil)
        #expect(tree.parents(of: "Turm").map(\.name) == ["Bauwerk", "Ort"])
        #expect(tree["Turm"] == category("Turm", 7, 2))
        #expect(tree.path(to: "Turm")?.count == 3 && tree.path(to: "Root") == ["Root"] && tree.path(to: "Unknown") == nil)
        #expect(tree.readAt("Bauwerk") == day && tree.readAt("Turm") == nil)
    }

    @Test func circlesEnd() {
        var tree = sample()
        tree.update(SubcategoryList(parent: "Turm", categories: [category("Bauwerk", 2, 1), category("Turm", 7, 2)], readAt: day))
        #expect(tree.path(to: "Turm")?.first == "Root" && tree.path(to: "Turm")?.last == "Turm")
        tree.update(SubcategoryList(parent: "Lost", categories: [category("Lost", 0, 1)], readAt: day))
        #expect(tree.path(to: "Lost") == nil)
    }

    @Test func aNewListReplacesTheOldOne() throws {
        var tree = sample()
        let later = day.addingTimeInterval(86_400)
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Brücke", 3)], readAt: later))
        #expect(tree.subcategories(of: "Bauwerk")?.map(\.name) == ["Brücke"] && tree.readAt("Bauwerk") == later)
        // It still is in the other one.
        #expect(tree.parents(of: "Turm").map(\.name) == ["Ort"] && tree.find("turm").count == 1)
        tree.update(SubcategoryList(parent: "Ort", categories: [], readAt: later))
        #expect(tree.path(to: "Turm") == nil && tree.find("turm").isEmpty && tree.subcategories(of: "Ort") == [])
        #expect(try CategoryTree(tree.data()).find("turm").isEmpty)
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Turm", 8)], readAt: later))
        #expect(tree.find("turm") == [category("Turm", 8)])
    }

    @Test func aPartOfAListRemovesNothing() {
        var tree = sample()
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Brücke")], readAt: day.addingTimeInterval(9), isComplete: false))
        #expect(tree.subcategories(of: "Bauwerk")?.map(\.name) == ["Brücke", "Turm"] && tree.readAt("Bauwerk") == day)
        tree.update(SubcategoryList(parent: "Turm", categories: [category("Rundturm")], readAt: day, isComplete: false))
        #expect(tree.subcategories(of: "Turm") == nil)
    }

    @Test func newSubcategoriesHaveToBeRead() {
        var tree = sample()
        tree.update(SubcategoryList(parent: "Turm", categories: [], readAt: day))
        // The wiki also counts hidden ones, so the number alone is no reason to ask again.
        tree.update(SubcategoryList(parent: "Ort", categories: [category("Turm", 7, 2)], readAt: day))
        #expect(tree.subcategories(of: "Turm") == [])
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Brücke", 1, 0)], readAt: day))
        tree.update(SubcategoryList(parent: "Brücke", categories: [], readAt: day))
        tree.update(SubcategoryList(parent: "Bauwerk", categories: [category("Brücke", 1, 1)], readAt: day))
        #expect(tree.subcategories(of: "Brücke") == nil)
    }

    @Test func keepingAndReading() throws {
        var tree = sample()
        tree.update(SubcategoryList(parent: "Turm", categories: [category("Turm in Ägypten", 1)], readAt: day.addingTimeInterval(60)))
        let again = try CategoryTree(tree.data())
        #expect(again.data() == tree.data() && again.date == day && again.count == 5)
        #expect(again.readAt("Turm") == day.addingTimeInterval(60) && again.readAt("Ort") == day)
        #expect(again.subcategories(of: "Turm")?.first?.name == "Turm in Ägypten" && again.subcategories(of: "Turm in Ägypten") == nil)
    }

    @Test(arguments: ["", "categories 2\t2026-12-26T23:53:17Z\nA\t0\t0\t", "categories 1\tx\nA\t0\t0\t", "categories 1\t2026-12-26T23:53:17Z",
                      "categories 1\t2026-12-26T23:53:17Z\nA\t0\t0", "categories 1\t2026-12-26T23:53:17Z\nA\t0\t0\t1",
                      "categories 1\t2026-12-26T23:53:17Z\nA\t-1\t0\t", "categories 1\t2026-12-26T23:53:17Z\nA\t0\t0\t\nA\t0\t0\t0"])
    func brokenFilesAreAnError(_ text: String) {
        #expect(throws: CategoryTree.Problem.self) { try CategoryTree(Data(text.utf8)) }
    }

    @Test func findingPutsBeginningsFirst() {
        var tree = CategoryTree(root: "Root", date: day)
        tree.update(SubcategoryList(parent: "Root", categories: ["Kirchturm", "Alter Turm", "Türmer", "Turm", "Brücke"].map { category($0) }, readAt: day))
        #expect(tree.find("turm").map(\.name) == ["Turm", "Türmer", "Alter Turm", "Kirchturm"])
        #expect(tree.find("TURM", limit: 1).map(\.name) == ["Turm"] && tree.find(" ").isEmpty)
    }

    @Test func namesFromTitles() {
        #expect(WikiCategory.name(ofTitle: "Kategorie:Star Trek: Picard") == "Star Trek: Picard")
        #expect(WikiCategory.name(ofTitle: "Turm") == "Turm")
    }

    @Test func germanCategoriesComeWithThePackage() throws {
        let tree = try #require(try WikipediaCategories.tree(language: "de"))
        #expect(tree.root == "!Hauptkategorie" && tree.count > 11_000)
        #expect(tree.subcategories(of: tree.root)?.map(\.name).contains("Sachsystematik") == true)
        #expect(tree.path(to: "Physik")?.first == tree.root)
        // The last level that comes with the package. Below it the wiki has to be asked.
        #expect(tree.find("turme").first?.name == "Türme" && tree.path(to: "Türme")?.count == 5 && tree.subcategories(of: "Türme") == nil)
        #expect(try WikipediaCategories.tree(language: "xx") == nil)
    }

    @Test func englishCategoriesComeWithThePackage() throws {
        let tree = try #require(try WikipediaCategories.tree(language: "en"))
        #expect(tree.root == "Main topic classifications" && tree.count > 11_000)
        #expect(tree.subcategories(of: tree.root)?.map(\.name).contains("Science") == true)
        #expect(tree.find("buildings and str").first?.name == "Buildings and structures")
        #expect(tree.path(to: "Buildings and structures")?.first == tree.root)
    }
}
