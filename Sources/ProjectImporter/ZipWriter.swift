import Foundation

/// Writes a zip without compression, which is all an IPA needs.
struct ZipWriter {
    private var body = Data()
    private var index = Data()
    private var count = 0

    mutating func add(_ name: String, _ contents: Data, executable: Bool = false) throws {
        guard contents.count < 0xFFFF_FFFF, body.count < 0xFFFF_FFFF, count < 0xFFFF else {
            throw ImportError("The app is too large to package")
        }
        let path = Array(name.utf8)
        let checksum = Int(ZipArchive.crc32([UInt8](contents)))
        // Flags: names are UTF-8. Date: 1 January 1980, so the same input always gives the same file.
        let common = Self.fields([(0x0800, 2), (0, 2), (0, 2), (0x21, 2), (checksum, 4),
                                  (contents.count, 4), (contents.count, 4), (path.count, 2), (0, 2)])
        let mode = executable ? 0o100755 : 0o100644
        index.append(Self.fields([(0x0201_4b50, 4), (3 << 8 | 20, 2), (20, 2)]))
        index.append(common)
        index.append(Self.fields([(0, 6), (mode << 16, 4), (body.count, 4)]))
        index.append(contentsOf: path)
        body.append(Self.fields([(0x0403_4b50, 4), (20, 2)]))
        body.append(common)
        body.append(contentsOf: path)
        body += contents
        count += 1
    }

    func finish() throws -> Data {
        guard body.count + index.count < 0xFFFF_FFFF else { throw ImportError("The app is too large to package") }
        let end = Self.fields([(0x0605_4b50, 4), (0, 4), (count, 2), (count, 2), (index.count, 4), (body.count, 4), (0, 2)])
        return body + index + end
    }

    /// Numbers written smallest byte first, each with its size in bytes.
    private static func fields(_ values: [(value: Int, size: Int)]) -> Data {
        var data = Data()
        for (value, size) in values {
            for byte in 0..<size { data.append(UInt8(truncatingIfNeeded: value >> (8 * byte))) }
        }
        return data
    }
}
