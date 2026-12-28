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
        // Flags: names are UTF-8. Date: 1 January 1980, so the same input always gives the same file.
        let common = Self.le(0x0800, 2) + Self.le(0, 2) + Self.le(0, 2) + Self.le(0x21, 2)
            + Self.le(Int(ZipArchive.crc32([UInt8](contents))), 4)
            + Self.le(contents.count, 4) + Self.le(contents.count, 4) + Self.le(path.count, 2) + Self.le(0, 2)
        let mode = executable ? 0o100755 : 0o100644
        index += Self.le(0x0201_4b50, 4) + Self.le(3 << 8 | 20, 2) + Self.le(20, 2) + common
            + Self.le(0, 6) + Self.le(mode << 16, 4) + Self.le(body.count, 4) + path
        body += Self.le(0x0403_4b50, 4) + Self.le(20, 2) + common + path
        body += contents
        count += 1
    }

    func finish() throws -> Data {
        guard body.count + index.count < 0xFFFF_FFFF else { throw ImportError("The app is too large to package") }
        return body + index + Self.le(0x0605_4b50, 4) + Self.le(0, 4) + Self.le(count, 2) + Self.le(count, 2)
            + Self.le(index.count, 4) + Self.le(body.count, 4) + Self.le(0, 2)
    }

    private static func le(_ value: Int, _ size: Int) -> [UInt8] {
        (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
}
