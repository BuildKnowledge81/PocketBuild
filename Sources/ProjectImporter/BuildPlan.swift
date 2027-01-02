import Foundation

public struct Issue: Codable, Equatable {
    public enum Level: String, Codable {
        /// Builds, but something is left out or simplified.
        case note
        /// Not proven to work on the phone.
        case risky
        /// Can't be built on the phone yet.
        case blocked
    }
    /// The title of the warning about API keys that have no value.
    public static let emptyKeys = "Empty keys"

    public let level: Level
    public let title: String
    public let detail: String
}

extension BuildPlan {
    /// Adds a widget or another extension. The app can do without one, so it's left out if it can't be built.
    mutating func add(extension part: BuildPlan) {
        let toDownload = "Packages to download"
        if let problem = part.issues.first(where: { $0.level == .blocked && !($0.title == toDownload && !part.downloads.isEmpty) }) {
            return leaveOut("\(part.target) (\(problem.title.prefix(1).lowercased() + problem.title.dropFirst()): \(problem.detail.hasSuffix(".") ? String(problem.detail.dropLast()) : problem.detail))")
        }
        downloads += part.downloads.filter { !downloads.contains($0) }
        for issue in part.issues {
            let issue = Issue(level: issue.level, title: issue.title, detail: "In \(part.target): \(issue.detail)")
            if !issues.contains(issue) { issues.append(issue) }
        }
        extensions.append(part)
    }

    mutating func leaveOut(_ name: String) {
        let title = "Extensions left out", old = issues.firstIndex { $0.title == title }
        let detail = old.map { issues.remove(at: $0).detail.dropLast() + ", " } ?? "The main app would be built without: "
        issues.append(Issue(level: .note, title: title, detail: detail + name + "."))
    }

    /// Adds one of the project's own frameworks.
    mutating func add(_ framework: BuildPlan) {
        // Everything goes in the app's own folder, where the app's files win.
        func place(_ path: String) -> String {
            let parts = path.split(separator: "/").suffix(2)
            return (parts.first?.hasSuffix(".lproj") == true ? parts.joined(separator: "/") : String(parts.last ?? "")).lowercased()
        }
        var used = Set(resources.filter { !$0.hasSuffix(".xcassets") }.map(place)), clashes: [String] = []
        for path in framework.resources where !resources.contains(path) {
            // The framework's own name in other languages. The app has its own.
            if place(path).hasSuffix("infoplist.strings") || place(path).hasSuffix("infoplist.xcstrings") { continue }
            // Texts with the same file name are put together later.
            if path.hasSuffix(".xcassets") || MergedTexts.isText(path) || used.insert(place(path)).inserted { resources.append(path) } else { clashes.append(place(path)) }
        }
        shaders += framework.shaders.filter { !shaders.contains($0) }
        libraries += framework.libraries.filter { !libraries.contains($0) }
        linkerArguments += framework.linkerArguments
        imports = Set(imports + framework.imports).subtracting([framework.moduleName]).sorted()
        macros = Set(macros + framework.macros).sorted()
        for issue in framework.issues where !issues.contains(issue) {
            issues.append(issue.level == .note ? issue : Issue(level: issue.level, title: issue.title, detail: "In \(framework.target): \(issue.detail)"))
        }
        if !clashes.isEmpty {
            issues.append(Issue(level: .risky, title: "Files with the same name",
                                detail: "The app already has its own, so these from \(framework.target) are left out: \(clashes.prefix(5).joined(separator: ", "))."))
        }
        frameworks.append(framework)
    }
}

/// Everything needed to build one app, with paths relative to the imported folder.
public struct BuildPlan: Codable {
    public var project: String
    public var target: String
    public var bundleID: String
    /// What it's for. The same project can be for several.
    public var platform = Platform.current
    /// The oldest version of its system that this is for. If it's empty, the project leaves it to the SDK.
    public var minimumOS: String
    public var swiftVersion: String
    public var swiftFiles: [String] = []
    public var clangFiles: [String] = []
    public var resources: [String] = []
    /// Metal code that the app compiles when it runs.
    public var shaders: [String] = []
    public var infoPlist: String?
    public var entitlements: String?
    public var imports: [String] = []
    public var macros: [String] = []
    /// Package products the app links, and where the project's packages come from.
    public var packageProducts: [String] = []
    public var packages: [String] = []
    /// Package modules that came with the project, in the order they need compiling.
    public var packageModules: [PackageModule] = []
    /// Macros of packages, which are made before anything else.
    public var packageMacros: [PackageMacro] = []
    /// The project's own frameworks, in the order they need compiling. They become part of the app's program.
    /// Their packages, resources and libraries are listed with the app's.
    public var frameworks: [BuildPlan] = []
    /// The headers a framework shows to other code.
    public var publicHeaders: [String] = []
    /// Set for a pod, which is compiled like one of the project's own frameworks.
    public var pod: PodDetails?
    /// Extra compiler flags for some C and Objective-C files.
    public var fileFlags: [String: [String]] = [:]
    /// Resources that belong in a bundle of their own, by its name.
    public var resourceBundles: [String: [String]] = [:]
    /// Files that go in a folder of the app as they are, by that folder.
    public var copiedFiles: [String: [String]] = [:]
    /// Siri intent files that another part of the project makes the classes for.
    public var intentsWithoutCode: [String] = []
    /// What to download before building.
    public var downloads: [PackageDownload] = []
    /// Widgets and other extensions, which are small apps inside the app. Each is complete, so parts it shares with the app are in both.
    public var extensions: [BuildPlan] = []
    /// Set for an extension: the folder in the app where it goes.
    public var extensionFolder: String?
    public var isExtension: Bool { extensionFolder != nil }
    /// Libraries and frameworks that the project links itself: linker arguments, and paths of ones in the project.
    public var linkerArguments: [String] = []
    public var libraries: [String] = []
    /// Libraries that the project lists but doesn't have, such as "engine" for libengine.a. Left out of the JSON, because they're in the issues too.
    public var missingLibraries: [String] = []
    /// Folders in the project with headers, because Xcode finds a project's headers wherever they are.
    public var headerFolders: [String] = []
    public var issues: [Issue] = []
    /// What the code asks permission for, by its place in the list. Only for making the plan.
    var permissions: Set<Int> = []
    /// Xcode's build settings, used to fill in Info.plist. Left out of the JSON because it's long.
    public var settings: [String: String] = [:]

    private enum CodingKeys: String, CodingKey {
        case project, target, platform, bundleID, minimumOS, swiftVersion, swiftFiles, clangFiles, resources, shaders
        case infoPlist, entitlements, imports, macros, packageProducts, packages, packageModules, packageMacros, frameworks, publicHeaders, pod, fileFlags, resourceBundles, copiedFiles, intentsWithoutCode, downloads, extensions, extensionFolder, linkerArguments, libraries, headerFolders, issues
    }

    /// The app's asset catalogs, converted.
    public func assets(importedFolder: URL, includingIcon: Bool = true) throws -> AssetCatalog {
        let catalogs = resources.filter { $0.hasSuffix(".xcassets") }
            .map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : importedFolder.appendingPathComponent($0) }
        let icon = includingIcon && !isExtension ? settings["ASSETCATALOG_COMPILER_APPICON_NAME"] : nil
        var assets = try AssetCatalog(catalogs: catalogs, icon: icon, otherIcons: hasIcon)
        assets.system = minimumOS
        for (setting, key) in [("GLOBAL_ACCENT", "NSAccentColorName"), ("WIDGET_BACKGROUND", "NSWidgetBackgroundColorName")] {
            if let name = settings["ASSETCATALOG_COMPILER_\(setting)_COLOR_NAME"], !name.isEmpty { assets.ownColors[key] = name }
        }
        return assets
    }

    /// Whether the app can switch to an icon with this name.
    private func hasIcon(_ name: String) -> Bool {
        settings["ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS"] == "YES"
            || (settings["ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES"] ?? "").split(separator: " ").contains { $0 == name }
    }

    /// Draws the asset catalogs' drawings and the icons made with Icon Composer.
    /// - Returns: what couldn't be drawn.
    func draw(_ assets: inout AssetCatalog, importedFolder: URL, with pictures: Pictures) -> [String] {
        var failed = assets.draw(with: pictures)
        guard !isExtension, let main = settings["ASSETCATALOG_COMPILER_APPICON_NAME"] else { return failed }
        for path in resources where path.hasSuffix(".icon") {
            let file = importedFolder.file(path), name = file.deletingPathExtension().lastPathComponent
            guard name == main || hasIcon(name) else { continue }
            if let drawing = try? IconDrawing(file), let data = pictures.icon(drawing, 1024), let icon = try? PNGImage(data) {
                assets.addIcon(icon, name: name == main ? nil : name)
            } else { failed.append(file.lastPathComponent) }
        }
        return failed
    }

    /// Whether anything in the app may look up a color by name through UIKit.
    public var usesUIKit: Bool {
        imports.contains("UIKit") || !clangFiles.isEmpty || resources.contains { $0.hasSuffix(".storyboard") || $0.hasSuffix(".xib") }
            || frameworks.contains { $0.usesUIKit }
    }

    /// The Swift classes that Xcode makes from data models.
    public static func dataModelSources(_ resources: [String], importedFolder: URL) throws -> [(name: String, text: String)] {
        try resources.filter { $0.hasSuffix(".xcdatamodeld") || $0.hasSuffix(".xcdatamodel") }
            .flatMap { try DataModel(importedFolder.file($0)).swiftSources() }
    }

    /// The Swift classes that Xcode makes from Core ML models.
    /// - Parameters:
    ///   - code: what's in the Swift files, if it's a package. Its own classes come first.
    ///   - bundle: code for the bundle with the models in it, if that isn't the app.
    public static func machineModelSources(_ resources: [String], importedFolder: URL, code: [String]? = nil, bundle: String? = nil) throws -> [(name: String, text: String)] {
        try resources.map { importedFolder.file($0) }.filter { MachineModel.types.contains($0.pathExtension.lowercased()) }.compactMap { file in
            let model = try MachineModel(file)
            if let code {
                guard code.contains(where: { $0.contains(model.name) }), !code.contains(where: { $0.contains("class \(model.name)") }) else { return nil }
            }
            return (model.name + "Model.swift", model.swiftSource(bundle: bundle))
        }
    }

    /// The Swift classes that Xcode makes from Siri intent files.
    /// - Parameter code: the project's Swift files, which show how the classes are used.
    public func intentSources(_ resources: [String], importedFolder: URL, code: [String]) throws -> [(name: String, text: String)] {
        // Translated ones are in several folders, but describe the same thing.
        var done: Set<String> = []
        return try resources.filter { $0.hasSuffix(".intentdefinition") && !intentsWithoutCode.contains($0) }.map { importedFolder.file($0) }
            .filter { done.insert($0.lastPathComponent).inserted }
            .map { ($0.deletingPathExtension().lastPathComponent + "Intents.swift", try IntentDefinition($0).swiftSource(for: code)) }
    }

    /// Converts a storyboard or xib.
    /// - Parameter module: the module of the classes in it, when that isn't the app itself.
    func interface(_ path: String, importedFolder: URL, module: String? = nil, colors: [String: [Double]] = [:]) throws -> CompiledInterface {
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path)
        let owner = frameworks.first { $0.resources.contains(path) } ?? self
        return try CompiledInterface(file, module: module ?? owner.moduleName,
                                     isLocalized: file.deletingLastPathComponent().pathExtension == "lproj", colors: colors)
    }

    /// The name that other code imports this by.
    public var moduleName: String {
        let name = settings["PRODUCT_MODULE_NAME"] ?? ""
        return String((name.isEmpty ? target : name).map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// A Swift file as it should be compiled, or nil if it can be used as it is.
    /// - Parameter sdkSwift: the version of Swift that the SDK was made with.
    public static func prepared(_ source: String, hasShaders: Bool = false, sdkSwift: SwiftVersion? = nil) -> String? {
        var result = source
        if hasShaders, let changed = Shaders.redirected(result) { result = changed }
        if result.contains("#Preview") { result = SourceScanner.removingPreviews(result) }
        if result.contains("PreviewProvider") { result = SourceScanner.removingPreviewProviders(result) }
        if let sdkSwift { result = sdkSwift.limiting(result) }
        return result == source ? nil : result
    }

    /// The most serious issue level, or nil if there are no issues.
    public var worst: Issue.Level? {
        [.blocked, .risky, .note].first { level in issues.contains { $0.level == level } }
    }
}

/// What was found in Swift files. Several apps in a project often share their files, and a project is read many times, so a file is only
/// read again after it changed.
private struct SwiftFacts {
    let imports: Set<String>, macros: Set<String>, permissions: Set<Int>, usesShaders: Bool, emptyKeys: [String]

    private struct Stamp: Equatable { let size: Int, date: Date, number: Int }
    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: (stamp: Stamp, facts: SwiftFacts)] = [:]

        func facts(for path: String, _ stamp: Stamp) -> SwiftFacts? { lock.withLock { known[path].flatMap { $0.stamp == stamp ? $0.facts : nil } } }
        func save(_ facts: SwiftFacts, for path: String, _ stamp: Stamp) {
            lock.withLock {
                if known.count > 20_000 { known = [:] }
                known[path] = (stamp, facts)
            }
        }
    }
    private static let store = Store()

    static func of(_ file: URL) -> SwiftFacts? {
        // Asked before reading, so that a change in between is noticed the next time.
        let values = try? FileManager.default.attributesOfItem(atPath: file.path)
        let stamp = (values?[.modificationDate] as? Date).map { Stamp(size: (values?[.size] as? NSNumber)?.intValue ?? 0, date: $0, number: (values?[.systemFileNumber] as? NSNumber)?.intValue ?? 0) }
        if let stamp, let known = store.facts(for: file.path, stamp) { return known }
        guard let data = try? Data(contentsOf: file) else { return nil }
        let text = String(decoding: data, as: UTF8.self), found = SourceScanner.scan(text)
        let facts = SwiftFacts(imports: found.imports, macros: found.macros, permissions: found.permissions, usesShaders: text.contains("makeDefaultLibrary") && Shaders.areUsed(in: text), emptyKeys: EmptyKeys.names(in: text, file: file.path))
        if let stamp { store.save(facts, for: file.path, stamp) }
        return facts
    }
}

public enum ProjectImporter {
    private static let choiceFile = ".pocketbuild-project"

    /// Remembers which project to build, for folders with several.
    public static func choose(_ project: URL, in folder: URL) throws {
        try Data(relativePath(of: project, in: folder).utf8).write(to: folder.appendingPathComponent(choiceFile))
    }

    public static func relativePath(of file: URL, in folder: URL) -> String {
        file.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
    }

    /// The new version of a project keeps the choice, if it still has that project.
    static func copyChoice(from old: URL, to new: URL) {
        guard let choice = FileManager.default.contents(atPath: old.appendingPathComponent(choiceFile).path) else { return }
        try? choice.write(to: new.appendingPathComponent(choiceFile))
    }

    /// Finds `.xcodeproj` folders, skipping dependencies, and the ones that XcodeGen would make. The chosen one is first, and then the nearest to the top.
    public static func findProjects(in folder: URL) -> [URL] {
        let all = findProjects(in: folder, depth: 0)
        // Some are left behind with only someone's own window settings in them, or are made by a tool. Those are last.
        var found = all.filter(\.isComplete).map(\.file) + all.filter { !$0.isComplete }.map(\.file)
        if let data = FileManager.default.contents(atPath: folder.appendingPathComponent(choiceFile).path) {
            let choice = String(decoding: data, as: UTF8.self)
            if let index = found.firstIndex(where: { relativePath(of: $0, in: folder) == choice }) { found.insert(found.remove(at: index), at: 0) }
        }
        return found
    }

    private static func findProjects(in folder: URL, depth: Int) -> [(file: URL, isComplete: Bool)] {
        guard depth < 6 else { return [] }
        let skip: Set<String> = ["Pods", "Carthage", "node_modules", "DerivedData", "SourcePackages", "build", PackageDownloader.folderName]
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            .filter { !$0.hasPrefix(".") && !skip.contains($0) }
        var here = names.filter { $0.hasSuffix(".xcodeproj") }.map { folder.appendingPathComponent($0) }
            .map { (file: $0, isComplete: FileManager.default.fileExists(atPath: $0.appendingPathComponent("project.pbxproj").path)) }
        // Many people only keep the file that XcodeGen makes their project from.
        if !here.contains(where: \.isComplete), let made = XcodeGenProject.projectFile(in: folder, names: names) {
            here.removeAll { $0.file.lastPathComponent == made.lastPathComponent }
            here.append((made, true))
        }
        let below = names.filter { !$0.contains(".xc") }.flatMap { findProjects(in: folder.appendingPathComponent($0), depth: depth + 1) }
        return (here + below).sorted { ($0.file.pathComponents.count, $0.file.path) < ($1.file.pathComponents.count, $1.file.path) }
    }

    /// Makes a plan for each iPhone and Apple TV app in the project. One that's for both has two.
    public static func plans(for projectFile: URL, importedFolder: URL) throws -> [BuildPlan] {
        var name = ""
        let found = try Platform.allCases.flatMap { platform in
            try Platform.$current.withValue(platform) {
                let project = try XcodeProject(projectFile: projectFile)
                name = project.name
                return plans(in: project, projectFile: projectFile, importedFolder: importedFolder)
            }
        }
        guard !found.isEmpty else { throw ImportError("\(name) has no iPhone or Apple TV app in it") }
        return found
    }

    private static func plans(in project: XcodeProject, projectFile: URL, importedFolder: URL) -> [BuildPlan] {
        let sdk = Platform.current.sdkName
        let apps = project.targets.filter { target in
            guard target.isApp else { return false }
            let s = project.settings(for: target), platforms = s["SUPPORTED_PLATFORMS"] ?? "", root = s["SDKROOT"] ?? ""
            if !platforms.isEmpty, !platforms.contains("$") { return platforms.contains(sdk) }
            return root == sdk || root == "auto" && Platform.current == .iPhone
        }
        guard !apps.isEmpty else { return [] }
        let group = ProjectGroup(project, importedFolder: importedFolder)
        // An app and its extensions often share these.
        var made: [String: BuildPlan] = [:]
        func complete(_ program: XcodeProject.Target) -> BuildPlan {
            let (frameworks, missing) = group.frameworks(for: program, in: project)
            // Another project can bring its own packages.
            var packages = project.packages
            for package in frameworks.flatMap(\.project.packages) where !package.isLocal && !packages.contains(where: { PackageDownload(location: $0.location).identity == PackageDownload(location: package.location).identity }) { packages.append(package) }
            var result = plan(program, products: frameworks.flatMap { $0.project.packageProducts(of: $0.target) }, packages: packages, in: project, importedFolder: importedFolder)
            addPods(to: &result, for: [program] + frameworks.map(\.target), project: projectFile, importedFolder: importedFolder)
            for framework in frameworks {
                let part = made[framework.id] ?? plan(framework.target, packages: framework.project.packages, in: framework.project, importedFolder: importedFolder)
                made[framework.id] = part
                result.add(part)
            }
            // CocoaPods makes some of its own, and those are read in another way.
            let unknown = missing.filter { !$0.hasPrefix("Pods") && !$0.hasPrefix("libPods") && !result.frameworks.map(\.moduleName).contains($0.replacingOccurrences(of: ".framework", with: "")) }
            if !unknown.isEmpty {
                result.issues.append(Issue(level: .risky, title: "Parts from another project", detail: "These are made by an Xcode project that isn't here: \(unknown.prefix(5).joined(separator: ", "))."))
            }
            checkPermissions(of: &result, importedFolder: importedFolder)
            return result
        }
        return apps.map { app in
            var result = complete(app)
            let extensions = project.extensions(of: app), known = Set(extensions.map(\.id) + group.frameworks(for: app, in: project).parts.filter { $0.project.file == project.file }.map(\.target.id))
            for part in extensions { result.add(extension: complete(part)) }
            checkKeys(of: &result, importedFolder: importedFolder)
            for other in project.dependencies(of: app) where !known.contains(other.id) && !other.isTest { result.leaveOut(other.name) }
            return result
        }
    }

    /// Looks at the app's own code, and at the project's frameworks and packages. Downloaded ones often have code that the app never uses.
    private static func checkPermissions(of plan: inout BuildPlan, importedFolder: URL) {
        // An extension uses the explanations of its app for most of these.
        guard !plan.isExtension, let info = try? IPAPackager.infoPlist(for: plan, importedFolder: importedFolder) else { return }
        var used = plan.permissions
        for framework in plan.frameworks where framework.pod == nil { used.formUnion(framework.permissions) }
        for module in plan.packageModules where !module.folder.hasPrefix(PackageDownloader.folderName + "/") {
            for path in module.swiftFiles { used.formUnion(SwiftFacts.of(importedFolder.file(path))?.permissions ?? []) }
        }
        func isThere(_ key: String) -> Bool { (info[key] as? String).map { !$0.isEmpty } ?? (info[key] != nil) }
        let missing = SourceScanner.permissions.enumerated().filter { used.contains($0.offset) && !$0.element.keys.contains(where: isThere) }.map(\.element)
        guard !missing.isEmpty else { return }
        plan.issues.append(Issue(level: .risky, title: "Missing permission settings", detail: "The app has code for \(missing.map(\.name).joined(separator: ", ")), but its settings don't have what iOS asks for. It may close when it uses that, also if it was built with Xcode. To fix it, add \(missing.map { $0.keys[0] }.joined(separator: ", ")) to the project."))
    }

    /// Finds keys without a value in the app and its extensions, and in the project's own frameworks and packages.
    private static func checkKeys(of plan: inout BuildPlan, importedFolder: URL) {
        var found: [String] = []
        func add(_ names: [String], _ file: String) { for name in names where !found.contains("\(name) in \(file)") { found.append("\(name) in \(file)") } }
        for part in [plan] + plan.extensions {
            if let path = part.infoPlist, let info = try? IPAPackager.plist(at: path, settings: part.settings, importedFolder: importedFolder) {
                func value(_ name: String) -> String { XcodeProject.expand("$(\(name))", using: part.settings) }
                let names = EmptyKeys.names(in: info, file: path, setting: value)
                let settings = names.filter { part.settings[$0] != nil || info[$0] == nil }
                add(settings, "the build settings")
                add(names.filter { !settings.contains($0) }, path)
            }
            for path in part.resources where path.hasSuffix(".plist") && !path.hasPrefix("/") {
                guard let data = try? Data(contentsOf: importedFolder.file(path)), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { continue }
                add(EmptyKeys.names(in: plist, file: path) { _ in "-" }, path)
            }
            let own = [part] + part.frameworks.filter { $0.pod == nil }, packages = part.packageModules.filter { !$0.folder.hasPrefix(PackageDownloader.folderName + "/") }
            for path in own.flatMap(\.swiftFiles) + packages.flatMap(\.swiftFiles) { add(SwiftFacts.of(importedFolder.file(path))?.emptyKeys ?? [], path) }
            for path in own.flatMap(\.clangFiles) where path.hasSuffix(".m") || path.hasSuffix(".mm") {
                if let data = try? Data(contentsOf: importedFolder.file(path)) { add(EmptyKeys.names(in: String(decoding: data, as: UTF8.self), file: path), path) }
            }
        }
        guard !found.isEmpty else { return }
        let shown = found.prefix(6).joined(separator: ", ") + (found.count > 6 ? " and \(found.count - 6) more" : "")
        plan.issues.append(Issue(level: .risky, title: Issue.emptyKeys, detail: "\(shown). Without a value, the app builds, but the parts that need it may not work. Projects often leave keys out on purpose. Fill them in before you build, or ask the developer how to get them."))
    }

    private static func addPods(to plan: inout BuildPlan, for targets: [XcodeProject.Target], project: URL, importedFolder: URL) {
        guard let folder = Podfile.find(for: project, in: importedFolder) else { return }
        func block(_ title: String, _ names: [String]) {
            guard !names.isEmpty else { return }
            plan.issues.append(Issue(level: .blocked, title: title, detail: names.prefix(5).joined(separator: ", ") + (names.count > 5 ? " and \(names.count - 5) more." : ".")))
        }
        do {
            let podfile = try Podfile(folder: folder)
            var pods: [Podfile.Pod] = []
            for pod in targets.flatMap({ podfile.pods(for: $0.name) }) where !pods.contains(pod) { pods.append(pod) }
            if !podfile.problems.isEmpty { block("CocoaPods", ["The Podfile uses " + podfile.problems.joined(separator: ", ")]); return }
            let resolved = PodResolver(pods, podfile: podfile, minimumOS: plan.minimumOS, importedFolder: importedFolder)
            plan.downloads += resolved.downloads
            block("Packages to download", resolved.missing)
            block("Pods that can't be built", resolved.problems)
            for pod in resolved.plans { plan.add(pod) }
        } catch { block("CocoaPods", ["\(error)"]) }
    }

    private static func headerFolders(in folder: URL, depth: Int = 0) -> [URL] {
        guard depth < 10 else { return [] }
        let skip: Set<String> = ["Pods", "Carthage", "node_modules", "DerivedData", "SourcePackages", "build", PackageDownloader.folderName]
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        guard depth == 0 || !names.contains("Package.swift") else { return [] }
        var found = names.contains { $0.hasSuffix(".h") || $0.hasSuffix(".hpp") } ? [folder] : []
        for name in names where !name.hasPrefix(".") && !skip.contains(name) && !name.contains(".xc") && !name.hasSuffix(".framework") {
            let url = folder.appendingPathComponent(name)
            // Links could lead back to a folder that was already searched.
            if (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory {
                found += headerFolders(in: url, depth: depth + 1)
            }
        }
        return found
    }

    /// - Parameters:
    ///   - products: package products that the target's frameworks need.
    ///   - packages: where those and the target's own come from.
    private static func plan(_ target: XcodeProject.Target, products: [String] = [], packages: [XcodeProject.PackageReference], in project: XcodeProject, importedFolder: URL) -> BuildPlan {
        let base = importedFolder.standardizedFileURL.path
        func relative(_ url: URL) -> String {
            url.path.hasPrefix(base + "/") ? String(url.path.dropFirst(base.count + 1)) : url.path
        }
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        func setting(_ s: [String: String], file key: String) -> URL? {
            guard let path = s[key], !path.isEmpty else { return nil }
            return path.hasPrefix("/") ? URL(fileURLWithPath: path).standardizedFileURL : project.locate(path)
        }

        let settings = project.settings(for: target)
        // Swift is part of iOS since 12.2. Apps for older versions need their own copy of it, and other files from Xcode.
        let wanted = settings[Platform.current.deploymentSetting] ?? "", oldestOS = "12.2"
        let isTooOld = wanted.compare(oldestOS, options: .numeric) == .orderedAscending
        var plan = BuildPlan(project: project.name, target: target.name,
                             bundleID: settings["PRODUCT_BUNDLE_IDENTIFIER"] ?? "",
                             minimumOS: wanted.isEmpty || !isTooOld ? wanted : oldestOS,
                             swiftVersion: settings["SWIFT_VERSION"] ?? "5.0")
        plan.settings = settings
        plan.extensionFolder = target.extensionFolder
        if plan.isExtension { plan.settings["PRODUCT_BUNDLE_PACKAGE_TYPE"] = "XPC!" }
        let isProgram = target.isApp || plan.isExtension
        func add(_ level: Issue.Level, _ title: String, _ detail: String) {
            plan.issues.append(Issue(level: level, title: title, detail: detail))
        }
        if !wanted.isEmpty, isTooOld { add(.note, "Old \(Platform.current.system) version", "The project is for \(Platform.current.system) \(wanted) and later. It's built for \(Platform.current.system) \(oldestOS) and later instead, the first version with Swift in it.") }
        func list(_ names: [String], limit: Int = 5) -> String {
            let shown = names.prefix(limit).joined(separator: ", ")
            return names.count > limit ? "\(shown) and \(names.count - limit) more" : shown
        }

        let plist = setting(settings, file: "INFOPLIST_FILE")
        let entitlements = setting(settings, file: "CODE_SIGN_ENTITLEMENTS")
        var missing = [plist, entitlements].compactMap { $0 }.filter { !exists($0) }.map(relative)
        plan.infoPlist = plist.map(relative)
        plan.entitlements = entitlements.map(relative)

        var byType: [String: [String]] = [:]
        var imports: Set<String> = [], macros: Set<String> = [], usesShaders = false, permissions: Set<Int> = []
        for file in project.files(of: target) where file != plist && file != entitlements {
            guard exists(file) else { missing.append(relative(file)); continue }
            let ext = file.pathExtension.lowercased(), path = relative(file)
            byType[ext, default: []].append(path)
            switch ext {
            case "swift":
                plan.swiftFiles.append(path)
                if let found = SwiftFacts.of(file) {
                    usesShaders = usesShaders || found.usesShaders
                    imports.formUnion(found.imports)
                    macros.formUnion(found.macros)
                    permissions.formUnion(found.permissions)
                }
            case "m", "mm", "c", "cc", "cpp", "cxx", "s":
                plan.clangFiles.append(path)
                if ext.hasPrefix("m"), let data = try? Data(contentsOf: file) { permissions.formUnion(SourceScanner.usedPermissions(String(decoding: data, as: UTF8.self))) }
            case "h", "hpp", "pch", "modulemap", "xcconfig", "entitlements", "docc": break
            default: plan.resources.append(path)
            }
        }
        for (place, file) in isProgram ? project.copiedFiles(of: target) : [] {
            let path = relative(file)
            guard exists(file) else { missing.append(path); continue }
            // At the top level, it may be there already.
            if place.isEmpty && plan.resources.contains(path) || plan.copiedFiles[place]?.contains(path) == true { continue }
            plan.copiedFiles[place, default: []].append(path)
        }
        for (path, flags) in project.fileFlags(of: target) { plan.fileFlags[relative(URL(fileURLWithPath: path))] = flags }
        plan.imports = imports.sorted()
        plan.macros = macros.sorted()
        plan.packageProducts = Set(project.packageProducts(of: target) + products).sorted()
        if !isProgram { plan.publicHeaders = project.publicHeaders(of: target).filter(exists).map(relative) }
        plan.packages = packages.map(\.location)

        var interfaceProblems: [String] = [], unreadable: [String] = [], launchScreens: [String] = []
        for path in ["storyboard", "xib"].flatMap({ byType[$0] ?? [] }) {
            do { interfaceProblems += try plan.interface(path, importedFolder: importedFolder).unsupported } catch {
                // A launch screen can be swapped for a blank one.
                let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                if name == "LaunchScreen" || name == "Launch Screen" { launchScreens.append(path) } else { unreadable.append("\(error)") }
            }
        }

        plan.resources.removeAll(where: launchScreens.contains)

        plan.intentsWithoutCode = project.filesWithoutCode(of: target).map(relative)
        let intentFiles = byType["intentdefinition"] ?? [], brokenIntents = intentFiles.filter { (try? IntentDefinition(importedFolder.file($0))) == nil }
        if !brokenIntents.isEmpty { add(.blocked, "Siri intent files", "Some can't be read: \(list(brokenIntents)).") }
        if intentFiles.contains(where: { !plan.intentsWithoutCode.contains($0) }), plan.swiftFiles.isEmpty || settings["INTENTS_CODEGEN_LANGUAGE"] == "Objective-C" {
            add(.blocked, "Siri intent files", "Their classes can only be made in Swift, and this project needs Objective-C.")
        }
        var badModels: [String] = [], modelProblems: [String] = []
        for path in ["xcdatamodeld", "xcdatamodel"].flatMap({ byType[$0] ?? [] }) {
            do {
                let model = try DataModel(importedFolder.file(path))
                modelProblems += model.unsupported
                if model.makesObjectiveC { badModels.append("\(model.name) needs Objective-C classes made for it") }
            } catch { badModels.append("\(error)") }
        }

        if usesShaders, let shaders = byType.removeValue(forKey: "metal") {
            plan.shaders = shaders
            plan.resources.removeAll(where: shaders.contains)
        }

        // Blocked
        if !missing.isEmpty {
            add(.blocked, "Missing files", "The project lists files that aren't in the zip: \(list(missing)).")
        }
        if plan.swiftFiles.isEmpty && plan.clangFiles.isEmpty && isProgram {
            add(.blocked, "No code found", "This \(target.isApp ? "app" : "extension") has no Swift or Objective-C files to compile.")
        }
        for (types, title, why) in [
            (["metal"], "Metal shaders", "need Apple's Metal compiler"),
        ] {
            let files = types.flatMap { byType[$0] ?? [] }
            if !files.isEmpty { add(.blocked, title, "\(list(files)): these \(why).") }
        }
        let machineModels = MachineModel.types.sorted().flatMap { byType[$0] ?? [] }
        let badMachineModels = machineModels.filter { (try? MachineModel(importedFolder.file($0))) == nil }
        if !badMachineModels.isEmpty { add(.blocked, "Core ML models", "Some can't be read: \(list(badMachineModels)).") }
        if !machineModels.isEmpty, settings["COREML_CODEGEN_LANGUAGE"] == "Objective-C" || plan.swiftFiles.isEmpty {
            add(.risky, "Core ML models", "PocketBuild makes Swift classes for these, but no Objective-C ones: \(list(machineModels)).")
        }
        if !badModels.isEmpty { add(.blocked, "Core Data models", "Some can't be converted: \(list(badModels)).") }
        if !modelProblems.isEmpty { add(.risky, "Core Data models", "Some parts will be left out: \(list(Set(modelProblems).sorted())).") }
        if !unreadable.isEmpty { add(.blocked, "Storyboards", "Some can't be converted: \(list(unreadable)).") }
        if !interfaceProblems.isEmpty {
            add(.risky, "Storyboards", "Some parts will be missing or look different: \(list(Set(interfaceProblems).sorted())).")
        }
        // Xcode writes these down as things to finish before the app.
        var plugins = (target.object["dependencies"]?.strings ?? []).compactMap { project.objects[$0]?["productRef"]?.string }
            .compactMap { project.objects[$0]?["productName"]?.string }.filter { $0.hasPrefix("plugin:") }.map { String($0.dropFirst(7)) }
        if !plan.packageProducts.isEmpty && isProgram {
            let resolved = PackageResolver(products: plan.packageProducts, sources: packages.filter { !$0.isLocal }.map {
                PackageDownload(location: $0.location, requirement: $0.requirement)
            }, traits: Dictionary(packages.map { (PackageDownload(location: $0.location).identity, $0.traits ?? ["default"]) }) { $0 + $1 }, importedFolder: importedFolder)
            plan.downloads = resolved.downloads
            plan.packageModules = resolved.modules
            plan.packageMacros = resolved.macros
            if !resolved.macros.isEmpty {
                add(.note, "Macros of packages", "PocketBuild makes these itself: \(list(resolved.macros.map(\.name))). That's only needed once, also for other projects that use them.")
            }
            if !resolved.missing.isEmpty {
                add(.blocked, "Packages to download", resolved.downloads.isEmpty ? "The packages are here, but none of them has \(list(resolved.missing))." : "Not included in the project: \(list(resolved.missing)).")
            }
            if !resolved.problems.isEmpty {
                add(.blocked, "Packages that can't be built", list(resolved.problems, limit: 3) + ".")
            }
            if !resolved.uncertain.isEmpty {
                add(.risky, "Packages with unusual code", "PocketBuild couldn't follow everything in the Package.swift of \(list(resolved.uncertain.sorted())). It may still build fine.")
            }
            plugins += resolved.plugins
            if !resolved.notes.isEmpty {
                add(.risky, "Macros from another version", "PocketBuild comes with these: \(list(resolved.notes)). The project has another version. If building fails there, update the package in Xcode.")
            }
        }
        if !plugins.isEmpty {
            add(.risky, "Build plugins", "iOS can't run these, so they'd be skipped: \(list(Set(plugins).sorted())). If one of them writes code, add that code to the project first.")
        }
        let phases = project.phases(of: target)

        // Risky
        if !plan.shaders.isEmpty || plan.packageModules.contains(where: { !$0.shaders.isEmpty }) {
            add(.risky, "Metal shaders", "iOS translates these when the app starts, instead of Xcode while building. That works for most of them, so check the parts of the app with special graphics or video.")
        }
        plan.permissions = permissions
        if macros.contains("#Preview") {
            add(.note, "Previews left out", "#Preview is only used inside Xcode.")
        }
        let needed = plan.macros.filter(SourceScanner.missingMacros.contains)
        if !needed.isEmpty {
            add(.risky, "Swift macros", "Uses \(list(needed)). PocketBuild doesn't have these macros yet.")
        }
        if let problems = try? plan.assets(importedFolder: importedFolder, includingIcon: false).problems, !problems.isEmpty {
            add(.note, "Images and colors", "Some will look different: \(list(problems)).")
        }
        if plan.platform == .appleTV, target.isApp, settings["ASSETCATALOG_COMPILER_APPICON_NAME"]?.isEmpty == false {
            if let assets = try? plan.assets(importedFolder: importedFolder), assets.layeredIcon == nil {
                add(.note, "App icon", "The project has no icon for Apple TV, which needs one with layers. So the app has none.")
            }
        } else if byType["icon"] != nil {
            add(.note, "App icon", "It was made with Icon Composer. PocketBuild draws it flat, without the look of glass.")
        }
        if byType["atlas"] != nil {
            add(.risky, "Sprite atlas", "Game sprites need packing without Apple's TextureAtlas tool.")
        }
        var frameworkNames: [String] = []
        for phase in phases where phase["isa"]?.string == "PBXFrameworksBuildPhase" {
            for file in phase["files"]?.strings ?? [] {
                guard let ref = project.objects[file]?["fileRef"]?.string,
                      let path = project.objects[ref]?["path"]?.string else { continue }
                let tree = project.objects[ref]?["sourceTree"]?.string, item = URL(fileURLWithPath: path)
                let name = item.deletingPathExtension().lastPathComponent
                if ["SDKROOT", "DEVELOPER_DIR"].contains(tree) || "/\(path)".contains("/System/Library/") || path.hasPrefix("usr/lib/") || path.contains("../usr/lib/") {
                    if item.pathExtension == "framework" { plan.linkerArguments += ["-framework", name] }
                    if ["tbd", "dylib"].contains(item.pathExtension), name.hasPrefix("lib") { plan.linkerArguments.append("-l" + name.dropFirst(3)) }
                } else if tree != "BUILT_PRODUCTS_DIR", let url = project.url(for: ref), ["framework", "xcframework", "a"].contains(url.pathExtension) {
                    frameworkNames.append(url.lastPathComponent)
                    let isAdded = url.pathExtension == "a" && name.hasPrefix("lib"), added = AddedLibraries.file(String(name.dropFirst(3)), in: importedFolder, for: Platform.current)
                    if exists(url) { plan.libraries.append(relative(url)) } else if isAdded, exists(added) { plan.libraries.append(relative(added)) } else {
                        if isAdded { plan.missingLibraries.append(String(name.dropFirst(3))) }
                        add(.blocked, "Missing library", "\(url.lastPathComponent) isn't in the zip.")
                    }
                }
            }
        }
        if !frameworkNames.isEmpty {
            add(.risky, "Prebuilt libraries", "Must include one for \(Platform.current.name): \(list(frameworkNames)).")
        }
        let bridge = setting(settings, file: "SWIFT_OBJC_BRIDGING_HEADER")
        if let bridge, !plan.swiftFiles.isEmpty, !exists(bridge) {
            add(.blocked, "Missing bridging header", "\(relative(bridge)) isn't in the zip.")
        }
        if !plan.clangFiles.isEmpty || bridge != nil {
            plan.headerFolders = headerFolders(in: project.root).map(relative)
        }
        let scripts = phases.filter { $0["isa"]?.string == "PBXShellScriptBuildPhase" }
            .map { $0["name"]?.string ?? "Run Script" }.filter { !$0.hasPrefix("[CP]") }
        if !scripts.isEmpty {
            add(.risky, "Build scripts", "iOS can't run these, so they'd be skipped: \(list(scripts)).")
        }

        // Notes
        if !launchScreens.isEmpty {
            add(.note, "Launch screen", "The custom launch screen would be replaced with a blank one.")
        }
        return plan
    }
}

extension URL {
    /// A file in this folder, unless the path is already a full one.
    func file(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : appendingPathComponent(path) }
}
