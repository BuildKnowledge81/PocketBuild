import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Which version of a package a project wants.
public enum PackageRequirement: Codable, Equatable {
    case branch(String)
    case revision(String)
    /// Any version from the first up to, but not including, the second.
    case range(from: String, to: String)
    case exact(String)
    /// A version by its exact name on the site it comes from.
    case tag(String)
    case any

    static func upToNextMajor(_ version: String) -> PackageRequirement { next(version, keeping: 1) }
    static func upToNextMinor(_ version: String) -> PackageRequirement { next(version, keeping: 2) }

    private static func next(_ version: String, keeping count: Int) -> PackageRequirement {
        guard let v = PackageVersion(version) else { return .any }
        return .range(from: version, to: count == 1 ? "\(v.numbers[0] + 1).0.0" : "\(v.numbers[0]).\(v.numbers[1] + 1).0")
    }

    func allows(_ version: PackageVersion) -> Bool {
        switch self {
        case .branch, .revision, .tag: return false
        case .exact(let text): return PackageVersion(text) == version
        case .any: return version.suffix.isEmpty
        case .range(let from, let to):
            guard let low = PackageVersion(from), let high = PackageVersion(to) else { return false }
            // Test versions, such as 2.0.0-beta.1, only count when asked for.
            if !version.suffix.isEmpty, low.suffix.isEmpty || version.numbers != low.numbers { return false }
            return version >= low && version < high
        }
    }
}

/// A version such as 1.2.3 or v2.0.0-beta.1.
struct PackageVersion: Comparable {
    let numbers: [Int]
    let suffix: String

    init?(_ text: String) {
        var text = Substring(text)
        if text.hasPrefix("v") { text = text.dropFirst() }
        text = text.prefix { $0 != "+" }
        let main = text.prefix { $0 != "-" }
        let parts = main.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0.map { (0..<1_000_000_000).contains($0) } ?? false }) else { return nil }
        numbers = parts.compactMap { $0 } + [Int](repeating: 0, count: 3 - parts.count)
        suffix = String(text.dropFirst(main.count + 1))
    }

    static func < (a: PackageVersion, b: PackageVersion) -> Bool {
        if a.numbers != b.numbers { return a.numbers.lexicographicallyPrecedes(b.numbers) }
        if a.suffix.isEmpty || b.suffix.isEmpty { return !a.suffix.isEmpty && b.suffix.isEmpty }
        return a.suffix.compare(b.suffix, options: .numeric) == .orderedAscending
    }
}

/// Something a project needs from the internet.
public struct PackageDownload: Codable, Equatable {
    public var location: String
    public var requirement: PackageRequirement = .any
    /// For a library that's downloaded by itself: its folder, and a code that proves it's the right file.
    public var libraryFolder: String?
    public var checksum: String?
    /// Where to put a package or a single file, when that isn't up to its name.
    public var folder: String?
    public var file: String?
    /// For the tools that make macros, which every project shares.
    public var isMacroKit: Bool?

    /// Different things can come from the same address, such as two versions.
    var key: String { [location, folder ?? "", libraryFolder ?? "", file ?? ""].joined(separator: "\n") }

    /// How packages are told apart: the last part of the address, in lowercase.
    public var identity: String {
        let last = location.split(separator: "/").last.map { $0.lowercased() } ?? ""
        return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
    }
}

/// Gets the packages a project needs. They're kept in the project's folder, so later builds work offline.
public struct PackageDownloader {
    /// Where packages are kept, inside the imported folder.
    public static let folderName = "PocketBuild Packages"

    let folder: URL
    /// Exact versions that Xcode wrote down in `Package.resolved`, by package identity.
    let pins: [String: String]
    let log: (String) -> Void
    let progress: (String) -> Void
    /// The person's own GitHub token, for packages that only they can see.
    let token: String?

    public init(importedFolder: URL, token: String? = nil, log: @escaping (String) -> Void, progress: @escaping (String) -> Void = { _ in }) {
        self.token = token.flatMap { $0.isEmpty ? nil : $0 }
        folder = importedFolder.appendingPathComponent(Self.folderName)
        let all = Self.allPins(in: importedFolder), old = all.filter { PackageMacros.isTooOld($0.id, $0.version ?? "") }
        // Packages by the same people are made to go together, so those get new versions too.
        let owners = Set(old.map { Self.owner($0.location) })
        pins = Dictionary(all.filter { !owners.contains(Self.owner($0.location)) }.map { ($0.id, $0.commit) }) { $1 }
        if !old.isEmpty { log("PocketBuild's macros need newer versions than the project's list has: \(old.map(\.id).joined(separator: ", ")), and what goes with it\n") }
        self.log = log
        self.progress = progress
    }

    /// Downloads everything `find` asks for, then looks again, because packages can need other packages.
    /// `progress` gets a short text about the current download, about twice a second.
    public static func run(importedFolder: URL, token: String? = nil, log: @escaping (String) -> Void, progress: @escaping (String) -> Void = { _ in },
                           find: () throws -> [PackageDownload]) async throws {
        let downloader = PackageDownloader(importedFolder: importedFolder, token: token, log: log, progress: progress)
        var done: Set<String> = []
        for _ in 0..<60 {
            let wanted = try find().filter { !done.contains($0.key) }
            if wanted.isEmpty { return }
            for package in wanted where done.insert(package.key).inserted {
                try Task.checkCancellation()
                try await downloader.download(package)
            }
        }
        throw ImportError("The packages need too many other packages")
    }

    static func pins(in folder: URL) -> [String: String] { Dictionary(allPins(in: folder).map { ($0.id, $0.commit) }) { $1 } }

    /// Such as "github.com/apple".
    private static func owner(_ location: String) -> String {
        location.lowercased().split(separator: "/").dropFirst(location.contains("://") ? 1 : 0).dropLast().joined(separator: "/")
    }

    static func allPins(in folder: URL) -> [(id: String, location: String, commit: String, version: String?)] {
        struct File: Decodable {
            struct State: Decodable { let revision: String?, version: String? }
            struct Pin: Decodable { let location: String?, repositoryURL: String?, state: State }
            struct Old: Decodable { let pins: [Pin] }
            let pins: [Pin]?, object: Old?
        }
        guard let project = ProjectImporter.findProjects(in: folder).first else { return [] }
        let workspaces = [project.appendingPathComponent("project.xcworkspace"), project.deletingPathExtension().appendingPathExtension("xcworkspace")]
        var result: [(id: String, location: String, commit: String, version: String?)] = []
        for workspace in workspaces {
            guard let data = try? Data(contentsOf: workspace.appendingPathComponent("xcshareddata/swiftpm/Package.resolved")),
                  let file = try? JSONDecoder().decode(File.self, from: data) else { continue }
            for pin in file.pins ?? file.object?.pins ?? [] {
                guard let location = pin.location ?? pin.repositoryURL, let revision = pin.state.revision else { continue }
                result.append((PackageDownload(location: location).identity, location, revision, pin.state.version))
            }
        }
        return result
    }

    private func download(_ package: PackageDownload) async throws {
        if let library = package.libraryFolder { return try await downloadLibrary(package, to: library) }
        if let file = package.file { return try await downloadFile(package, to: file) }
        if package.isMacroKit == true { return try await downloadMacroKit(package) }
        guard let repository = Repository(package.location) else {
            throw ImportError("Packages can only be downloaded from GitHub and GitLab, not \(package.location)")
        }
        let id = package.identity
        guard Self.isSafeName(id) else { throw ImportError("\(package.location) isn't a usable package address") }
        let commit: String, version: String
        switch (package.requirement, pins[id]) {
        case (.revision(let revision), _): (commit, version) = (revision, String(revision.prefix(7)))
        case (_, let pin?) where package.folder == nil: (commit, version) = (pin, String(pin.prefix(7)))
        default: (commit, version) = try await choose(package, from: repository)
        }
        guard commit.count <= 64, !commit.isEmpty, commit.allSatisfy({ $0.isHexDigit }) else { throw ImportError("\(id) has an unusual version, \(commit)") }
        log("Downloading \(id) (\(version))\n")
        let target = package.folder.map { folder.deletingLastPathComponent().appendingPathComponent($0) } ?? folder.appendingPathComponent(id)
        try await fetch(repository, commit, to: target, name: id)
        for part in Self.missingParts(of: target) {
            // The list of files says which version of the other repository belongs here.
            guard let address = repository.details(commit, part.path), let other = Repository(part.location) else {
                throw ImportError("\(id) needs \(part.location), which can only be downloaded from GitHub")
            }
            // GitHub answers more questions an hour for people it knows.
            let (data, _) = try await URLSession.shared.data(for: Self.request(address, token: token))
            guard let version = Self.partVersion(in: data) else { throw ImportError("\(id) needs \(part.location), but GitHub didn't say which version") }
            let name = PackageDownload(location: part.location).identity
            log("Downloading \(name) (\(version.prefix(7))), a part of \(id)\n")
            try await fetch(other, version, to: target.appendingPathComponent(part.path), name: name)
        }
    }

    /// Other repositories inside a package, which its zip doesn't have, that its code needs.
    static func missingParts(of folder: URL) -> [(path: String, location: String)] {
        let parts = parts(of: folder)
        guard !parts.isEmpty, let manifest = try? PackageManifest.read(folder).manifest else { return [] }
        func standard(_ path: String) -> String { URL(fileURLWithPath: "/" + path).standardizedFileURL.path }
        let used = manifest.targets.filter { ![.testTarget, .plugin].contains($0.kind) }.flatMap { target -> [String] in
            let folder = target.path ?? "Sources/\(target.name)"
            return (target.sources.isEmpty ? [folder] : target.sources.map { folder + "/" + $0 }) + (target.headers.map { [folder + "/" + $0] } ?? [])
        }.map(standard)
        let excluded = manifest.targets.flatMap { target in target.exclude.map { standard((target.path ?? "Sources/\(target.name)") + "/" + $0) } }
        return parts.filter { part in
            let place = standard(part.path)
            guard !part.path.split(separator: "/").contains(".."), !excluded.contains(where: { place == $0 || place.hasPrefix($0 + "/") }) else { return false }
            return used.contains { place == $0 || place.hasPrefix($0 + "/") || $0.hasPrefix(place + "/") }
        }
    }

    static func partVersion(in data: Data) -> String? {
        struct Details: Decodable { let type: String, sha: String }
        guard let found = try? JSONDecoder().decode(Details.self, from: data), found.type == "submodule", found.sha.count <= 64, found.sha.allSatisfy(\.isHexDigit) else { return nil }
        return found.sha
    }

    /// Finds the newest version that fits, by asking for the list that git itself uses.
    private func choose(_ package: PackageDownload, from repository: Repository) async throws -> (commit: String, version: String) {
        var (data, response) = try await URLSession.shared.data(from: repository.versions)
        if (response as? HTTPURLResponse)?.statusCode != 200, token != nil, repository.privateZip != nil {
            (data, response) = try await URLSession.shared.data(for: Self.request(repository.versions, token: token))
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            guard repository.privateZip != nil else { throw ImportError("\(package.location) can't be reached. It may be private, or it may have moved.") }
            throw Self.hidden(package.identity, hasToken: token != nil)
        }
        let found = Self.references(in: data)
        if case .branch(let name) = package.requirement {
            guard let commit = name == "HEAD" ? Self.newest(in: data) : found["refs/heads/" + name] else { throw ImportError("\(package.identity) has no branch called \(name)") }
            return (commit, name)
        }
        if case .tag(let name) = package.requirement {
            guard let commit = found["refs/tags/" + name] else { throw ImportError("\(package.identity) has no version called \(name)") }
            return (commit, name)
        }
        let versions = found.compactMap { name, commit -> (PackageVersion, String, String)? in
            guard name.hasPrefix("refs/tags/") else { return nil }
            let tag = String(name.dropFirst(10))
            return PackageVersion(tag).map { ($0, tag, commit) }
        }
        let fitting = versions.filter { package.requirement.allows($0.0) }
        // The version that PocketBuild's macros are for is the safest choice.
        if let own = PackageMacros.version(for: package.identity), let match = fitting.first(where: { $0.0 == own }) { return (match.2, match.1) }
        guard let best = fitting.max(by: { $0.0 < $1.0 }) else {
            throw ImportError("\(package.identity) has no version that fits this project")
        }
        return (best.2, best.1)
    }

    /// Reads lines like "0032<commit> refs/tags/1.0.0". An entry ending in ^{} is the commit that a tag points to.
    static func references(in data: Data) -> [String: String] {
        var result: [String: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let words = line.prefix { $0 != "\0" }.split(separator: " ")
            guard words.count == 2, words[1].hasPrefix("refs/"), words[0].count >= 40 else { continue }
            let commit = String(words[0].suffix(40))
            if words[1].hasSuffix("^{}") { result[String(words[1].dropLast(3))] = commit }
            else if result[String(words[1])] == nil { result[String(words[1])] = commit }
        }
        return result
    }

    /// The commit that a repository opens with. It's the first in the list, before the branches.
    static func newest(in data: Data) -> String? {
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let words = line.prefix { $0 != "\0" }.split(separator: " ")
            if words.count == 2, words[1] == "HEAD", words[0].count >= 40 { return String(words[0].suffix(40)) }
        }
        return nil
    }

    private func downloadFile(_ package: PackageDownload, to path: String) async throws {
        guard let url = URL(string: package.location), url.scheme == "https" else { throw ImportError("\(package.location) isn't a usable address") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ImportError("\(url.lastPathComponent) couldn't be downloaded") }
        let target = folder.deletingLastPathComponent().appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    private func downloadMacroKit(_ package: PackageDownload) async throws {
        guard let place = MacroKit.place, let url = URL(string: package.location) else { return }
        // Another project may have downloaded it by now.
        if MacroKit.isInstalled { return }
        log("Downloading the tools for macros. Every project uses these, so this only happens once\n")
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await fetch(url, to: place, name: "Tools for macros", checksum: package.checksum, dropFirstFolder: false)
        MacroKit.removeOldKits()
    }

    private func downloadLibrary(_ package: PackageDownload, to path: String) async throws {
        guard let url = URL(string: package.location), url.scheme == "https", url.pathExtension == "zip" else {
            throw ImportError("\(package.location) isn't a kind of library PocketBuild can download")
        }
        log("Downloading \(url.lastPathComponent)\n")
        let target = folder.deletingLastPathComponent().appendingPathComponent(path)
        try await fetch(url, to: target, name: url.lastPathComponent, checksum: package.checksum, dropFirstFolder: false)
    }

    func fetch(_ repository: Repository, _ commit: String, to target: URL, name: String) async throws {
        do { try await fetch(repository.zip(commit), to: target, name: name) } catch let error as MissingFile {
            guard let zip = repository.privateZip?(commit) else { throw error }
            guard token != nil else { throw Self.hidden(name, hasToken: false) }
            do { try await fetch(zip, to: target, name: name) } catch is MissingFile { throw Self.hidden(name, hasToken: true) }
        }
    }

    /// Every other repository that belongs inside this one.
    static func parts(of folder: URL) -> [(path: String, location: String)] {
        guard let list = try? String(contentsOf: folder.appendingPathComponent(".gitmodules"), encoding: .utf8) else { return [] }
        var parts: [(path: String, location: String)] = [], path = "", location = ""
        func finish() {
            if !path.isEmpty, !location.isEmpty { parts.append((path, location)) }
            (path, location) = ("", "")
        }
        for line in list.split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") { finish() }
            let words = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard words.count == 2 else { continue }
            if words[0] == "path" { path = words[1] }
            if words[0] == "url" { location = words[1] }
        }
        finish()
        return parts
    }

    struct MissingFile: Error, CustomStringConvertible, LocalizedError {
        let name: String
        var description: String { "\(name) couldn't be downloaded" }
        var errorDescription: String? { description }
    }

    /// GitHub doesn't say whether a package is private or doesn't exist.
    static func hidden(_ name: String, hasToken: Bool) -> ImportError {
        ImportError(hasToken ? "\(name) couldn't be found with this project's key. Check that the key hasn't expired and can read that repository"
            : "\(name) couldn't be found. If it's private, add a key on the project's page", isHidden: true)
    }

    /// The token only goes to GitHub itself, never to other sites that a project mentions.
    static func request(_ url: URL, token: String?) -> URLRequest {
        var request = URLRequest(url: url)
        guard let token, url.scheme == "https", url.user == nil, url.port == nil else { return request }
        switch url.host {
        case "github.com": request.setValue("Basic " + Data("x-access-token:\(token)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        case "api.github.com": request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        default: break
        }
        return request
    }

    private func fetch(_ url: URL, to target: URL, name: String, checksum: String? = nil, dropFirstFolder: Bool = true) async throws {
        let files = FileManager.default
        let file = files.temporaryDirectory.appendingPathComponent("PocketBuild-\(UUID().uuidString).zip")
        defer { try? files.removeItem(at: file) }
        let response = try await receive(url, as: file, name: name)
        progress("\(name): unpacking")
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MissingFile(name: name) }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        #if canImport(CryptoKit)
        if let checksum, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() != checksum.lowercased() {
            throw ImportError("\(name) isn't the file its package describes, so it wasn't used")
        }
        #endif
        // Unpacked somewhere else first, so a failed download never looks like a finished one.
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".unpacking")
        try? files.removeItem(at: temporary)
        defer { try? files.removeItem(at: temporary) }
        try ZipArchive.extract(data, to: temporary, maxTotalSize: 2 << 30, keepingLinks: true, include: Self.isUseful)
        var contents = temporary
        if dropFirstFolder {
            guard let first = try files.contentsOfDirectory(atPath: temporary.path).first else { throw ImportError("\(name) is empty") }
            contents = temporary.appendingPathComponent(first)
        }
        try? files.removeItem(at: target)
        try files.moveItem(at: contents, to: target)
    }

    /// Downloads a file while reporting how far it is.
    private func receive(_ url: URL, as file: URL, name: String) async throws -> URLResponse? {
        progress("\(name): connecting")
        let running = Running()
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let receiver = Receiver(file: file, continuation: continuation) { [progress] received, expected in
                    progress("\(name): " + Self.describe(received: received, expected: expected))
                }
                let session = URLSession(configuration: .default, delegate: receiver, delegateQueue: nil)
                let task = session.downloadTask(with: Self.request(url, token: token))
                task.resume()
                running.set(task)
                session.finishTasksAndInvalidate()
            }
        } onCancel: { running.cancel() }
        try Task.checkCancellation()
        return response
    }

    /// A download that can be stopped, also if that's asked before it has started.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?, isCancelled = false

        func set(_ new: URLSessionTask) {
            let stops = lock.withLock { task = new; return isCancelled }
            if stops { new.cancel() }
        }

        func cancel() {
            let task = lock.withLock { isCancelled = true; return self.task }
            task?.cancel()
        }
    }

    /// The session calls these one at a time, so nothing here is used from two threads at once.
    private final class Receiver: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let file: URL, continuation: CheckedContinuation<URLResponse?, Error>, report: (Int64, Int64) -> Void
        private var lastReport = Date.distantPast, problem: Error?

        init(file: URL, continuation: CheckedContinuation<URLResponse?, Error>, report: @escaping (Int64, Int64) -> Void) {
            (self.file, self.continuation, self.report) = (file, continuation, report)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard Date().timeIntervalSince(lastReport) >= 0.5 else { return }
            lastReport = Date()
            report(totalBytesWritten, totalBytesExpectedToWrite)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // It's deleted as soon as this returns.
            do { try FileManager.default.moveItem(at: location, to: file) } catch { problem = error }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error = error ?? problem { continuation.resume(throwing: error) } else { continuation.resume(returning: task.response) }
        }
    }

    /// GitHub usually doesn't say how large a package is, so then there's only an amount and no percentage.
    static func describe(received: Int64, expected: Int64) -> String {
        func megabytes(_ bytes: Int64) -> String { String(format: bytes < 10_000_000 ? "%.1f MB" : "%.0f MB", Double(bytes) / 1_000_000) }
        guard received > 0 else { return "connecting" }
        guard expected >= received else { return megabytes(received) }
        return "\(received * 100 / expected)% of \(megabytes(expected))"
    }

    /// Libraries come with versions for Macs, watches and simulators, which are most of the download.
    static func isUseful(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard let library = parts.firstIndex(where: { $0.hasSuffix(".xcframework") }), parts.count > library + 1 else { return true }
        let version = parts[library + 1]
        return version == "Info.plist" || (version.hasPrefix("ios-") || version.hasPrefix("tvos-")) && !version.hasSuffix("-simulator") && !version.hasSuffix("-maccatalyst")
    }

    static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    /// A public repository on a site that offers zips.
    struct Repository {
        let versions: URL
        let zip: (String) -> URL
        /// The same for repositories that need a token.
        private(set) var privateZip: ((String) -> URL)?
        /// Where to ask about one file or folder.
        private(set) var details: (_ commit: String, _ path: String) -> URL? = { _, _ in nil }

        init?(_ location: String) {
            var text = location
            for prefix in ["git@github.com:", "ssh://git@github.com/", "http://github.com/"] where text.hasPrefix(prefix) {
                text = "https://github.com/" + text.dropFirst(prefix.count)
            }
            if text.hasSuffix("/") { text.removeLast() }
            if text.hasSuffix(".git") { text.removeLast(4) }
            guard let url = URL(string: text), url.scheme == "https", url.user == nil, let host = url.host?.lowercased(),
                  let versions = URL(string: text + ".git/info/refs?service=git-upload-pack") else { return nil }
            let path = url.path.split(separator: "/").map(String.init)
            guard path.count >= 2, path.allSatisfy({ $0 != ".." }) else { return nil }
            self.versions = versions
            switch host {
            case "github.com", "www.github.com":
                guard path.count == 2 else { return nil }
                zip = { URL(string: "https://codeload.github.com")!.appendingPathComponent("\(path[0])/\(path[1])/zip/\($0)") }
                privateZip = { URL(string: "https://api.github.com")!.appendingPathComponent("repos/\(path[0])/\(path[1])/zipball/\($0)") }
                details = { commit, file in
                    var address = URLComponents(string: "https://api.github.com")
                    address?.path = "/repos/\(path[0])/\(path[1])/contents/\(file)"
                    address?.queryItems = [URLQueryItem(name: "ref", value: commit)]
                    return address?.url
                }
            case "gitlab.com":
                zip = { url.appendingPathComponent("-/archive/\($0)/\(path[path.count - 1])-\($0).zip") }
            default: return nil
            }
        }
    }
}
