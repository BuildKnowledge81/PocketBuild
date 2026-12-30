import Foundation
import ProjectBuilder
import ProjectImporter

/// One imported project, kept in its own folder inside the app's Documents.
struct SavedProject: Identifiable, Hashable {
    let folder: URL
    var id: String { folder.lastPathComponent }
    var name: String { folder.lastPathComponent }
}

@MainActor
final class ProjectLibrary: ObservableObject {
    @Published private(set) var projects: [SavedProject] = []
    /// Zips put in PocketBuild's folder with the Files app, waiting to be imported.
    @Published private(set) var waitingZips: [URL] = []
    @Published private(set) var isImporting = false
    /// Which one is being imported, if there are several.
    @Published private(set) var importProgress = ""
    private var queue: [URL] = []

    nonisolated static var root: URL {
        URL.documentsDirectory.appendingPathComponent("Projects", isDirectory: true)
    }

    @Published private(set) var sdkVersions: [Platform: String] = [:]

    nonisolated static func sdkFolder(for platform: Platform) -> URL { URL.applicationSupportDirectory.appendingPathComponent("SDK/" + platform.sdkFile) }
    nonisolated static func importedSDK(for platform: Platform) -> PhoneSDK? { PhoneSDK(folder: sdkFolder(for: platform)) }

    init() { reload() }

    func deleteSDK(for platform: Platform) throws {
        try FileManager.default.removeItem(at: Self.sdkFolder(for: platform))
        reload()
    }

    func reload() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        projects = folders
            .filter { !$0.lastPathComponent.hasPrefix(".") && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { SavedProject(folder: $0.standardizedFileURL) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        sdkVersions = Dictionary(uniqueKeysWithValues: Platform.allCases.compactMap { platform in Self.importedSDK(for: platform).map { (platform, $0.version) } })
        waitingZips = files.filter { $0.pathExtension.lowercased() == "zip" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// - Parameter keepingBuilds: leaves the saved builds, which are then only under IPAs.
    func delete(_ projects: [SavedProject], keepingBuilds: Bool) throws {
        // Its files are being used.
        if let busy = projects.first(where: BuildModel.isWorking) { throw ImportError("\(busy.title) is being built or updated. Wait until it's finished, or cancel it first. Nothing was deleted") }
        defer { reload(); Task { await IPALibrary.shared.load() } }
        for project in projects {
            try FileManager.default.removeItem(at: project.folder)
            ProjectKey.save("", for: project.name)
            ProjectIcons.shared.forget(project.name)
            ProjectUpdates.shared.set(nil, for: project.name)
            BuildModel.forget(project)
            BuildQueue.shared.remove(projects: [project.name])
            let history = BuildHistory(project: project.name)
            if keepingBuilds {
                // Without the project, only the ones with an IPA can still be found.
                for record in history.records where record.ipa == nil { try? history.delete(record) }
            } else { try? FileManager.default.removeItem(at: history.folder) }
        }
    }

    /// Imports zips or folders one after another, because each can need a lot of memory. One that fails doesn't stop the others.
    /// - Returns: what went wrong, for each that failed.
    func add(_ sources: [URL]) async -> [String] {
        queue += sources
        // Other apps can share several files at once, and each of those arrives by itself.
        guard !isImporting else { return [] }
        isImporting = true
        defer { isImporting = false; importProgress = ""; reload() }
        var problems: [String] = [], done = 0
        while !queue.isEmpty {
            let source = queue.removeFirst(), total = done + queue.count + 1
            importProgress = total > 1 ? "\(done + 1) of \(total)" : ""
            do { try await add(source) } catch {
                let reason = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription
                problems.append(total > 1 ? "\(source.lastPathComponent): \(reason)" : reason)
            }
            done += 1
            reload()
        }
        return problems
    }

    private func finishImport() {
        isImporting = false
        reload()
        // Something may have been shared to PocketBuild in the meantime.
        if !queue.isEmpty { Task { _ = await add([]) } }
    }

    /// Adds Apple's SDKs from their zips, one after another. One that fails doesn't stop the others.
    /// - Returns: what went wrong, if anything did.
    func addSDKs(_ zips: [URL]) async -> String? {
        guard !isImporting else { return "Something else is being imported. Try again in a moment." }
        isImporting = true
        defer { importProgress = ""; finishImport() }
        var problems: [String] = []
        for (number, zip) in zips.enumerated() {
            importProgress = zips.count > 1 ? "\(number + 1) of \(zips.count)" : ""
            do { try await add(zip, isSDK: true) } catch {
                let reason = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription
                problems.append(zips.count > 1 ? "\(zip.lastPathComponent): \(reason)" : reason)
            }
            reload()
        }
        return problems.isEmpty ? nil : problems.joined(separator: "\n\n")
    }

    /// Whether something is going on that needs the files.
    var canStartFresh: Bool { !isImporting && !BuildModel.isAnyBusy && !BuildQueue.shared.isRunning && !SelfUpdate.shared.isWorking }

    /// Deletes everything, so that PocketBuild is like it was the first time it opened.
    func startFresh() async {
        guard canStartFresh else { return }
        isImporting = true
        await Task.detached(priority: .userInitiated) { BuildModel.deleteEverything() }.value
        if let name = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: name) }
        BuildQueue.shared.removeAll()
        BuildModel.forgetAll()
        ProjectIcons.shared.forgetAll()
        ProjectUpdates.shared.forgetAll()
        UpdateNotices.shared.schedule()
        SelfUpdate.shared.forget()
        await IPALibrary.shared.load()
        isImporting = false
        reload()
    }

    /// Downloads a project from GitHub.
    /// - Returns: the project, and what may be missing from it.
    func add(_ source: ProjectSource, key: String?, progress: @escaping @Sendable (String) -> Void) async throws -> (project: SavedProject, notes: [String]) {
        guard !isImporting else { throw ImportError("Something else is being imported. Try again in a moment.") }
        isImporting = true
        defer { finishImport() }
        let result = try await Task.detached(priority: .userInitiated) {
            let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: place) }
            let folder = place.appendingPathComponent("Project")
            let notes = try await RepositoryImporter.download(source, to: folder, token: key, progress: progress)
            guard !ProjectImporter.findProjects(in: folder).isEmpty else {
                throw ImportError("There's no Xcode project (.xcodeproj) or XcodeGen file (project.yml) in \(source.name), or on this branch. Some projects make theirs with a tool that only runs on a Mac, such as Tuist.")
            }
            let target = Self.freePlace(for: source.name)
            try FileManager.default.moveItem(at: folder, to: target)
            return (SavedProject(folder: target.standardizedFileURL), notes)
        }.value
        // An older project with this name may have had another one.
        let problem = ProjectKey.save(key ?? "", for: result.0.name)
        return (result.0, result.1 + (problem.map { [$0] } ?? []))
    }

    private nonisolated static func freePlace(for name: String) -> URL {
        var target = root.appendingPathComponent(name), number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = root.appendingPathComponent("\(name) \(number)")
            number += 1
        }
        return target
    }

    /// Copies in a zip or folder. A zip can also hold Apple's SDK. Nothing is kept if it has no Xcode project.
    private func add(_ source: URL, isSDK: Bool = false) async throws {
        try await Task.detached(priority: .userInitiated) {
            let allowed = source.startAccessingSecurityScopedResource()
            defer { if allowed { source.stopAccessingSecurityScopedResource() } }
            let files = FileManager.default
            let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? files.removeItem(at: temporary) }

            var isDirectory: ObjCBool = false
            files.fileExists(atPath: source.path, isDirectory: &isDirectory)
            if isDirectory.boolValue {
                try files.copyItem(at: source, to: temporary)
            } else {
                let data = try Data(contentsOf: source, options: .mappedIfSafe)
                if let location = try PhoneSDK.location(inZip: data) {
                    let platform = try PhoneSDK.platform(inZip: data, location: location)
                    var folder = try PhoneSDK.install(zip: data, location: location, to: Self.sdkFolder(for: platform)).folder
                    // It can be imported again, so it doesn't belong in backups.
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try? folder.setResourceValues(values)
                    return
                }
                if isSDK { throw ImportError("There's no SDK in that zip. It should be iPhoneOS.sdk.zip or AppleTVOS.sdk.zip, from a Mac with Xcode.") }
                try files.createDirectory(at: temporary, withIntermediateDirectories: true)
                try ZipArchive.extract(data, to: temporary, keepingLinks: true)
            }
            guard let project = ProjectImporter.findProjects(in: temporary).first else {
                throw ImportError("There's no .xcodeproj or project.yml in there. Zip the whole project folder, then try again.")
            }
            try files.moveItem(at: temporary, to: Self.freePlace(for: project.deletingPathExtension().lastPathComponent))
        }.value
    }
}
