import Foundation
import ImporterBase

/// Just enough PNG support to shrink an app icon, in plain Swift so it behaves the same everywhere.
package struct PNGImage: Equatable {
    var width: Int
    var height: Int
    /// Red, green, blue, alpha for each pixel.
    var pixels: [UInt8]

    private static let bad = ImportError("The app icon is damaged or isn't a PNG")

    init(width: Int, height: Int, pixels: [UInt8]) {
        (self.width, self.height, self.pixels) = (width, height, pixels)
    }

    package init(_ data: Data) throws {
        let b = [UInt8](data)
        guard b.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw Self.bad }
        func u32(_ o: Int) -> Int { (0..<4).reduce(0) { $0 << 8 | Int(b[o + $1]) } }
        var header: [UInt8] = [], palette: [UInt8] = [], transparent: [UInt8] = [], packed: [UInt8] = []
        var o = 8
        while o + 12 <= b.count {
            let size = u32(o), type = String(decoding: b[(o + 4)..<(o + 8)], as: UTF8.self)
            guard o + 12 + size <= b.count else { throw Self.bad }
            let body = b[(o + 8)..<(o + 8 + size)]
            switch type {
            case "IHDR": header = Array(body)
            case "PLTE": palette = Array(body)
            case "tRNS": transparent = Array(body)
            case "IDAT": packed += body
            default: break
            }
            if type == "IEND" { break }
            o += 12 + size
        }
        guard header.count == 13, packed.count > 6 else { throw Self.bad }
        let w = header[0..<4].reduce(0) { $0 << 8 | Int($1) }, h = header[4..<8].reduce(0) { $0 << 8 | Int($1) }
        let depth = Int(header[8]), kind = header[9]
        guard (1...8192).contains(w), (1...8192).contains(h) else { throw Self.bad }
        guard header[12] == 0 else { throw ImportError("Interlaced PNG app icons aren't supported") }
        guard let channels = [0: 1, 2: 3, 3: 1, 4: 2, 6: 4][kind],
              depth == 8 || (depth == 16 && kind != 3) || (depth < 8 && [1, 2, 4].contains(depth) && channels == 1) else { throw Self.bad }

        let step = max(1, channels * depth / 8), stride = (w * channels * depth + 7) / 8
        var raw = try Inflate.decode(packed[2...], expectedSize: (stride + 1) * h)
        guard raw.count == (stride + 1) * h else { throw Self.bad }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let row = y * (stride + 1) + 1, filter = raw[row - 1]
            guard filter < 5 else { throw Self.bad }
            for x in 0..<stride where filter != 0 {
                let left = x >= step ? Int(raw[row + x - step]) : 0
                let up = y > 0 ? Int(raw[row + x - stride - 1]) : 0
                let corner = y > 0 && x >= step ? Int(raw[row + x - stride - 1 - step]) : 0
                let guess: Int
                switch filter {
                case 1: guess = left
                case 2: guess = up
                case 3: guess = (left + up) / 2
                default:
                    let p = left + up - corner, a = abs(p - left), b = abs(p - up), c = abs(p - corner)
                    guess = a <= b && a <= c ? left : b <= c ? up : corner
                }
                raw[row + x] = UInt8(truncatingIfNeeded: Int(raw[row + x]) + guess)
            }
            for x in 0..<w {
                /// One channel of this pixel. 16-bit values keep their high byte.
                func sample(_ c: Int) -> UInt8 {
                    if depth >= 8 { return raw[row + (x * channels + c) * depth / 8] }
                    return raw[row + x * depth / 8] >> (8 - depth - x * depth % 8) & UInt8(1 << depth - 1)
                }
                let to = (y * w + x) * 4
                switch kind {
                case 3:
                    let i = Int(sample(0))
                    guard i * 3 + 2 < palette.count else { throw Self.bad }
                    for c in 0..<3 { out[to + c] = palette[i * 3 + c] }
                    if i < transparent.count { out[to + 3] = transparent[i] }
                case 0, 4:
                    let gray = depth < 8 ? UInt8(Int(sample(0)) * 255 / (1 << depth - 1)) : sample(0)
                    for c in 0..<3 { out[to + c] = gray }
                    if kind == 4 { out[to + 3] = sample(1) }
                default:
                    for c in 0..<channels { out[to + c] = sample(c) }
                }
            }
        }
        self.init(width: w, height: h, pixels: out)
    }

    /// Resizes by averaging every source pixel that each new pixel covers.
    package func resized(to w: Int, _ h: Int) -> PNGImage {
        func span(_ i: Int, _ new: Int, _ old: Int) -> Range<Int> {
            let start = i * old / new
            return start..<max(start + 1, (i + 1) * old / new)
        }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                var sum = [0, 0, 0], alpha = 0, n = 0
                for sy in span(y, h, height) {
                    for sx in span(x, w, width) {
                        let i = (sy * width + sx) * 4, a = Int(pixels[i + 3])
                        for c in 0..<3 { sum[c] += Int(pixels[i + c]) * a }
                        alpha += a
                        n += 1
                    }
                }
                let to = (y * w + x) * 4
                if alpha > 0 { for c in 0..<3 { out[to + c] = UInt8((sum[c] + alpha / 2) / alpha) } }
                out[to + 3] = UInt8((alpha + n / 2) / n)
            }
        }
        return PNGImage(width: w, height: h, pixels: out)
    }

    /// Encodes without compression. Icons are small, so size doesn't matter.
    package var data: Data {
        func be(_ v: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) } }
        var raw: [UInt8] = []
        for y in 0..<height { raw.append(0); raw += pixels[(y * width * 4)..<((y + 1) * width * 4)] }
        var zlib: [UInt8] = [0x78, 0x01]
        for start in Swift.stride(from: 0, to: raw.count, by: 65_535) {
            let end = min(start + 65_535, raw.count), n = end - start
            zlib += [end == raw.count ? 1 : 0, UInt8(n & 255), UInt8(n >> 8), UInt8(~n & 255), UInt8(~n >> 8 & 255)]
            zlib += raw[start..<end]
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in raw { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
        zlib += be(b << 16 | a)
        func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
            let content = Array(type.utf8) + body
            return be(UInt32(body.count)) + content + be(ZipArchive.crc32(content))
        }
        return Data([137, 80, 78, 71, 13, 10, 26, 10]
            + chunk("IHDR", be(UInt32(width)) + be(UInt32(height)) + [8, 6, 0, 0, 0])
            + chunk("IDAT", zlib) + chunk("IEND", []))
    }
}
