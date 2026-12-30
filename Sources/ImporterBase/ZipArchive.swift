import Foundation

/// Minimal zip reader in plain Swift, because iOS has no public unzip API.
/// Rejects entries that would land outside the destination. Symlinks are skipped unless asked for.
public enum ZipArchive {
    /// - Parameters:
    ///   - keepingLinks: also makes the symlinks that point to something inside the destination.
    ///   - include: decides which paths to unpack.
    public static func extract(_ data: Data, to destination: URL, maxTotalSize: Int = 1 << 30, keepingLinks: Bool = false,
                               include: (String) -> Bool = { _ in true }) throws {
        // The file can be hundreds of megabytes, so only the parts being unpacked are copied into memory.
        let bytes = data.startIndex == 0 ? data : Data(data)
        func u16(_ o: Int) throws -> Int {
            guard o >= 0, o + 2 <= bytes.count else { throw ImportError("Zip file is cut short") }
            return Int(bytes[o]) | Int(bytes[o + 1]) << 8
        }
        func u32(_ o: Int) throws -> Int { try u16(o) | (try u16(o + 2)) << 16 }

        guard bytes.count >= 22 else { throw ImportError("This is not a zip file") }
        var end = bytes.count - 22
        let lowest = max(0, end - 65_535)
        while end >= lowest, try u32(end) != 0x0605_4b50 { end -= 1 }
        guard end >= lowest else { throw ImportError("This is not a zip file") }

        var count = try u16(end + 10)
        var entry = try u32(end + 16)
        if count == 0xFFFF || entry == 0xFFFF_FFFF {
            // Zips with very many files keep the real numbers in a second index.
            guard end >= 20, try u32(end - 20) == 0x0706_4b50 else { throw ImportError("Zip file index is damaged") }
            let record = try u32(end - 12)
            guard try u32(record) == 0x0606_4b50, try u32(record + 36) == 0, try u32(record + 52) == 0 else {
                throw ImportError("Zip file is too large")
            }
            count = try u32(record + 32)
            entry = try u32(record + 48)
        }
        var links: [(place: [Substring], target: String)] = []
        var total = 0
        for _ in 0..<count {
            guard try u32(entry) == 0x0201_4b50 else { throw ImportError("Zip file index is damaged") }
            let flags = try u16(entry + 8), method = try u16(entry + 10)
            let crc = try u32(entry + 16), packed = try u32(entry + 20), size = try u32(entry + 24)
            let nameLen = try u16(entry + 28), extra = try u16(entry + 30), comment = try u16(entry + 32)
            let mode = try u32(entry + 38) >> 16, local = try u32(entry + 42)
            guard entry + 46 + nameLen <= bytes.count else { throw ImportError("Zip file index is damaged") }
            let name = String(decoding: bytes[(entry + 46)..<(entry + 46 + nameLen)], as: UTF8.self)
            entry += 46 + nameLen + extra + comment

            let parts = name.split(separator: "/", omittingEmptySubsequences: true)
            guard !name.hasPrefix("/"), !parts.contains(".."), !name.contains("\0"), !name.contains("\\") else {
                throw ImportError("Zip contains an unsafe path: \(name)")
            }
            if parts.isEmpty || parts.first == "__MACOSX" || parts.last == ".DS_Store" { continue }
            guard include(name) else { continue }
            let isLink = mode & 0xF000 == 0xA000
            if isLink && !keepingLinks { continue }

            let target = parts.reduce(destination) { $0.appendingPathComponent(String($1)) }
            if name.hasSuffix("/") && !isLink {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard flags & 1 == 0 else { throw ImportError("Password-protected zips are not supported") }
            total += size
            guard total <= maxTotalSize else { throw ImportError("Project is too large to unpack") }
            guard try u32(local) == 0x0403_4b50 else { throw ImportError("Zip file is damaged at \(name)") }
            let start = local + 30 + (try u16(local + 26)) + (try u16(local + 28))
            guard start + packed <= bytes.count else { throw ImportError("Zip file is cut short") }
            let body = [UInt8](bytes[start..<(start + packed)])[...]
            let contents: [UInt8]
            switch method {
            case 0: contents = Array(body)
            case 8: contents = try Inflate.decode(body, expectedSize: size)
            default: throw ImportError("\(name) uses an unsupported zip compression type")
            }
            guard contents.count == size, crc32(contents) == UInt32(crc) else {
                throw ImportError("\(name) is corrupted in the zip")
            }
            if isLink { links.append((parts, String(decoding: contents, as: UTF8.self))); continue }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents).write(to: target)
        }
        // Links come last, so nothing can be written through one.
        for link in links where staysInside(link.target, from: link.place.count - 1) {
            let place = link.place.reduce(destination) { $0.appendingPathComponent(String($1)) }
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: place.path, withDestinationPath: link.target)
        }
    }

    /// Whether a link in a folder `depth` levels down points to something inside the top folder.
    /// `..` is only allowed at the start, where it can't be confused by another link.
    private static func staysInside(_ target: String, from depth: Int) -> Bool {
        let parts = target.split(separator: "/")
        let ups = parts.prefix { $0 == ".." }.count
        return !target.isEmpty && !target.hasPrefix("/") && !target.contains("\0") && ups <= depth && !parts.dropFirst(ups).contains("..")
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    package static func crc32<Bytes: Sequence>(_ bytes: Bytes) -> UInt32 where Bytes.Element == UInt8 {
        var crc = ~UInt32(0)
        let crcTable = crcTable
        for byte in bytes {
            let index = Int(truncatingIfNeeded: crc ^ UInt32(byte)) & 0xFF
            crc = crcTable[index] ^ (crc >> 8)
        }
        return ~crc
    }
}

/// DEFLATE decoder (RFC 1951).
package struct Inflate {
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]
        init(_ lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offsets[i] = offsets[i - 1] + counts[i - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l > 0 { symbols[offsets[l]] = s; offsets[l] += 1 }
        }
    }

    private let input: ArraySlice<UInt8>
    private var pos: Int
    private var buffer = 0
    private var available = 0
    private var out: [UInt8] = []
    private let limit: Int

    package static func decode(_ input: ArraySlice<UInt8>, expectedSize: Int) throws -> [UInt8] {
        var d = Inflate(input: input, limit: expectedSize)
        try d.run()
        return d.out
    }

    private init(input: ArraySlice<UInt8>, limit: Int) {
        self.input = input
        self.limit = limit
        pos = input.startIndex
    }

    private static let bad = ImportError("Zip data is damaged")
    private static let lengthBase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
    private static let lengthExtra = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
    private static let distBase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
    private static let distExtra = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]
    private static let fixedLiteral = Huffman((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
    private static let fixedDistance = Huffman([Int](repeating: 5, count: 30))

    private mutating func bits(_ n: Int) throws -> Int {
        while available < n {
            guard pos < input.endIndex else { throw Self.bad }
            buffer |= Int(input[pos]) << available
            pos += 1
            available += 8
        }
        defer { buffer >>= n; available -= n }
        return buffer & ((1 << n) - 1)
    }

    private mutating func symbol(_ h: Huffman) throws -> Int {
        var code = 0, first = 0, index = 0
        for length in 1..<16 {
            code |= try bits(1)
            let count = h.counts[length]
            if code - count < first { return h.symbols[index + code - first] }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        throw Self.bad
    }

    private mutating func run() throws {
        var final = false
        while !final {
            final = try bits(1) == 1
            switch try bits(2) {
            case 0:
                buffer = 0; available = 0
                let length = try bits(16), check = try bits(16)
                guard length == ~check & 0xFFFF, pos + length <= input.endIndex, out.count + length <= limit else { throw Self.bad }
                out += input[pos..<(pos + length)]
                pos += length
            case 1: try block(Self.fixedLiteral, Self.fixedDistance)
            case 2:
                let literals = try bits(5) + 257, distances = try bits(5) + 1, codes = try bits(4) + 4
                var lengths = [Int](repeating: 0, count: 19)
                for i in [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15].prefix(codes) { lengths[i] = try bits(3) }
                let table = Huffman(lengths)
                var all: [Int] = []
                while all.count < literals + distances {
                    let s = try symbol(table)
                    switch s {
                    case 0..<16: all.append(s)
                    case 16:
                        guard let last = all.last else { throw Self.bad }
                        all += [Int](repeating: last, count: 3 + (try bits(2)))
                    case 17: all += [Int](repeating: 0, count: 3 + (try bits(3)))
                    default: all += [Int](repeating: 0, count: 11 + (try bits(7)))
                    }
                }
                guard all.count == literals + distances else { throw Self.bad }
                try block(Huffman(Array(all[..<literals])), Huffman(Array(all[literals...])))
            default: throw Self.bad
            }
        }
    }

    private mutating func block(_ literal: Huffman, _ distance: Huffman) throws {
        while true {
            let s = try symbol(literal)
            if s == 256 { return }
            if s < 256 {
                guard out.count < limit else { throw Self.bad }
                out.append(UInt8(s))
                continue
            }
            guard s - 257 < 29 else { throw Self.bad }
            let length = Self.lengthBase[s - 257] + (try bits(Self.lengthExtra[s - 257]))
            let d = try symbol(distance)
            guard d < 30 else { throw Self.bad }
            let back = Self.distBase[d] + (try bits(Self.distExtra[d]))
            guard back <= out.count, out.count + length <= limit else { throw Self.bad }
            for _ in 0..<length { out.append(out[out.count - back]) }
        }
    }
}
