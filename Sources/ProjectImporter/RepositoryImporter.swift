import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a project came from, so that it can be updated later.
public struct ProjectSource: Codable, Equatable, Sendable {
    /// Such as `https://github.com/name/app`.
    public var location: String
    public var branch: String
    public var commit: String
    /// When it was downloaded. Files that changed after this were edited on this iPhone.
    public var date: Date

    public init(location: String, branch: String, commit: String, date: Date = Date()) {
        (self.location, self.branch, self.commit, self.date) = (location, branch, commit, date)
    }

    public var name: String { PackageDownload(location: location).identity }

    /// Kept with the project, hidden from its list of files.
    static let fileName = ".pocketbuild-source.json"

    public static func read(from folder: URL) -> ProjectSource? {
        FileManager.default.contents(atPath: folder.appendingPathComponent(fileName).path).flatMap { try? JSONDecoder().decode(ProjectSource.self, from: $0) }
    }

    func write(to folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self.fileName))
    }
}

/// What someone typed or pasted: a repository, and perhaps one of its branches.
public struct RepositoryLink: Equatable, Sendable {
    public let location: String
    /// Everything after "tree/". It can go on with a folder, because branches can have slashes too.
    public let rest: String?

    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<end]) }
        if text.hasPrefix("git@github.com:") { text = "https://github.com/" + text.dropFirst(15) }
        if text.lowercased().hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        if !text.lowercased().hasPrefix("https://") {
            // "name/app" means GitHub.
            guard !text.contains(":") else { return nil }
            let first = text.split(separator: "/").first ?? ""
            text = "https://" + (first.contains(".") ? "" : "github.com/") + text
        }
        guard let url = URL(string: text), let host = url.host?.lowercased(), url.user == nil else { return nil }
        var parts = url.path.split(separator: "/").map(String.init), rest: String?
        if ["github.com", "www.github.com"].contains(host) {
            guard parts.count >= 2 else { return nil }
            if parts.count > 3, ["tree", "blob", "commits"].contains(parts[2]) { rest = parts[3...].joined(separator: "/") }
            parts = Array(parts[..<2])
        } else if host == "gitlab.com" {
            if let dash = parts.firstIndex(of: "-") {
                if parts.count > dash + 2, ["tree", "blob", "commits"].contains(parts[dash + 1]) { rest = parts[(dash + 2)...].joined(separator: "/") }
                parts = Array(parts[..<dash])
            }
            guard parts.count >= 2 else { return nil }
        } else { return nil }
        if let last = parts.last, last.hasSuffix(".git") { parts[parts.count - 1] = String(last.dropLast(4)) }
        location = "https://\(host.replacingOccurrences(of: "www.", with: ""))/" + parts.joined(separator: "/")
        self.rest = rest
        guard PackageDownloader.Repository(location) != nil else { return nil }
    }

    /// The branch that the link is about, if it has that branch.
    public func branch(in branches: [RepositoryBranches.Branch]) -> String? {
        guard let rest else { return nil }
        return branches.map(\.name).filter { rest == $0 || rest.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
}

public struct RepositoryBranches: Equatable, Sendable {
    public struct Branch: Equatable, Sendable {
        public let name: String
        /// The newest version of the code in it.
        public let commit: String
    }

    public var branches: [Branch] = []
    /// The one that the repository's page shows.
    public var main: String?
    /// Whether it only opened with a key.
    public var neededToken = false

    /// Reads the list that Git itself asks for. Unlike GitHub's other lists, this one isn't limited to a few an hour.
    init(refs data: Data) {
        var head: String?
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: "\0", maxSplits: 1)
            guard let words = parts.first?.split(separator: " "), words.count == 2, words[0].count >= 40 else { continue }
            let commit = String(words[0].suffix(40)), name = String(words[1])
            if name == "HEAD" {
                head = commit
                main = parts.dropFirst().first?.split(separator: " ").first { $0.hasPrefix("symref=HEAD:refs/heads/") }.map { String($0.dropFirst(23)) }
            }
            if name.hasPrefix("refs/heads/"), commit.allSatisfy(\.isHexDigit) { branches.append(Branch(name: String(name.dropFirst(11)), commit: commit)) }
        }
        if main == nil { main = branches.first { $0.commit == head }?.name }
    }
}

/// Gets whole projects from GitHub or GitLab.
public enum RepositoryImporter {
    /// Asks which branches there are, and what's the newest version of each.
    public static func branches(of location: String, token: String?) async throws -> RepositoryBranches {
        guard let repository = PackageDownloader.Repository(location) else { throw ImportError("That isn't a link to a GitHub or GitLab repository") }
        func ask(_ token: String?) async throws -> (Data, Int?) {
            var request = PackageDownloader.request(repository.versions, token: token)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode)
        }
        // Without the token first, because an expired one would stop public projects from opening too.
        var (data, status) = try await ask(nil)
        let isPrivate = status != 200
        if status != 200, repository.privateZip != nil, token?.isEmpty == false { (data, status) = try await ask(token) }
        let name = PackageDownload(location: location).identity
        switch status {
        case 200: break
        case 401, 403, 404:
            throw ImportError(token?.isEmpty == false ? "\(name) couldn't be opened with this key. Check the link, and that the key hasn't expired and can read that project"
                : "\(name) couldn't be found. If it's private, it needs a key", isHidden: true)
        case let code: throw ImportError("The site answered with error \(code.map(String.init) ?? "?"). Try again later")
        }
        var found = RepositoryBranches(refs: data)
        found.neededToken = isPrivate
        guard !found.branches.isEmpty else { throw ImportError("\(name) has no code in it yet") }
        return found
    }

    /// Downloads one version of a project into a new folder.
    /// - Returns: things that may be missing from it.
    public static func download(_ source: ProjectSource, to folder: URL, token: String?, progress: @escaping (String) -> Void) async throws -> [String] {
        guard let repository = PackageDownloader.Repository(source.location), source.commit.count == 40, source.commit.allSatisfy(\.isHexDigit) else {
            throw ImportError("That isn't a link to a GitHub or GitLab repository")
        }
        let files = FileManager.default
        try files.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        let downloader = PackageDownloader(importedFolder: folder.deletingLastPathComponent(), token: token, log: { _ in }, progress: progress)
        try await downloader.fetch(repository, source.commit, to: folder, name: source.name)
        // A repository can have others in it, which its zip leaves out.
        var notes: [String] = []
        for part in PackageDownloader.parts(of: folder) {
            let name = PackageDownload(location: part.location).identity
            do {
                guard !part.path.hasPrefix("/"), !part.path.split(separator: "/").contains(".."), let other = PackageDownloader.Repository(part.location),
                      let address = repository.details(source.commit, part.path) else { throw ImportError("") }
                let (data, _) = try await URLSession.shared.data(for: PackageDownloader.request(address, token: token))
                guard let version = PackageDownloader.partVersion(in: data) else { throw ImportError("") }
                try await downloader.fetch(other, version, to: folder.appendingPathComponent(part.path), name: name)
            } catch { notes.append("\(name), another repository inside this one, couldn't be downloaded.") }
        }
        if let example = largeFile(in: folder) {
            notes.append("Large files, such as \(example), are kept in another place (Git LFS), so they're missing.")
        }
        var saved = source
        // A moment later, so that the files themselves don't look edited.
        saved.date = Date().addingTimeInterval(1)
        try saved.write(to: folder)
        return notes
    }

    /// The version number that an app has on the site, without downloading everything. Not every project writes it in its project file.
    /// - Parameter path: the .xcodeproj, inside the repository.
    public static func appVersion(of source: ProjectSource, project path: String, target: String, token: String?) async -> String? {
        await file(path + "/project.pbxproj", of: source, token: token).flatMap { appVersion(in: $0, target: target) }
    }

    /// One file of a repository, without downloading everything.
    public static func file(_ file: String, of source: ProjectSource, token: String?) async -> Data? {
        guard let link = RepositoryLink(source.location), !file.split(separator: "/").contains("..") else { return nil }
        let name = link.location.split(separator: "/").dropFirst(2).joined(separator: "/")
        func ask(_ address: URL?, _ token: String?) async -> Data? {
            guard let address else { return nil }
            var request = PackageDownloader.request(address, token: token)
            request.timeoutInterval = 20
            if token != nil { request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept") }
            guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
        var data: Data?
        if link.location.hasPrefix("https://github.com/") {
            data = await ask(URL(string: "https://raw.githubusercontent.com")?.appendingPathComponent("\(name)/\(source.commit)/\(file)"), nil)
            if data == nil, let token, !token.isEmpty { data = await ask(PackageDownloader.Repository(link.location)?.details(source.commit, file), token) }
        } else {
            data = await ask(URL(string: "\(link.location)/-/raw/\(source.commit)")?.appendingPathComponent(file), nil)
        }
        return data
    }

    static func appVersion(in project: Data, target: String) -> String? {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), folder = place.appendingPathComponent("App.xcodeproj")
        defer { try? FileManager.default.removeItem(at: place) }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? project.write(to: folder.appendingPathComponent("project.pbxproj"))) != nil,
              let file = try? XcodeProject(projectFile: folder), let found = file.targets.first(where: { $0.name == target }) else { return nil }
        return file.settings(for: found)["MARKETING_VERSION"].flatMap { $0.isEmpty || $0.contains("$") ? nil : $0 }
    }

    /// GitHub's zips have a short note in place of files that are kept in Git LFS.
    static func largeFile(in folder: URL) -> String? {
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: .skipsHiddenFiles)
        while let file = found?.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true, let size = values.fileSize, size > 100, size < 300,
                  let data = try? Data(contentsOf: file), data.starts(with: Data("version https://git-lfs".utf8)) else { continue }
            return file.lastPathComponent
        }
        return nil
    }

    /// Files that were changed or added on this iPhone. An update would replace them.
    public static func editedFiles(in folder: URL) -> [String] {
        guard let source = ProjectSource.read(from: folder) else { return [] }
        var result: [String] = []
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: .skipsHiddenFiles)
        while let file = found?.nextObject() as? URL {
            if file.lastPathComponent == PackageDownloader.folderName { found?.skipDescendants(); continue }
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]), values.isRegularFile == true,
                  let date = values.contentModificationDate, date > source.date else { continue }
            result.append(file.lastPathComponent)
        }
        return result.sorted()
    }

    /// Puts a new version in the place of an old one. Downloaded packages stay if the project still asks for the same ones.
    public static func replace(_ old: URL, with new: URL) throws {
        let files = FileManager.default, packages = old.appendingPathComponent(PackageDownloader.folderName)
        let target = new.appendingPathComponent(PackageDownloader.folderName)
        let isMoved = files.fileExists(atPath: packages.path) && !files.fileExists(atPath: target.path) && wantedPackages(in: old) == wantedPackages(in: new)
        ProjectImporter.copyChoice(from: old, to: new)
        AddedLibraries.copy(from: old, to: new)
        if isMoved { try files.moveItem(at: packages, to: target) }
        // The old version is only removed once the new one is in its place.
        let aside = old.deletingLastPathComponent().appendingPathComponent(".old-" + UUID().uuidString)
        do {
            try files.moveItem(at: old, to: aside)
            do { try files.moveItem(at: new, to: old) } catch {
                try? files.moveItem(at: aside, to: old)
                throw error
            }
        } catch {
            if isMoved { try? files.moveItem(at: target, to: packages) }
            throw error
        }
        try? files.removeItem(at: aside)
    }

    /// Everything that decides which packages are downloaded.
    static func wantedPackages(in folder: URL) -> [String] {
        var result: [String] = []
        for project in ProjectImporter.findProjects(in: folder) {
            for package in (try? XcodeProject(projectFile: project))?.packages ?? [] { result.append("\(package.location) \(package.requirement) \(package.traits ?? [])") }
        }
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        while let file = found?.nextObject() as? URL {
            if file.lastPathComponent == PackageDownloader.folderName { found?.skipDescendants(); continue }
            if ["Package.resolved", "Package.swift", "Podfile", "Podfile.lock"].contains(file.lastPathComponent) {
                result.append((try? String(contentsOf: file, encoding: .utf8)) ?? "")
            }
        }
        return result.sorted()
    }
}
