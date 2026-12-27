// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The numbers of a chart that the wiki draws. A title or source that the article writes around it stays text of its own.
public struct Chart: Sendable, Equatable, Codable {
    public struct Series: Sendable, Equatable, Codable {
        public var name: String
        /// How the wiki draws it, such as `bar`, `line` or `pie`.
        public var kind: String
        /// One for each of ``Chart/categories``. Nil where a value is missing.
        public var values: [Double?]
        /// The color the wiki gives it. Nil for the slices of a pie, which have one each.
        public var color: RGBColor?

        public init(name: String, kind: String, values: [Double?], color: RGBColor? = nil) {
            self.name = name
            self.kind = kind
            self.values = values
            self.color = color
        }
    }
    /// What the values belong to, such as years, or the names of the slices of a pie.
    public var categories: [String]
    public var series: [Series]
    /// The names of the axes. Often empty.
    public var categoryAxis, valueAxis: String

    public init(categories: [String], series: [Series], categoryAxis: String = "", valueAxis: String = "") {
        self.categories = categories
        self.series = series
        self.categoryAxis = categoryAxis
        self.valueAxis = valueAxis
    }
}

extension Chart {
    /// Reads the description that a wiki adds to a chart. Nil if its numbers are arranged in another way than known here,
    /// as a chart with wrong numbers is worse than none.
    init?(json: String) {
        guard let page = try? JSONDecoder().decode(Page.self, from: Data(json.utf8)), page.version == 1 else { return nil }
        let spec = page.spec, isPie = spec.series.allSatisfy { $0.type == "pie" }
        guard let first = spec.series.first, !isPie || spec.series.count == 1 else { return nil }
        let names: [String]
        if isPie {
            names = first.data.compactMap(\.name)
        } else {
            guard let axis = spec.xAxis, axis.type == "category", spec.yAxis?.type == "value", let labels = axis.data else { return nil }
            names = labels.map(\.text)
        }
        let colors = page.theme?.color ?? []
        let series = spec.series.enumerated().map { index, item in
            Series(name: item.name ?? "", kind: item.type, values: item.data.map(\.value),
                   color: isPie || !colors.indices.contains(index) ? nil : RGBColor(css: colors[index]))
        }
        guard !names.isEmpty, series.allSatisfy({ $0.values.count == names.count }) else { return nil }
        self.init(categories: names, series: series, categoryAxis: spec.xAxis?.name ?? "", valueAxis: spec.yAxis?.name ?? "")
    }

    private struct Page: Decodable {
        struct Theme: Decodable { let color: [String]? }
        let version: Int, spec: Spec, theme: Theme?
    }
    private struct Spec: Decodable {
        struct Series: Decodable { let type: String, name: String?, data: [Value] }
        struct Axis: Decodable { let type: String?, name: String?, data: [Label]? }
        let series: [Series], xAxis: Axis?, yAxis: Axis?
    }

    /// A number, nothing, or a number with a name.
    private struct Value: Decodable {
        struct Named: Decodable { let name: String, value: Double? }
        let name: String?, value: Double?

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { (name, value) = (nil, nil) }
            else if let number = try? container.decode(Double.self) { (name, value) = (nil, number) }
            else {
                let named = try container.decode(Named.self)
                (name, value) = (named.name, named.value)
            }
        }
    }

    private struct Label: Decodable {
        let text: String

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) { text = String(number) }
            else if let number = try? container.decode(Double.self) { text = String(number) }
            else { text = try container.decode(String.self) }
        }
    }
}
