import Foundation
import ImporterBase

/// An app icon made with Icon Composer: a folder with pictures, and a file that says how they're stacked.
/// It's drawn flat, because only iOS itself can add the look of glass, and only to icons in Apple's private format.
package struct IconDrawing {
    struct Color: Equatable {
        /// Red, green, blue and alpha.
        var values: [Double]
        /// Whether the values are for the wider range of colors that newer screens have.
        var isWide = false
    }
    struct Fill {
        /// One color, or the colors of a gradient.
        var colors: [Color]
        /// Where the gradient starts and stops, as parts of the width and the height from the top.
        var start: (x: Double, y: Double) = (0.5, 0), stop: (x: Double, y: Double) = (0.5, 1)
    }
    struct Layer {
        let name: String, type: String, data: Data
        /// How far its middle is from the middle of the icon, to the right and down.
        let x: Double, y: Double
        let scale: Double, opacity: Double, blend: String
        /// Replaces the picture's own colors.
        let fill: Fill?
    }

    /// The width and height that positions are for.
    static let side = 1024.0
    private(set) var background: Fill
    /// From the back to the front.
    private(set) var layers: [Layer] = []

    package init(_ folder: URL) throws {
        let name = folder.lastPathComponent
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("icon.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ImportError("The icon \(name) can't be read") }
        background = Self.fill(Self.value("fill", in: json)) ?? Self.light
        for group in (json["groups"] as? [[String: Any]] ?? []).reversed() where Self.value("hidden", in: group) as? Bool != true {
            let outer = Self.position(group), groupOpacity = Self.number(Self.value("opacity", in: group)) ?? 1
            let groupBlend = Self.value("blend-mode", in: group) as? String ?? "normal"
            for layer in (group["layers"] as? [[String: Any]] ?? []).reversed() where Self.value("hidden", in: layer) as? Bool != true {
                guard let image = Self.value("image-name", in: layer) as? String, !image.contains("/"),
                      let data = try? Data(contentsOf: folder.appendingPathComponent("Assets/" + image)) else { throw ImportError("The icon \(name) is missing one of its pictures") }
                let inner = Self.position(layer), blend = Self.value("blend-mode", in: layer) as? String ?? "normal"
                layers.append(Layer(name: image, type: URL(fileURLWithPath: image).pathExtension.lowercased(), data: data,
                                    x: outer.x + inner.x * outer.scale, y: outer.y + inner.y * outer.scale, scale: outer.scale * inner.scale,
                                    opacity: groupOpacity * (Self.number(Self.value("opacity", in: layer)) ?? 1),
                                    blend: blend == "normal" ? groupBlend : blend, fill: Self.fill(Self.value("fill", in: layer))))
            }
        }
    }

    private static let light = Fill(colors: [Color(values: [1, 1, 1, 1]), Color(values: [0.93, 0.93, 0.94, 1])])
    private static let dark = Fill(colors: [Color(values: [0.19, 0.19, 0.2, 1]), Color(values: [0.06, 0.06, 0.07, 1])])

    /// A setting can have different values for a watch, and for a dark or tinted home screen. This is the normal one on a phone.
    private static func value(_ key: String, in item: [String: Any]) -> Any? {
        var best: (value: Any?, rank: Int) = (item[key], -1)
        for choice in item[key + "-specializations"] as? [[String: Any]] ?? [] {
            let appearance = choice["appearance"] as? String, idiom = choice["idiom"] as? String
            guard appearance == nil || appearance == "light", idiom == nil || idiom == "square" else { continue }
            let rank = (appearance == nil ? 0 : 1) + (idiom == nil ? 0 : 1)
            if rank > best.rank { best = (choice["value"], rank) }
        }
        return best.value
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private static func position(_ item: [String: Any]) -> (x: Double, y: Double, scale: Double) {
        let place = value("position", in: item) as? [String: Any]
        let offset = (place?["translation-in-points"] as? [Any] ?? []).map { number($0) ?? 0 }
        return (offset.first ?? 0, offset.count > 1 ? offset[1] : 0, number(place?["scale"]) ?? 1)
    }

    /// Reads a color such as "display-p3:0.1,0.2,0.3,1.0" or "gray:0.5,1.0".
    static func color(_ text: String) -> Color? {
        let parts = text.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let values = parts[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if values.count == 2 { return Color(values: [values[0], values[0], values[0], values[1]]) }
        return values.count == 4 ? Color(values: values, isWide: parts[0].hasSuffix("display-p3")) : nil
    }

    private static func fill(_ value: Any?) -> Fill? {
        if let name = value as? String { return name == "system-light" ? light : name == "system-dark" ? dark : nil }
        guard let value = value as? [String: Any] else { return nil }
        if let solid = (value["solid"] as? String).flatMap(color) { return Fill(colors: [solid]) }
        var fill: Fill
        if let one = (value["automatic-gradient"] as? String).flatMap(color) {
            // A slightly lighter top.
            fill = Fill(colors: [Color(values: one.values.prefix(3).map { $0 + (1 - $0) * 0.2 } + [one.values[3]], isWide: one.isWide), one])
        } else if let colors = (value["linear-gradient"] as? [String])?.compactMap(color), !colors.isEmpty {
            fill = Fill(colors: colors)
        } else { return nil }
        func point(_ key: String) -> (x: Double, y: Double)? {
            let point = (value["orientation"] as? [String: Any])?[key] as? [String: Any]
            guard let x = number(point?["x"]), let y = number(point?["y"]) else { return nil }
            return (x, y)
        }
        if let start = point("start"), let stop = point("stop") { (fill.start, fill.stop) = (start, stop) }
        return fill
    }
}
