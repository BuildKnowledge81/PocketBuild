import Foundation
import ImporterBase

/// Colors in asset catalogs that aren't plain numbers.
enum SystemColors {
    /// The names that Apple's own colors have in asset catalogs, without "Color" at the end, and how they look in light mode.
    static let values: [String: [Double]] = {
        func rgb(_ r: Double, _ g: Double, _ b: Double, _ alpha: Double = 1) -> [Double] { [r / 255, g / 255, b / 255, alpha] }
        return [
            "systemRed": rgb(255, 59, 48), "systemOrange": rgb(255, 149, 0), "systemYellow": rgb(255, 204, 0), "systemGreen": rgb(52, 199, 89),
            "systemTeal": rgb(48, 176, 199), "systemBlue": rgb(0, 122, 255), "systemIndigo": rgb(88, 86, 214), "systemPurple": rgb(175, 82, 222),
            "systemPink": rgb(255, 45, 85), "systemBrown": rgb(162, 132, 94), "systemGray": rgb(142, 142, 147), "systemGray2": rgb(174, 174, 178),
            "systemGray3": rgb(199, 199, 204), "systemGray4": rgb(209, 209, 214), "systemGray5": rgb(229, 229, 234), "systemGray6": rgb(242, 242, 247),
            "label": rgb(0, 0, 0), "secondaryLabel": rgb(60, 60, 67, 0.6), "tertiaryLabel": rgb(60, 60, 67, 0.3), "quaternaryLabel": rgb(60, 60, 67, 0.18),
            "link": rgb(0, 122, 255), "placeholderText": rgb(60, 60, 67, 0.3), "separator": rgb(60, 60, 67, 0.29), "opaqueSeparator": rgb(198, 198, 200),
            "systemBackground": rgb(255, 255, 255), "secondarySystemBackground": rgb(242, 242, 247), "tertiarySystemBackground": rgb(255, 255, 255),
            "systemGroupedBackground": rgb(242, 242, 247), "secondarySystemGroupedBackground": rgb(255, 255, 255),
            "tertiarySystemGroupedBackground": rgb(242, 242, 247), "groupTableViewBackground": rgb(242, 242, 247),
            "systemFill": rgb(120, 120, 128, 0.2), "secondarySystemFill": rgb(120, 120, 128, 0.16), "tertiarySystemFill": rgb(118, 118, 128, 0.12),
            "quaternarySystemFill": rgb(116, 116, 128, 0.08), "darkText": rgb(0, 0, 0), "lightText": rgb(255, 255, 255, 0.6),
        ]
    }()

    /// These two are newer than the oldest iOS an app can be for, so they're made from numbers: for light mode, and for dark mode.
    static let newer: [String: ([Double], [Double])] = [
        "systemMint": ([0, 199 / 255, 190 / 255, 1], [99 / 255, 230 / 255, 226 / 255, 1]),
        "systemCyan": ([50 / 255, 173 / 255, 230 / 255, 1], [100 / 255, 210 / 255, 1, 1]),
    ]

    /// Apple TVs don't have the colors for backgrounds and fills, so there they're only numbers.
    static func isInSystem(_ name: String) -> Bool {
        Platform.current == .iPhone || !name.lowercased().hasSuffix("background") && !name.lowercased().hasSuffix("fill")
            && !["systemGray2", "systemGray3", "systemGray4", "systemGray5", "systemGray6", "lightText", "darkText"].contains(name)
    }

    static func has(_ name: String) -> Bool { values[name] != nil || newer[name] != nil }

    /// The same color as numbers for sRGB, which is what `UIColor(red:green:blue:alpha:)` takes. They can be below 0 or above 1.
    static func fromDisplayP3(_ color: [Double]) -> [Double] {
        convert(color, [[1.2249401, -0.2249402, 0], [-0.0420569, 1.0420571, 0], [-0.0196376, -0.0786361, 1.0982735]])
    }
    static func toDisplayP3(_ color: [Double]) -> [Double] {
        convert(color, [[0.8224620, 0.1775380, 0], [0.0331942, 0.9668058, 0], [0.0170826, 0.0723974, 0.9105199]])
    }

    private static func convert(_ color: [Double], _ rows: [[Double]]) -> [Double] {
        func curve(_ x: Double, _ change: (Double) -> Double) -> Double { x < 0 ? -change(-x) : change(x) }
        let p = color.prefix(3).map { curve($0) { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) } }
        let rgb = rows.map { row in curve(zip(row, p).map { $0 * $1 }.reduce(0, +)) { $0 <= 0.0031308 ? $0 * 12.92 : 1.055 * pow($0, 1 / 2.4) - 0.055 } }
        return rgb.map { ($0 * 100_000).rounded() / 100_000 } + color.dropFirst(3)
    }
}
