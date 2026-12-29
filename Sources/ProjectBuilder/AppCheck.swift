import Foundation

/// The other libraries that a program or library loads when it starts, read from the file itself.
struct LoadedLibraries: Equatable {
    /// Without these, iOS closes the app right away.
    var needed: [String] = []
    /// The app can start without these.
    var optional: [String] = []

    init(_ file: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        func number(_ offset: Int, bigEndian: Bool = false) -> Int {
            guard offset >= 0, offset + 4 <= data.count else { return 0 }
            let bytes = data[(data.startIndex + offset)..<(data.startIndex + offset + 4)]
            return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        var start = 0
        // A file for several processors starts with a list of where each one is.
        if number(0, bigEndian: true) == 0xCAFE_BABE {
            let parts = (0..<min(number(4, bigEndian: true), 16)).map { 8 + $0 * 20 }
            guard let part = parts.first(where: { number($0, bigEndian: true) == 0x0100_000C }) else { return }
            start = number(part + 8, bigEndian: true)
        }
        guard number(start) == 0xFEED_FACF else { return }
        var offset = start + 32
        for _ in 0..<number(start + 16) {
            let kind = number(offset), size = number(offset + 4)
            guard size >= 8, offset + size <= data.count else { return }
            // Needed, optional and passed on to others.
            if [0xC, 0x8000_0018, 0x8000_001F].contains(kind), case let name = number(offset + 8), name >= 8, name < size {
                let text = data[(data.startIndex + offset + name)..<(data.startIndex + offset + size)].prefix { $0 != 0 }
                let path = String(decoding: text, as: UTF8.self)
                if kind == 0x8000_0018 { optional.append(path) } else { needed.append(path) }
            }
            offset += size
        }
    }
}

extension ProjectBuilder {
    /// Checks that everything a finished app loads from inside itself is really there, and adds the parts of Swift that
    /// Xcode would add. An app without them installs normally but closes as soon as it's opened.
    /// - Returns: the libraries and frameworks to put in the app.
    func completed(_ embedded: [URL], for programs: [URL], log: (String) -> Void) throws -> [URL] {
        let files = FileManager.default
        var result = embedded, pending = programs + embedded.map { $0.pathExtension == "framework" ? $0.appendingPathComponent($0.deletingPathExtension().lastPathComponent) : $0 }
        var checked: Set<String> = []
        while let file = pending.popLast() {
            guard files.fileExists(atPath: file.path) else { continue }
            let libraries = try LoadedLibraries(file)
            for path in libraries.needed + libraries.optional where path.hasPrefix("@") {
                // Such as @rpath/Name.framework/Name or @executable_path/Frameworks/libName.dylib.
                guard let name = path.split(separator: "/").first(where: { $0.hasSuffix(".framework") || $0.hasSuffix(".dylib") }).map(String.init),
                      checked.insert(name).inserted, !result.contains(where: { $0.lastPathComponent == name }) else { continue }
                if name.hasPrefix("libswiftCompatibility"), let own = swiftLibraries?.appendingPathComponent(name), files.fileExists(atPath: own.path) {
                    log("Adding \(name), which the app needs on older versions of iOS\n")
                    result.append(own)
                    pending.append(own)
                } else if name.hasPrefix("libswift"), files.fileExists(atPath: sdk.appendingPathComponent("usr/lib/swift/" + name.dropLast(5) + "tbd").path) {
                    continue // iOS has it.
                } else if libraries.needed.contains(path) {
                    log("WARNING: \(file.lastPathComponent) needs \(name), which isn't in the app. It will probably close as soon as it's opened.\n")
                }
            }
        }
        return result
    }
}
