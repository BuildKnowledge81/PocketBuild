import Foundation

/// The texts of an app and of the frameworks that become part of it, which can have files with the same name. The first text with a name counts.
struct MergedTexts {
    private var found: [(path: String, parts: [Data])] = []
    private var places: [String: Int] = [:]

    static func isText(_ path: String) -> Bool { [".strings", ".stringsdict", ".xcstrings"].contains { path.lowercased().hasSuffix($0) } }

    mutating func add(_ path: String, _ data: Data) {
        if let place = places[path.lowercased()] { found[place].parts.append(data); return }
        places[path.lowercased()] = found.count
        found.append((path, [data]))
    }

    func files() throws -> [(path: String, data: Data)] {
        try found.map { path, parts in
            guard parts.count > 1 else { return (path, parts[0]) }
            var all: [String: Any] = [:]
            for part in parts {
                guard let texts = Self.read(part) else { throw ImportError("The app and its frameworks both have a file \(path), and one of them can't be read") }
                all.merge(texts) { mine, _ in mine }
            }
            return (path, try PropertyListSerialization.data(fromPropertyList: all, format: .binary, options: 0))
        }
    }

    private static func read(_ data: Data) -> [String: Any]? {
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] { return plist }
        // The older way of writing texts, which can have no texts at all.
        let isWide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard let text = String(data: data, encoding: isWide ? .utf16 : .utf8) else { return nil }
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        return try? OpenStepPlistParser.parse(Data(("{" + clean + "\n}").utf8)).dict?.compactMapValues(\.string)
    }
}
