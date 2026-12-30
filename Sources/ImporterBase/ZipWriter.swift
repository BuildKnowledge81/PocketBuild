import Foundation

/// Writes a zip. On an iPhone, its files are compressed.
package struct ZipWriter {
    /// What's written so far, unless it goes straight into a file.
    private var body = Data()
    private let file: FileHandle?
    private var length = 0
    private var index = Data()
    private var count = 0

    /// Compresses data the way zips do, if that's possible here.
    nonisolated(unsafe) static var compress: (Data) -> Data? = { data in
        #if canImport(Darwin)
        return autoreleasepool { (try? (data as NSData).compressed(using: .zlib)).map { $0 as Data } }
        #else
        return nil
        #endif
    }

    /// - Parameter file: where to write. An app can be too large to put together in memory.
    package init(to file: FileHandle? = nil) { self.file = file }

    private mutating func write(_ data: Data) throws {
        if let file { try file.write(contentsOf: data) } else { body.append(data) }
        length += data.count
    }

    package mutating func add(_ name: String, _ contents: Data, executable: Bool = false) throws {
        guard contents.count < 0xFFFF_FFFF, length < 0xFFFF_FFFF, count < 0xFFFF else {
            throw ImportError("The app is too large to package")
        }
        let path = Array(name.utf8)
        let checksum = Int(contents.withUnsafeBytes { ZipArchive.crc32($0) })
        // Pictures and sounds usually don't get any smaller.
        let packed = contents.count < 100 ? nil : Self.compress(contents).flatMap { $0.count < contents.count / 20 * 19 ? $0 : nil }
        // Flags: names are UTF-8. Date: 1 January 1980, so the same input always gives the same file.
        let common = Self.fields([(0x0800, 2), (packed == nil ? 0 : 8, 2), (0, 2), (0x21, 2), (checksum, 4),
                                  (packed?.count ?? contents.count, 4), (contents.count, 4), (path.count, 2), (0, 2)])
        let mode = executable ? 0o100755 : 0o100644
        index.append(Self.fields([(0x0201_4b50, 4), (3 << 8 | 20, 2), (20, 2)]))
        index.append(common)
        index.append(Self.fields([(0, 6), (mode << 16, 4), (length, 4)]))
        index.append(contentsOf: path)
        try write(Self.fields([(0x0403_4b50, 4), (20, 2)]) + common + Data(path))
        try write(packed ?? contents)
        count += 1
    }

    /// Returns the zip, or nothing if it went into a file.
    @discardableResult
    package mutating func finish() throws -> Data {
        guard length + index.count < 0xFFFF_FFFF else { throw ImportError("The app is too large to package") }
        let end = Self.fields([(0x0605_4b50, 4), (0, 4), (count, 2), (count, 2), (index.count, 4), (length, 4), (0, 2)])
        try write(index + end)
        return body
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
