// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle

/// Searches a wiki and loads articles and files from it.
///
/// Requests go out one after the other, as Wikimedia asks. Nothing is sent before a method is called, and
/// nothing is kept: storing is up to the host. Cancel the surrounding task to stop a call.
public struct MediaWikiClient: Sendable {
    public let wiki: Wiki
    public let identity: ClientIdentity
    public let retry: RetryPolicy
    private let transport: any WikiTransport
    private let sleep: @Sendable (Duration) async throws -> Void
    private let gate = Gate()

    /// Files of one request for ``fileInfo(_:width:language:)``. More are split up.
    static let filesPerRequest = 50
    static let mediaHosts: Set<String> = ["upload.wikimedia.org", "thumb.wikimedia.org"]

    public init(wiki: Wiki, identity: ClientIdentity, retry: RetryPolicy = .init(),
                transport: any WikiTransport = URLSessionTransport()) {
        self.init(wiki: wiki, identity: identity, retry: retry, transport: transport) { try await Task.sleep(for: $0) }
    }

    init(wiki: Wiki, identity: ClientIdentity, retry: RetryPolicy, transport: any WikiTransport,
         sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.wiki = wiki
        self.identity = identity
        self.retry = retry
        self.transport = transport
        self.sleep = sleep
    }

    // MARK: Search

    /// Pages whose title begins like the text.
    public func search(_ text: String, limit: Int = 10) async throws -> [SearchResult] {
        struct Results: Decodable {
            struct Thumbnail: Decodable { let url: String }
            struct Page: Decodable {
                let id: Int, key: String, title: String
                let description: String?, matched_title: String?, thumbnail: Thumbnail?
            }
            let pages: [Page]
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let url = try address("/w/rest.php/v1/search/title", ["q": text, "limit": String(min(max(limit, 1), 100))])
        let results = try decode(Results.self, from: await load(url, maximumBytes: 2_000_000))
        return results.pages.map { page in
            SearchResult(pageID: page.id, title: page.title, key: page.key, description: page.description,
                         matchedTitle: page.matched_title, thumbnailURL: page.thumbnail.flatMap { Self.url($0.url) })
        }
    }

    /// Which of these pages only list several meanings of a word. At most 50 titles.
    public func disambiguationPages(among titles: [String]) async throws -> Set<String> {
        struct Answer: Decodable {
            struct Page: Decodable { let title: String; let pageprops: [String: String]? }
            struct Renamed: Decodable { let from: String; let to: String }
            struct Query: Decodable { let pages: [Page]; let normalized: [Renamed]?; let redirects: [Renamed]? }
            let query: Query
        }
        guard !titles.isEmpty else { return [] }
        guard titles.count <= 50, !titles.contains(where: { $0.contains("|") }) else { throw WikiError.unexpectedResponse }
        let url = try address("/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "redirects": "1",
            "titles": titles.joined(separator: "|"), "prop": "pageprops", "ppprop": "disambiguation",
        ])
        let query = try decode(Answer.self, from: await load(url, maximumBytes: 2_000_000)).query
        let found = Set(query.pages.filter { $0.pageprops?["disambiguation"] != nil }.map(\.title))
        return Set(titles.filter { title in
            let normal = query.normalized?.first { $0.from == title }?.to ?? title
            return found.contains(query.redirects?.first { $0.from == normal }?.to ?? normal)
        })
    }

    // MARK: Articles

    /// The current revision of a page. The answer names it, so it stays fixed from then on.
    /// A redirect leads to its target. ``Article/isDisambiguation`` tells whether it is an article at all.
    public func page(_ key: String) async throws -> ArticlePage {
        guard !key.isEmpty, let segment = key.replacing(" ", with: "_").addingPercentEncoding(withAllowedCharacters: Self.unreserved),
              segment != ".", segment != ".." else { throw WikiError.notFound }
        return try await page(path: "/w/rest.php/v1/page/\(segment)/with_html")
    }

    private func page(path: String) async throws -> ArticlePage {
        guard let url = URL(string: "https://" + wiki.host + path) else { throw WikiError.notFound }
        return try ArticlePage(response: await load(url, maximumBytes: 32_000_000), wiki: wiki)
    }

    // MARK: Files

    /// Size, author and licence for files, in the order asked for. Unknown files are left out.
    /// - Parameters:
    ///   - titles: Titles with namespace, as ``Media/fileTitle`` gives them.
    ///   - width: The width in pixels for ``FileInfo/scaledURL``.
    ///   - language: Language of descriptions, if the wiki has them in several.
    public func fileInfo(_ titles: [String], width: Int = 1280, language: String? = nil) async throws -> [FileInfo] {
        var known: [String: FileInfo] = [:], unique: [String] = []
        for title in titles where !title.contains("|") && !unique.contains(title) { unique.append(title) }
        for start in stride(from: 0, to: unique.count, by: Self.filesPerRequest) {
            let part = Array(unique[start..<min(start + Self.filesPerRequest, unique.count)])
            var items = [
                "action": "query", "format": "json", "formatversion": "2", "titles": part.joined(separator: "|"),
                "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata", "iiurlwidth": String(max(width, 1)),
                "iiextmetadatafilter": "Artist|Credit|Attribution|LicenseShortName|LicenseUrl|ImageDescription",
            ]
            items["iiextmetadatalanguage"] = language
            // Long answers come in parts. Each names what to send for the next.
            var more: [String: String] = [:]
            repeat {
                let url = try address("/w/api.php", items.merging(more) { $1 })
                let answer = try decode(FileAnswer.self, from: await load(url, maximumBytes: 8_000_000))
                for (title, info) in answer.files(asked: part) { known[title] = info }
                let next = answer.continuation ?? [:]
                guard next != more else { break }
                more = next
            } while !more.isEmpty
        }
        return titles.compactMap { known[$0] }
    }

    /// The content of a file. Only from the media servers of Wikimedia or the wiki itself.
    public func file(at url: URL, maximumBytes: Int) async throws -> Data {
        try await load(url, maximumBytes: maximumBytes, accept: "*/*")
    }

    // MARK: Requests

    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private func address(_ path: String, _ items: [String: String]) throws -> URL {
        // Encoded by hand, because URLComponents leaves "+" as it is and servers read it as a space.
        let query = items.sorted { $0.key < $1.key }.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? "")
        }.joined(separator: "&")
        guard let url = URL(string: "https://\(wiki.host)\(path)?\(query)") else { throw WikiError.unexpectedResponse }
        return url
    }

    static func url(_ text: String) -> URL? {
        URL(string: text.hasPrefix("//") ? "https:" + text : text).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw WikiError.unexpectedResponse }
    }

    private func load(_ url: URL, maximumBytes: Int, accept: String = "application/json") async throws -> Data {
        let request = WikiRequest(url: url, userAgent: identity.userAgent, accept: accept, maximumBytes: maximumBytes,
                                  allowedHosts: Self.mediaHosts.union([wiki.host]))
        guard request.allows(url) else { throw WikiError.addressNotAllowed }
        try await gate.enter()
        do {
            let data = try await send(request)
            await gate.leave()
            return data
        } catch {
            await gate.leave()
            throw error
        }
    }

    private func send(_ request: WikiRequest) async throws -> Data {
        var attempt = 1, fallback = retry.defaultWait
        while true {
            try Task.checkCancellation()
            let response = try await transport.load(request)
            switch response.status {
            case 200:
                guard response.body.count <= request.maximumBytes else { throw WikiError.tooLarge }
                return response.body
            case 404: throw WikiError.notFound
            case 429, 502, 503, 504:
                let asked = response.retryAfter.flatMap { Self.wait($0, now: Date()) }
                // The first wait is what the wiki asks for. If that was too short, wait longer.
                let wait = attempt == 1 ? asked ?? fallback : max(asked ?? .zero, fallback)
                guard attempt < retry.maximumAttempts, wait <= retry.maximumWait else {
                    throw response.status == 429 ? WikiError.rateLimited(retryAfter: asked)
                        : WikiError.unavailable(status: response.status)
                }
                try await sleep(wait)
                attempt += 1
                fallback = fallback * 2
            default: throw WikiError.unexpectedStatus(response.status)
            }
        }
    }

    /// Reads `Retry-After`: seconds or a date.
    static func wait(_ header: String, now: Date) -> Duration? {
        let header = header.trimmingCharacters(in: .whitespaces)
        if let seconds = Int(header) { return seconds >= 0 ? .seconds(min(seconds, 86_400)) : nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = format.date(from: header) else { return nil }
        return .seconds(min(max(date.timeIntervalSince(now).rounded(.up), 0), 86_400))
    }
}
