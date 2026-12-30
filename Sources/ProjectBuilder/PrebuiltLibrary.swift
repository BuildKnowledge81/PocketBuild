import Foundation
import ProjectImporter

/// A library that somebody else already compiled: an `.xcframework`, a `.framework` or an `.a` file.
struct PrebuiltLibrary {
    /// The `.framework` folder or `.a` file for iPhones.
    let file: URL
    /// The folder with the library's headers, which a framework keeps inside itself.
    var headers: URL?
    var isFramework: Bool { file.pathExtension == "framework" }

    private struct Contents: Decodable {
        struct Library: Decodable {
            let LibraryIdentifier: String, LibraryPath: String, HeadersPath: String?
            let SupportedPlatform: String, SupportedPlatformVariant: String?, SupportedArchitectures: [String]
        }
        let AvailableLibraries: [Library]
    }

    init(_ url: URL) throws {
        let name = url.lastPathComponent
        guard url.pathExtension == "xcframework" else { file = url; return }
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Info.plist")),
              let contents = try? PropertyListDecoder().decode(Contents.self, from: data) else {
            throw ImportError("\(name) doesn't describe what's inside it")
        }
        guard let library = contents.AvailableLibraries.first(where: {
            $0.SupportedPlatform == Platform.current.shortName && $0.SupportedPlatformVariant == nil && $0.SupportedArchitectures.contains("arm64")
        }) else { throw ImportError("\(name) has no version for \(Platform.current.name)") }
        let folder = url.appendingPathComponent(library.LibraryIdentifier)
        file = folder.appendingPathComponent(library.LibraryPath)
        headers = library.HeadersPath.map { folder.appendingPathComponent($0) }
        // The names come from a downloaded file, so make sure they stay inside it.
        let base = url.standardizedFileURL.path + "/"
        guard [file, headers ?? file].allSatisfy({ $0.standardizedFileURL.path.hasPrefix(base) }) else { throw ImportError("\(name) isn't valid") }
        guard FileManager.default.fileExists(atPath: file.path) else { throw ImportError("\(name) is missing its version for \(Platform.current.name)") }
    }

    /// The program inside a framework, or the library file itself.
    var binary: URL { isFramework ? file.appendingPathComponent(file.deletingPathExtension().lastPathComponent) : file }

    /// Whether the app loads this while it runs, which means it has to be inside the app.
    var isDynamic: Bool {
        guard let handle = try? FileHandle(forReadingFrom: binary) else { return false }
        defer { try? handle.close() }
        let start = [UInt8](handle.readData(ofLength: 4096))
        func number(_ offset: Int, bigEndian: Bool) -> Int {
            guard offset >= 0, offset + 4 <= start.count else { return 0 }
            let bytes = start[offset..<(offset + 4)]
            return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        // A file for several processors starts with a list of where each one is.
        guard number(0, bigEndian: true) == 0xCAFE_BABE else { return number(0, bigEndian: false) == 0xFEED_FACF && number(12, bigEndian: false) == 6 }
        try? handle.seek(toOffset: UInt64(number(16, bigEndian: true)))
        let header = [UInt8](handle.readData(ofLength: 16))
        return header.count == 16 && [0xCE, 0xCF].contains(header[0]) && header[12] == 6
    }
}
