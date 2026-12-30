import Foundation
import ImporterBase

/// A picture as rows of blue, green, red and alpha, with the colors already multiplied by the alpha.
struct Bitmap: Equatable {
    let width: Int, height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) { (self.width, self.height, self.pixels) = (width, height, pixels) }

    init(_ image: PNGImage) {
        var pixels = image.pixels
        pixels.withUnsafeMutableBufferPointer { p in
            for i in stride(from: 0, to: p.count, by: 4) {
                let a = Int(p[i + 3]), red = p[i]
                p[i] = UInt8((Int(p[i + 2]) * a + 127) / 255)
                p[i + 1] = UInt8((Int(p[i + 1]) * a + 127) / 255)
                p[i + 2] = UInt8((Int(red) * a + 127) / 255)
            }
        }
        self.init(width: image.width, height: image.height, pixels: pixels)
    }

    var isOpaque: Bool {
        pixels.withUnsafeBufferPointer { p in !stride(from: 3, to: p.count, by: 4).contains { p[$0] != 255 } }
    }

    /// Puts another picture of the same size on top.
    mutating func add(_ other: Bitmap) {
        guard other.width == width, other.height == height else { return }
        pixels.withUnsafeMutableBufferPointer { p in
            other.pixels.withUnsafeBufferPointer { q in
                for i in stride(from: 0, to: p.count, by: 4) {
                    let rest = 255 - Int(q[i + 3])
                    for c in i..<(i + 4) { p[c] = UInt8(min(255, Int(q[c]) + (Int(p[c]) * rest + 127) / 255)) }
                }
            }
        }
    }
}

/// Pictures that are made of layers, which move a little when they're selected on an Apple TV.
struct LayeredImage {
    struct Version { let scale: Int, file: URL }
    struct Layer { let name: String, versions: [Version] }
    let name: String
    /// From the back to the front.
    let layers: [Layer]
}

/// Writes the compiled asset catalog (`Assets.car`) that Apple's `actool` makes. iPhones find pictures and icons that are ordinary
/// files, but Apple TVs only accept app icons in this format. It isn't documented, so this follows what Xcode 26.5 makes of
/// Examples/TVIcon: a "BOM" file with a list of names, and for each version of a picture a description followed by its pixels.
struct CompiledCatalog {
    private struct Entry { let scale: Int, idiom: UInt16, isDark: Bool, id: UInt16, part: UInt16, data: Data }
    private var entries: [Entry] = []
    private var identifiers: [String: UInt16] = [:]
    private var colors: Set<String> = []
    let system: String, platform: Platform

    /// - Parameter system: the oldest version of the system that the app is for.
    init(system: String, platform: Platform = .appleTV) { (self.system, self.platform) = (system, platform) }

    var isEmpty: Bool { entries.isEmpty }
    func has(_ name: String) -> Bool { identifiers[name] != nil }
    /// More would need an index with several pages.
    var isFull: Bool { entries.count > 480 }

    private enum Part { static let picture: UInt16 = 0xb5, flat: UInt16 = 0xd0, glow: UInt16 = 0xd1, color: UInt16 = 0xd9 }
    private enum Idiom { static let any: UInt16 = 0, tv: UInt16 = 3 }

    private mutating func identifier(_ name: String) -> UInt16 {
        if let known = identifiers[name] { return known }
        var hash = name.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        while hash & 0xffff == 0 || identifiers.values.contains(UInt16(hash & 0xffff)) { hash &+= 1 }
        identifiers[name] = UInt16(hash & 0xffff)
        return UInt16(hash & 0xffff)
    }

    private mutating func add(_ name: String, scale: Int, idiom: UInt16, part: UInt16, _ data: Data) {
        entries.append(Entry(scale: scale, idiom: idiom, isDark: false, id: identifier(name), part: part, data: data))
    }

    // MARK: Colors

    mutating func add(_ color: AssetCatalog.NamedColor) {
        guard !has(color.name) else { return }
        colors.insert(color.name)
        let id = identifier(color.name)
        for (parts, isDark) in [(color.light, false), (color.dark, true)] {
            guard let parts else { continue }
            // Colors that ordinary screens can't show are described in the numbers for screens that can.
            let isWide = parts.contains { !(0...1).contains($0) }, values = isWide ? SystemColors.toDisplayP3(parts) : parts
            var contents = Data("RLOC".utf8) + Data(little: 1, isWide ? 3 : 1, UInt32(values.count))
            for value in values {
                let bits = Double(Float(value)).bitPattern
                contents += Data(little: UInt32(truncatingIfNeeded: bits), UInt32(bits >> 32))
            }
            let details = Self.detail(0x3ec, Data(count: 8)) + Self.detail(0x3ee, Data(little: 1))
            entries.append(Entry(scale: 1, idiom: Idiom.any, isDark: isDark, id: id, part: Part.color,
                                 data: Self.rendition(name: color.name, flags: 0, width: 0, height: 0, scale: 0, pixels: "\0\0\0\0", space: 0, layout: 1009,
                                                      details: details, contents: contents)))
        }
    }

    // MARK: Pictures

    mutating func add(_ name: String, file: String, scale: Int, _ image: Bitmap) {
        add(name, scale: scale, idiom: Idiom.tv, part: Part.picture, Self.picture(image, file: file, scale: scale, isWhole: false))
    }

    /// - Parameters:
    ///   - layers: the names of the layers, which have to be added too, from the back to the front.
    ///   - size: in points.
    ///   - flat: all layers in one picture, for each scale.
    mutating func add(_ name: String, layers: [String], size: (width: Int, height: Int), flat: [(scale: Int, image: Bitmap)]) {
        var list = Data(little: UInt32(layers.count), 0)
        for layer in layers {
            // Its place, its size, how to mix it with the ones below (normally), how visible it is (completely), and where to find it.
            list += Data(little: 0, 0, 0, UInt32(size.width), UInt32(size.height), 0, Float(1).bitPattern, 16)
            list += Data(little: [1, 0x55, 2, Part.picture, 17, identifier(layer), 0, 0] as [UInt16])
        }
        let count = Data(little: UInt32(layers.count), 0), kind = Data("public.layeredimage\0".utf8)
        let details = Self.detail(0x3f4, list)
            + Self.detail(0x3fc, count + layers.map { _ in Data(little: 0, 0, 1) + [0] }.joined())
            + Self.detail(0x3fd, count + Data(count: 20 * layers.count))
            + Self.detail(0x3ec, Data(little: 0, Float(1).bitPattern))
            + Self.detail(0x3ed, Data(little: UInt32(kind.count), 0) + kind)
            + Self.detail(0x3ee, Data(little: 1))
        add(name, scale: 1, idiom: Idiom.any, part: Part.picture,
            Self.rendition(name: "Contents.json", flags: 0, width: size.width, height: size.height, scale: 1, pixels: "ATAD", space: 0, layout: 1002,
                           details: details, contents: Data("DWAR".utf8) + Data(little: 0, 0)))
        for (scale, image) in flat {
            add(name, scale: scale, idiom: Idiom.tv, part: Part.flat, Self.picture(image, file: "ZZZZFlattenedImage-\(scale).1.0-gamut0", scale: scale, isWhole: true))
            add(name, scale: scale, idiom: Idiom.tv, part: Part.glow, Self.glow(image, scale: scale))
        }
    }

    private static func detail(_ kind: UInt32, _ data: Data) -> Data { Data(little: kind, UInt32(data.count)) + data }

    private static func rendition(name: String, flags: UInt32, width: Int, height: Int, scale: Int, pixels: String, space: UInt32, layout: UInt16,
                                  details: Data, contents: Data) -> Data {
        var data = Data("ISTC".utf8) + Data(little: 1, flags, UInt32(width), UInt32(height), UInt32(scale * 100))
        data += Data(pixels.utf8) + Data(little: space, 0) + Data(little: [layout, 0] as [UInt16])
        data += Data(name.utf8.prefix(127)).padded(to: 128)
        return data + Data(little: UInt32(details.count), 1, 0, UInt32(contents.count)) + details + contents
    }

    /// - Parameter isWhole: whether it's all layers in one, which Xcode describes a little differently.
    private static func picture(_ image: Bitmap, file: String, scale: Int, isWhole: Bool) -> Data {
        let size = Data(little: UInt32(image.width), UInt32(image.height))
        let details = detail(0x3e9, Data(little: 1, 0, 0) + (isWhole ? Data(count: 8) : size))
            + (isWhole ? Data() : detail(0x3eb, Data(little: 1, 0, 0, 0, 0) + size))
            + detail(0x3ec, Data(little: 0, Float(1).bitPattern)) + detail(0x3ee, Data(little: 1)) + detail(0x3ef, Data(little: UInt32(image.width * 4)))
        // Large pictures are in several pieces.
        let most = max(1, min((image.height + 2) / 3, (1 << 20) / max(1, image.width)))
        var pieces: [Data] = []
        for start in stride(from: 0, to: image.height, by: most) {
            let rows = min(most, image.height - start), row = image.width * 4
            let packed = pack(Data(image.pixels[(start * row)..<((start + rows) * row)]))
            pieces.append(Data("KCBC".utf8) + Data(little: 0, 0, UInt32(rows), UInt32(packed.count)) + packed)
        }
        let contents = Data("MLEC".utf8) + Data(little: image.isOpaque ? 3 : 1, 4, UInt32(pieces.count)) + pieces.joined()
        return rendition(name: file, flags: isWhole ? 0 : 0x10, width: image.width, height: image.height, scale: scale, pixels: "BGRA", space: 1,
                         layout: isWhole ? 0 : 12, details: details, contents: contents)
    }

    /// Compressed as LZFSE.
    private static func pack(_ data: Data) -> Data {
        #if canImport(Darwin)
        if let packed = try? (data as NSData).compressed(using: .lzfse) { return packed as Data }
        #endif
        // The format also allows data as it is.
        return Data("bvx-".utf8) + Data(little: UInt32(data.count)) + data + Data("bvx$".utf8)
    }

    /// The soft light around a picture: a tiny, half visible copy of it with blurred edges, a little lower than the picture itself.
    private static func glow(_ image: Bitmap, scale: Int) -> Data {
        let cell = 32, edge = 40 * scale, width = image.width + edge * 2, height = image.height + edge * 2
        let across = (width + cell - 1) / cell, down = (height + cell - 1) / cell, shown = max(1, image.height - edge * 2)
        var values = [Float](repeating: 0, count: across * down * 4)
        image.pixels.withUnsafeBufferPointer { p in
            // Every fourth pixel is enough for something this blurry.
            for y in stride(from: 0, to: shown, by: 4) {
                let row = y * image.height / shown * image.width
                for x in stride(from: 0, to: image.width, by: 4) {
                    let to = ((y + edge) / cell * across + (x + edge) / cell) * 4
                    for c in 0..<4 { values[to + c] += Float(p[(row + x) * 4 + c]) }
                }
            }
        }
        // 64 pixels were added to each cell. Half visible is a quarter of the numbers there are.
        let half = Float(16192) / 255 / Float(cell / 4 * (cell / 4))
        for i in values.indices { values[i] *= half }
        for _ in 0..<(scale * 2 - 2) {
            for (step, isInside) in [(4, { (i: Int, o: Int) in i / 4 / across == o / 4 / across }), (across * 4, { _, _ in true })] as [(Int, (Int, Int) -> Bool)] {
                let old = values
                for i in old.indices {
                    let a = i - step >= 0 && isInside(i, i - step) ? old[i - step] : 0, b = i + step < old.count && isInside(i, i + step) ? old[i + step] : 0
                    values[i] = (a + old[i] * 2 + b) / 4
                }
            }
        }
        let small = Data(little: [UInt16(width), UInt16(height)] as [UInt16]) + Data(little: UInt32(cell), 0x3f39bdb7) + Data(little: values.map { UInt16($0) })
        let details = detail(0x3e9, Data(little: 1, 0, 0, 0, 0)) + detail(0x3ec, Data(little: 0, Float(1).bitPattern)) + detail(0x3ee, Data(little: 1)) + detail(0x3ef, Data(little: UInt32(width * 4)))
        return rendition(name: "ZZZZRadiosityImage-\(scale).0.0", flags: 0, width: width, height: height, scale: scale, pixels: "BGRA", space: 1, layout: 0,
                         details: details, contents: Data("MLEC".utf8) + Data(little: 0, 6, UInt32(small.count)) + small)
    }

    // MARK: The file

    var data: Data {
        var store = Store()
        // What tells versions of a picture or color apart. Xcode lists light or dark for Apple TVs only if something has a dark version.
        enum Kind: UInt32 { case element = 1, part = 2, appearance = 7, state = 10, scale = 12, language = 13, idiom = 15, model = 16, identifier = 17 }
        let hasDark = self.entries.contains(where: \.isDark)
        let kinds: [Kind] = platform == .appleTV ? (hasDark ? [.appearance] : []) + [.scale, .idiom, .model, .identifier, .element, .part, .state]
            : [.appearance, .language, .scale, .idiom, .model, .identifier, .element, .part]
        func key(_ entry: Entry) -> [UInt16] {
            kinds.map { kind in
                switch kind {
                case .appearance: entry.isDark ? 1 : 0
                case .scale: UInt16(entry.scale)
                case .idiom: entry.idiom
                case .identifier: entry.id
                case .element: 0x55
                case .part: entry.part
                case .language, .model, .state: 0
                }
            }
        }
        let entries = entries.map { (key: Data(little: key($0)), data: $0.data) }.sorted { $0.key.lexicographicallyPrecedes($1.key) }
        let names = identifiers.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }

        var header = Data("RATC".utf8) + Data(little: 975, 17, 0, UInt32(entries.count))
        header += Data("@(#)PROGRAM:CoreUI  PROJECT:CoreUI-975\n".utf8).padded(to: 128) + Data("PocketBuild".utf8).padded(to: 256)
        header += Data(count: 20) + Data(little: 2, 1, 2)
        store.add("CARHEADER", header)
        store.addTree("RENDITIONS", keys: entries.map(\.key), values: entries.map(\.data), keySize: kinds.count * 2)
        store.addTree("FACETKEYS", keys: names.map { Data($0.key.utf8) }, values: names.map {
            Data(little: [0, 0, 3, 1, 0x55, 2, colors.contains($0.key) ? Part.color : Part.picture, 17, $0.value] as [UInt16])
        })
        if hasDark {
            store.addTree("APPEARANCEKEYS", keys: [Data("UIAppearanceAny".utf8), Data("UIAppearanceDark".utf8)], values: [Data(count: 2), Data([1, 0])])
        } else {
            store.addTree("APPEARANCEKEYS", keys: [Data("UIAppearanceAny".utf8)], values: [Data(count: 2)], keySize: 15)
        }
        store.add("KEYFORMAT", Data("tmfk".utf8) + Data(little: 0, UInt32(kinds.count)) + kinds.map { Data(little: $0.rawValue) }.joined())
        store.add("EXTENDED_METADATA", Data("META".utf8) + Data(count: 256) + Data(system.utf8).padded(to: 256) + Data((platform == .appleTV ? "atv" : "ios").utf8).padded(to: 256) + Data("PocketBuild".utf8).padded(to: 256))
        // Which versions there may be of each, as bits.
        let ids = identifiers.values.sorted()
        store.addTree("BITMAPKEYS", numbers: ids.map(UInt32.init), values: ids.map { id in
            let own = self.entries.filter { $0.id == id }
            return Data(little: 1, 0, UInt32(kinds.count * 4 + 4), UInt32(kinds.count)) + kinds.map { kind in
                switch kind {
                case .scale: Data(little: own.reduce(0) { $0 | 1 << UInt32($1.scale) })
                case .idiom: Data(little: own.reduce(0) { $0 | 1 << UInt32($1.idiom) })
                case .language, .model, .state: Data(little: 1)
                case .appearance, .identifier, .element, .part: Data(little: .max)
                }
            }.joined()
        })
        return store.data
    }

    /// Apple's old "bill of materials" format: numbered blocks, some with a name. Its own numbers have the big end first.
    private struct Store {
        private var blocks: [Data] = [Data()], names: [(String, Int)] = []

        private mutating func block(_ data: Data) -> Int { blocks.append(data); return blocks.count - 1 }
        mutating func add(_ name: String, _ data: Data) { names.append((name, block(data))) }

        mutating func addTree(_ name: String, keys: [Data], values: [Data], keySize: Int? = nil) {
            let list = zip(keys, values).map { (value: block($1), key: block($0)) }
            addTree(name, list, isNumbered: false, pageSize: 4096, keySize: keySize.map(UInt32.init) ?? .max, copies: keySize == nil ? [] : keys)
        }
        mutating func addTree(_ name: String, numbers: [UInt32], values: [Data]) {
            addTree(name, zip(numbers, values).map { (value: block($1), key: Int($0)) }, isNumbered: true, pageSize: 1024, keySize: 0, copies: [])
        }
        private mutating func addTree(_ name: String, _ list: [(value: Int, key: Int)], isNumbered: Bool, pageSize: Int, keySize: UInt32, copies: [Data]) {
            var page = Data([0, 1]) + Data([UInt8(list.count >> 8), UInt8(list.count & 255)]) + Data(big: 0, 0)
            for (value, key) in list { page += Data(big: UInt32(value), UInt32(key)) }
            // Keys that all have the same size are also here, so they're found faster.
            page += Data(count: 4) + copies.joined()
            let size = max(pageSize, 16 + 8 * list.count) + copies.reduce(0) { $0 + $1.count }
            let first = block(page.padded(to: size))
            add(name, Data("tree".utf8) + Data(big: 1, UInt32(first), UInt32(pageSize), UInt32(list.count)) + [isNumbered ? 1 : 0] + Data(big: keySize, 0))
        }

        var data: Data {
            var body = Data(count: 512), places: [(Int, Int)] = []
            for block in blocks {
                places.append(block.isEmpty ? (0, 0) : (body.count, block.count))
                body += block
                body += Data(count: (16 - body.count % 16) % 16)
            }
            var variables = Data(big: UInt32(names.count))
            for (name, index) in names { variables += Data(big: UInt32(index)) + [UInt8(name.utf8.count)] + Data(name.utf8) }
            var index = Data(big: UInt32(places.count))
            for (place, size) in places { index += Data(big: UInt32(place), UInt32(size)) }
            index += Data(count: 20)
            let variablesPlace = body.count
            body += variables + Data(count: (16 - variables.count % 16) % 16)
            let header = Data("BOMStore".utf8) + Data(big: 1, UInt32(blocks.count - 1), UInt32(body.count), UInt32(index.count), UInt32(variablesPlace), UInt32(variables.count))
            body.replaceSubrange(0..<header.count, with: header)
            return body + index
        }
    }
}

private extension Data {
    init(little values: UInt32...) { self.init(values.flatMap { v in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: v >> $0) } }) }
    init(little values: [UInt16]) { self.init(values.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }) }
    init(big values: UInt32...) { self.init(values.flatMap { v in [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) } }) }
    func padded(to size: Int) -> Data { self + Data(count: Swift.max(0, size - count)) }
}
