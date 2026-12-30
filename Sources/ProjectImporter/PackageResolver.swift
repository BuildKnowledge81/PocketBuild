import Foundation

/// One module from a Swift package, ready to be compiled.
public struct PackageModule: Codable, Equatable {
    public var name: String
    public var package: String
    /// Paths are relative to the imported folder.
    public var swiftFiles: [String] = []
    public var clangFiles: [String] = []
    public var resources: [String] = []
    /// Core ML models that the package wants as they are. These are in `resources` too.
    public var copiedModels: [String] = []
    /// Metal code that the app compiles when it runs.
    public var shaders: [String] = []
    /// Modules that must be compiled before this one.
    public var dependencies: [String] = []
    /// The folder with the public headers of a C module.
    public var headers: String?
    /// The folder that `options.headerFolders` are inside.
    public var folder = ""
    public var language = "5"
    /// The oldest iOS that the package says it works on.
    public var minimumOS: String?
    public var options = CompileOptions()
    /// The folder in the app that holds this module's resources.
    public var bundle = ""
    /// The language of its texts, which is used if there's no translation.
    public var mainLanguage: String?
    /// A library that is already compiled, as an `.xcframework`.
    public var library: String?
    public var hasBundle: Bool { !resources.isEmpty || !shaders.isEmpty }
}

/// Works out which modules an app needs from the packages that came with its project.
struct PackageResolver {
    private struct Package { let name: String; let folder: URL; let source: String; var manifest: PackageManifest; var traits: Set<String> = ["default"] }

    /// In the order they need compiling.
    private(set) var modules: [PackageModule] = []
    /// Products that aren't in the imported folder, so they'd need downloading.
    private(set) var missing: [String] = []
    /// Reasons that a package in the folder can't be used.
    private(set) var problems: [String] = []
    /// Macros that come with PocketBuild and differ from the ones in the project.
    private(set) var notes: [String] = []
    /// Macros that PocketBuild has to make itself.
    private(set) var macros: [PackageMacro] = []
    /// Programs that packages run while building, which iOS can't.
    private(set) var plugins: [String] = []
    /// Packages with code that couldn't be followed, which may not matter.
    private(set) var uncertain: [String] = []
    /// What to download to find the missing products.
    private(set) var downloads: [PackageDownload] = []

    private let base: String
    private let sources: [PackageDownload]
    private var packages: [Package] = []
    private var visited: Set<String> = []
    private var unreadable: [String] = []
    /// Whether this is about code that runs while compiling, and not in the app.
    private var isInMacro = false

    /// - Parameters:
    ///   - sources: the packages that the project itself lists.
    ///   - traits: the optional features of packages that the project itself asks for, by the package's identity.
    init(products: [String], sources: [PackageDownload] = [], traits: [String: [String]] = [:], importedFolder: URL) {
        base = importedFolder.standardizedFileURL.resolvingSymlinksInPath().path
        self.sources = sources
        guard !products.isEmpty else { return }
        for folder in Self.findPackages(in: URL(fileURLWithPath: base)) {
            do {
                let (source, manifest) = try PackageManifest.read(folder)
                packages.append(Package(name: manifest.name, folder: folder, source: source, manifest: manifest))
            } catch {
                unreadable.append(folder.lastPathComponent)
            }
        }
        chooseTraits(project: traits)
        for product in products where !addProduct(product) { for source in sources { want(source) } }
        // Only matters if something the app needs could be in there.
        if !missing.isEmpty { for name in unreadable { report("\(name): its Package.swift can't be read") } }
    }

    /// Every package gets all the features that any of its users asks for. One feature can turn on others elsewhere, so this looks again.
    private mutating func chooseTraits(project: [String: [String]]) {
        for _ in 0..<8 {
            var wanted = project.mapValues { Set($0) }, changed = false
            for source in packages.flatMap(\.manifest.packages) { wanted[PackageDownload(location: source.location).identity, default: []].formUnion(source.traits) }
            for (i, package) in packages.enumerated() {
                let traits = wanted[package.folder.lastPathComponent.lowercased()] ?? ["default"]
                guard traits != package.traits, let manifest = try? PackageManifest(source: package.source, folder: package.folder, traits: traits) else { continue }
                (packages[i].traits, packages[i].manifest, changed) = (traits, manifest, true)
            }
            if !changed { return }
        }
    }

    private static func findPackages(in folder: URL, depth: Int = 0) -> [URL] {
        guard depth < 6 else { return [] }
        let skip: Set<String> = ["Pods", "Carthage", "node_modules", "DerivedData", "build"]
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        var found = names.contains("Package.swift") ? [folder] : []
        for name in names where !name.hasPrefix(".") && !skip.contains(name) && !name.contains(".xc") {
            found += findPackages(in: folder.appendingPathComponent(name), depth: depth + 1)
        }
        return found
    }

    /// Whether only the versions of a library for other devices were kept when it was downloaded.
    private func isIncomplete(_ library: URL) -> Bool {
        guard library.path.contains("/\(PackageDownloader.folderName)/"), let data = try? Data(contentsOf: library.appendingPathComponent("Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = (info["AvailableLibraries"] as? [[String: Any]])?.first(where: {
                  $0["SupportedPlatform"] as? String == Platform.current.shortName && $0["SupportedPlatformVariant"] == nil
              })?["LibraryIdentifier"] as? String, PackageDownloader.isSafeName(version) else { return false }
        return !FileManager.default.fileExists(atPath: library.appendingPathComponent(version).path)
    }

    /// Asks for a whole package again. Returns false if nothing says where it came from.
    private mutating func wantAgain(_ package: Package) -> Bool {
        let all = sources + packages.flatMap(\.manifest.packages).filter { !$0.isLocal }.map { PackageDownload(location: $0.location, requirement: $0.requirement) }
        guard let source = all.first(where: { package.folder.path.hasSuffix("/\(PackageDownloader.folderName)/\($0.identity)") }) else { return false }
        if !downloads.contains(where: { $0.libraryFolder == nil && $0.identity == source.identity }) { downloads.append(source) }
        if !missing.contains(package.name) { missing.append(package.name) }
        return true
    }

    private mutating func want(_ download: PackageDownload) {
        let folder = URL(fileURLWithPath: base).appendingPathComponent("\(PackageDownloader.folderName)/\(download.identity)")
        if !downloads.contains(download), download.libraryFolder != nil || !FileManager.default.fileExists(atPath: folder.path) { downloads.append(download) }
    }

    /// The package that a product comes from. Two can have the same product when one of them only passes on the other's.
    /// - Parameters:
    ///   - owner: the package that it should come from, if that's known.
    ///   - user: the package that uses it, which can't be the one that has it.
    private func package(with product: String, from owner: String?, usedBy user: Package?) -> Package? {
        let all = packages.filter { $0.manifest.products[product] != nil && $0.folder != user?.folder }
        let owner = owner?.lowercased()
        return all.first { [$0.folder.lastPathComponent.lowercased(), $0.name.lowercased()].contains(owner) } ?? all.first
    }

    /// Returns false if no package here has this product.
    @discardableResult private mutating func addProduct(_ name: String, from owner: String? = nil, usedBy user: Package? = nil) -> Bool {
        guard let package = package(with: name, from: owner, usedBy: user) else {
            if !missing.contains(name) { missing.append(name) }
            return false
        }
        for target in package.manifest.products[name] ?? [] { addTarget(target, in: package) }
        return true
    }

    private mutating func addTarget(_ name: String, in package: Package) {
        guard visited.insert(package.folder.path + "\n" + name).inserted else { return }
        guard let target = package.manifest.targets.first(where: { $0.name == name }) else {
            report("\(package.name): \(name) isn't described in a way PocketBuild can read")
            return
        }
        switch target.kind {
        case .target, .executableTarget: break
        case .macro:
            if !isInMacro { addMacro(target, in: package); return }
        case .plugin: report("\(name) is a build plugin, which has to run while compiling"); return
        case .binaryTarget: addLibrary(target, in: package); return
        case .systemLibrary: addSystemLibrary(target, in: package); return
        case .testTarget: report("\(name) is a kind of package that isn't supported yet"); return
        }
        if package.manifest.notUnderstood.contains("changes to targets"), !uncertain.contains(package.name) { uncertain.append(package.name) }
        for plugin in target.plugins where !plugins.contains(plugin) { plugins.append(plugin) }
        for part in package.manifest.notUnderstood where part.hasSuffix(" of \(name)") && !part.contains("Settings of ") {
            report("\(package.name): can't fully read the \(part)")
        }
        for dependency in target.dependencies {
            if isInMacro, dependency.name.hasPrefix("Swift"), dependency.package?.lowercased() == "swift-syntax" || MacroKit.products.contains(dependency.name) {
                if !MacroKit.products.contains(dependency.name) { report("\(package.name): its macros need \(dependency.name), which PocketBuild doesn't have") }
                continue
            }
            if dependency.package == nil, package.manifest.targets.contains(where: { $0.name == dependency.name }) {
                addTarget(dependency.name, in: package)
            } else {
                if !addProduct(dependency.name, from: dependency.package, usedBy: package) {
                    let all = package.manifest.packages.filter { !$0.isLocal }.map { PackageDownload(location: $0.location, requirement: $0.requirement) }
                    let named = all.filter { [dependency.package?.lowercased(), dependency.name.lowercased()].contains($0.identity) }
                    for source in named.isEmpty ? all : named { want(source) }
                }
            }
        }
        guard let folder = sourceFolder(of: target, in: package) else {
            report("\(package.name): the files for \(name) are missing")
            return
        }
        var module = PackageModule(name: Self.moduleName(name), package: package.name)
        module.dependencies = target.dependencies.flatMap { moduleNames(for: $0, in: package) }
        module.folder = relative(folder)
        module.language = target.options.language ?? package.manifest.language
        module.minimumOS = package.manifest.minimumOS
        module.options = target.options
        module.bundle = "\(package.name)_\(name).bundle"
        module.mainLanguage = package.manifest.mainLanguage
        collect(target, in: folder, of: package, into: &module)
        if module.swiftFiles.isEmpty {
            let headers = folder.appendingPathComponent(target.headers ?? "include").standardizedFileURL.resolvingSymlinksInPath()
            if isInside(headers, base), FileManager.default.fileExists(atPath: headers.path) { module.headers = relative(headers) }
        }
        if !module.swiftFiles.isEmpty && !module.clangFiles.isEmpty { report("\(package.name): \(name) mixes Swift with other languages") }
        if module.swiftFiles.isEmpty && module.clangFiles.isEmpty && module.headers == nil { report("\(package.name): \(name) has no code in it") }
        modules.append(module)
    }

    private mutating func addMacro(_ target: PackageManifest.Target, in package: Package) {
        guard let macros = PackageMacros.ready[target.name] else {
            guard MacroKit.folder != nil else {
                report("\(package.name) has macros of its own (\(target.name)). iOS can't run those, and PocketBuild doesn't come with them")
                return
            }
            return addOwnMacro(target, in: package)
        }
        var code = PackageModule(name: target.name, package: package.name)
        if let folder = sourceFolder(of: target, in: package) { collect(target, in: folder, of: package, into: &code) }
        if !macros.match(code.swiftFiles.map { URL(fileURLWithPath: base).appendingPathComponent($0) }) {
            notes.append("\(target.name) is from version \(macros.version) of \(package.name)")
        }
    }

    /// The macro and what it uses are compiled separately from the app's code, even if the app has some of the same modules.
    private mutating func addOwnMacro(_ target: PackageManifest.Target, in package: Package) {
        let app = (modules, visited)
        (modules, visited, isInMacro) = ([], [], true)
        addTarget(target.name, in: package)
        let parts = modules
        (modules, visited, isInMacro) = (app.0, app.1.union([package.folder.path + "\n" + target.name]), false)
        for part in parts where !part.clangFiles.isEmpty || part.library != nil { report("\(package.name): its macros use code that isn't Swift (\(part.name))") }
        guard parts.last?.name == Self.moduleName(target.name) else { return }
        macros.append(PackageMacro(name: Self.moduleName(target.name), modules: parts))
        if !MacroKit.isInstalled, !downloads.contains(MacroKit.download) {
            downloads.append(MacroKit.download)
            missing.append("the tools for macros")
        }
    }

    /// A description of a library that comes with iOS, such as SQLite.
    private mutating func addSystemLibrary(_ target: PackageManifest.Target, in package: Package) {
        guard let folder = sourceFolder(of: target, in: package),
              let map = try? String(contentsOf: folder.appendingPathComponent("module.modulemap"), encoding: .utf8) else {
            report("\(package.name): the description of \(target.name) is missing")
            return
        }
        var module = PackageModule(name: Self.moduleName(target.name), package: package.name)
        (module.folder, module.headers) = (relative(folder), relative(folder))
        for match in map.matches(of: #/(?m)^\s*link\s+(framework\s+)?"([^"]+)"/#) {
            if match.1 == nil { module.options.libraries.append(String(match.2)) } else { module.options.frameworks.append(String(match.2)) }
        }
        modules.append(module)
    }

    private mutating func addLibrary(_ target: PackageManifest.Target, in package: Package) {
        var path = target.path ?? ""
        if let url = target.url {
            guard PackageDownloader.isSafeName(target.name) else { report("\(package.name): \(target.name) isn't a usable name"); return }
            let place = "Downloaded \(target.name)", files = FileManager.default
            let found = files.enumerator(atPath: package.folder.appendingPathComponent(place).path)?
                .first { ($0 as? String)?.hasSuffix(".xcframework") == true } as? String
            guard let found, !isIncomplete(package.folder.appendingPathComponent(place + "/" + found)) else {
                want(PackageDownload(location: url, libraryFolder: relative(package.folder.appendingPathComponent(place)), checksum: target.checksum))
                if !missing.contains(target.name) { missing.append(target.name) }
                return
            }
            path = place + "/" + found
        }
        let folder = package.folder.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard folder.pathExtension == "xcframework", isInside(folder, base), FileManager.default.fileExists(atPath: folder.path) else {
            report("\(package.name): the library \(target.name) is missing or zipped")
            return
        }
        if isIncomplete(folder), wantAgain(package) { return }
        var module = PackageModule(name: Self.moduleName(target.name), package: package.name)
        module.library = relative(folder)
        modules.append(module)
    }

    private func relative(_ url: URL) -> String { String(url.path.dropFirst(base.count + 1)) }

    private mutating func report(_ problem: String) {
        if !problems.contains(problem) { problems.append(problem) }
    }

    /// Swift module names can't contain characters such as "-".
    private static func moduleName(_ target: String) -> String {
        String(target.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
    }

    private func moduleNames(for dependency: PackageManifest.Dependency, in package: Package) -> [String] {
        if dependency.package == nil, package.manifest.targets.contains(where: { $0.name == dependency.name }) {
            return Self.modules([dependency.name], in: package)
        }
        guard let owner = self.package(with: dependency.name, from: dependency.package, usedBy: package) else { return [] }
        return Self.modules(owner.manifest.products[dependency.name] ?? [], in: owner)
    }

    /// Macros run while compiling, so there's no module of them to wait for.
    private static func modules(_ targets: [String], in package: Package) -> [String] {
        targets.filter { name in !package.manifest.targets.contains { $0.name == name && $0.kind == .macro } }.map(moduleName)
    }

    private func isInside(_ url: URL, _ folder: String) -> Bool { url.path == folder || url.path.hasPrefix(folder + "/") }

    private func sourceFolder(of target: PackageManifest.Target, in package: Package) -> URL? {
        let places = ["Sources", "Source", "src", "srcs"]
        // The code of a package's only target can also be in there without a folder of its own.
        let isOnlyOne = package.manifest.targets.filter { $0.kind == target.kind }.count == 1
        let choices = target.path.map { [$0] } ?? places.map { "\($0)/\(target.name)" } + (isOnlyOne ? places : [])
        for choice in choices {
            // A package mustn't reach files outside the folder the person imported.
            let folder = package.folder.appendingPathComponent(choice).standardizedFileURL.resolvingSymlinksInPath()
            var isFolder: ObjCBool = false
            if isInside(folder, base), FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue {
                return folder
            }
        }
        return nil
    }

    private func collect(_ target: PackageManifest.Target, in folder: URL, of package: Package, into module: inout PackageModule) {
        func paths(_ names: [String]) -> [String] { names.map { folder.appendingPathComponent($0).standardizedFileURL.path } }
        let excluded = paths(target.exclude), sources = paths(target.sources), resources = paths(target.resources), copies = paths(target.copies)
        func matches(_ url: URL, _ list: [String]) -> Bool { list.contains { isInside(url, $0) } }
        /// Translations and screens belong to a package without being listed, since Swift 5.3.
        func isKnown(_ url: URL, _ ending: String) -> Bool {
            !package.manifest.toolsVersion.lexicographicallyPrecedes([5, 3]) && (["storyboard", "xib", "nib"].contains(ending) || url.deletingLastPathComponent().pathExtension.lowercased() == "lproj")
        }

        var pending = [folder]
        while let current = pending.popLast() {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: current.path)) ?? []).sorted()
            for name in names where !name.hasPrefix(".") {
                let url = current.appendingPathComponent(name)
                guard !matches(url, excluded) else { continue }
                var type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
                if type == .typeSymbolicLink {
                    // Some packages collect files from elsewhere in the package this way. A folder mustn't contain itself.
                    let target = url.resolvingSymlinksInPath()
                    guard isInside(target, base), !isInside(url, target.path) else { continue }
                    type = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.type] as? FileAttributeType
                }
                let path = relative(url), ext = url.pathExtension.lowercased()
                if ext == "metal", type == .typeRegular { module.shaders.append(path); continue }
                let isCopy = copies.contains(url.path)
                // The files in a processed folder are placed one by one, but some folders are really a single item.
                if isCopy || ["xcassets", "xcstrings", "xcdatamodeld", "xcdatamodel", "mlmodel", "mlpackage"].contains(ext)
                    || type == .typeRegular && isKnown(url, ext)
                    || matches(url, resources) && (type == .typeRegular || ["bundle", "xcdatamodeld", "xcdatamodel", "scnassets", "mlmodelc"].contains(ext)) {
                    module.resources.append(path)
                    if isCopy, MachineModel.types.contains(ext) { module.copiedModels.append(path) }
                } else if type == .typeDirectory {
                    // Documentation and playgrounds can have code in them that isn't part of the package.
                    if !["docc", "playground", "xcodeproj", "xcworkspace", "xcdatamodel"].contains(ext) { pending.append(url) }
                } else if type == .typeRegular, sources.isEmpty || matches(url, sources) {
                    if ext == "swift" { module.swiftFiles.append(path) }
                    if ["m", "mm", "c", "cc", "cpp", "cxx", "s"].contains(ext) { module.clangFiles.append(path) }
                }
            }
        }
        module.swiftFiles.sort()
        module.clangFiles.sort()
        module.resources.sort()
        module.shaders.sort()
    }
}
