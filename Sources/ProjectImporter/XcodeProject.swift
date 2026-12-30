import Foundation

/// Reads an `.xcodeproj`, or the `project.yml` that XcodeGen makes one from, and answers questions about its targets and files.
public struct XcodeProject {
    typealias Object = [String: PlistValue]

    /// Folders that Xcode treats as a single item.
    static let opaqueFolders: Set<String> = [
        "xcassets", "xcdatamodeld", "xcdatamodel", "bundle", "framework", "xcframework",
        "mlpackage", "mlmodelc", "scnassets", "docc", "xcodeproj", "icon", "playground", "rkassets", "atlas",
    ]

    public let name: String
    let file: URL
    let root: URL
    let objects: [String: Object]
    let project: Object
    private let parents: [String: String]

    public init(projectFile: URL) throws {
        let pbxproj = projectFile.appendingPathComponent("project.pbxproj")
        let plist: PlistValue
        if let data = try? Data(contentsOf: pbxproj) { plist = try OpenStepPlistParser.parse(data) } else if let made = try XcodeGenProject.contents(of: projectFile) { plist = made } else {
            throw ImportError("\(projectFile.lastPathComponent) has no project.pbxproj inside")
        }
        guard let all = plist["objects"]?.dict, let rootID = plist["rootObject"]?.string,
              let project = all[rootID]?.dict else {
            throw ImportError("\(projectFile.lastPathComponent) is not a valid Xcode project")
        }
        self.project = project
        objects = Self.onlyForThisPlatform(all.compactMapValues(\.dict))
        name = projectFile.deletingPathExtension().lastPathComponent
        file = projectFile.standardizedFileURL
        let base = projectFile.deletingLastPathComponent()
        let dir = project["projectDirPath"]?.string ?? ""
        root = (dir.isEmpty ? base : base.appendingPathComponent(dir)).standardizedFileURL
        var parents: [String: String] = [:]
        for (id, object) in objects {
            for child in object["children"]?.strings ?? [] { parents[child] = id }
        }
        self.parents = parents
    }

    /// Leaves out files, packages and targets that the project only uses on other devices, such as an iPhone.
    private static func onlyForThisPlatform(_ all: [String: Object]) -> [String: Object] {
        let parts = all.filter { ["PBXBuildFile", "PBXTargetDependency"].contains($0.value["isa"]?.string) }
        let others = parts.filter { !applies(($0.value["platformFilters"]?.strings ?? []) + ($0.value["platformFilter"]?.string.map { [$0] } ?? [])) }
        guard !others.isEmpty else { return all }
        let used = Set(parts.filter { others[$0.key] == nil }.compactMap { $0.value["productRef"]?.string })
        let products = others.values.compactMap { $0["productRef"]?.string }.filter { !used.contains($0) }
        return all.filter { others[$0.key] == nil && !products.contains($0.key) }
    }

    private static func applies(_ filters: [String]) -> Bool { filters.isEmpty || filters.contains(Platform.current.shortName) }

    // MARK: Targets

    struct Target {
        let id: String
        let object: Object
        var name: String { object["name"]?.string ?? "Unnamed" }
        var type: String { object["productType"]?.string ?? "" }
        var isApp: Bool { type == "com.apple.product-type.application" }
        var isTest: Bool { type.contains("testing") }
        var isFramework: Bool { (type.contains("framework") || type.contains("library")) && !type.contains("bundle") }
        /// The folder in the app where an extension goes, or nil if this isn't an extension that PocketBuild can build.
        var extensionFolder: String? {
            ["com.apple.product-type.app-extension": "PlugIns", "com.apple.product-type.app-extension.messages": "PlugIns",
             "com.apple.product-type.extensionkit-extension": "Extensions"][type]
        }
    }

    var targets: [Target] {
        (project["targets"]?.strings ?? []).compactMap { id in objects[id].map { Target(id: id, object: $0) } }
    }

    func dependencies(of target: Target) -> [Target] {
        let ids = (target.object["dependencies"]?.strings ?? []).compactMap { objects[$0]?["target"]?.string }
        return targets.filter { ids.contains($0.id) }
    }

    /// Widgets and other small programs that go inside an app.
    func extensions(of app: Target) -> [Target] {
        // Most are listed as a dependency, but copying one into the app is enough.
        let copied = phases(of: app).filter { $0["isa"]?.string == "PBXCopyFilesBuildPhase" }
            .flatMap { $0["files"]?.strings ?? [] }.compactMap { objects[$0]?["fileRef"]?.string }
        let listed = Set(dependencies(of: app).map(\.id))
        return targets.filter { target in
            guard target.extensionFolder != nil, listed.contains(target.id) || target.object["productReference"]?.string.map(copied.contains) == true else { return false }
            let platforms = settings(for: target)["SUPPORTED_PLATFORMS"] ?? ""
            return platforms.isEmpty || platforms.contains("$") || platforms.contains(Platform.current.sdkName)
        }
    }

    /// The project's own frameworks and libraries that a target uses directly.
    func directFrameworks(for target: Target) -> [Target] {
        // Xcode also builds frameworks that are only linked, without being listed as a dependency.
        let linked = Set(linkedFiles(of: target)), listed = Set(dependencies(of: target).map(\.id))
        return targets.filter { $0.isFramework && $0.id != target.id && (listed.contains($0.id) || $0.object["productReference"]?.string.map(linked.contains) == true) }
    }

    private func linkedFiles(of target: Target) -> [String] {
        phases(of: target).filter { $0["isa"]?.string == "PBXFrameworksBuildPhase" }.flatMap { $0["files"]?.strings ?? [] }.compactMap { objects[$0]?["fileRef"]?.string }
    }

    /// The names of frameworks and libraries that a target links and that some project makes, such as "Kit.framework".
    func linkedProducts(of target: Target) -> [String] {
        let made = Set(targets.compactMap { $0.object["productReference"]?.string })
        return linkedFiles(of: target).filter { !made.contains($0) }.compactMap { objects[$0] }.filter { $0["sourceTree"]?.string == "BUILT_PRODUCTS_DIR" }
            .compactMap { ($0["path"] ?? $0["name"])?.string.map { URL(fileURLWithPath: $0).lastPathComponent } }
            .filter { $0.hasSuffix(".framework") || $0.hasSuffix(".a") }
    }

    /// The names of targets in other projects that have to be built first.
    func outsideDependencies(of target: Target) -> [String] {
        (target.object["dependencies"]?.strings ?? []).compactMap { objects[$0] }.filter { $0["target"] == nil }
            .compactMap { $0["targetProxy"]?.string.flatMap { objects[$0]?["remoteInfo"]?.string } ?? $0["name"]?.string }
    }

    /// What the file that a target makes can be called.
    func productNames(of target: Target) -> Set<String> {
        let listed = target.object["productReference"]?.string.flatMap { objects[$0] }.flatMap { ($0["path"] ?? $0["name"])?.string }
        let made = settings(for: target)["PRODUCT_NAME"].map { target.type.contains("framework") ? $0 + ".framework" : "lib\($0).a" }
        return Set([listed.map { URL(fileURLWithPath: $0).lastPathComponent }, made].compactMap { $0 })
    }

    func isForThisPlatform(_ target: Target) -> Bool {
        let s = settings(for: target), platforms = s["SUPPORTED_PLATFORMS"] ?? "", root = s["SDKROOT"] ?? ""
        if !platforms.isEmpty, !platforms.contains("$") { return platforms.contains(Platform.current.sdkName) }
        // Without a clear answer, it probably is.
        return !Set(["macosx", "watchos", "xros"] + Platform.allCases.map(\.sdkName)).subtracting([Platform.current.sdkName]).contains(root)
    }

    /// Projects that were dragged into this one.
    var nestedProjects: [URL] {
        objects.filter { $0.value["isa"]?.string == "PBXFileReference" && $0.value["path"]?.string?.hasSuffix(".xcodeproj") == true }.keys.sorted().compactMap(url(for:))
    }

    /// The headers that a framework shows to the code using it.
    func publicHeaders(of target: Target) -> [URL] {
        let listed = phases(of: target).filter { $0["isa"]?.string == "PBXHeadersBuildPhase" }.flatMap { $0["files"]?.strings ?? [] }.compactMap { id -> URL? in
            guard let file = objects[id], file["settings"]?.dict?["ATTRIBUTES"]?.strings.contains("Public") == true else { return nil }
            return file["fileRef"]?.string.flatMap(url(for:))
        }
        // In Xcode 16's folders, public headers are listed on the side.
        let owned = Set(target.object["fileSystemSynchronizedGroups"]?.strings ?? [])
        let synced = owned.flatMap { id -> [URL] in
            guard let folder = url(for: id) else { return [] }
            return (objects[id]?["exceptions"]?.strings ?? []).compactMap { objects[$0] }.filter { $0["target"]?.string == target.id }
                .flatMap { $0["publicHeaders"]?.strings ?? [] }.map { folder.appendingPathComponent($0).standardizedFileURL }
        }
        return (listed + synced).sorted { $0.path < $1.path }
    }

    func phases(of target: Target) -> [Object] {
        (target.object["buildPhases"]?.strings ?? []).compactMap { objects[$0] }
    }

    // MARK: Files

    /// Files that a target copies into a folder of the app, by that folder. An empty name is the app itself.
    func copiedFiles(of target: Target) -> [(folder: String, file: URL)] {
        let settings = settings(for: target)
        var result: [(folder: String, file: URL)] = []
        for id in target.object["buildPhases"]?.strings ?? [] {
            // 1 is the app and 7 is its resources, which are the same place on these devices. The others are for programs and frameworks.
            guard let phase = objects[id], phase["isa"]?.string == "PBXCopyFilesBuildPhase", ["1", "7"].contains(phase["dstSubfolderSpec"]?.string),
                  phase["runOnlyForDeploymentPostprocessing"]?.string != "1" else { continue }
            let parts = Self.expand(phase["dstPath"]?.string ?? "", using: settings).split(separator: "/").filter { $0 != "." }
            // An app can also copy its extensions this way, and those are handled elsewhere.
            guard !parts.contains(".."), !["PlugIns", "Extensions", "Frameworks", "Watch"].contains(parts.first ?? "") else { continue }
            var files: [URL] = []
            for file in phase["files"]?.strings ?? [] {
                guard let ref = objects[file]?["fileRef"]?.string else { continue }
                files += (objects[ref]?["isa"]?.string == "PBXVariantGroup" ? objects[ref]?["children"]?.strings ?? [] : [ref]).compactMap(url(for:))
            }
            for group in target.object["fileSystemSynchronizedGroups"]?.strings ?? [] {
                guard let folder = url(for: group) else { continue }
                files += (objects[group]?["exceptions"]?.strings ?? []).compactMap { objects[$0] }.filter { $0["buildPhase"]?.string == id }
                    .flatMap { $0["membershipExceptions"]?.strings ?? [] }.map { folder.appendingPathComponent($0).standardizedFileURL }
            }
            result += files.map { (parts.joined(separator: "/"), $0) }
        }
        return result
    }

    /// Location of a file or group on disk, or nil if it isn't part of the project folder (SDKs, build products).
    func url(for id: String) -> URL? {
        var parts: [String] = []
        var current: String? = id
        var seen: Set<String> = []
        while let c = current, seen.insert(c).inserted, let object = objects[c] {
            let path = object["path"]?.string ?? ""
            if !path.isEmpty { parts.append(path) }
            switch object["sourceTree"]?.string ?? "<group>" {
            case "<group>": current = parents[c]
            case "SOURCE_ROOT": current = nil
            case "<absolute>": return URL(fileURLWithPath: path)
            default: return nil
            }
        }
        return locate(parts.reversed().joined(separator: "/"))
    }

    /// Finds a path inside the project. Macs usually ignore upper and lower case in file names but iPhones don't,
    /// so a project can name a file slightly wrong and still work on a Mac.
    func locate(_ path: String) -> URL {
        let exact = root.appendingPathComponent(path).standardizedFileURL
        let files = FileManager.default
        guard !files.fileExists(atPath: exact.path) else { return exact }
        var url = root
        for part in path.split(separator: "/").map(String.init) {
            var next = url.appendingPathComponent(part)
            if part != "..", part != ".", !files.fileExists(atPath: next.path) {
                let match = (try? files.contentsOfDirectory(atPath: url.path))?.first { $0.lowercased() == part.lowercased() }
                guard let match else { return exact }
                next = url.appendingPathComponent(match)
            }
            url = next
        }
        return url.standardizedFileURL
    }

    /// Every file the target compiles or copies, including Xcode 16 folders that sync automatically.
    func files(of target: Target) -> [URL] {
        var result: [URL] = []
        for phase in phases(of: target) {
            guard let isa = phase["isa"]?.string,
                  isa == "PBXSourcesBuildPhase" || isa == "PBXResourcesBuildPhase" else { continue }
            for file in phase["files"]?.strings ?? [] {
                guard let ref = objects[file]?["fileRef"]?.string else { continue }
                // Localized files are groups whose children are the real files.
                let isGroup = objects[ref]?["isa"]?.string == "PBXVariantGroup"
                let ids = isGroup ? objects[ref]?["children"]?.strings ?? [] : [ref]
                result += ids.compactMap(url(for:))
            }
        }
        let owned = Set(target.object["fileSystemSynchronizedGroups"]?.strings ?? [])
        for (id, group) in objects where group["isa"]?.string == "PBXFileSystemSynchronizedRootGroup" {
            guard let folder = url(for: id) else { continue }
            let sets = (group["exceptions"]?.strings ?? [])
                .compactMap { objects[$0] }
                .filter { $0["isa"]?.string == "PBXFileSystemSynchronizedBuildFileExceptionSet" && $0["target"]?.string == target.id }
            let elsewhere = sets.flatMap { $0["platformFiltersByRelativePath"]?.dict ?? [:] }.filter { !Self.applies($0.value.strings) }
                .map { folder.appendingPathComponent($0.key).standardizedFileURL.path }
            let exceptions = sets.flatMap { $0["membershipExceptions"]?.strings ?? [] }
                .map { folder.appendingPathComponent($0).standardizedFileURL.path }
            // Ones that a step of its own copies.
            let phases = Set(target.object["buildPhases"]?.strings ?? [])
            let moved = (group["exceptions"]?.strings ?? []).compactMap { objects[$0] }.filter { $0["buildPhase"]?.string.map(phases.contains) == true }
                .flatMap { $0["membershipExceptions"]?.strings ?? [] }.map { folder.appendingPathComponent($0).standardizedFileURL.path }
            let excepted = Set(exceptions), left = Set(elsewhere + moved)
            /// Whether a file or one of the folders that it's in is one of these.
            func isIn(_ paths: Set<String>, _ file: URL) -> Bool {
                guard !paths.isEmpty else { return false }
                var path = file.path[...]
                while !path.isEmpty {
                    if paths.contains(String(path)) { return true }
                    guard let slash = path.lastIndex(of: "/") else { return false }
                    path = path[..<slash]
                }
                return false
            }
            // Exceptions remove files from the owning target, and add them to any other target.
            let isOwner = owned.contains(id)
            if isOwner || !exceptions.isEmpty {
                // Some folders are copied as they are, such as the languages of a Safari extension, which all have the same file.
                let whole = Set((group["explicitFolders"]?.strings ?? []).map { folder.appendingPathComponent($0).standardizedFileURL.path })
                let files = Self.walk(folder).filter { !isIn(whole, $0) }
                    + whole.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
                result += files.filter { file in
                    isIn(excepted, file) != isOwner && !isIn(left, file)
                }
            }
        }
        let excluded = patterns("EXCLUDED_SOURCE_FILE_NAMES", of: target)
        if !excluded.isEmpty {
            let included = patterns("INCLUDED_SOURCE_FILE_NAMES", of: target)
            result.removeAll { file in excluded.contains { Self.matches(file, $0) } && !included.contains { Self.matches(file, $0) } }
        }
        var seen: Set<String> = []
        return result.filter { seen.insert($0.path).inserted }.sorted { $0.path < $1.path }
    }

    private func patterns(_ setting: String, of target: Target) -> [String] {
        (settings(for: target)[setting] ?? "").split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: ["\""]) }.filter { !$0.isEmpty }
    }

    /// Whether a file's name, or the end of its path, fits a pattern such as `Phone*.swift`.
    static func matches(_ file: URL, _ pattern: String) -> Bool {
        fnmatch(pattern, file.lastPathComponent, 0) == 0 || pattern.contains("/") && fnmatch(pattern.hasPrefix("/") ? pattern : "*/" + pattern, file.path, 0) == 0
    }

    /// The folders that links led to, with this one if it's a link too.
    /// - Returns: nil for a link to a folder that it's in itself, because looking inside would never end.
    static func followed(_ url: URL, _ links: [String]) -> [String]? {
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil else { return links }
        let target = url.resolvingSymlinksInPath().path, place = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return links.contains(target) || place == target || place.hasPrefix(target + "/") ? nil : links + [target]
    }

    /// - Parameter links: the folders that links led to on the way here.
    static func walk(_ folder: URL, links: [String] = []) -> [URL] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        return names.filter { !$0.hasPrefix(".") }.flatMap { name -> [URL] in
            let url = folder.appendingPathComponent(name).standardizedFileURL
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            guard isDirectory.boolValue, !opaqueFolders.contains(url.pathExtension.lowercased()) else { return [url] }
            return followed(url, links).map { walk(url, links: $0) } ?? []
        }
    }

    // MARK: Packages

    struct PackageReference {
        let name: String
        let location: String
        let isLocal: Bool
        var requirement: PackageRequirement = .any
        /// The optional features to use, if the project chooses them.
        var traits: [String]?
    }

    private static func requirement(_ r: Object) -> PackageRequirement {
        func text(_ key: String) -> String { r[key]?.string ?? "" }
        switch text("kind") {
        case "upToNextMajorVersion": return .upToNextMajor(text("minimumVersion"))
        case "upToNextMinorVersion": return .upToNextMinor(text("minimumVersion"))
        case "versionRange": return .range(from: text("minimumVersion"), to: text("maximumVersion"))
        case "exactVersion": return .exact(text("version"))
        case "branch": return .branch(text("branch"))
        case "revision": return .revision(text("revision"))
        default: return .any
        }
    }

    var packages: [PackageReference] {
        (project["packageReferences"]?.strings ?? []).compactMap { objects[$0] }.map { ref in
            if let url = ref["repositoryURL"]?.string {
                let last = url.split(separator: "/").last.map(String.init) ?? url
                return PackageReference(name: last.hasSuffix(".git") ? String(last.dropLast(4)) : last, location: url, isLocal: false,
                                        requirement: Self.requirement(ref["requirement"]?.dict ?? [:]), traits: ref["traits"]?.strings)
            }
            let path = ref["relativePath"]?.string ?? ref["path"]?.string ?? ""
            return PackageReference(name: URL(fileURLWithPath: path).lastPathComponent, location: path, isLocal: true, traits: ref["traits"]?.strings)
        }
    }

    /// Names of the package products a target uses. Packages that are just folders in the project appear only here.
    func packageProducts(of target: Target) -> [String] {
        let linked = phases(of: target).flatMap { $0["files"]?.strings ?? [] }.compactMap { objects[$0]?["productRef"]?.string }
        let ids = Set(linked + (target.object["packageProductDependencies"]?.strings ?? []))
        return Set(ids.compactMap { objects[$0]?["productName"]?.string }).sorted()
    }

    // MARK: Build settings

    /// Release settings for a target when building for the current platform, with `$(VARIABLES)` filled in.
    func settings(for target: Target) -> [String: String] {
        var result = [
            "TARGET_NAME": target.name, "PROJECT_NAME": name, "PROJECT": name, "PRODUCT_NAME": target.name,
            "SRCROOT": root.path, "PROJECT_DIR": root.path, "CONFIGURATION": "Release",
            "RECOMMENDED_IPHONEOS_DEPLOYMENT_TARGET": "15.0", "RECOMMENDED_TVOS_DEPLOYMENT_TARGET": "15.0",
            "SDKROOT": Platform.current.sdkName, "PLATFORM_NAME": Platform.current.sdkName,
            "EXECUTABLE_NAME": "$(PRODUCT_NAME)", "PRODUCT_MODULE_NAME": "$(PRODUCT_NAME:c99extidentifier)",
            "PRODUCT_BUNDLE_PACKAGE_TYPE": "APPL", "DEVELOPMENT_LANGUAGE": project["developmentRegion"]?.string ?? "en",
        ]
        for owner in [project, target.object] {
            guard let list = owner["buildConfigurationList"]?.string.flatMap({ objects[$0] }) else { continue }
            let configs = (list["buildConfigurations"]?.strings ?? []).compactMap { objects[$0] }
            let fallback = list["defaultConfigurationName"]?.string
            guard let config = configs.first(where: { $0["name"]?.string == "Release" })
                    ?? configs.first(where: { $0["name"]?.string == fallback }) ?? configs.first else { continue }
            // CocoaPods makes the last kind on a computer, for libraries that PocketBuild compiles itself.
            // Since Xcode 16, a file in a folder that Xcode keeps up to date is described by that folder and the path inside it.
            let inFolder = config["baseConfigurationReferenceAnchor"]?.string.flatMap(url(for:)).flatMap { folder in
                config["baseConfigurationReferenceRelativePath"]?.string.map { folder.appendingPathComponent($0) }
            }
            if let file = config["baseConfigurationReference"]?.string.flatMap(url(for:)) ?? inFolder, !file.path.contains("/Target Support Files/") {
                apply(Self.xcconfig(file), to: &result)
            }
            let values = config["buildSettings"]?.dict ?? [:]
            apply(values.map { ($0.key, $0.value.strings.joined(separator: " ")) }.sorted { $0.0 < $1.0 }, to: &result)
        }
        // Some settings files leave this empty.
        if result["SWIFT_VERSION"].map({ Self.expand($0, using: result).isEmpty }) == true { result["SWIFT_VERSION"] = nil }
        return result.mapValues { Self.expand($0, using: result) }
    }

    private func apply(_ values: [(String, String)], to result: inout [String: String]) {
        for (rawKey, rawValue) in values {
            guard let key = Self.phoneKey(rawKey) else { continue }
            let inherited = result[key] ?? ""
            // A setting that mentions itself, like "$(FOO) more", also means the inherited value.
            result[key] = ["$(inherited)", "${inherited}", "$(\(key))", "${\(key)}"]
                .reduce(rawValue) { $0.replacingOccurrences(of: $1, with: inherited) }
        }
    }

    /// A setting's name without its condition, such as CODE_SIGN_IDENTITY[sdk=iphoneos*], or nil if that doesn't describe a phone build.
    static func phoneKey(_ key: String) -> String? {
        guard let bracket = key.firstIndex(of: "[") else { return key }
        return ["[sdk=\(Platform.current.sdkName)*]", "[sdk=*]", "[arch=arm64]", "[arch=*]"].contains(String(key[bracket...])) ? String(key[..<bracket]) : nil
    }

    /// Intent files that this target doesn't need classes for, because another one makes them.
    func filesWithoutCode(of target: Target) -> [URL] {
        phases(of: target).flatMap { $0["files"]?.strings ?? [] }.filter { objects[$0]?["settings"]?.dict?["ATTRIBUTES"]?.strings.contains("no_codegen") == true }
            .compactMap { objects[$0]?["fileRef"]?.string }
            .flatMap { ref in objects[ref]?["isa"]?.string == "PBXVariantGroup" ? objects[ref]?["children"]?.strings ?? [] : [ref] }.compactMap(url(for:))
    }

    /// The flags that some files are compiled with, by path.
    func fileFlags(of target: Target) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for phase in phases(of: target) where phase["isa"]?.string == "PBXSourcesBuildPhase" {
            for id in phase["files"]?.strings ?? [] {
                guard let flags = objects[id]?["settings"]?.dict?["COMPILER_FLAGS"], let ref = objects[id]?["fileRef"]?.string, let file = url(for: ref) else { continue }
                result[file.path] = flags.strings
            }
        }
        return result
    }

    static func xcconfig(_ file: URL, depth: Int = 0) -> [(String, String)] {
        guard depth < 10, !file.standardizedFileURL.path.contains("/Target Support Files/"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).flatMap { raw -> [(String, String)] in
            var line = String(raw)
            if let comment = line.range(of: "//") { line = String(line[..<comment.lowerBound]) }
            line = line.trimmingCharacters(in: .whitespaces)
            // Xcode ignores semicolons at the end, which many people write.
            while line.last == ";" || line.last == " " { line.removeLast() }
            if line.hasPrefix("#include") {
                let parts = line.split(separator: "\"")
                guard parts.count > 1 else { return [] }
                return xcconfig(file.deletingLastPathComponent().appendingPathComponent(String(parts[1])), depth: depth + 1)
            }
            // The '=' inside a condition such as [sdk=iphoneos*] isn't the assignment.
            let from = line.lastIndex(of: "]").flatMap { b in line[..<b].contains("[") && !line[..<b].contains(" = ") ? b : nil } ?? line.startIndex
            guard let equals = line[from...].firstIndex(of: "=") else { return [] }
            return [(line[..<equals].trimmingCharacters(in: .whitespaces),
                     line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))]
        }
    }

    static func expand(_ text: String, using settings: [String: String], depth: Int = 0) -> String {
        guard depth < 20, text.contains("$") else { return text }
        var result = "", rest = Substring(text)
        while let dollar = rest.firstIndex(of: "$") {
            result += rest[..<dollar]
            let open = rest.index(after: dollar)
            guard open < rest.endIndex, rest[open] == "(" || rest[open] == "{" else {
                result += "$"; rest = rest[open...]; continue
            }
            // Match the closing bracket, since variables can be nested.
            let (o, c): (Character, Character) = rest[open] == "(" ? ("(", ")") : ("{", "}")
            var level = 0
            guard let close = rest[open...].indices.first(where: { i in
                if rest[i] == o { level += 1 } else if rest[i] == c { level -= 1 }
                return level == 0
            }) else { result += rest[dollar...]; return result }
            let inner = expand(String(rest[rest.index(after: open)..<close]), using: settings, depth: depth + 1)
            let pieces = inner.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            var value = expand(settings[pieces[0]] ?? "", using: settings, depth: depth + 1)
            for op in pieces.dropFirst() {
                switch op {
                case "lower": value = value.lowercased()
                case "upper": value = value.uppercased()
                case "c99extidentifier", "identifier":
                    value = String(value.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
                case "rfc1034identifier":
                    value = String(value.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" || $0 == "." ? $0 : "-" })
                default:
                    if op.hasPrefix("default="), value.isEmpty { value = String(op.dropFirst(8)) }
                }
            }
            result += value
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}
