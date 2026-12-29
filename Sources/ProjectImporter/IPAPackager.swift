import Foundation

/// Puts a compiled program and its resources into an unsigned `.ipa`.
public enum IPAPackager {
    /// Files that must be converted before an iPhone can read them.
    private static let needsConversion: Set<String> = [
        "icon",
        "metal", "mlmodel", "mlpackage", "atlas",
    ]

    /// Returns the resources that were left out because they need converting first.
    @discardableResult
    public static func package(_ plan: BuildPlan, importedFolder: URL, executable: URL,
                               frameworks: [URL] = [], to output: URL) throws -> [String] {
        guard let program = try? Data(contentsOf: executable) else { throw ImportError("Can't read the compiled program") }
        try checkProgram(program)
        let assets = try plan.assets(importedFolder: importedFolder)
        let info = try infoPlist(for: plan, importedFolder: importedFolder).merging(assets.infoPlist) { mine, _ in mine }
        guard let name = info["CFBundleExecutable"] as? String, isSafeName(name) else {
            throw ImportError("The app's program name isn't usable")
        }
        guard let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            throw ImportError("The app has no bundle identifier")
        }

        // iPhones treat names that differ only by case as different, but signing tools may not.
        var used: Set<String> = []
        var zip = ZipWriter()
        func add(_ path: String, _ data: Data, executable: Bool = false) throws {
            guard used.insert(path.lowercased()).inserted else { throw ImportError("Two files would both be named \(path) in the app") }
            try zip.add("Payload/\(name).app/\(path)", data, executable: executable)
        }
        try add(name, program, executable: true)
        try add("Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0))
        try add("PkgInfo", Data("APPL????".utf8))

        for file in assets.files { try add(file.path, file.data) }

        var skipped: [String] = []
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
        for resource in plan.resources where !resource.hasSuffix(".xcassets") { try add(resource: resource) }
        func shaders(_ paths: [String]) throws -> Data {
            try Shaders.combined(paths.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : importedFolder.appendingPathComponent($0) })
        }
        if !plan.shaders.isEmpty { try add(Shaders.fileName, shaders(plan.shaders)) }
        func add(bundle: String, _ resources: [String], module: String) throws {
            let info = ["CFBundleIdentifier": bundle.dropLast(7).map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined() + ".resources",
                        "CFBundlePackageType": "BNDL", "CFBundleInfoDictionaryVersion": "6.0"]
            try add(bundle + "/Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0))
            let catalogs = resources.filter { $0.hasSuffix(".xcassets") }.map { importedFolder.file($0) }
            for file in try AssetCatalog(catalogs: catalogs, icon: nil).files { try add("\(bundle)/\(file.path)", file.data) }
            for resource in resources where !resource.hasSuffix(".xcassets") { try add(resource: resource, in: bundle + "/", module: module) }
        }
        // Each package keeps its resources in its own bundle.
        for module in plan.packageModules where module.hasBundle {
            if !module.shaders.isEmpty { try add("\(module.bundle)/\(Shaders.fileName)", shaders(module.shaders)) }
            try add(bundle: module.bundle, module.resources, module: module.name)
        }
        for framework in plan.frameworks {
            for (bundle, resources) in framework.resourceBundles.sorted(by: { $0.key < $1.key }) { try add(bundle: bundle, resources, module: framework.moduleName) }
        }
        for framework in frameworks { try copy(framework, as: "Frameworks/\(framework.lastPathComponent)", add: { try add($0, $1) }) }
        try zip.finish().write(to: output, options: .atomic)
        return skipped
    }

    private static func copy(_ file: URL, as place: String, add: (String, Data) throws -> Void) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else {
            throw ImportError("Missing file: \(place)")
        }
        guard isDirectory.boolValue else { return try add(place, Data(contentsOf: file)) }
        for child in try FileManager.default.contentsOfDirectory(atPath: file.path).sorted() where child != ".DS_Store" {
            try copy(file.appendingPathComponent(child), as: "\(place)/\(child)", add: add)
        }
    }

    private static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// Checks that the program is a 64-bit ARM iPhone executable, since a wrong one only fails later, on the phone.
    static func checkProgram(_ data: Data) throws {
        let bytes = [UInt8](data)
        func u32(_ o: Int) -> Int {
            o >= 0 && o + 4 <= bytes.count ? (0..<4).reduce(0) { $0 | Int(bytes[o + $1]) << (8 * $1) } : 0
        }
        guard u32(0) == 0xFEED_FACF, u32(4) == 0x0100_000C, u32(12) == 2 else {
            throw ImportError("The compiled program isn't an iPhone app")
        }
        var offset = 32
        for _ in 0..<u32(16) {
            let size = u32(offset + 4)
            guard size >= 8, offset + size <= bytes.count else { break }
            // LC_BUILD_VERSION for iOS, or the older LC_VERSION_MIN_IPHONEOS.
            if u32(offset) == 0x32 {
                guard u32(offset + 8) == 2 else { throw ImportError("The program was compiled for something other than an iPhone") }
                return
            }
            if u32(offset) == 0x25 { return }
            offset += size
        }
        throw ImportError("The compiled program doesn't say which system it's for")
    }

    // MARK: Info.plist

    static func infoPlist(for plan: BuildPlan, importedFolder: URL) throws -> [String: Any] {
        let settings = plan.settings
        var info: [String: Any] = [:]
        if let path = plan.infoPlist {
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path)
            guard let data = try? Data(contentsOf: file),
                  let source = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw ImportError("\(path) can't be read")
            }
            info = source.mapValues { expand($0, settings) }
        }
        if settings["GENERATE_INFOPLIST_FILE"] == "YES" {
            for (key, value) in settings where key.hasPrefix("INFOPLIST_KEY_") {
                let (name, converted) = generated(String(key.dropFirst(14)), value)
                if info[name] == nil { info[name] = converted }
            }
        }
        // Without a launch screen, iOS shrinks the app, so use a blank one if the storyboard isn't there.
        let launchScreen = (info["UILaunchStoryboardName"] as? String).map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        if !plan.resources.contains(where: { ["storyboard", "xib"].contains(URL(fileURLWithPath: $0).pathExtension)
            && URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent == launchScreen }) {
            info["UILaunchStoryboardName"] = nil
            info["UILaunchScreen"] = info["UILaunchScreen"] ?? [String: Any]()
        }
        func setting(_ key: String, or fallback: String) -> String {
            settings[key].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        }
        let families = setting("TARGETED_DEVICE_FAMILY", or: "1").split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 == 1 || $0 == 2 }
        let defaults: [String: Any] = [
            "CFBundleDevelopmentRegion": setting("DEVELOPMENT_LANGUAGE", or: "en"),
            "CFBundleExecutable": setting("EXECUTABLE_NAME", or: plan.target),
            "CFBundleIdentifier": plan.bundleID,
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": setting("PRODUCT_NAME", or: plan.target),
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": setting("MARKETING_VERSION", or: "1.0"),
            "CFBundleVersion": setting("CURRENT_PROJECT_VERSION", or: "1"),
            "LSRequiresIPhoneOS": true,
            "UIRequiredDeviceCapabilities": ["arm64"],
        ]
        for (key, value) in defaults where info[key] == nil || info[key] as? String == "" { info[key] = value }
        // Xcode always sets these itself.
        info["CFBundleSupportedPlatforms"] = ["iPhoneOS"]
        info["DTPlatformName"] = "iphoneos"
        info["MinimumOSVersion"] = plan.minimumOS.isEmpty ? "15.0" : plan.minimumOS
        info["UIDeviceFamily"] = families.isEmpty ? [1] : families
        return info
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
