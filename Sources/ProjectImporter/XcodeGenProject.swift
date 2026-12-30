import Foundation
import ImporterBase

/// Makes an Xcode project in memory from a `project.yml`, the way that XcodeGen does on a Mac.
struct XcodeGenProject {
    private static let fileNames = ["project.yml", "project.yaml", "XcodeGen.yml", "xcodegen.yml"]
    /// Next to the `project.yml`. Info.plist files that XcodeGen would write go here, so the project's own files stay as they are.
    static let folderName = ".PocketBuild"

    /// Where the Xcode project of a folder would be, if XcodeGen makes it.
    static func projectFile(in folder: URL, names: [String]) -> URL? {
        guard let spec = fileNames.first(where: names.contains), let project = try? XcodeGenProject(file: folder.appendingPathComponent(spec)) else { return nil }
        return folder.appendingPathComponent(project.name + ".xcodeproj")
    }

    /// What would be inside the given project, or nil if it isn't made by XcodeGen.
    static func contents(of projectFile: URL) throws -> PlistValue? {
        let folder = projectFile.deletingLastPathComponent()
        guard let spec = fileNames.map(folder.appendingPathComponent).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        var project: XcodeGenProject
        do { project = try XcodeGenProject(file: spec) } catch { throw ImportError("\(spec.lastPathComponent) can't be read: \(error)") }
        guard project.name == projectFile.deletingPathExtension().lastPathComponent else { return nil }
        return project.make()
    }

    let name: String
    private let root: URL
    private let spec: YamlValue
    private let targets: [(name: String, spec: YamlMap)]
    /// The kind of build that's made, such as Release.
    private let config: (name: String, type: String)
    private let configNames: [String]
    private var objects: [String: PlistValue] = [:]
    private var count = 0

    private init(file: URL) throws {
        root = file.deletingLastPathComponent().standardizedFileURL
        var read: Set<String> = []
        spec = .map(try Self.load(file, folder: "", from: &read))
        guard let all = spec["targets"]?.map else { throw ImportError("it has no targets") }
        let name = spec["name"]?.text ?? ""
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { throw ImportError("it has no name") }
        self.name = name

        // Without its own list, a project has the same two as in Xcode.
        let configs = (spec["configs"]?.map?.pairs.map { ($0.key, $0.value.text ?? "") } ?? []).sorted { $0.0 < $1.0 }
        let known = configs.isEmpty ? [("Debug", "debug"), ("Release", "release")] : configs
        configNames = known.map(\.0)
        config = known.first { $0.0 == "Release" } ?? known.first { $0.1 == "release" } ?? known[0]

        let templates = spec["targetTemplates"]?.map ?? YamlMap()
        targets = Self.perPlatform(Self.perPlatform(all.pairs.compactMap { pair in pair.value.map.map { (pair.key, $0) } }).map { name, target in
            var target = Self.filled(target, name: name, templates: templates)
            if target["isMultiPlatformTarget"] != nil, let platform = target["platform"]?.text { target = Self.replaced(target, ["platform": platform]) }
            return (name, target)
        }).map { ($0.1["name"]?.text ?? $0.0, $0.1) }
    }

    // MARK: Reading the file

    /// Reads a file together with the ones that it includes.
    /// - Parameter folder: where the file is, seen from the first one.
    private static func load(_ file: URL, folder: String, from read: inout Set<String>, depth: Int = 0) throws -> YamlMap {
        guard depth < 20, read.count < 200, read.insert(file.standardizedFileURL.path).inserted else { return YamlMap() }
        guard let data = try? Data(contentsOf: file) else { throw ImportError("\(file.lastPathComponent), which it includes, isn't there") }
        let own: YamlMap
        do { own = try YamlParser.parse(String(decoding: data, as: UTF8.self)).map ?? YamlMap() } catch { throw depth == 0 ? error : ImportError("\(file.lastPathComponent), \(error)") }
        var result = YamlMap()
        for include in own["include"]?.array ?? own["include"].map({ [$0] }) ?? [] {
            guard let path = include.string ?? include["path"]?.text, isOn(include["enable"]) ?? true else { continue }
            let place = isOn(include["relativePaths"]) ?? true ? join(folder, (path as NSString).deletingLastPathComponent) : folder
            result = merge(try load(file.deletingLastPathComponent().appendingPathComponent(path), folder: place, from: &read, depth: depth + 1), onto: result)
        }
        return merge(folder.isEmpty ? own : moved(own, to: folder), onto: result)
    }

    private static func isOn(_ value: YamlValue?) -> Bool? { value?.bool ?? value?.string.map { ["yes", "true", "1"].contains($0.lowercased()) } }

    private static func join(_ folder: String, _ path: String) -> String {
        folder.isEmpty || path.hasPrefix("/") ? path : path.isEmpty ? folder : folder + "/" + path
    }

    private static func merge(_ new: YamlMap, onto old: YamlMap) -> YamlMap {
        var result = old
        for (key, value) in new.pairs {
            if key.hasSuffix(":REPLACE") { result[String(key.dropLast(8))] = value } else if let map = value.map, let base = result[key]?.map {
                result[key] = .map(merge(map, onto: base))
            } else if let array = value.array, let base = result[key]?.array { result[key] = .array(base + array) } else { result[key] = value }
        }
        return result
    }

    /// Makes the paths in an included file start at the first one's folder.
    private static func moved(_ spec: YamlMap, to folder: String) -> YamlMap {
        func path(_ value: YamlValue) -> YamlValue {
            switch value {
            case .string(let text): return .string(join(folder, text))
            case .array(let items): return .array(items.map { $0.string == nil ? $0 : path($0) })
            case .map(let map): return .map(changed(map) { _, value in value.string == nil ? value : path(value) })
            default: return value
            }
        }
        func changed(_ map: YamlMap, _ change: (String, YamlValue) -> YamlValue) -> YamlMap {
            var result = map
            for (key, value) in map.pairs { result[key] = change(key.replacingOccurrences(of: ":REPLACE", with: ""), value) }
            return result
        }
        /// Changes the given keys of a map, or of the ones in a list.
        func within(_ value: YamlValue, _ keys: Set<String>) -> YamlValue {
            if let map = value.map { return .map(changed(map) { key, value in keys.contains(key) ? path(value) : value }) }
            return value.array.map { .array($0.map { $0.map == nil ? $0 : within($0, keys) }) } ?? value
        }
        func each(_ value: YamlValue, _ change: (YamlValue) -> YamlValue) -> YamlValue { value.map.map { .map(changed($0) { _, value in change(value) }) } ?? value }
        func target(_ value: YamlValue) -> YamlValue {
            guard let map = value.map else { return value }
            return .map(changed(map) { key, value in
                switch key {
                case "sources": return within(value.map == nil ? path(value) : value, ["path"])
                case "configFiles": return path(value)
                case "dependencies": return within(value, ["framework"])
                case "info", "entitlements", "preBuildScripts", "prebuildScripts", "postCompileScripts", "postBuildScripts", "postbuildScripts", "buildScripts": return within(value, ["path"])
                default: return value
                }
            })
        }
        return changed(spec) { key, value in
            switch key {
            case "configFiles", "localPackages": return path(value)
            case "targets", "targetTemplates", "aggregateTargets": return each(value, target)
            case "projectReferences", "packages": return each(value) { within($0, ["path"]) }
            default: return value
            }
        }
    }

    private static func replaced(_ map: YamlMap, _ variables: [String: String]) -> YamlMap {
        func text(_ text: String) -> String {
            guard text.contains("${") else { return text }
            return variables.reduce(text) { $0.replacingOccurrences(of: "${\($1.key)}", with: $1.value) }
        }
        func value(_ value: YamlValue) -> YamlValue {
            switch value {
            case .string(let s): return .string(text(s))
            case .array(let items): return .array(items.map { Self.isSimple($0) ? $0 : replacedValue($0) })
            case .map(let map): return .map(replaced(map, variables))
            default: return value
            }
        }
        func replacedValue(_ item: YamlValue) -> YamlValue { value(item) }
        var result = YamlMap()
        for (key, item) in map.pairs { result[text(key)] = value(item) }
        return result
    }

    private static func isSimple(_ value: YamlValue) -> Bool {
        switch value { case .int, .double, .bool: return true; default: return false }
    }

    /// A target for several platforms is really one for each of them.
    private static func perPlatform(_ targets: [(String, YamlMap)]) -> [(String, YamlMap)] {
        targets.flatMap { name, target -> [(String, YamlMap)] in
            guard let platforms = target["platform"]?.array?.compactMap(\.text) else { return [(name, target)] }
            return platforms.map { platform in
                var one = replaced(target, ["platform": platform])
                one["isMultiPlatformTarget"] = .bool(true)
                one["platform"] = .string(platform)
                var settings = one["settings"]?.map ?? YamlMap()
                if ["configs", "groups", "base"].contains(where: { settings[$0] != nil }) {
                    var base = settings["base"]?.map ?? YamlMap()
                    if base["PRODUCT_NAME"] == nil { base["PRODUCT_NAME"] = .string(name) }
                    settings["base"] = .map(base)
                } else if settings["PRODUCT_NAME"] == nil { settings["PRODUCT_NAME"] = .string(name) }
                one["settings"] = .map(settings)
                one["productName"] = .string(name)
                if let versions = target["deploymentTarget"]?.map { one["deploymentTarget"] = versions[platform] }
                return ((one["platformPrefix"]?.text ?? "") + name + (one["platformSuffix"]?.text ?? "_\(platform)"), one)
            }
        }
    }

    /// Adds what a target gets from its templates.
    private static func filled(_ target: YamlMap, name: String, templates: YamlMap) -> YamlMap {
        var names: [String] = [], place = 0
        func collect(_ map: YamlMap) {
            for template in map["templates"]?.array?.compactMap(\.text) ?? [] where !names.contains(template) {
                guard let next = templates[template]?.map else { continue }
                names.insert(template, at: place)
                collect(next)
                place += 1
            }
        }
        collect(target)
        guard !names.isEmpty else { return target }
        var result = names.reduce(YamlMap()) { merge(templates[$1]!.map!, onto: $0) }
        result = replaced(merge(target, onto: result), ["target_name": name])
        if let attributes = result["templateAttributes"]?.map { result = replaced(result, Dictionary(attributes.pairs.compactMap { pair in pair.value.text.map { (pair.key, $0) } }) { $1 }) }
        return result
    }

    // MARK: Settings

    private typealias Settings = [String: PlistValue]

    private static func plist(_ value: YamlValue) -> PlistValue? {
        value.array.map { .array($0.compactMap(\.text).map(PlistValue.string)) } ?? value.text.map(PlistValue.string)
    }

    private func settings(_ value: YamlValue?, depth: Int = 0) -> Settings {
        guard let map = value?.map, depth < 20 else { return [:] }
        func all(_ map: YamlMap?) -> Settings { Dictionary(map?.pairs.compactMap { pair in Self.plist(pair.value).map { (pair.key, $0) } } ?? []) { $1 } }
        guard map["configs"] != nil || map["groups"] != nil || map["base"] != nil else { return all(map) }
        var result: Settings = [:]
        for group in (map["groups"] ?? map["presets"])?.texts ?? [] { result.merge(settings(spec["settingGroups"]?[group], depth: depth + 1)) { $1 } }
        result.merge(all(map["base"]?.map)) { $1 }
        for (name, more) in map["configs"]?.map?.pairs ?? [] {
            // "Release" is also meant for "Release-Beta", unless there's one that's just called that.
            guard config.name.lowercased().contains(name.lowercased()), name == config.name || !configNames.contains(name) else { continue }
            result.merge(settings(more, depth: depth + 1)) { $1 }
        }
        return result
    }

    private static let platforms: [String: (sdk: String, family: String, version: String)] = [
        "iOS": ("iphoneos", "1,2", "IPHONEOS_DEPLOYMENT_TARGET"), "tvOS": ("appletvos", "3", "TVOS_DEPLOYMENT_TARGET"),
        "macOS": ("macosx", "", "MACOSX_DEPLOYMENT_TARGET"), "watchOS": ("watchos", "4", "WATCHOS_DEPLOYMENT_TARGET"),
        "visionOS": ("xros", "7", "XROS_DEPLOYMENT_TARGET"),
    ]

    private static func version(_ value: YamlValue) -> PlistValue? { value.text.map { .string($0.contains(".") ? $0 : $0 + ".0") } }

    private func usesPresets(for kind: String) -> Bool { ["all", kind].contains(spec["options"]?["settingPresets"]?.text ?? "all") }

    private func configFile(_ owner: YamlValue?) -> URL? { owner?["configFiles"]?[config.name]?.text.map(place) }

    /// The standard settings don't replace the ones in a settings file.
    private func without(_ file: URL?, _ settings: Settings) -> Settings {
        guard let file else { return settings }
        let known = Set(XcodeProject.xcconfig(file).map(\.0))
        return settings.filter { !known.contains($0.key) }
    }

    private func projectSettings() -> Settings {
        var result: Settings = [:]
        let used = Set(targets.map { $0.spec["platform"]?.text ?? "" })
        if used.count == 1, let platform = used.first.flatMap({ Self.platforms[$0] }) { result["SDKROOT"] = .string(platform.sdk) }
        if !config.type.isEmpty, config.type != "none", usesPresets(for: "project") {
            result.merge(["ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_CXX_LANGUAGE_STANDARD": "gnu++14", "CLANG_CXX_LIBRARY": "libc++", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
                          "CLANG_ENABLE_OBJC_WEAK": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu11", "GCC_NO_COMMON_BLOCKS": "YES", "PRODUCT_NAME": "$(TARGET_NAME)", "SWIFT_VERSION": "5.0"]) { $1 }
            result.merge(config.type == "debug" ? ["GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "DEBUG=1"], "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"]
                         : ["ENABLE_NS_ASSERTIONS": "NO", "SWIFT_COMPILATION_MODE": "wholemodule", "SWIFT_OPTIMIZATION_LEVEL": "-O"]) { $1 }
        }
        for (name, value) in spec["options"]?["deploymentTarget"]?.map?.pairs ?? [] { if let platform = Self.platforms[name] { result[platform.version] = Self.version(value) } }
        return without(configFile(spec), result).merging(settings(spec["settings"])) { $1 }
    }

    private func targetSettings(_ target: YamlMap) -> Settings {
        var result: Settings = [:]
        let order = ["iOS", "tvOS", "watchOS", "visionOS", "macOS", "macCatalyst"]
        let destinations = (target["supportedDestinations"]?.texts ?? []).sorted { order.firstIndex(of: $0) ?? 9 < order.firstIndex(of: $1) ?? 9 }
        let named = target["platform"]?.text ?? "auto", isAuto = named == "auto", type = Self.type(target)
        let platform = isAuto ? destinations.first ?? "iOS" : named
        if usesPresets(for: "targets") {
            if let known = Self.platforms[platform] {
                result["SDKROOT"] = .string(isAuto ? "auto" : known.sdk)
                if !known.family.isEmpty { result["TARGETED_DEVICE_FAMILY"] = .string(known.family) }
            }
            result["LD_RUNPATH_SEARCH_PATHS"] = type.contains("app-extension") ? ["$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"] : ["$(inherited)", "@executable_path/Frameworks"]
            switch type {
            case "application": result["ASSETCATALOG_COMPILER_APPICON_NAME"] = platform == "tvOS" ? "App Icon & Top Shelf Image" : "AppIcon"
            case "app-extension.messages": result["ASSETCATALOG_COMPILER_APPICON_NAME"] = "iMessage App Icon"
            case "framework", "framework.static": result.merge(["CURRENT_PROJECT_VERSION": "1", "DEFINES_MODULE": "YES", "DYLIB_INSTALL_NAME_BASE": "@rpath", "SKIP_INSTALL": "YES"]) { $1 }
            default: break
            }
            let systems = ["iOS": "iphoneos iphonesimulator", "tvOS": "appletvos appletvsimulator", "watchOS": "watchos watchsimulator", "visionOS": "xros xrsimulator", "macOS": "macosx"]
            if !destinations.isEmpty {
                result["SUPPORTED_PLATFORMS"] = .string(destinations.compactMap { systems[$0] }.joined(separator: " "))
                result["TARGETED_DEVICE_FAMILY"] = .string(destinations.compactMap { Self.platforms[$0]?.family }.filter { !$0.isEmpty }.joined(separator: ","))
            }
        }
        if let wanted = target["deploymentTarget"] {
            for name in destinations.isEmpty ? [platform] : destinations {
                if let key = Self.platforms[name]?.version, let version = (wanted.map == nil ? wanted : wanted[name]).flatMap(Self.version) { result[key] = version }
            }
        }
        return without(configFile(spec), without(configFile(.map(target)), result)).merging(settings(target["settings"])) { $1 }
    }

    private static func type(_ target: YamlMap) -> String { (target["type"]?.text ?? "").replacingOccurrences(of: "com.apple.product-type.", with: "") }

    // MARK: Making the project

    private func place(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path) }

    /// A path as seen from the project's folder.
    private func relative(_ file: URL) -> String {
        let path = file.standardizedFileURL.path
        return path.hasPrefix(root.path + "/") ? String(path.dropFirst(root.path.count + 1)) : path
    }

    private mutating func add(_ kind: String, _ values: [String: PlistValue?], id: String? = nil) -> PlistValue {
        count += 1
        let id = id ?? "XG\(count)"
        objects[id] = .dict(values.compactMapValues { $0 }.merging(["isa": .string(kind)]) { $1 })
        return .string(id)
    }

    private mutating func add(file path: String, from tree: String = "SOURCE_ROOT") -> PlistValue {
        let known = tree + ":" + path
        guard objects[known] == nil else { return .string(known) }
        return add("PBXFileReference", ["path": .string(path), "sourceTree": .string(path.hasPrefix("/") && tree == "SOURCE_ROOT" ? "<absolute>" : tree)], id: known)
    }

    private mutating func add(settings: Settings, file: URL?) -> PlistValue {
        let base = file.map { add(file: relative($0)) }
        let one = add("XCBuildConfiguration", ["name": "Release", "buildSettings": .dict(settings), "baseConfigurationReference": base])
        return add("XCConfigurationList", ["buildConfigurations": .array([one]), "defaultConfigurationName": "Release"])
    }

    private mutating func make() -> PlistValue {
        let packages = spec["packages"]?.map?.pairs ?? [], local = spec["localPackages"]?.texts ?? []
        var references: [PlistValue] = packages.map { _, package in
            let traits = package["traits"].map { PlistValue.array($0.texts.map(PlistValue.string)) }
            if let path = package["path"]?.text { return add("XCLocalSwiftPackageReference", ["relativePath": .string(path), "traits": traits]) }
            let url = package["github"]?.text.map { "https://github.com/" + $0 } ?? package["url"]?.text ?? ""
            return add("XCRemoteSwiftPackageReference", ["repositoryURL": .string(url), "requirement": Self.requirement(package), "traits": traits])
        }
        references += local.map { add("XCLocalSwiftPackageReference", ["relativePath": .string($0)]) }
        for (_, other) in spec["projectReferences"]?.map?.pairs ?? [] { if let path = other["path"]?.text { _ = add(file: path) } }

        let shared = projectSettings(), named = Dictionary(targets.map { ($0.name, $0.spec) }) { $1 }
        let others = (spec["aggregateTargets"]?.map?.pairs ?? []).filter { named[$0.key] == nil }
        var ids = targets.map { name, target in add(target, name: name, shared: shared, all: named) }
        ids += others.map { name, target in
            add("PBXAggregateTarget", ["name": PlistValue.string(name), "buildPhases": PlistValue.array(scripts(target["buildScripts"]))], id: "target:" + name)
        }
        let language = spec["options"]?["developmentLanguage"]?.text ?? "en"
        let project = add("PBXProject", ["buildConfigurationList": add(settings: shared, file: configFile(spec)), "targets": .array(ids),
                                         "packageReferences": .array(references), "developmentRegion": .string(language)])
        return ["objects": .dict(objects), "rootObject": project]
    }

    private static func requirement(_ package: YamlValue) -> PlistValue {
        func text(_ key: String) -> PlistValue? { package[key]?.text.map(PlistValue.string) }
        if let version = text("exactVersion") ?? text("version") { return ["kind": "exactVersion", "version": version] }
        if let revision = text("revision") { return ["kind": "revision", "revision": revision] }
        if let branch = text("branch") { return ["kind": "branch", "branch": branch] }
        if let from = text("minVersion"), let to = text("maxVersion") { return ["kind": "versionRange", "minimumVersion": from, "maximumVersion": to] }
        if let minor = text("minorVersion") { return ["kind": "upToNextMinorVersion", "minimumVersion": minor] }
        return ["kind": "upToNextMajorVersion", "minimumVersion": text("majorVersion") ?? text("from") ?? "0.0.0"]
    }

    private mutating func scripts(_ value: YamlValue?) -> [PlistValue] {
        (value?.array ?? []).map { script in
            add("PBXShellScriptBuildPhase", ["name": script["name"]?.text.map(PlistValue.string), "shellScript": .string(script["script"]?.text ?? "")])
        }
    }

    private mutating func add(_ target: YamlMap, name: String, shared: Settings, all: [String: YamlMap]) -> PlistValue {
        let type = Self.type(target), product = target["productName"]?.text ?? name
        var settings = targetSettings(target)
        var phases: [String: [PlistValue]] = [:], dependencies: [PlistValue] = [], products: [PlistValue] = [], frameworkFolders: [String] = []

        // The texts and rights of the app
        let sources = (target["sources"]?.array ?? target["sources"].map { [$0] } ?? []).map(Source.init)
        let info = target["info"]?["path"]?.text, rights = target["entitlements"]?["path"]?.text
        func same(_ a: String, _ b: String) -> Bool { relative(place(a.replacingOccurrences(of: "$(SRCROOT)/", with: ""))) == relative(place(b)) }
        var infoPlist = settings["INFOPLIST_FILE"]?.string ?? info
        for source in sources where infoPlist == nil { infoPlist = firstInfoPlist(in: place(source.path)).map(relative) }
        let original = infoPlist.map { relative(place($0)) }
        if let info, let used = infoPlist, same(used, info) {
            var values = target["info"]?["properties"]?.map ?? YamlMap()
            let packageType = ["framework": "FMWK", "application": "APPL", "bundle": "BNDL", "app-extension": "XPC!"][type]
            let standard: [(String, String?)] = [
                ("CFBundleIdentifier", "$(PRODUCT_BUNDLE_IDENTIFIER)"), ("CFBundleInfoDictionaryVersion", "6.0"), ("CFBundleName", "$(PRODUCT_NAME)"), ("CFBundleDevelopmentRegion", "$(DEVELOPMENT_LANGUAGE)"),
                ("CFBundleShortVersionString", "1.0"), ("CFBundleVersion", "1"), ("CFBundleExecutable", type == "bundle" ? nil : "$(EXECUTABLE_NAME)"), ("CFBundlePackageType", packageType),
            ]
            for (key, value) in standard where values[key] == nil { values[key] = value.map(YamlValue.string) }
            infoPlist = write(values, name + "-Info.plist")
        }
        settings["INFOPLIST_FILE"] = infoPlist.map(PlistValue.string)
        if rights != nil { settings["CODE_SIGN_ENTITLEMENTS"] = .string(write(target["entitlements"]?["properties"]?.map ?? YamlMap(), name + ".entitlements")) }

        let key = "PRODUCT_BUNDLE_IDENTIFIER"
        if let prefix = spec["options"]?["bundleIdPrefix"]?.text, settings[key] == nil, shared[key] == nil,
           ![configFile(.map(target)), configFile(spec)].compactMap({ $0 }).contains(where: { XcodeProject.xcconfig($0).contains { $0.0 == key } }) {
            let id = name.replacingOccurrences(of: "_", with: "-").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
            settings[key] = .string(prefix + "." + id)
        }

        // Files
        var seen: Set<String> = []
        for source in sources {
            for file in files(of: source) where seen.insert(file.path).inserted {
                let path = relative(file)
                guard path != original, let phase = phase(of: file, source) else { continue }
                var attributes = source.attributes + (fileType(file)?["attributes"]?.texts ?? [])
                if phase == "Headers", source.headers != "project" { attributes.append(source.headers.prefix(1).uppercased() + source.headers.dropFirst()) }
                let flags = (fileType(file)?["compilerFlags"]?.texts ?? []) + source.flags
                var more: [String: PlistValue] = [:]
                if phase == "Sources", !flags.isEmpty { more["COMPILER_FLAGS"] = .string(flags.joined(separator: " ")) }
                if !attributes.isEmpty { more["ATTRIBUTES"] = .array(attributes.map(PlistValue.string)) }
                let filters = source.destinations.isEmpty && source.infersDestinations ? Self.destinations(in: file.path) : source.destinations
                phases[phase, default: []].append(add("PBXBuildFile", ["fileRef": add(file: path), "settings": more.isEmpty ? nil : .dict(more), "platformFilters": Self.filters(filters)]))
            }
        }

        // What it uses
        for dependency in target["dependencies"]?.array ?? [] {
            if let platforms = dependency["platforms"]?.texts, !platforms.contains(target["platform"]?.text ?? "auto") { continue }
            var filters = Self.filters(dependency["destinationFilters"]?.texts ?? [])
            if filters == nil, let only = dependency["platformFilter"]?.text, only != "all" { filters = Self.filters([only == "macOS" ? "macCatalyst" : only]) }
            let links = dependency["link"]?.bool ?? (type != "library.static")
            func link(_ file: PlistValue) { phases["Frameworks", default: []].append(add("PBXBuildFile", ["fileRef": file, "platformFilters": filters])) }
            if let other = dependency["target"]?.text {
                let parts = other.split(separator: "/", maxSplits: 1).map(String.init)
                if parts.count == 2 { dependencies.append(add("PBXTargetDependency", ["name": .string(parts[1]), "platformFilters": filters])) } else {
                    dependencies.append(add("PBXTargetDependency", ["target": .string("target:" + other), "platformFilters": filters]))
                }
            } else if let path = dependency["framework"]?.text {
                let isMade = dependency["implicit"]?.bool == true
                if !isMade { frameworkFolders.append((path as NSString).deletingLastPathComponent) }
                if links { link(add(file: path, from: isMade ? "BUILT_PRODUCTS_DIR" : "SOURCE_ROOT")) }
            } else if let library = dependency["carthage"]?.text {
                let isStatic = dependency["linkType"]?.text == "static", folder = spec["options"]?["carthageBuildPath"]?.text ?? "Carthage/Build"
                let path = "\(folder)/\(target["platform"]?.text ?? "iOS")\(isStatic ? "/Static" : "")/\(library)" + (library.contains(".") ? "" : ".framework")
                frameworkFolders.append((path as NSString).deletingLastPathComponent)
                if dependency["link"]?.bool ?? (links && !isStatic) { link(add(file: path)) }
            } else if let library = dependency["sdk"]?.text {
                let folder = library.contains("/") ? "" : library.hasSuffix(".framework") ? "System/Library/Frameworks/" : library.hasSuffix(".tbd") || library.hasSuffix(".dylib") ? "usr/lib/" : ""
                link(add(file: folder + library, from: dependency["root"]?.text ?? "SDKROOT"))
            } else if let package = dependency["package"]?.text {
                for item in dependency["products"]?.texts ?? [dependency["product"]?.text ?? package] {
                    let product = add("XCSwiftPackageProductDependency", ["productName": .string(item)])
                    if links { phases["Frameworks", default: []].append(add("PBXBuildFile", ["productRef": product, "platformFilters": filters])) }
                    if dependency["link"]?.bool ?? true { products.append(product) }
                    // Something else brings the product, but its code is needed to compile this.
                    if !links, dependency["link"] != nil { dependencies.append(add("PBXTargetDependency", ["productRef": product, "platformFilters": filters])) }
                }
            }
        }
        for plugin in target["buildToolPlugins"]?.array ?? [] {
            guard let name = plugin["plugin"]?.text else { continue }
            dependencies.append(add("PBXTargetDependency", ["productRef": add("XCSwiftPackageProductDependency", ["productName": .string("plugin:" + name)])]))
        }
        func extend(_ key: String, _ values: [String]) {
            settings[key] = .array(((settings[key]?.strings ?? ["$(inherited)"]) + values).map(PlistValue.string))
        }
        if !frameworkFolders.isEmpty { extend("FRAMEWORK_SEARCH_PATHS", Set(frameworkFolders).sorted().map { $0.contains(" ") ? "\"\($0)\"" : $0 }) }
        if needsObjectiveC(target, all) { extend("OTHER_LDFLAGS", ["-ObjC"]) }

        var made = ["Headers", "Sources", "Resources", "Frameworks"].map { add("PBX\($0)BuildPhase", ["files": .array(phases[$0] ?? [])]) }
        for list in ["preBuildScripts", "prebuildScripts", "postCompileScripts", "postBuildScripts", "postbuildScripts"] { made += scripts(target[list]) }
        // XcodeGen would run this on a Mac before it makes the project.
        if type == "application", let command = spec["options"]?["preGenCommand"]?.text, !command.isEmpty {
            made.append(add("PBXShellScriptBuildPhase", ["name": .string("\"\(command.prefix(40))\", which XcodeGen runs first"), "shellScript": .string(command)]))
        }
        let ending = ["application": ".app", "framework": ".framework", "framework.static": ".framework", "library.static": ".a", "library.dynamic": ".dylib", "bundle": ".bundle"][type] ?? ".appex"
        return add("PBXNativeTarget", [
            "name": .string(name), "productType": .string("com.apple.product-type." + type), "productReference": add(file: (type.hasPrefix("library") ? "lib" : "") + product + ending, from: "BUILT_PRODUCTS_DIR"),
            "buildConfigurationList": add(settings: settings, file: configFile(.map(target))), "buildPhases": .array(made), "dependencies": .array(dependencies),
            "packageProductDependencies": .array(products),
        ], id: "target:" + name)
    }

    /// Whether a static library is part of this, whose Objective-C code would otherwise be left out.
    private func needsObjectiveC(_ target: YamlMap, _ all: [String: YamlMap]) -> Bool {
        var waiting = [target], seen: Set<String> = []
        while let next = waiting.popLast() {
            for name in (next["dependencies"]?.array ?? []).compactMap({ $0["target"]?.text }) where seen.insert(name).inserted {
                guard let other = all[name] else { continue }
                if other["requiresObjCLinking"]?.bool ?? (Self.type(other) == "library.static") { return true }
                waiting.append(other)
            }
        }
        return false
    }

    private static func filters(_ names: [String]) -> PlistValue? {
        names.isEmpty ? nil : .array(names.map { .string($0 == "visionOS" ? "xros" : $0.lowercased()) })
    }

    /// The system that a file is for, going by its name or folder.
    private static func destinations(in path: String) -> [String] {
        let path = path.lowercased()
        return ["iOS", "tvOS", "macOS", "macCatalyst", "visionOS", "watchOS"].first { path.contains("/\($0.lowercased())/") || path.hasSuffix("_\($0.lowercased()).swift") }.map { [$0] } ?? []
    }

    private func write(_ values: YamlMap, _ name: String) -> String {
        func plain(_ value: YamlValue) -> Any {
            switch value {
            case .string(let s): return s
            case .int(let i): return i
            case .double(let d): return d
            case .bool(let b): return b
            case .array(let items): return items.map(plain)
            case .map(let map): return Dictionary(map.pairs.map { ($0.key, plain($0.value)) }) { $1 }
            }
        }
        let folder = root.appendingPathComponent(Self.folderName), path = name.replacingOccurrences(of: "/", with: "-"), file = folder.appendingPathComponent(path)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plain(.map(values)), format: .xml, options: 0), data != (try? Data(contentsOf: file)) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return Self.folderName + "/" + path
    }

    // MARK: Files

    /// A folder or file with code.
    private struct Source {
        var path = "", type: String?, phase: YamlValue?, isOptional = false, headers = "public"
        var excludes: [String] = [], includes: [String] = [], flags: [String] = [], attributes: [String] = [], destinations: [String] = [], infersDestinations = false

        init(_ value: YamlValue) {
            guard value.map != nil else { path = value.text ?? ""; return }
            path = value["path"]?.text ?? ""
            type = value["type"]?.text
            phase = value["buildPhase"]
            isOptional = value["optional"]?.bool ?? false
            headers = value["headerVisibility"]?.text ?? "public"
            excludes = value["excludes"]?.texts ?? []
            includes = value["includes"]?.texts ?? []
            flags = value["compilerFlags"]?.texts ?? []
            attributes = value["attributes"]?.texts ?? []
            destinations = value["destinationFilters"]?.texts ?? []
            infersDestinations = value["inferDestinationFiltersByPath"]?.bool ?? false
        }
    }

    private func isFolder(_ file: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// What the project says about files like this one.
    private func fileType(_ file: URL) -> YamlValue? { spec["options"]?["fileTypes"]?[file.pathExtension] }

    /// Every file that comes with a source. Some folders count as a file, such as asset catalogs.
    private func files(of source: Source) -> [URL] {
        let start = place(source.path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: start.path) else { return source.isOptional ? [] : [start] }
        let type = source.type ?? (isFolder(start) && start.pathExtension.isEmpty ? spec["options"]?["defaultSourceDirectoryType"]?.text ?? "group" : "file")
        guard type == "group" || type == "syncedFolder", isFolder(start) else { return [start] }
        let excludes = source.excludes.flatMap(Self.pattern), includes = source.includes.flatMap(Self.pattern)
        let base = start.pathComponents.count
        var result: [URL] = []
        func look(in folder: URL, isIncluded: Bool, depth: Int, links: [String]) {
            guard depth < 40 else { return }
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where !name.hasPrefix(".") && !name.hasSuffix(".orig") {
                let file = folder.appendingPathComponent(name), parts = Array(file.pathComponents.dropFirst(base))
                guard !excludes.contains(where: { Self.matches(parts[...], $0[...]) }) else { continue }
                let isIncluded = isIncluded || includes.contains { Self.matches(parts[...], $0[...]) }
                let isOneFile = fileType(file).map { $0["file"]?.bool ?? true } ?? (XcodeProject.opaqueFolders.contains(file.pathExtension.lowercased()) || ["app", "appex", "xpc", "xcworkspace", "rcproject"].contains(file.pathExtension))
                if isFolder(file), !isOneFile {
                    if let links = XcodeProject.followed(file, links) { look(in: file, isIncluded: isIncluded, depth: depth + 1, links: links) }
                } else if isIncluded || isFolder(file) && XcodeProject.walk(file).contains(where: { inside in
                    let parts = Array(inside.pathComponents.dropFirst(base))
                    return includes.contains { Self.matches(parts[...], $0[...]) }
                }) { result.append(file) }
            }
        }
        look(in: start, isIncluded: includes.isEmpty, depth: 0, links: [])
        return result
    }

    /// What Xcode does with a file: "Sources", "Resources", "Headers", "Frameworks", or nothing.
    private func phase(of file: URL, _ source: Source) -> String? {
        let ending = file.pathExtension
        if let chosen = source.phase {
            guard let name = chosen.text, name != "none" else { return nil }
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        let isWhole = source.type == "folder" || source.type == nil && spec["options"]?["defaultSourceDirectoryType"]?.text == "folder" && ending.isEmpty
        if isWhole { return "Resources" }
        if let type = fileType(file) {
            guard let name = type["buildPhase"]?.text else { return type["buildPhase"] == nil ? "Resources" : nil }
            guard name != "none" else { return nil }
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        switch ending {
        case "swift", "gyb", "m", "mm", "cpp", "cp", "cxx", "c", "cc", "S", "xcdatamodeld", "xcmappingmodel", "intentdefinition", "metal", "mlmodel", "mlpackage", "rcproject", "iig", "docc": return "Sources"
        case "h", "hh", "hpp", "ipp", "tpp", "hxx", "def": return "Headers"
        case "framework", "xcframework", "a": return "Frameworks"
        case "xcconfig", "entitlements", "gpx", "lproj", "xcfilelist", "apns", "pch", "xctestplan", "modulemap", "swiftcrossimport", "appex", "xpc", "app", "xcodeproj", "xcworkspace", "playground": return nil
        // One that isn't there still has to be mentioned.
        case "": return FileManager.default.fileExists(atPath: file.path) ? nil : "Resources"
        default: return "Resources"
        }
    }

    private func firstInfoPlist(in place: URL) -> URL? {
        guard isFolder(place) else { return place.lastPathComponent == "Info.plist" && FileManager.default.fileExists(atPath: place.path) ? place : nil }
        return XcodeProject.walk(place).filter { $0.lastPathComponent == "Info.plist" }.min { $0.pathComponents.count < $1.pathComponents.count }
    }

    /// Splits a pattern such as `**/*.{h,md}` into folders. Each choice in braces becomes its own.
    private static func pattern(_ text: String) -> [[String]] {
        if let open = text.firstIndex(of: "{"), let close = text[open...].firstIndex(of: "}") {
            return text[text.index(after: open)..<close].split(separator: ",", omittingEmptySubsequences: false).prefix(50).flatMap { pattern(String(text[..<open]) + $0 + text[text.index(after: close)...]) }
        }
        let parts = text.split(separator: "/").map(String.init).filter { $0 != "." }
        return parts.isEmpty ? [] : [parts]
    }

    private static func matches(_ path: ArraySlice<String>, _ pattern: ArraySlice<String>) -> Bool {
        guard let first = pattern.first else { return path.isEmpty }
        if first == "**" {
            if pattern.count == 1 { return !path.isEmpty }
            return (path.startIndex...path.endIndex).contains { matches(path[$0...], pattern.dropFirst()) }
        }
        guard let name = path.first, fnmatch(first, name, FNM_PERIOD) == 0 else { return false }
        return matches(path.dropFirst(), pattern.dropFirst())
    }
}

extension PlistValue: ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: PlistValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, PlistValue)...) { self = .dict(Dictionary(elements) { $1 }) }
}
