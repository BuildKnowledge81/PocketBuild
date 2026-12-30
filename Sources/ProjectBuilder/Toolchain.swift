import Foundation
import ProjectImporter

/// The compiler inside PocketBuild. An update of PocketBuild has a new place, new dates and a new signature, but usually the same compiler,
/// and then everything that was compiled earlier can still be used.
public struct Toolchain: Sendable {
    /// Stays the same as long as the compiler does.
    public let id: String
    /// The files that the compiler reads.
    public let resources: URL

    /// How PocketBuild prepares code for the compiler, if that isn't clear from the compiler's arguments. It has to go up when that changes,
    /// which a test reminds of.
    static let format = 1

    /// - Parameters:
    ///   - app: the PocketBuild that's running.
    ///   - folder: where to keep the compiler's files. What the compiler made of the SDK is only used again if they stay in the same place.
    public init(app: URL, folder: URL) {
        let files = FileManager.default, original = app.appendingPathComponent("SwiftResources")
        var parts = ["\(Self.format)"]
        let frameworks = app.appendingPathComponent("Frameworks")
        for name in ((try? files.contentsOfDirectory(atPath: frameworks.path)) ?? []).sorted() where OwnCompiler.isPart(framework: name) {
            let file = frameworks.appendingPathComponent(name)
            parts.append(name + " " + Self.id(of: name.hasSuffix(".framework") ? file.appendingPathComponent(String(name.dropLast(10))) : file))
        }
        for path in ((try? files.subpathsOfDirectory(atPath: original.path)) ?? []).sorted() {
            guard let data = files.contents(atPath: original.appendingPathComponent(path).path) else { continue }
            parts.append(path + " " + BuildMemory.hash(data))
        }
        id = BuildMemory.hash(parts.joined(separator: "\n"))
        let place = folder.appendingPathComponent(String(id.prefix(16))), kept = place.appendingPathComponent("SwiftResources")
        if !files.fileExists(atPath: kept.path) {
            // Ones of older compilers aren't needed anymore.
            try? files.removeItem(at: folder)
            let new = folder.appendingPathComponent("New")
            do {
                try files.createDirectory(at: new, withIntermediateDirectories: true)
                try files.copyItem(at: original, to: new.appendingPathComponent("SwiftResources"))
                try files.moveItem(at: new, to: place)
                var values = URLResourceValues(), folder = folder
                values.isExcludedFromBackup = true
                try? folder.setResourceValues(values)
            } catch {}
        }
        // Without space for a copy, the ones in the app work too.
        resources = files.fileExists(atPath: kept.path) ? kept : original
    }

    /// Libraries have a number that's worked out from what's in them. Signing changes the file, but not that number.
    static func id(of library: URL) -> String {
        guard let file = try? FileHandle(forReadingFrom: library) else { return "" }
        defer { try? file.close() }
        func number(_ data: Data, _ offset: Int) -> Int {
            offset + 4 <= data.count ? (0..<4).reduce(0) { $0 | Int(data[data.startIndex + offset + $1]) << (8 * $1) } : 0
        }
        if let head = try? file.read(upToCount: 32), number(head, 0) == 0xFEED_FACF, let commands = try? file.read(upToCount: min(number(head, 20), 1 << 20)) {
            var offset = 0
            while offset + 24 <= commands.count, number(commands, offset + 4) >= 8 {
                if number(commands, offset) == 0x1b { return commands.dropFirst(offset + 8).prefix(16).map { String(format: "%02x", $0) }.joined() }
                offset += number(commands, offset + 4)
            }
        }
        return BuildMemory.hash(contentsOf: library.path)
    }
}
