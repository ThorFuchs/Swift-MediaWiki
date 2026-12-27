// SPDX-License-Identifier: Apache-2.0
import Foundation

extension Coordinates {
    /// Reads the address of GeoHack, to which wikis link their positions. Its `params` look like
    /// `48.858_N_2.294_E_type:building`, `48_51_29.6_N_2_17_40.2_E` or `48.858;2.294`.
    init?(geoHack address: String) {
        guard let query = address.split(separator: "?", maxSplits: 1).dropFirst().first,
              let item = query.split(separator: "&").first(where: { $0.hasPrefix("params=") }),
              let params = item.dropFirst("params=".count).removingPercentEncoding else { return nil }
        let parts = params.split(whereSeparator: { $0 == "_" || $0 == " " })
        let position = parts.prefix { !$0.contains(":") }
        let latitude: Double, longitude: Double
        if let pair = position.first?.split(separator: ";"), pair.count == 2 {
            guard let first = Self.number(pair[0]), let second = Self.number(pair[1]) else { return nil }
            (latitude, longitude) = (first, second)
        } else {
            guard let middle = position.firstIndex(where: { $0 == "N" || $0 == "S" }),
                  let end = position[middle...].firstIndex(where: { $0 == "E" || $0 == "W" }),
                  let first = Self.degrees(position[..<middle]),
                  let second = Self.degrees(position[position.index(after: middle)..<end]) else { return nil }
            latitude = position[middle] == "S" ? -first : first
            longitude = position[end] == "W" ? -second : second
        }
        // Other bodies also count longitude from 0 to 360.
        guard abs(latitude) <= 90, abs(longitude) <= 360 else { return nil }
        let globe = parts.first { $0.hasPrefix("globe:") }?.dropFirst("globe:".count).lowercased() ?? ""
        self.init(latitude: latitude, longitude: longitude, globe: globe.isEmpty ? "earth" : globe)
    }

    /// Degrees, minutes and seconds. The last two may be missing.
    private static func degrees(_ parts: ArraySlice<Substring>) -> Double? {
        let values = parts.compactMap(number)
        guard values.count == parts.count, (1...3).contains(values.count), values.allSatisfy({ $0 >= 0 }) || values.count == 1,
              values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return values.reversed().reduce(0) { $0 / 60 + $1 }
    }

    private static func number(_ text: Substring) -> Double? { Double(text).flatMap { $0.isFinite ? $0 : nil } }
}
