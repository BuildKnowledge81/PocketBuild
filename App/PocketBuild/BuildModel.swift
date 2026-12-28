import Foundation
import ProjectBuilder
import ProjectImporter

@MainActor
final class BuildModel: ObservableObject {
    @Published private(set) var plans: [BuildPlan] = []
    @Published var selected = 0
    @Published private(set) var problem: String?
    @Published private(set) var log = ""
    @Published private(set) var isBuilding = false
    @Published private(set) var ipa: URL?

    let project: SavedProject
    var plan: BuildPlan? { plans.indices.contains(selected) ? plans[selected] : nil }

    /// The person's own SDK if they've imported one, or the small one that comes with PocketBuild.
    static var sdk: URL { ProjectLibrary.importedSDK?.folder ?? Bundle.main.bundleURL.appendingPathComponent("MiniSDK") }

    /// Loaded once, because the compiler can't be unloaded.
    private nonisolated static let engine = Result {
        try BuildEngine(library: Bundle.main.bundleURL.appendingPathComponent("Frameworks/BuildEngine.framework/BuildEngine"))
    }

    init(project: SavedProject) { self.project = project }

    func load() async {
        let folder = project.folder
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                guard let file = ProjectImporter.findProjects(in: folder).first else { throw ImportError("The Xcode project is missing") }
                return try ProjectImporter.plans(for: file, importedFolder: folder)
            }
        }.value
        switch result {
        case .success(let found): (plans, problem) = (found, nil)
        case .failure(let error): (plans, problem) = ([], "\(error)")
        }
        if !plans.indices.contains(selected) { selected = 0 }
    }

    func build() async {
        guard !isBuilding else { return }
        isBuilding = true
        defer { isBuilding = false }
        (log, ipa) = ("", nil)
        await load() // Files may have been edited since the last build.
        guard let plan else { return }
        do {
            log = "Loading the compiler\n"
            // It's large, so loading it here would freeze the screen.
            let engine = try await Task.detached(priority: .userInitiated) { try Self.engine.get() }.value
            let builder = ProjectBuilder(engine: engine, sdk: Self.sdk,
                                         swiftResources: Bundle.main.bundleURL.appendingPathComponent("SwiftResources"),
                                         moduleCache: URL.cachesDirectory.appendingPathComponent("Modules"))
            let folder = project.folder
            let name = plan.target.replacingOccurrences(of: "/", with: "-")
            let output = URL.documentsDirectory.appendingPathComponent("\(name).ipa")
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("build")
            try await ProjectBuilder.runWithLargeStack { [weak self] in
                try builder.build(plan, importedFolder: folder, scratch: scratch, output: output) { text in
                    Task { @MainActor in self?.log += text }
                }
            }
            ipa = output
        } catch {
            // Let any compiler messages arrive first.
            await Task.yield()
            log += "\(error)\n"
        }
    }
}
