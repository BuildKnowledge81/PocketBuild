import Foundation

/// Libraries that aren't in a project, and that someone added in PocketBuild. They're kept with the project, apart from its own files, so
/// that they stay when the project is updated.
public enum AddedLibraries {
    private static let name = ".pocketbuild-libraries"

    /// The ones for iPhone and Apple TV are different files.
    public static func folder(in project: URL, for platform: Platform) -> URL { project.appendingPathComponent("\(name)/\(platform.sdkName)") }

    /// - Parameter library: such as "engine" for libengine.a.
    public static func file(_ library: String, in project: URL, for platform: Platform) -> URL { folder(in: project, for: platform).appendingPathComponent("lib\(library).a") }

    /// Their names and sizes.
    public static func all(in project: URL, for platform: Platform) -> [(name: String, size: Int)] {
        let folder = folder(in: project, for: platform)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("lib") && $0.hasSuffix(".a") }.sorted().map { file in
            (String(file.dropFirst(3).dropLast(2)), ((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path))?[.size] as? NSNumber)?.intValue ?? 0)
        }
    }

    /// Adds a library, or a zip with it inside. Nothing changes if it's the wrong kind.
    public static func add(_ source: URL, as library: String, to project: URL, for platform: Platform) throws {
        let files = FileManager.default, data = try Data(contentsOf: source, options: .mappedIfSafe), place = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: place) }
        var found = source
        if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
            // A zip can have one for each kind of device.
            try ZipArchive.extract(data, to: place) { $0.hasSuffix("/lib\(library).a") || $0 == "lib\(library).a" }
            let choices = ((try? files.subpathsOfDirectory(atPath: place.path)) ?? []).filter { $0.hasSuffix(".a") }.sorted().map { place.appendingPathComponent($0) }
            guard let first = choices.first else { throw ImportError("There's no lib\(library).a in that zip") }
            found = try choices.first { problem(with: try Data(contentsOf: $0, options: .mappedIfSafe), for: platform) == nil } ?? first
        }
        if let problem = problem(with: try Data(contentsOf: found, options: .mappedIfSafe), for: platform) { throw ImportError(problem) }
        let target = file(library, in: project, for: platform), new = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try files.copyItem(at: found, to: new)
            try? files.removeItem(at: target)
            try files.moveItem(at: new, to: target)
        } catch {
            try? files.removeItem(at: new)
            throw error
        }
    }

    public static func remove(_ library: String, from project: URL, for platform: Platform) throws {
        try FileManager.default.removeItem(at: file(library, in: project, for: platform))
    }

    /// The new version of a project gets the ones that were added to the old one.
    static func copy(from old: URL, to new: URL) {
        let kept = old.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: kept.path) { try? FileManager.default.copyItem(at: kept, to: new.appendingPathComponent(name)) }
    }

    // MARK: Which kind it is

    /// Why a file can't be used, or nil if it can.
    static func problem(with data: Data, for platform: Platform) -> String? {
        let data = data.startIndex == 0 ? data : Data(data)
        func number(_ offset: Int, isBig: Bool = false) -> Int {
            guard offset >= 0, offset + 4 <= data.count else { return 0 }
            return (0..<4).reduce(0) { $0 | Int(data[offset + $1]) << (8 * (isBig ? 3 - $1 : $1)) }
        }
        var archives = [0..<data.count]
        // One file can hold the same library for several chips.
        if number(0, isBig: true) == 0xcafe_babe, number(4, isBig: true) < 20 {
            archives = (0..<number(4, isBig: true)).map { index in
                let start = number(8 + index * 20 + 8, isBig: true)
                return start..<max(start, min(data.count, start + number(8 + index * 20 + 12, isBig: true)))
            }
        }
        var systems: Set<Int> = [], isArm = false, isOther = false, isLibrary = false
        for archive in archives where data[archive].starts(with: Data("!<arch>\n".utf8)) {
            isLibrary = true
            var offset = archive.lowerBound + 8, count = 0
            while offset + 60 <= archive.upperBound, count < 5000 {
                func text(_ start: Int, _ length: Int) -> String { String(decoding: data[(offset + start)..<(offset + start + length)], as: UTF8.self).trimmingCharacters(in: .whitespaces) }
                guard let size = Int(text(48, 10)), size >= 0 else { break }
                // Long names are in front of the file itself.
                let name = text(0, 16), object = offset + 60 + (name.hasPrefix("#1/") ? Int(name.dropFirst(3)) ?? 0 : 0)
                if number(object) == 0xfeed_facf {
                    if number(object + 4) == 0x0100_000c {
                        isArm = true
                        var command = object + 32
                        for _ in 0..<min(number(object + 16), 1000) {
                            switch number(command) {
                            case 0x32: systems.insert(number(command + 8))
                            case 0x24: systems.insert(1)
                            case 0x25: systems.insert(2)
                            case 0x2f: systems.insert(3)
                            default: break
                            }
                            guard number(command + 4) >= 8 else { break }
                            command += number(command + 4)
                        }
                    } else { isOther = true }
                } else if [0xfeed_face, 0x464c_457f].contains(number(object)) { isOther = true }
                offset += 60 + size + size % 2
                count += 1
            }
        }
        guard isLibrary else {
            return data.starts(with: [0x1f, 0x8b]) || data.starts(with: [0xfd, 0x37]) ? "This file is packed. Tap it in the Files app to unpack it, and then choose the .a file" : "This isn't a finished library. Its name should end in .a"
        }
        if !isArm { return isOther ? "This library is for another kind of chip. Ask for the one for \(platform.name) (arm64)" : "There's no code in this library" }
        // Some tools don't say which system they made it for.
        if systems.isEmpty || systems.contains(platform.number) { return nil }
        let names = [1: "Macs", 2: "iPhone", 3: "Apple TV", 6: "Macs", 7: "the iPhone simulator on a Mac", 8: "the Apple TV simulator on a Mac"]
        return "This library is for \(systems.sorted().compactMap { names[$0] }.first ?? "another device"). Ask for the one for \(platform.name)"
    }

    // MARK: How to make it

    /// Files in the project that look like they make the library, the likeliest first.
    public static func scripts(for library: String, in project: URL) -> [String] {
        let endings: Set<String> = ["sh", "command", "py", "rb", "mk", "zsh", "bash"], names: Set<String> = ["makefile", "justfile", "build", "bootstrap", "configure"]
        var found: [(path: String, rank: Int)] = []
        let all = FileManager.default.enumerator(at: project, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: .skipsHiddenFiles)
        while let file = all?.nextObject() as? URL {
            if [PackageDownloader.folderName, "Pods", "node_modules"].contains(file.lastPathComponent) { all?.skipDescendants(); continue }
            guard endings.contains(file.pathExtension.lowercased()) || names.contains(file.lastPathComponent.lowercased()), let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, values.fileSize ?? 0 < 1 << 20, let data = try? Data(contentsOf: file) else { continue }
            let text = String(decoding: data, as: UTF8.self), path = ProjectImporter.relativePath(of: file, in: project)
            let rank = text.contains("lib\(library).a") ? 0 : text.contains("lib\(library)") ? 1 : file.lastPathComponent.localizedCaseInsensitiveContains(library) ? 2 : nil
            if let rank { found.append((path, rank)) }
        }
        return found.sorted { ($0.rank, $0.path) < ($1.rank, $1.path) }.prefix(3).map(\.path)
    }
}

extension ProjectSource {
    private func page(_ name: String) -> URL? {
        guard let link = RepositoryLink(location) else { return nil }
        return URL(string: link.location + (link.location.hasPrefix("https://gitlab.com/") ? "/-/" : "/") + name)
    }
    /// Where authors share finished files.
    public var releasesPage: URL? { page("releases") }
    /// Where people ask questions and report problems.
    public var issuesPage: URL? { page("issues") }
}
