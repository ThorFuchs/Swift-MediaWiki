// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle

/// Who is asking. Wikimedia wants a name and a public contact with every request and allows far more
/// requests that way. The host chooses the contact, there is no default.
public struct ClientIdentity: Sendable, Equatable {
    public let userAgent: String

    /// `contact` is public: a web page or a `mailto:` address. Returns nil if a part can't stand in a header.
    public init?(application: String, version: String, contact: URL) {
        func isToken(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || "-._".utf8.contains(byte)
            }
        }
        let address = contact.absoluteString
        guard isToken(application), isToken(version), ["https", "http", "mailto"].contains(contact.scheme),
              address.utf8.allSatisfy({ $0 > 32 && $0 < 127 && $0 != 40 && $0 != 41 }) else { return nil }
        userAgent = "\(application)/\(version) (\(address))"
    }
}

public struct SearchResult: Sendable, Equatable {
    public var pageID: Int
    public var title: String
    /// The title as it stands in addresses. Use it to load the article.
    public var key: String
    public var description: String?
    /// Set when the search word led here through a redirect.
    public var matchedTitle: String?
    public var thumbnailURL: URL?
    /// Text around the words that were found, without marks. Only ``MediaWikiClient/searchText(_:limit:)`` sets it.
    public var excerpt: String?
}

/// One saved version of a page. Names and comments of editors are not read.
public struct Revision: Sendable, Equatable {
    public var id: Int
    /// The version it was made from. Nil for the first one.
    public var parentID: Int?
    /// When it was saved, as the wiki gives it (ISO 8601).
    public var savedAt: String
    /// Size of the source text in bytes. Nil if the wiki doesn't say.
    public var byteCount: Int?
    /// Its author marked it as a small change.
    public var isMinor: Bool
}

/// A part of the history of a page, newest first.
public struct RevisionList: Sendable, Equatable {
    public var pageID: Int
    /// The title the page has now.
    public var title: String
    public var revisions: [Revision]
    /// Pass this to ``MediaWikiClient/revisions(pageID:limit:continuing:)`` for older ones. Nil at the end.
    public var continuation: String?
}

/// Where a page stands now.
public enum PageState: Sendable, Equatable {
    /// `savedAt` is the time of the newest version, as the wiki gives it (ISO 8601).
    /// A redirect means that the article was moved or merged. Load the title to see where it leads.
    case present(title: String, revisionID: Int, savedAt: String, isRedirect: Bool)
    /// The page was deleted.
    case missing
}

/// Size, author and licence of a file. What the wiki doesn't say is nil.
public struct FileInfo: Sendable, Equatable {
    /// The title that was asked for.
    public var fileTitle: String
    public var mimeType: String?
    public var width: Int?
    public var height: Int?
    /// Size of the original in bytes.
    public var byteCount: Int?
    public var originalURL: URL?
    /// A picture for the width that was asked for. Wikimedia keeps only some widths and gives the next larger one, such as 960
    /// pixels for 640, or the original if that is smaller. So look at the loaded picture for its real size.
    public var scaledURL: URL?
    /// The size to show the picture at, as the wiki says. The width is the one that was asked for, also where the picture has another.
    public var scaledWidth: Int?
    public var scaledHeight: Int?
    /// The page that describes the file.
    public var pageURL: URL?
    public var author: String?
    public var credit: String?
    /// How the author wants to be named, if that is given.
    public var attribution: String?
    public var license: String?
    public var licenseURL: URL?
    public var description: String?
}

/// A part of the pictures that a search found, best match first.
public struct FileSearch: Sendable, Equatable {
    public var files: [FileInfo]
    /// Pass this to ``MediaWikiClient/searchPictures(_:limit:width:language:continuing:)`` for more. Nil at the end.
    public var continuation: Int?
}

public struct RetryPolicy: Sendable, Equatable {
    /// All tries together, the first included.
    public var maximumAttempts = 3
    /// The client waits by itself up to this time. If the wiki asks for more, the call fails with the time.
    public var maximumWait = Duration.seconds(60)
    /// Used when the wiki gives no time, and as the least time from the second wait on. Doubles with each try.
    public var defaultWait = Duration.seconds(5)
    public init() {}
}

public enum WikiError: Error, Sendable, Equatable {
    case notFound
    /// The wiki asks to wait. Nil means it didn't say how long.
    case rateLimited(retryAfter: Duration?)
    /// The wiki is not available at the moment. The status is 200 if only its search is too busy.
    case unavailable(status: Int)
    case unexpectedStatus(Int)
    case unexpectedResponse
    case tooLarge
    /// An address outside the wiki and the media servers of Wikimedia.
    case addressNotAllowed
}
