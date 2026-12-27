// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Pictures and colored areas that make one picture only together, such as the shirt, shorts and socks of a football kit.
public struct Drawing: Sendable, Equatable, Codable {
    /// A part with its place as shares of the width and height of the drawing, from the upper left corner.
    public struct Part: Sendable, Equatable, Codable {
        public var x, y, width, height: Double
        /// Fills the part, below ``picture``.
        public var color: RGBColor?
        public var picture: Media?

        public init(x: Double, y: Double, width: Double, height: Double, color: RGBColor? = nil, picture: Media? = nil) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.color = color
            self.picture = picture
        }
    }
    /// The size at which the article shows it.
    public var displayWidth, displayHeight: Double
    /// From the lowest to the one on top.
    public var parts: [Part]

    public init(displayWidth: Double, displayHeight: Double, parts: [Part]) {
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.parts = parts
    }
}

/// A color as the article names it, each part from 0 to 255. Meant for a light background.
public struct RGBColor: Sendable, Hashable, Codable {
    public var red, green, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads `#rgb`, `#rrggbb` and the sixteen basic names of CSS. Nil for all else, such as variables and `transparent`.
    init?(css text: String) {
        let text = text.lowercased()
        var digits = Substring(Self.names[text] ?? text)
        guard digits.popFirst() == "#", digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        if digits.count == 3 { digits = Substring(digits.map { "\($0)\($0)" }.joined()) }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16), green: UInt8(value >> 8 & 0xFF), blue: UInt8(value & 0xFF))
    }

    private static let names = [
        "black": "#000000", "silver": "#c0c0c0", "gray": "#808080", "white": "#ffffff", "maroon": "#800000", "red": "#ff0000",
        "purple": "#800080", "fuchsia": "#ff00ff", "green": "#008000", "lime": "#00ff00", "olive": "#808000", "yellow": "#ffff00",
        "navy": "#000080", "blue": "#0000ff", "teal": "#008080", "aqua": "#00ffff",
    ]
}
