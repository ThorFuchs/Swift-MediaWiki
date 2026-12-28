// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiCategories

/// The upper levels of the categories of Wikipedia, as they come with this package.
///
/// They are under CC BY-SA 4.0. An app that shows them names Wikipedia, the licence and ``CategoryTree/date``.
public enum WikipediaCategories {
    /// The languages that come with the package.
    public static let languages = ["de", "en"]
    public static let licenseTitle = "Creative Commons Attribution-Share Alike 4.0"
    public static let licenseURL = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!

    /// Reads the file anew each time, so keep the tree and do this away from the main thread.
    /// Nil if the language doesn't come with the package.
    public static func tree(language: String) throws -> CategoryTree? {
        guard languages.contains(language), let url = Bundle.module.url(forResource: language, withExtension: "txt") else { return nil }
        return try CategoryTree(Data(contentsOf: url))
    }
}
