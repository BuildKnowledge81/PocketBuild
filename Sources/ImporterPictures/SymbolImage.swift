import Foundation
import ImporterBase

/// A custom symbol: one SVG with the same symbol in many weights and sizes, between lines that say where each one goes.
enum SymbolImage {
    /// - Returns: an SVG with only the regular, medium-sized symbol, as large as it is next to normal text.
    static func svg(_ data: Data) throws -> Data {
        let root = try MarkupNode.parse(data)
        var found: [String: MarkupNode] = [:]
        func walk(_ node: MarkupNode) {
            if !node.id.isEmpty, found[node.id] == nil { found[node.id] = node }
            node.children.forEach(walk)
        }
        walk(root)
        /// Where a guide is. It's either a line, or a path such as "M18,76 l800,0".
        func guide(_ name: String, isVertical: Bool) -> Double? {
            guard let line = found[name] else { return nil }
            if let value = line.number(isVertical ? "x1" : "y1") { return value }
            let start = (line["d"] ?? "").split { !($0.isNumber || $0 == "." || $0 == "-") }.prefix(2).compactMap { Double($0) }
            return start.count == 2 ? start[isVertical ? 0 : 1] : nil
        }
        // Newer files only have a few of them, and iOS works out the rest. The small ones are drawn smaller.
        guard let size = ["M", "S"].first(where: { found["Regular-" + $0] != nil }), let symbol = found["Regular-" + size],
              let bottom = guide("Baseline-" + size, isVertical: false), let top = guide("Capline-" + size, isVertical: false), bottom > top else {
            throw ImportError("isn't a symbol")
        }
        let sides = ["left", "right"].compactMap { guide("\($0)-margin-Regular-\(size)", isVertical: true) }
        var left: Double, right: Double
        if sides.count == 2, sides[1] > sides[0] { (left, right) = (sides[0], sides[1]) } else {
            // Without lines at the sides, the symbol starts where it's moved to and is about as wide as it's high.
            guard let start = symbol["transform"]?.split(whereSeparator: { "(), ".contains($0) }).dropFirst(5).first.flatMap({ Double($0) }) else { throw ImportError("isn't a symbol") }
            (left, right) = (start, start + (bottom - top) * 1.6)
        }
        // Symbols can be higher than capital letters, and small parts such as badges can go past the sides.
        (left, right) = (left - (bottom - top) * 0.12, right + (bottom - top) * 0.12)
        let extra = (bottom - top) * 0.5, width = right - left, height = bottom - top + extra * 2
        // They're drawn for text of 100 points, and normal text is 17.
        let scale = 0.17 * (size == "S" ? 1.28 : 1)
        var text = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"\(width * scale)\" height=\"\(height * scale)\" viewBox=\"\(left) \(top - extra) \(width) \(height)\">"
        func collect(_ node: MarkupNode) {
            for child in node.children { if ["style", "defs"].contains(child.name) { write(child, to: &text) } else { collect(child) } }
        }
        collect(root)
        write(symbol, to: &text)
        return Data((text + "</svg>").utf8)
    }

    private static func write(_ node: MarkupNode, to text: inout String) {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var attributes = node.attributes
        // This class is only for looking at the file elsewhere: it shows outlines.
        attributes["class"] = attributes["class"]?.split(separator: " ").filter { $0 != "SFSymbolsPreviewWireframe" }.joined(separator: " ")
        text += "<" + node.name + attributes.sorted { $0.key < $1.key }.map { " \($0.key)=\"\(escaped($0.value))\"" }.joined() + ">"
        text += escaped(node.text.trimmingCharacters(in: .whitespacesAndNewlines))
        for child in node.children { write(child, to: &text) }
        text += "</\(node.name)>"
    }
}
