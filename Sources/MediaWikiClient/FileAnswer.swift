// SPDX-License-Identifier: Apache-2.0
import Foundation
import MediaWikiArticle

/// The answer of `action=query&prop=imageinfo`.
struct FileAnswer: Decodable {
    /// Text or number. Anything else counts as unknown.
    struct Value: Decodable {
        let text: String?
        init(from decoder: any Decoder) throws {
            struct Entry: Decodable {
                let text: String?
                enum Key: CodingKey { case value }
                init(from decoder: any Decoder) throws {
                    let container = try decoder.container(keyedBy: Key.self)
                    if let string = try? container.decode(String.self, forKey: .value) { text = string }
                    else if let number = try? container.decode(Double.self, forKey: .value) { text = String(number) }
                    else { text = nil }
                }
            }
            text = try Entry(from: decoder).text
        }
    }
    struct Info: Decodable {
        let size: Int?, width: Int?, height: Int?, mime: String?, url: String?, descriptionurl: String?
        let thumburl: String?, thumbwidth: Int?, thumbheight: Int?
        let extmetadata: [String: Value]?
    }
    struct Page: Decodable { let title: String; let imageinfo: [Info]? }
    struct Renamed: Decodable { let from: String; let to: String }
    struct Query: Decodable { let pages: [Page]?; let normalized: [Renamed]? }
    struct Text: Decodable {
        let value: String
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) { value = String(number) }
            else { value = try container.decode(String.self) }
        }
    }

    let query: Query?
    private let `continue`: [String: Text]?

    var continuation: [String: String]? { `continue`?.mapValues(\.value) }

    func files(asked: [String]) -> [(String, FileInfo)] {
        let pages = Dictionary((query?.pages ?? []).map { ($0.title, $0) }) { first, _ in first }
        return asked.compactMap { title in
            let normal = query?.normalized?.first { $0.from == title }?.to ?? title
            guard let info = pages[normal]?.imageinfo?.first else { return nil }
            func text(_ name: String) -> String? { info.extmetadata?[name]?.text.flatMap(plainText(ofHTML:)) }
            return (title, FileInfo(
                fileTitle: title, mimeType: info.mime, width: info.width, height: info.height, byteCount: info.size,
                originalURL: info.url.flatMap(Self.clean), scaledURL: info.thumburl.flatMap(Self.clean),
                scaledWidth: info.thumbwidth, scaledHeight: info.thumbheight,
                pageURL: info.descriptionurl.flatMap(MediaWikiClient.url),
                author: text("Artist"), credit: text("Credit"), attribution: text("Attribution"),
                license: text("LicenseShortName"),
                licenseURL: info.extmetadata?["LicenseUrl"]?.text.flatMap { URL(string: $0.hasPrefix("//") ? "https:" + $0 : $0) }
                    .flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil },
                description: text("ImageDescription")))
        }
    }

    /// The address without the counters that the wiki adds.
    private static func clean(_ text: String) -> URL? {
        guard let url = MediaWikiClient.url(text), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.queryItems = parts.queryItems?.filter { !$0.name.hasPrefix("utm_") }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        return parts.url
    }
}
