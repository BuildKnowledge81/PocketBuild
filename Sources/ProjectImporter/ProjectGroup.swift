import Foundation

/// A project together with the ones that it uses parts of. Xcode finds those inside the project, or next to it in a workspace.
struct ProjectGroup {
    /// A target, and the project that it's in.
    struct Part {
        let project: XcodeProject, target: XcodeProject.Target
        var id: String { project.file.path + "\n" + target.id }
    }

    /// The first one is the project itself.
    let projects: [XcodeProject]
    /// The names of the files that the targets of the other projects make.
    private let products: [String: [Part]]

    init(_ main: XcodeProject, importedFolder: URL) {
        let base = importedFolder.standardizedFileURL.path
        var found = [main], seen: Set<String> = [main.file.path]
        var waiting = main.nestedProjects + Self.workspaces(with: main.file, in: importedFolder).flatMap(Self.projects(inWorkspace:))
        while !waiting.isEmpty, found.count < 50 {
            let file = waiting.removeFirst().standardizedFileURL
            // Pods are read from their own descriptions, and nothing outside of the imported folder is.
            guard file.path.hasPrefix(base + "/"), file.lastPathComponent != "Pods.xcodeproj", seen.insert(file.path).inserted, let project = try? XcodeProject(projectFile: file) else { continue }
            found.append(project)
            waiting += project.nestedProjects
        }
        projects = found
        var products: [String: [Part]] = [:]
        for project in found.dropFirst() {
            for target in project.targets where target.isFramework && project.isForThisPlatform(target) {
                for name in project.productNames(of: target) { products[name, default: []].append(Part(project: project, target: target)) }
            }
        }
        self.products = products
    }

    /// The workspaces that a project is in, starting with the nearest.
    static func workspaces(with project: URL, in importedFolder: URL) -> [URL] {
        let files = FileManager.default, top = importedFolder.standardizedFileURL.path
        var folder = project.standardizedFileURL.deletingLastPathComponent(), result: [URL] = []
        while folder.path == top || folder.path.hasPrefix(top + "/") {
            for name in ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where name.hasSuffix(".xcworkspace") {
                let workspace = folder.appendingPathComponent(name)
                if projects(inWorkspace: workspace).contains(where: { $0.path == project.standardizedFileURL.path }) { result.append(workspace) }
            }
            guard folder.path != top else { break }
            folder.deleteLastPathComponent()
        }
        return result
    }

    static func projects(inWorkspace workspace: URL) -> [URL] {
        guard let data = try? Data(contentsOf: workspace.appendingPathComponent("contents.xcworkspacedata")), let root = try? MarkupNode.parse(data) else { return [] }
        let base = workspace.deletingLastPathComponent()
        var result: [URL] = []
        // Places are relative to the group that they're in, or to the workspace.
        func look(in node: MarkupNode, _ folder: URL, depth: Int = 0) {
            guard depth < 20 else { return }
            for child in node.children {
                let parts = (child.attributes["location"] ?? "").split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let path = parts.count > 1 ? parts[1] : "", start = parts.first == "container" ? base : folder
                let place = parts.first == "absolute" ? URL(fileURLWithPath: path) : path.isEmpty ? start : start.appendingPathComponent(path)
                if child.name == "Group" { look(in: child, place, depth: depth + 1) } else if child.name == "FileRef", place.pathExtension == "xcodeproj" { result.append(place.standardizedFileURL) }
            }
        }
        look(in: root, base)
        return result
    }

    /// The frameworks and libraries that a target needs, in the order they have to be built.
    /// - Returns: also the ones that no project here makes.
    func frameworks(for target: XcodeProject.Target, in project: XcodeProject) -> (parts: [Part], missing: [String]) {
        var result: [Part] = [], missing: [String] = [], visited: Set<String> = [Part(project: project, target: target).id]
        func visit(_ part: Part) {
            let own = part.project.directFrameworks(for: part.target)
            var needed = own.map { Part(project: part.project, target: $0) }
            let ownNames = Set(own.flatMap(part.project.productNames(of:)))
            for name in part.project.linkedProducts(of: part.target) where !ownNames.contains(name) {
                if let other = products[name]?.first(where: { $0.project.file != part.project.file }) { needed.append(other) } else if !missing.contains(name) { missing.append(name) }
            }
            for name in part.project.outsideDependencies(of: part.target) {
                if let other = products.values.joined().first(where: { $0.target.name == name && $0.project.file != part.project.file }) { needed.append(other) }
            }
            for other in needed where visited.insert(other.id).inserted {
                visit(other)
                result.append(other)
            }
        }
        visit(Part(project: project, target: target))
        return (result, missing)
    }
}
