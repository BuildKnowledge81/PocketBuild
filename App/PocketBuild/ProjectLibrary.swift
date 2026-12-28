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

    func delete(_ project: SavedProject) throws {
        try FileManager.default.removeItem(at: project.folder)
        reload()
    }

    /// Copies in a zip or folder. A zip can also hold Apple's SDK. Nothing is kept if it has no Xcode project.
    func add(_ source: URL) async throws {
        isImporting = true
        defer { isImporting = false; reload() }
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
