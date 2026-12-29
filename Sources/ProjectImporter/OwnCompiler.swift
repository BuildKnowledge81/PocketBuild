import Foundation

/// The compiler that comes with PocketBuild. When PocketBuild builds a new version of itself, that version needs a copy,
/// because the compiler isn't part of the Xcode project.
public struct OwnCompiler {
    /// The PocketBuild that's running.
    let app: URL

    public init(app: URL) { self.app = app }

    private static let parts = ["HelloPhone", "HelloSwift", "Licenses.txt", "MiniSDK", "SwiftResources"]

    /// Signing tools can add libraries of their own, which don't belong in the next version.
    private static func isPart(framework name: String) -> Bool {
        name == "BuildEngine.framework" || name == "libPocketCompiler.dylib"
            || name.hasPrefix("lib") && (name.hasSuffix("Macros.dylib") || PackageMacros.ready[String(name.dropFirst(3).dropLast(6))] != nil) || name.hasPrefix("libSwift") || name.hasPrefix("lib_CompilerSwift") || name.hasPrefix("libswiftCompatibility")
    }

    public static func isNeeded(by plan: BuildPlan) -> Bool {
        !plan.isExtension && plan.packageModules.contains { $0.name == "ProjectBuilder" } && plan.packageModules.contains { $0.name == "ProjectImporter" }
    }

    /// Where each file goes in the new app. Files in a folder named Compiler next to the Xcode project replace the copied ones.
    func files(for plan: BuildPlan) throws -> [(path: String, file: URL)] {
        var found: [String: URL] = [:]
        func add(_ path: String, in root: URL) throws {
            let file = root.appendingPathComponent(path)
            guard Self.isDirectory(file) else { found[path] = file; return }
            for name in try FileManager.default.contentsOfDirectory(atPath: file.path) where ![".DS_Store", "_CodeSignature"].contains(name) {
                try add(path + "/" + name, in: root)
            }
        }
        let frameworks = (try? FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent("Frameworks").path)) ?? []
        for name in frameworks where Self.isPart(framework: name) { try add("Frameworks/" + name, in: app) }
        for name in Self.parts where FileManager.default.fileExists(atPath: app.appendingPathComponent(name).path) { try add(name, in: app) }
        guard found["Frameworks/BuildEngine.framework/BuildEngine"] != nil, found["Frameworks/libPocketCompiler.dylib"] != nil,
              found.keys.contains(where: { $0.hasPrefix("SwiftResources/") }) else {
            throw ImportError("This copy of PocketBuild is missing parts of its compiler, so it can't give them to the new version")
        }
        if let root = plan.settings["SRCROOT"] {
            let newer = URL(fileURLWithPath: root).appendingPathComponent("Compiler")
            for name in (try? FileManager.default.contentsOfDirectory(atPath: newer.path)) ?? [] where name != ".DS_Store" { try add(name, in: newer) }
        }
        return found.map { ($0.key, $0.value) }.sorted { $0.path < $1.path }
    }

    private static func isDirectory(_ file: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
