import Foundation
import ProjectImporter
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Keeps what was compiled, so that code that didn't change isn't compiled again.
///
/// Each result is saved under a fingerprint of everything that can make a difference to it. Nothing is ever changed in place:
/// if anything is different, so is the fingerprint, and the code is compiled as if there was no cache.
public struct BuildCache: Sendable {
    let folder: URL
    /// Something that changes with the compiler or the SDK.
    let tools: String
    /// The most to keep, in bytes. The results that weren't used for the longest time go first.
    var limit = standardLimit
    public static let standardLimit = 700 << 20
    /// Compiles everything, and saves it again. What's there can still be from the same packages in other projects.
    public var isClean = false

    public init(folder: URL, tools: String) { (self.folder, self.tools) = (folder, tools) }

    private struct Entry: Codable {
        var messages: String
        /// The size of each file, to notice if one is missing or incomplete. Not every file is always made.
        var sizes: [Int?]
        /// What it is, for the list in Settings. Older ones don't have it.
        var label: Label?
    }

    struct Label: Codable, Equatable { var name: String, project: String, platform: String }

    /// Everything of one kind that's saved for a project.
    public struct Part: Identifiable, Sendable {
        public let name: String, project: String, platform: String
        public fileprivate(set) var size: Int
        fileprivate var places: [URL]
        public var id: String { [name, project, platform].joined(separator: "\n") }

        public func delete() { for place in places { try? FileManager.default.removeItem(at: place) } }
    }

    /// What's saved in a folder, the largest first.
    public static func parts(in folder: URL) -> [Part] {
        let files = FileManager.default
        var parts: [String: Part] = [:]
        for url in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            guard let data = files.contents(atPath: url.appendingPathComponent("entry.json").path), let entry = try? JSONDecoder().decode(Entry.self, from: data) else { continue }
            let label = entry.label ?? Label(name: "", project: "", platform: "")
            var part = Part(name: label.name, project: label.project, platform: label.platform, size: 0, places: [])
            part = parts[part.id] ?? part
            part.size += entry.sizes.reduce(0) { $0 + ($1 ?? 0) }
            part.places.append(url)
            parts[part.id] = part
        }
        return parts.values.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
    }

    /// Deletes what's saved for one project.
    public static func delete(project: String, in folder: URL) { for part in parts(in: folder) where part.project == project { part.delete() } }

    /// Puts saved files back.
    /// - Returns: what the compiler said about the code, or nil if it has to be compiled.
    func restore(_ key: String, to outputs: [String], label: Label? = nil) -> String? {
        guard !isClean else { return nil }
        let files = FileManager.default, place = folder.appendingPathComponent(key)
        guard let data = files.contents(atPath: place.appendingPathComponent("entry.json").path),
              var entry = try? JSONDecoder().decode(Entry.self, from: data), entry.sizes.count == outputs.count else { return nil }
        for (index, size) in entry.sizes.enumerated() where size != nil {
            guard Self.size(place.appendingPathComponent("\(index)").path) == size else { return nil }
        }
        do {
            for (index, size) in entry.sizes.enumerated() where size != nil {
                try? files.removeItem(atPath: outputs[index])
                try files.copyItem(atPath: place.appendingPathComponent("\(index)").path, toPath: outputs[index])
            }
        } catch { return nil }
        if let label, entry.label != label {
            entry.label = label
            try? JSONEncoder().encode(entry).write(to: place.appendingPathComponent("entry.json"), options: .atomic)
        }
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: place.path)
        return entry.messages
    }

    /// Without space for it, the next build only takes longer.
    func save(_ key: String, outputs: [String], messages: String, label: Label? = nil) {
        let files = FileManager.default, place = folder.appendingPathComponent(key), new = folder.appendingPathComponent("New " + UUID().uuidString)
        do {
            try files.createDirectory(at: new, withIntermediateDirectories: true)
            for (index, path) in outputs.enumerated() where files.fileExists(atPath: path) {
                try files.copyItem(atPath: path, toPath: new.appendingPathComponent("\(index)").path)
            }
            try JSONEncoder().encode(Entry(messages: messages, sizes: outputs.map(Self.size), label: label)).write(to: new.appendingPathComponent("entry.json"))
            try? files.removeItem(at: place)
            try files.moveItem(at: new, to: place)
        } catch { try? files.removeItem(at: new) }
    }

    /// Makes space by removing the results that weren't used for the longest time.
    func trim() {
        let files = FileManager.default
        var entries: [(url: URL, date: Date, size: Int)] = []
        for url in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            // They're small.
            if url.lastPathComponent.hasPrefix(BuildTimes.prefix) { continue }
            if url.lastPathComponent.hasPrefix("New ") { try? files.removeItem(at: url); continue }
            let size = ((try? files.contentsOfDirectory(atPath: url.path)) ?? []).reduce(0) { $0 + (Self.size(url.appendingPathComponent($1).path) ?? 0) }
            entries.append((url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, size))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > limit {
            try? files.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private static func size(_ path: String) -> Int? {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue
    }
}

/// Where the compiler keeps what it made of the SDK, which can be more than a gigabyte for each oldest version of iOS or tvOS that apps are
/// for. The compiler never deletes any of it, so each version has its own folder, and the ones that weren't used for the longest time go.
public enum ModuleFolders {
    /// The folder for a build, after making space for it.
    /// - Parameters:
    ///   - compiler: what tells this compiler apart from others, which can't use the same files.
    ///   - limit: the most to keep for other versions, in bytes. It has to be enough to switch between an iPhone app, an Apple TV app and an
    ///     update of PocketBuild without making any of it again.
    public static func prepare(in folder: URL, for plan: BuildPlan, sdk: URL, compiler: String, limit: Int = 3 << 30) -> URL {
        let version = PhoneSDK.version(of: sdk) ?? "", files = FileManager.default
        let ending = " with " + compiler.prefix(8)
        let name = "\(plan.platform.system) \(plan.minimumOS) SDK \(version)\(ending)".replacingOccurrences(of: "/", with: "-"), chosen = folder.appendingPathComponent(name, isDirectory: true)
        try? files.createDirectory(at: chosen, withIntermediateDirectories: true)
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: chosen.path)
        var left = limit
        let others = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent != name }
            .map { (url: $0, date: ((try? files.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date) ?? .distantPast) }
        for other in others.sorted(by: { $0.date > $1.date }) {
            // What another compiler made can't be used anymore.
            let isKnown = other.url.lastPathComponent.hasSuffix(ending)
            left -= isKnown ? size(of: other.url) : 0
            if !isKnown || left < 0 { try? files.removeItem(at: other.url) }
        }
        return chosen
    }

    /// What's there, such as "For iOS 17.0 or later", the largest first.
    public static func list(in folder: URL) -> [(name: String, size: Int)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).reduce(into: [String: Int]()) { sizes, url in
            let parts = url.lastPathComponent.components(separatedBy: " SDK ")
            sizes[parts.count > 1 ? "For \(parts[0]) or later" : "Other", default: 0] += size(of: url)
        }
        .map { (name: $0.key, size: $0.value) }.filter { $0.size > 0 }.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
    }

    private static func size(of folder: URL) -> Int {
        var total = 0
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let file = found?.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            total += values.fileSize ?? 0
        }
        return total
    }
}

/// Works out the fingerprints during one build.
final class BuildMemory: @unchecked Sendable {
    let cache: BuildCache?
    /// Folders that can be in a different place next time, and what to call them.
    private let places: [(path: String, name: String)]
    private let project: URL, downloads: URL, scratch: URL, skipped: Set<String>
    private(set) var reused = 0
    /// The finished macros of the project's packages. Their folders have names that change with what's in them.
    var macros: [URL] = []

    /// - Parameter places: the most specific folders first.
    init(cache: BuildCache?, project: URL, downloads: URL, scratch: URL, places: [(path: String, name: String)]) {
        (self.cache, self.project, self.downloads, self.scratch, self.places) = (cache, project, downloads, scratch, places)
        skipped = Set(places.map(\.path)).subtracting([project.path])
    }

    /// Files that C code can include, and that Swift can read to use C or a library.
    static let headerTypes: Set<String> = [
        "", "h", "hh", "hpp", "hxx", "h++", "inc", "inl", "ipp", "tcc", "tpp", "def", "pch", "modulemap", "apinotes", "swiftinterface", "swiftmodule",
    ]

    /// Everything that downloaded packages can include.
    private(set) lazy var downloadedHeaders = headers(in: downloads)
    /// The same for the rest of the project.
    private(set) lazy var projectHeaders = headers(in: project)

    private func headers(in folder: URL) -> String {
        guard cache != nil else { return "" }
        var lines: [String] = []
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
        while let file = found?.nextObject() as? URL {
            if file.lastPathComponent == downloads.lastPathComponent && folder != downloads || skipped.contains(file.path) { found?.skipDescendants(); continue }
            guard Self.headerTypes.contains(file.pathExtension.lowercased()), (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            lines.append(neutral(file.path) + " " + Self.hash(contentsOf: file.path))
        }
        return Self.hash(lines.sorted().joined(separator: "\n"))
    }

    /// What C code can include. Code from a download only has to be compiled again if something in the downloads is different.
    func context(for folder: URL, with products: Products) -> [String] {
        guard cache != nil else { return [] }
        let isDownloaded = ([folder.path] + products.headerPlaces).allSatisfy { $0.hasPrefix(downloads.path + "/") || $0.hasPrefix(scratch.path + "/") }
        return [preparedHeaders(), downloadedHeaders, isDownloaded ? "" : projectHeaders]
    }

    /// Whether changes in all of these files would be noticed: the ones that C code included, in the way that `make` lists them.
    /// - Parameter sdk: where every change is noticed.
    static func isCovered(by list: String, for file: URL, sdk: URL) -> Bool {
        guard let data = FileManager.default.contents(atPath: list), let separator = data.firstIndex(of: UInt8(ascii: ":")) else { return false }
        var names: [String] = [], name = "", isAfterBackslash = false
        for c in String(decoding: data[(separator + 1)...], as: UTF8.self) {
            if isAfterBackslash {
                if c != "\n" { name += c == " " || c == "#" ? String(c) : "\\" + String(c) }
                isAfterBackslash = false
            } else if c == "\\" { isAfterBackslash = true
            } else if c.isWhitespace { names.append(name); name = "" } else { name.append(c) }
        }
        return (names + [name]).filter { !$0.isEmpty }.allSatisfy { $0 == file.path || $0.hasPrefix(sdk.path + "/") || headerTypes.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
    }

    /// Everything PocketBuild made for the compiler to read, such as lists of headers.
    func preparedHeaders() -> String {
        guard cache != nil else { return "" }
        var lines: [String] = []
        let found = FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: nil)
        while let file = found?.nextObject() as? URL {
            let type = file.pathExtension.lowercased()
            // Swift's modules have fingerprints of their own.
            guard type != "", type != "swiftmodule", Self.headerTypes.contains(type) else { continue }
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path) { lines.append(neutral(file.path + " to " + target)); continue }
            lines.append(neutral(file.path) + " " + Self.hash(neutral(String(decoding: FileManager.default.contents(atPath: file.path) ?? Data(), as: UTF8.self))))
        }
        return Self.hash(lines.sorted().joined(separator: "\n"))
    }

    /// - Returns: whether it worked, and the fingerprint.
    func run(_ arguments: [String], sources: [String], context: [String], outputs: [String], object: String,
             log: @escaping (String) -> Void, willCompile: () -> Void = {}, isSafe: () -> Bool = { true },
             compile: (@escaping (String) -> Void) -> Bool) -> (worked: Bool, key: String) {
        guard let cache else { willCompile(); return (compile(log), "") }
        let words = arguments.map { neutral($0.replacingOccurrences(of: object, with: "<object>")) }
        // Each part has its length in front, so two different lists can't look the same.
        let parts = [cache.tools] + words + context + sources.map { Self.hash(contentsOf: $0) }
        let key = Self.hash(parts.map { "\($0.utf8.count) \($0)\n" }.joined())
        let module = arguments.firstIndex(of: "-module-name").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let label = BuildCache.Label(name: module ?? "C and Objective-C", project: project.lastPathComponent, platform: Platform.current.name)
        if let messages = cache.restore(key, to: outputs, label: label) {
            reused += 1
            if !messages.isEmpty { log(places.reduce(messages) { $0.replacingOccurrences(of: $1.name, with: $1.path) }) }
            return (true, key)
        }
        willCompile()
        let messages = Messages()
        let worked = compile { messages.text += $0; log($0) }
        if worked, isSafe() { 
            // The engine's notes about memory are only true once.
            let text = messages.text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("  Memory left before starting") }.joined(separator: "\n")
            cache.save(key, outputs: outputs, messages: neutral(text), label: label)
        }
        return (worked, key)
    }

    private final class Messages: @unchecked Sendable { var text = "" }

    /// The same project can be imported again, to a folder with another name.
    private func neutral(_ text: String) -> String { places.reduce(text) { $0.replacingOccurrences(of: $1.path, with: $1.name) } }

    static func hash(_ text: String) -> String { hash(Data(text.utf8)) }

    /// A file that can't be read never matches.
    static func hash(contentsOf path: String) -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return UUID().uuidString }
        return hash(data)
    }

    static func hash(_ data: Data) -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        // Only for tests on other computers.
        var a: UInt64 = 0xcbf2_9ce4_8422_2325, b: UInt64 = 0x9e37_79b9_7f4a_7c15
        for byte in data { a = (a ^ UInt64(byte)) &* 0x100_0000_01b3; b = (b &+ UInt64(byte)) &* 0xff51_afd7_ed55_8ccd; b ^= b >> 29 }
        return String(a, radix: 16) + "-" + String(b, radix: 16) + "-\(data.count)"
        #endif
    }
}
