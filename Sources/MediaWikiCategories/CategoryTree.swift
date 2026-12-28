// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A category of a wiki. Its name has no namespace: `Turm in Paris`, not `Kategorie:Turm in Paris`.
public struct WikiCategory: Sendable, Hashable, Codable {
    public var name: String
    /// Pages directly in it, without those of its subcategories.
    public var pageCount: Int
    /// Categories directly in it, with hidden ones.
    public var subcategoryCount: Int

    public init(name: String, pageCount: Int, subcategoryCount: Int) {
        self.name = name
        self.pageCount = pageCount
        self.subcategoryCount = subcategoryCount
    }

    /// The name in a title with namespace, as `Article.categories` gives them.
    public static func name(ofTitle title: String) -> String {
        title.firstIndex(of: ":").map { String(title[title.index(after: $0)...]) } ?? title
    }
}

/// What is directly in one category at one time.
public struct SubcategoryList: Sendable, Equatable, Codable {
    public var parent: String
    public var categories: [WikiCategory]
    public var readAt: Date
    /// False if the wiki has more than were asked for.
    public var isComplete: Bool

    public init(parent: String, categories: [WikiCategory], readAt: Date, isComplete: Bool = true) {
        self.parent = parent
        self.categories = categories
        self.readAt = readAt
        self.isComplete = isComplete
    }
}

/// The categories of a wiki as far as they are known, to browse without a network.
///
/// A category can have several parents, and a few contain themselves in a roundabout way. So this is no tree in
/// the strict sense: go down one step at a time. ``subcategories(of:)`` is nil where the wiki has to be asked.
/// Put its answer in with ``update(_:)`` and keep ``data()``, then nothing is asked twice.
public struct CategoryTree: Sendable {
    public enum Problem: Error, Sendable { case unreadable }

    private struct Node: Sendable {
        var name: String
        var pages: Int32, subcategories: Int32
        var parents: [Int32] = [], children: [Int32] = []
        /// All subcategories are among the children.
        var isRead: Bool
        /// Set if it was read later than the tree as a whole.
        var readAt: Date?
        /// It lost its last parent, so it was probably deleted or renamed.
        var isDetached = false

        var category: WikiCategory { WikiCategory(name: name, pageCount: Int(pages), subcategoryCount: Int(subcategories)) }
    }

    /// The day of the first state. Single categories can be newer, see ``readAt(_:)``.
    public let date: Date
    private var nodes: [Node] = []
    private var numbers: [String: Int32] = [:]

    /// Nothing known yet. The root is where ``path(to:)`` begins.
    public init(root: String, date: Date) {
        self.date = date
        _ = number(of: WikiCategory(name: root, pageCount: 0, subcategoryCount: 0))
    }

    /// The category everything else is under.
    public var root: String { nodes[0].name }
    public var count: Int { nodes.count }

    public subscript(name: String) -> WikiCategory? { node(name)?.category }

    /// What is directly below a category, by name. Nil if that isn't known here, so ask the wiki.
    public func subcategories(of name: String) -> [WikiCategory]? {
        guard let node = node(name), node.isRead else { return nil }
        return node.children.map { nodes[Int($0)].category }.sorted { $0.name < $1.name }
    }

    /// The categories it is in, by name, as far as they are known here.
    public func parents(of name: String) -> [WikiCategory] {
        (node(name)?.parents ?? []).map { nodes[Int($0)].category }.sorted { $0.name < $1.name }
    }

    /// When the subcategories of a category were read. Nil if they aren't known here.
    public func readAt(_ name: String) -> Date? {
        guard let node = node(name), node.isRead else { return nil }
        return node.readAt ?? date
    }

    /// One shortest way from the root to a category, with both. There are often others. Nil if none is known.
    public func path(to name: String) -> [String]? {
        guard let start = numbers[name] else { return nil }
        var below: [Int32: Int32] = [:], queue = [start], next = 0
        while next < queue.count {
            let current = queue[next]
            next += 1
            if current == 0 {
                var way = [current]
                while let step = below[way.last!] { way.append(step) }
                return way.map { nodes[Int($0)].name }
            }
            for parent in nodes[Int(current)].parents where parent != start && below[parent] == nil {
                below[parent] = current
                queue.append(parent)
            }
        }
        return nil
    }

    /// Categories with the text in their name, whatever the case and accents. Names that begin with it come first,
    /// then those with a word that begins with it, shorter ones first.
    public func find(_ text: String, limit: Int = 20) -> [WikiCategory] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, limit > 0 else { return [] }
        var found: [(rank: Int, length: Int, node: Node)] = []
        for node in nodes where !node.isDetached {
            guard let place = node.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let before = place.lowerBound == node.name.startIndex ? nil : node.name[node.name.index(before: place.lowerBound)]
            let rank = before.map { $0.isLetter || $0.isNumber ? 2 : 1 } ?? 0
            found.append((rank, node.name.count, node))
        }
        return found.sorted { ($0.rank, $0.length, $0.node.name) < ($1.rank, $1.length, $1.node.name) }
            .prefix(limit).map(\.node.category)
    }

    /// Puts in what the wiki says now about one category. A complete list replaces what was below it.
    public mutating func update(_ list: SubcategoryList) {
        let parent = numbers[list.parent] ?? number(of: WikiCategory(name: list.parent, pageCount: 0, subcategoryCount: 0))
        var children: [Int32] = [], seen: Set<Int32> = []
        for category in list.categories {
            let child = number(of: category)
            guard seen.insert(child).inserted else { continue }
            children.append(child)
            nodes[Int(child)].isDetached = false
            if !nodes[Int(child)].parents.contains(parent) { nodes[Int(child)].parents.append(parent) }
        }
        let old = nodes[Int(parent)].children.filter { !seen.contains($0) }
        guard list.isComplete else {
            nodes[Int(parent)].children = old + children
            return
        }
        for child in old {
            nodes[Int(child)].parents.removeAll { $0 == parent }
            if nodes[Int(child)].parents.isEmpty && child != 0 { nodes[Int(child)].isDetached = true }
        }
        nodes[Int(parent)].children = children
        nodes[Int(parent)].subcategories = max(nodes[Int(parent)].subcategories, Int32(clamping: children.count))
        nodes[Int(parent)].isRead = true
        nodes[Int(parent)].readAt = list.readAt
    }

    private func node(_ name: String) -> Node? { numbers[name].map { nodes[Int($0)] } }

    /// The place of a category, which is added or gets the new counts.
    private mutating func number(of category: WikiCategory) -> Int32 {
        let pages = Int32(clamping: category.pageCount), subcategories = Int32(clamping: category.subcategoryCount)
        if let known = numbers[category.name] {
            nodes[Int(known)].pages = pages
            // It had none when it was read, and now there are some.
            if nodes[Int(known)].subcategories == 0 && subcategories > 0 { nodes[Int(known)].isRead = false }
            nodes[Int(known)].subcategories = subcategories
            return known
        }
        let number = Int32(nodes.count)
        nodes.append(Node(name: category.name, pages: pages, subcategories: subcategories, isRead: false))
        numbers[category.name] = number
        return number
    }
}

// MARK: Keeping

extension CategoryTree {
    private static let mark = "categories 1"

    /// Reads what ``data()`` or `Tools/category-snapshot.py` wrote.
    ///
    /// The first line names the format and the date, the second is the root. A line has the name, the number of pages,
    /// that of subcategories, the lines of the parents and, if it differs, the time it was read. `?` after the number
    /// of subcategories says that they aren't all here, `-` instead of parents that it lost them.
    public init(_ data: Data) throws {
        var lines = data.split(separator: UInt8(ascii: "\n")).makeIterator()
        guard let head = lines.next().map({ String(decoding: $0, as: UTF8.self).split(separator: "\t") }), head.count == 2,
              head[0] == Self.mark, let date = try? Date(String(head[1]), strategy: .iso8601) else { throw Problem.unreadable }
        self.date = date
        while let line = lines.next() {
            let fields = line.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            guard fields.count == 4 || fields.count == 5, !fields[0].isEmpty, let pages = Self.number(fields[1]) else { throw Problem.unreadable }
            let isOpen = fields[2].last == UInt8(ascii: "?")
            guard let subcategories = Self.number(isOpen ? fields[2].dropLast() : fields[2]) else { throw Problem.unreadable }
            var node = Node(name: String(decoding: fields[0], as: UTF8.self), pages: pages, subcategories: subcategories, isRead: !isOpen)
            if fields[3].elementsEqual("-".utf8) {
                node.isDetached = true
            } else {
                for parent in fields[3].split(separator: UInt8(ascii: " ")) {
                    guard let parent = Self.number(parent) else { throw Problem.unreadable }
                    node.parents.append(parent)
                }
            }
            if fields.count == 5 {
                guard let time = try? Date(String(decoding: fields[4], as: UTF8.self), strategy: .iso8601) else { throw Problem.unreadable }
                node.readAt = time
            }
            guard numbers.updateValue(Int32(nodes.count), forKey: node.name) == nil else { throw Problem.unreadable }
            nodes.append(node)
        }
        guard !nodes.isEmpty else { throw Problem.unreadable }
        for index in nodes.indices {
            for parent in nodes[index].parents {
                guard Int(parent) < nodes.count else { throw Problem.unreadable }
                nodes[Int(parent)].children.append(Int32(index))
            }
        }
    }

    /// Everything that is known, to keep it. Read it again with ``init(_:)``.
    public func data() -> Data {
        var text = "\(Self.mark)\t\(date.formatted(.iso8601))\n"
        for node in nodes {
            text += "\(node.name)\t\(node.pages)\t\(node.subcategories)\(node.isRead ? "" : "?")\t"
            text += node.isDetached ? "-" : node.parents.map(String.init).joined(separator: " ")
            if let time = node.readAt { text += "\t\(time.formatted(.iso8601))" }
            text += "\n"
        }
        return Data(text.utf8)
    }

    private static func number(_ digits: Data) -> Int32? {
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        var value: Int32 = 0
        for digit in digits {
            guard (48...57).contains(digit) else { return nil }
            value = value * 10 + Int32(digit - 48)
        }
        return value
    }
}
