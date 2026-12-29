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

    @Published private(set) var sdkVersion: String?

    private nonisolated static var sdkFolder: URL { URL.applicationSupportDirectory.appendingPathComponent("SDK/iPhoneOS.sdk") }
    nonisolated static var importedSDK: PhoneSDK? { PhoneSDK(folder: sdkFolder) }

    init() { reload() }

    func deleteSDK() throws {
        try FileManager.default.removeItem(at: Self.sdkFolder)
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
        sdkVersion = Self.importedSDK?.version
        waitingZips = files.filter { $0.pathExtension.lowercased() == "zip" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func delete(_ projects: [SavedProject]) throws {
        defer { reload() }
        for project in projects { try FileManager.default.removeItem(at: project.folder) }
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

    /// Copies in a zip or folder. A zip can also hold Apple's SDK. Nothing is kept if it has no Xcode project.
    private func add(_ source: URL) async throws {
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
                    var folder = try PhoneSDK.install(zip: data, location: location, to: Self.sdkFolder).folder
                    // It can be imported again, so it doesn't belong in backups.
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try? folder.setResourceValues(values)
                    return
                }
                try files.createDirectory(at: temporary, withIntermediateDirectories: true)
                try ZipArchive.extract(data, to: temporary)
            }
            guard let project = ProjectImporter.findProjects(in: temporary).first else {
                throw ImportError("There's no .xcodeproj in there. Zip the whole project folder, then try again.")
            }
            let name = project.deletingPathExtension().lastPathComponent
            var target = Self.root.appendingPathComponent(name), number = 2
            while files.fileExists(atPath: target.path) {
                target = Self.root.appendingPathComponent("\(name) \(number)")
                number += 1
            }
            try files.moveItem(at: temporary, to: target)
        }.value
    }
}
