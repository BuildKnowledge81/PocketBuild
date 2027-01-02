import Foundation

/// Puts a compiled program and its resources into an unsigned `.ipa`.
public enum IPAPackager {
    /// How drawings become pictures.
    nonisolated(unsafe) static var pictures = Pictures.system
    /// How Core ML models become what apps use.
    nonisolated(unsafe) static var models = ModelCompiler.system

    /// Files that must be converted before an iPhone can read them.
    private static let needsConversion: Set<String> = [
        "metal", "atlas",
    ]

    /// Returns the resources that were left out because they need converting first.
    /// - Parameters:
    ///   - extensions: the compiled programs of the plan's extensions, by target name. Ones without a program are left out.
    ///   - intents: the description of the App Intents in the app and its extensions, by target name.
    ///   - compiler: added to the app if it's a new version of PocketBuild.
    @discardableResult
    public static func package(_ plan: BuildPlan, importedFolder: URL, executable: URL,
                               frameworks: [URL] = [], extensions: [String: URL] = [:], intents: [String: [String: Data]] = [:],
                               compiler: OwnCompiler? = nil, to output: URL) throws -> [String] {
        // Written under another name first, so that a half-finished IPA never looks like a good one.
        let files = FileManager.default, unfinished = output.appendingPathExtension("part")
        try? files.removeItem(at: unfinished)
        guard files.createFile(atPath: unfinished.path, contents: nil) else { throw ImportError("The IPA can't be saved") }
        defer { try? files.removeItem(at: unfinished) }
        let file = try FileHandle(forWritingTo: unfinished)
        defer { try? file.close() }
        var zip = ZipWriter(to: file), id = ""
        var skipped = try add(plan, in: "Payload/", suffix: "app", program: executable, frameworks: frameworks, intents: intents[plan.target], importedFolder: importedFolder, zip: &zip, appID: &id)
        if let compiler, OwnCompiler.isNeeded(by: plan) {
            let app = try infoPlist(for: plan, importedFolder: importedFolder)["CFBundleExecutable"] as? String ?? ""
            for (path, file) in try compiler.files(for: plan) {
                // Mapped, because the compiler is larger than what may fit in memory.
                try zip.add("Payload/\(app).app/\(path)", Data(contentsOf: file, options: .mappedIfSafe), executable: path.hasPrefix("Frameworks/") && !path.hasSuffix(".plist"))
            }
        }
        for part in plan.extensions {
            guard let program = extensions[part.target], let folder = part.extensionFolder else { continue }
            let app = try infoPlist(for: plan, importedFolder: importedFolder)["CFBundleExecutable"] as? String ?? ""
            skipped += try add(part, in: "Payload/\(app).app/\(folder)/", suffix: "appex", program: program, frameworks: [], intents: intents[part.target], importedFolder: importedFolder, zip: &zip, appID: &id)
        }
        try zip.finish()
        try file.close()
        try? files.removeItem(at: output)
        try files.moveItem(at: unfinished, to: output)
        return skipped
    }

    /// - Parameter appID: the app's identifier, which an extension's own has to start with. Set when adding the app.
    private static func add(_ plan: BuildPlan, in parent: String, suffix: String, program executable: URL, frameworks: [URL], intents: [String: Data]?,
                            importedFolder: URL, zip: inout ZipWriter, appID: inout String) throws -> [String] {
        guard let program = try? Data(contentsOf: executable) else { throw ImportError("Can't read the compiled program") }
        try checkProgram(program, for: plan.platform)
        var assets = try plan.assets(importedFolder: importedFolder), skipped = plan.draw(&assets, importedFolder: importedFolder, with: pictures)
        var info = try infoPlist(for: plan, importedFolder: importedFolder).merging(assets.infoPlist, uniquingKeysWith: combined)
        guard let name = info["CFBundleExecutable"] as? String, isSafeName(name) else {
            throw ImportError("The app's program name isn't usable")
        }
        guard let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            throw ImportError("The app has no bundle identifier")
        }
        // iOS refuses to install an app if this doesn't match.
        if plan.isExtension {
            if !id.hasPrefix(appID + ".") { info["CFBundleIdentifier"] = appID + "." + (id.split(separator: ".").last.map(String.init) ?? name) }
        } else { appID = id }

        // iPhones treat names that differ only by case as different, but signing tools may not.
        var used: Set<String> = [], texts = MergedTexts()
        func add(_ path: String, _ data: Data, executable: Bool = false) throws {
            // The app and its frameworks can each have a file with texts of the same name.
            if MergedTexts.isText(path) { return texts.add(path, data) }
            guard used.insert(path.lowercased()).inserted else { throw ImportError("Two files would both be named \(path) in the app") }
            try zip.add("\(parent)\(name).\(suffix)/\(path)", data, executable: executable)
        }
        try add(name, program, executable: true)
        try add("Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0))
        if !plan.isExtension { try add("PkgInfo", Data("APPL????".utf8)) }

        for file in assets.files { try add(file.path, file.data) }
        for (path, data) in (intents ?? [:]).sorted(by: { $0.key < $1.key }) { try add("Metadata.appintents/" + path, data) }

        // An app can also bring a model as it is, and have iOS prepare it later.
        let copied = Set(plan.packageModules.flatMap(\.copiedModels))
        func add(resource: String, in folder: String = "", module: String? = nil) throws {
            let file = resource.hasPrefix("/") ? URL(fileURLWithPath: resource) : importedFolder.appendingPathComponent(resource)
            if needsConversion.contains(file.pathExtension.lowercased()) { skipped.append(resource); return }
            if file.pathExtension == "xcstrings" {
                let table = file.deletingPathExtension().lastPathComponent
                for converted in try StringCatalog.convert(Data(contentsOf: file), table: table) { try add(folder + converted.path, converted.data) }
                return
            }
            if ["xcdatamodeld", "xcdatamodel"].contains(file.pathExtension.lowercased()) {
                #if canImport(CoreData)
                let owner = plan.frameworks.first { $0.resources.contains(resource) } ?? plan
                for part in try DataModel(file).compiled(module: module ?? owner.moduleName) { try add(folder + part.path, part.data) }
                #else
                skipped.append(resource)
                #endif
                return
            }
            if MachineModel.types.contains(file.pathExtension.lowercased()), !copied.contains(resource) {
                MachineModel.restoreEmptyFolders(in: file)
                let compiled: URL?
                do { compiled = try models.compile(file) } catch {
                    throw ImportError("iOS can't use the Core ML model \(file.lastPathComponent): \(error.localizedDescription)")
                }
                guard let compiled else { skipped.append(resource); return }
                defer { try? FileManager.default.removeItem(at: compiled) }
                return try copy(compiled, as: folder + file.deletingPathExtension().lastPathComponent + ".mlmodelc", add: { try add($0, $1) })
            }
            // Resources go at the top level, except translations, which keep their language folder.
            let language = file.deletingLastPathComponent().lastPathComponent
            if ["storyboard", "xib"].contains(file.pathExtension.lowercased()) {
                let compiled = try plan.interface(resource, importedFolder: importedFolder, module: module, colors: assets.colorValues)
                for part in compiled.files { try add(folder + (language.hasSuffix(".lproj") ? language + "/" : "") + part.path, part.data) }
                return
            }
            if file.pathExtension == "intentdefinition" {
                return try add(folder + (language.hasSuffix(".lproj") ? language + "/" : "") + file.lastPathComponent, IntentDefinition(file).compiled())
            }
            let place = language.hasSuffix(".lproj") ? "\(language)/\(file.lastPathComponent)" : file.lastPathComponent
            try copy(file, as: folder + place, add: { try add($0, $1) })
        }
        for resource in plan.resources where !resource.hasSuffix(".xcassets") && !resource.hasSuffix(".icon") { try add(resource: resource) }
        for (place, paths) in plan.copiedFiles.sorted(by: { $0.key < $1.key }) {
            for file in paths.map(importedFolder.file) { try copy(file, as: (place.isEmpty ? "" : place + "/") + file.lastPathComponent, add: { try add($0, $1) }) }
        }
        func shaders(_ paths: [String]) throws -> Data {
            try Shaders.combined(paths.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : importedFolder.appendingPathComponent($0) })
        }
        if !plan.shaders.isEmpty { try add(Shaders.fileName, shaders(plan.shaders)) }
        func add(bundle: String, _ resources: [String], module: String, language: String? = nil) throws {
            // Without its main language, iOS may choose any other one for someone whose language it doesn't have.
            let info = ["CFBundleDevelopmentRegion": language ?? "en", "CFBundleIdentifier": bundle.dropLast(7).map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined() + ".resources",
                        "CFBundlePackageType": "BNDL", "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": String(bundle.dropLast(7))]
            try add(bundle + "/Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0))
            let catalogs = resources.filter { $0.hasSuffix(".xcassets") }.map { importedFolder.file($0) }
            var assets = try AssetCatalog(catalogs: catalogs, icon: nil)
            skipped += assets.draw(with: pictures)
            for file in assets.files { try add("\(bundle)/\(file.path)", file.data) }
            for resource in resources where !resource.hasSuffix(".xcassets") { try add(resource: resource, in: bundle + "/", module: module) }
        }
        // Each package keeps its resources in its own bundle.
        for module in plan.packageModules where module.hasBundle {
            if !module.shaders.isEmpty { try add("\(module.bundle)/\(Shaders.fileName)", shaders(module.shaders)) }
            try add(bundle: module.bundle, module.resources, module: module.name, language: module.mainLanguage)
        }
        for framework in plan.frameworks {
            for (bundle, resources) in framework.resourceBundles.sorted(by: { $0.key < $1.key }) { try add(bundle: bundle, resources, module: framework.moduleName) }
        }
        for framework in frameworks { try copy(framework, as: "Frameworks/\(framework.lastPathComponent)", add: { try add($0, $1) }) }
        for (path, data) in try texts.files() {
            guard used.insert(path.lowercased()).inserted else { throw ImportError("Two files would both be named \(path) in the app") }
            try zip.add("\(parent)\(name).\(suffix)/\(path)", data)
        }
        return skipped
    }

    private static func copy(_ file: URL, as place: String, add: (String, Data) throws -> Void) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else {
            throw ImportError("Missing file: \(place)")
        }
        guard isDirectory.boolValue else { return try add(place, Data(contentsOf: file, options: .mappedIfSafe)) }
        for child in try FileManager.default.contentsOfDirectory(atPath: file.path).sorted() where child != ".DS_Store" {
            try copy(file.appendingPathComponent(child), as: "\(place)/\(child)", add: add)
        }
    }

    private static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// Checks that the program is a 64-bit ARM program for the right device, since a wrong one only fails later, on the phone.
    static func checkProgram(_ data: Data, for platform: Platform = .iPhone) throws {
        let bytes = [UInt8](data.prefix(1 << 20)) // What it says about itself is at the start.
        func u32(_ o: Int) -> Int {
            o >= 0 && o + 4 <= bytes.count ? (0..<4).reduce(0) { $0 | Int(bytes[o + $1]) << (8 * $1) } : 0
        }
        guard u32(0) == 0xFEED_FACF, u32(4) == 0x0100_000C, u32(12) == 2 else {
            throw ImportError("The compiled program isn't an app for \(platform.name)")
        }
        var offset = 32
        for _ in 0..<u32(16) {
            let size = u32(offset + 4)
            guard size >= 8, offset + size <= bytes.count else { break }
            // LC_BUILD_VERSION for iOS, or the older LC_VERSION_MIN_IPHONEOS.
            if u32(offset) == 0x32 {
                guard u32(offset + 8) == platform.number else { throw ImportError("The program was compiled for something other than \(platform.name)") }
                return
            }
            if u32(offset) == 0x25 { return }
            offset += size
        }
        throw ImportError("The compiled program doesn't say which system it's for")
    }

    // MARK: Info.plist

    /// An Info.plist as it's written, with the names of build settings in it.
    static func plist(at path: String, settings: [String: String], importedFolder: URL) throws -> [String: Any] {
        let file = importedFolder.file(path)
        guard let data = try? Data(contentsOf: file) else { throw ImportError("\(path) can't be read") }
        let ready: Data
        do { ready = try PlistPreprocessor.text(of: file, data: data, settings: settings) ?? data } catch { throw ImportError("\(path) can't be read. \(error)") }
        guard let source = try? PropertyListSerialization.propertyList(from: ready, format: nil) as? [String: Any] else { throw ImportError("\(path) can't be read") }
        return source
    }

    static func infoPlist(for plan: BuildPlan, importedFolder: URL) throws -> [String: Any] {
        let settings = plan.settings
        var info: [String: Any] = [:]
        if let path = plan.infoPlist { info = try plist(at: path, settings: settings, importedFolder: importedFolder).mapValues { expand($0, settings) } }
        if settings["GENERATE_INFOPLIST_FILE"] == "YES" {
            for (key, value) in settings where key.hasPrefix("INFOPLIST_KEY_") {
                let (name, converted) = generated(String(key.dropFirst(14)), value)
                if info[name] == nil { info[name] = converted }
            }
        }
        // Without a launch screen, iOS shrinks the app, so use a blank one if the storyboard isn't there.
        let launchScreen = (info["UILaunchStoryboardName"] as? String).map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        if !plan.isExtension, !plan.resources.contains(where: { ["storyboard", "xib"].contains(URL(fileURLWithPath: $0).pathExtension)
            && URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent == launchScreen }) {
            info["UILaunchStoryboardName"] = nil
            info["UILaunchScreen"] = info["UILaunchScreen"] ?? [String: Any]()
        }
        func setting(_ key: String, or fallback: String) -> String {
            settings[key].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        }
        let families = setting("TARGETED_DEVICE_FAMILY", or: "1").split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 == 1 || $0 == 2 }
        var defaults: [String: Any] = [
            "CFBundleDevelopmentRegion": setting("DEVELOPMENT_LANGUAGE", or: "en"),
            "CFBundleExecutable": setting("EXECUTABLE_NAME", or: plan.target),
            "CFBundleIdentifier": plan.bundleID,
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": setting("PRODUCT_NAME", or: plan.target),
            "CFBundlePackageType": plan.isExtension ? "XPC!" : "APPL",
            "CFBundleShortVersionString": setting("MARKETING_VERSION", or: "1.0"),
            "CFBundleVersion": setting("CURRENT_PROJECT_VERSION", or: "1"),
        ]
        if !plan.isExtension { defaults.merge(["LSRequiresIPhoneOS": true, "UIRequiredDeviceCapabilities": ["arm64"]]) { $1 } }
        for (key, value) in defaults where info[key] == nil || info[key] as? String == "" { info[key] = value }
        // Xcode always sets these itself.
        info["CFBundleSupportedPlatforms"] = [plan.platform == .iPhone ? "iPhoneOS" : "AppleTVOS"]
        info["DTPlatformName"] = plan.platform.sdkName
        info["MinimumOSVersion"] = plan.minimumOS.isEmpty ? "15.0" : plan.minimumOS
        info["UIDeviceFamily"] = plan.platform == .appleTV ? [3] : families.isEmpty ? [1] : families
        return info
    }

    /// The project can list some icons itself, next to the ones of the asset catalog. Its own go first.
    static func combined(_ mine: Any, _ other: Any) -> Any {
        guard let mine = mine as? [String: Any], let other = other as? [String: Any] else { return mine }
        return mine.merging(other, uniquingKeysWith: combined)
    }

    /// Finds problems that would stop an app from being put together, before it's compiled.
    public static func check(_ plan: BuildPlan, importedFolder: URL) throws {
        for part in [plan] + plan.extensions {
            _ = try infoPlist(for: part, importedFolder: importedFolder)
            // Only files that are copied as they are. The others can become several files, or are put together.
            let changed = ["xcassets", "icon", "xcdatamodeld", "xcdatamodel", "storyboard", "xib", "mlmodel", "mlpackage", "intentdefinition"]
            var used: [String: String] = [:]
            for resource in part.resources where !MergedTexts.isText(resource) {
                let path = resource.split(separator: "/").map(String.init), name = path.last ?? ""
                guard !changed.contains(URL(fileURLWithPath: name).pathExtension.lowercased()) else { continue }
                let place = path.count > 1 && path[path.count - 2].hasSuffix(".lproj") ? path[path.count - 2] + "/" + name : name
                if let other = used[place.lowercased()] { throw ImportError("Two files would both be named \(place) in \(part.target): \(other) and \(resource)") }
                used[place.lowercased()] = resource
            }
        }
    }

    private static func expand(_ value: Any, _ settings: [String: String]) -> Any {
        if let text = value as? String { return XcodeProject.expand(text, using: settings) }
        if let list = value as? [Any] { return list.map { expand($0, settings) } }
        if let dict = value as? [String: Any] { return dict.mapValues { expand($0, settings) } }
        return value
    }

    /// Converts an `INFOPLIST_KEY_` build setting into the Info.plist entry that Xcode would write.
    private static func generated(_ key: String, _ value: String) -> (String, Any) {
        switch key {
        case "UILaunchScreen_Generation": return ("UILaunchScreen", [String: Any]())
        case "UIApplicationSceneManifest_Generation":
            return ("UIApplicationSceneManifest", ["UIApplicationSupportsMultipleScenes": true, "UISceneConfigurations": [String: Any]()] as [String: Any])
        case "UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations_iPhone", "UISupportedInterfaceOrientations_iPad":
            let name = key.replacingOccurrences(of: "_iPhone", with: "~iphone").replacingOccurrences(of: "_iPad", with: "~ipad")
            return (name, value.split(separator: " ").map(String.init))
        default:
            let isText = key.hasSuffix("Description") || key.hasPrefix("CFBundle") || key.hasPrefix("NSHumanReadable")
            if !isText, value == "YES" || value == "NO" { return (key, value == "YES") }
            return (key, value)
        }
    }
}
