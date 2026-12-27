// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A picture that a program of the wiki draws from a text of the authors, such as a timeline.
public struct Diagram: Sendable, Equatable, Codable {
    /// The name of the program: `timeline` or `graph`.
    public var kind: String
    /// The text it is drawn from, in the language of that program.
    public var source: String
    /// The finished picture, if the page has one. It is no file of the wiki, so it has no page with authors and licence.
    public var pictureURL: URL?

    public init(kind: String, source: String, pictureURL: URL? = nil) {
        self.kind = kind
        self.source = source
        self.pictureURL = pictureURL
    }
}
