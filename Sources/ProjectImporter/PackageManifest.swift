import Foundation

/// What a `Package.swift` declares. Xcode compiles and runs the file, which a phone can't do, so `ScriptRunner` carries out its code.
public struct PackageManifest {
    public struct Target: Equatable {
        public enum Kind: String { case target, executableTarget, testTarget, macro, plugin, binaryTarget, systemLibrary }
        public var kind: Kind
        public var name: String
        public var path: String?
        public var sources: [String]
        public var exclude: [String]
        public var resources: [String]
        public var dependencies: [Dependency]
        /// Programs that run before this target is compiled.
        public var plugins: [String] = []
        /// Resources that keep their folders, from `.copy`. These are in `resources` too.
        public var copies: [String] = []
        /// Where a C module's public headers are.
        public var headers: String?
        /// The address of a library that has to be downloaded.
        public var url: String?
        public var checksum: String?
        public var options = CompileOptions()
    }

    /// Something a target needs: another target, or a product, perhaps from another package.
    public struct Dependency: Equatable {
        public var name: String
        public var package: String?
    }

    public struct Source: Equatable {
        /// A web address, or a folder relative to this package.
        public var location: String
        public var isLocal: Bool
        /// The oldest version allowed, or the exact version, branch or commit asked for.
        public var version: String?
        public var requirement: PackageRequirement = .any
        /// Which optional features of the package to use. "default" stands for the ones it uses when nobody asks.
        public var traits = ["default"]
    }

    public private(set) var name = ""
    /// The version of Swift that it was written for, such as 5 and 9.
    public private(set) var toolsVersion: [Int] = []
    /// The language of its texts, which is used if there's no translation.
    public private(set) var mainLanguage: String?
    /// The Swift version to compile as.
    public private(set) var language = "5"
    /// The oldest iOS it works on, if it says so.
    public private(set) var minimumOS: String?
    public private(set) var products: [String: [String]] = [:]
    public private(set) var targets: [Target] = []
    public private(set) var packages: [Source] = []
    /// Parts that depend on code this reader can't run.
    public private(set) var notUnderstood: [String] = []
    /// Why, in the words of `ScriptRunner`.
    public private(set) var problems: [String] = []
    /// Optional features of the package that are on.
    private var traits: Set<String> = []

    /// - Parameters:
    ///   - folder: where the package is, because its code can look at its own files.
    ///   - traits: the optional features that its users ask for.
    public init(source: String, folder: URL? = nil, traits: Set<String> = ["default"]) throws {
        try self.init(source: source, folder: folder, traits: traits, host: ScriptHost())
    }

    init(source: String, folder: URL?, traits: Set<String> = ["default"], host: ScriptHost) throws {
        self = try ScriptParser.withRoom { try PackageManifest(reading: source, folder: folder, wanted: traits, host: host) }
    }

    private init(reading source: String, folder: URL?, wanted: Set<String>, host: ScriptHost) throws {
        let runner = try ScriptRunner(source, folder: folder, host: host)
        guard let made = runner.packages.last else { throw ImportError("Package.swift has no Package in it" + (runner.problems.first.map { " (\($0))" } ?? "")) }
        let package = ManifestReader.arguments(made.fields)
        problems = runner.problems
        if runner.hasSkippedSteps { notUnderstood.append("changes to targets") }
        name = package["name"]?.string ?? ""
        toolsVersion = Self.toolsVersion(source)
        if let language = package["defaultLocalization"] {
            if case .call(_, let details) = language { mainLanguage = details.unnamed.first?.string } else { mainLanguage = language.string }
        }
        if let tools = source.range(of: "swift-tools-version:"),
           let major = source[tools.upperBound...].drop(while: { $0 == " " }).split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
            language = major >= 6 ? "6" : "5"
        }
        if case .list(let modes)? = package["swiftLanguageModes"] ?? package["swiftLanguageVersions"],
           let newest = modes.compactMap(Self.languageMode).max() { language = newest }
        for case .call(Platform.current.system, let platform) in list(package["platforms"], "platforms") {
            switch platform.unnamed.first {
            case .member(let name)?: minimumOS = name.dropFirst().split(separator: "_").joined(separator: ".") + (name.contains("_") ? "" : ".0")
            case .text(let version)?: minimumOS = version
            default: break
            }
            if minimumOS?.allSatisfy({ $0.isASCII && $0.isNumber || $0 == "." }) == false { minimumOS = nil }
        }
        var features: [String: [String]] = [:]
        for item in list(package["traits"], "traits") {
            guard case .call(let kind, let trait) = item else { features[item.string ?? ""] = []; continue }
            features[kind == "default" ? "default" : trait["name"]?.string ?? ""] = strings(trait["enabledTraits"], "traits")
        }
        var pending = wanted.filter { features[$0] != nil }
        while let trait = pending.popFirst() { if traits.insert(trait).inserted { pending.formUnion(features[trait] ?? []) } }
        traits.remove("default")
        for product in list(package["products"], "products") {
            guard case .call(_, let arguments) = product, let name = arguments["name"]?.string else { continue }
            products[name] = strings(arguments["targets"], "targets of \(name)")
        }
        for item in list(package["dependencies"], "dependencies") {
            if case .call(_, let arguments) = item, var source = Self.source(arguments) {
                if let chosen = arguments["traits"] {
                    source.traits = list(chosen, "traits").compactMap { trait in
                        guard case .call(_, let details) = trait else { return trait == .member("defaults") ? "default" : trait.string }
                        return Self.applies(details["condition"], traits: traits) ? details["name"]?.string : nil
                    }
                }
                packages.append(source)
            }
        }
        for item in list(package["targets"], "targets") {
            guard case .call(let kindName, let a) = item, let kind = Target.Kind(rawValue: kindName),
                  let name = a["name"]?.string else {
                notUnderstood.append("a target")
                continue
            }
            var resources: [String] = [], copies: [String] = []
            for resource in list(a["resources"], "resources of \(name)") {
                if case .call(let rule, let r) = resource, let path = r.unnamed.first?.string {
                    resources.append(path)
                    if rule != "process" { copies.append(path) }
                }
            }
            var target = Target(kind: kind, name: name, path: a["path"]?.string,
                                  sources: strings(a["sources"], "sources of \(name)"),
                                  exclude: strings(a["exclude"], "exclusions of \(name)"),
                                  resources: resources, dependencies: dependencies(a["dependencies"], of: name))
            target.copies = copies
            target.headers = a["publicHeadersPath"]?.string
            target.url = a["url"]?.string
            target.plugins = list(a["plugins"], "plugins of \(name)").compactMap { if case .call(_, let plugin) = $0 { plugin["name"]?.string ?? plugin.unnamed.first?.string } else { $0.string } }
            target.checksum = a["checksum"]?.string
            for key in ["swiftSettings", "cSettings", "cxxSettings", "linkerSettings"] {
                for setting in list(a[key], "\(key) of \(name)") {
                    if case .call(let kind, let values) = setting { target.options.add(kind, values, from: key, traits: traits) }
                }
            }
            // The target's own options come last, so that they win.
            if let standard = Self.standard(package["cLanguageStandard"]) { target.options.clangFlags = [standard] + (target.options.clangFlags ?? []) }
            if let standard = Self.standard(package["cxxLanguageStandard"]) { target.options.cPlusPlusFlags = [standard] + (target.options.cPlusPlusFlags ?? []) }
            target.options.swiftDefines += traits.sorted()
            targets.append(target)
        }
    }

    /// Turns `.v5` or "5.9" into 5.
    fileprivate static func languageMode(_ value: ManifestReader.Value) -> String? {
        let text: String
        switch value {
        case .member(let name): text = String(name.dropFirst())
        case .text(let version): text = version
        default: return nil
        }
        return ["4", "5", "6"].first { text.hasPrefix($0) }
    }

    /// Reads a folder's `Package.swift`, or the one that's there for newer versions of Swift, such as `Package@swift-6.0.swift`.
    static func read(_ folder: URL) throws -> (source: String, manifest: PackageManifest) {
        func text(_ name: String) throws -> String { String(decoding: try Data(contentsOf: folder.appendingPathComponent(name)), as: UTF8.self) }
        let source = try text("Package.swift")
        if let name = special(for: try FileManager.default.contentsOfDirectory(atPath: folder.path), toolsVersion: { (try? text($0)).map(toolsVersion) ?? [] }),
           let other = try? text(name), let manifest = try? PackageManifest(source: other, folder: folder) { return (other, manifest) }
        return (source, try PackageManifest(source: source, folder: folder))
    }

    /// The version of Swift that PocketBuild has.
    private static let swift = [6, 4]

    /// Chooses between a package's files like Xcode does: one for exactly this version of Swift, or else the newest one that's not
    /// too new, if it's meant for a newer version than the ordinary file.
    static func special(for names: [String], toolsVersion: (String) -> [Int]) -> String? {
        let found = names.compactMap { name -> (name: String, version: [Int])? in
            guard name.hasPrefix("Package@swift-"), name.hasSuffix(".swift") else { return nil }
            let numbers = name.dropFirst(14).dropLast(6).split(separator: ".").map { Int($0) }
            guard (1...3).contains(numbers.count), !numbers.contains(nil) else { return nil }
            return (name, numbers.compactMap { $0 })
        }.filter { !full(swift).lexicographicallyPrecedes(full($0.version)) }
        guard let best = found.max(by: { full($0.version).lexicographicallyPrecedes(full($1.version)) }) else { return nil }
        if full(best.version) == full(swift) || best.version == [swift[0]] { return best.name }
        return full(toolsVersion("Package.swift")).lexicographicallyPrecedes(full(toolsVersion(best.name))) ? best.name : nil
    }

    private static func full(_ version: [Int]) -> [Int] { version + Array(repeating: 0, count: max(0, 3 - version.count)) }

    /// The numbers in its first line, such as `// swift-tools-version:5.9`.
    static func toolsVersion(_ source: String) -> [Int] {
        guard let match = source.prefix(400).firstMatch(of: #/(?i)swift-tools-version\s*:\s*([0-9.]+)/#) else { return [] }
        return match.1.split(separator: ".").compactMap { Int($0) }
    }

    /// Whether a condition such as `.when(platforms: [.iOS], configuration: .release)` is true for the app.
    fileprivate static func applies(_ condition: ManifestReader.Value?, traits: Set<String>) -> Bool {
        guard case .call("when", let c)? = condition else { return true }
        if case .list(let platforms)? = c["platforms"] ?? c.unnamed.first, !platforms.contains(.member(Platform.current.system)) { return false }
        if case .list(let wanted)? = c["traits"], !wanted.contains(where: { traits.contains($0.string ?? "") }) { return false }
        return c["configuration"].map { $0 == .member("release") } ?? true
    }

    private static func source(_ a: ManifestReader.Arguments) -> Source? {
        if let path = a["path"]?.string { return Source(location: path, isLocal: true) }
        guard let url = (a["url"] ?? a["id"])?.string else { return nil }
        var version = (a["from"] ?? a["exact"] ?? a["branch"] ?? a["revision"])?.string
        if version == nil, let extra = a.unnamed.first {
            // .upToNextMajor(from: "1.0.0"), .exact("1.0.0") or "1.0.0"..<"2.0.0"
            if case .call(_, let inner) = extra {
                version = (inner["from"] ?? inner.unnamed.first)?.string
            } else {
                version = extra.string
            }
        }
        return Source(location: url, isLocal: false, version: version, requirement: requirement(a))
    }

    private static func requirement(_ a: ManifestReader.Arguments) -> PackageRequirement {
        if let from = a["from"]?.string { return .upToNextMajor(from) }
        if let version = a["exact"]?.string { return .exact(version) }
        if let name = a["branch"]?.string { return .branch(name) }
        if let commit = a["revision"]?.string { return .revision(commit) }
        switch a.unnamed.first {
        case .range(let from, let to, let isClosed)?:
            // "1.0.0"..."2.0.0" includes 2.0.0 itself.
            guard isClosed, let end = PackageVersion(to) else { return .range(from: from, to: to) }
            return .range(from: from, to: "\(end.numbers[0]).\(end.numbers[1]).\(end.numbers[2] + 1)")
        case .call(let kind, let inner)?:
            guard let text = (inner["from"] ?? inner.unnamed.first)?.string else { return .any }
            switch kind {
            case "upToNextMajor": return .upToNextMajor(text)
            case "upToNextMinor": return .upToNextMinor(text)
            case "exact": return .exact(text)
            case "branch": return .branch(text)
            case "revision": return .revision(text)
            default: return .any
            }
        default: return .any
        }
    }

    private mutating func dependencies(_ value: ManifestReader.Value?, of target: String) -> [Dependency] {
        var result: [Dependency] = []
        for item in list(value, "dependencies of \(target)") {
            if let plain = item.string { result.append(Dependency(name: plain)); continue }
            guard case .call(_, let d) = item, let name = (d["name"] ?? d.unnamed.first)?.string else {
                notUnderstood.append("a dependency of \(target)")
                continue
            }
            // A dependency can be limited to other systems, such as .when(platforms: [.linux]).
            guard Self.applies(d["condition"], traits: traits) else { continue }
            result.append(Dependency(name: name, package: d["package"]?.string))
        }
        return result
    }

    private mutating func list(_ value: ManifestReader.Value?, _ what: String) -> [ManifestReader.Value] {
        guard let value else { return [] }
        guard case .list(let items) = value else { notUnderstood.append(what); return [] }
        let known = items.filter { $0 != .unknown }
        if known.count < items.count { notUnderstood.append(what) }
        return known
    }

    /// Turns `.gnucxx20` into `-std=gnu++20`.
    private static func standard(_ value: ManifestReader.Value?) -> String? {
        guard case .member(let name)? = value else { return nil }
        if name.hasPrefix("iso") { return "-std=" + name.replacingOccurrences(of: "_", with: ":") }
        return "-std=" + name.replacingOccurrences(of: "cxx", with: "c++").replacingOccurrences(of: "gnuc++", with: "gnu++")
    }

    private mutating func strings(_ value: ManifestReader.Value?, _ what: String) -> [String] {
        list(value, what).compactMap(\.string)
    }
}

/// Settings that a package gives the compiler and linker.
public struct CompileOptions: Codable, Equatable {
    public var swiftDefines: [String] = []
    public var upcomingFeatures: [String] = []
    public var experimentalFeatures: [String] = []
    /// Overrides the package's own Swift version.
    public var language: String?
    public var clangDefines: [String] = []
    /// Other options for C files, and for C++ files.
    public var clangFlags: [String]?
    public var cPlusPlusFlags: [String]?
    /// Folders relative to the target.
    public var headerFolders: [String] = []
    public var frameworks: [String] = []
    public var libraries: [String] = []
    /// Whether Swift code uses C++ directly.
    public var usesCPlusPlus = false
    /// Whether code belongs to the main actor unless it says otherwise.
    public var isOnMainActor = false

    public init() {}

    public init(swiftFlags: [String]) { addSwiftFlags(swiftFlags) }

    /// Finds the features in options for the compiler.
    private mutating func addSwiftFlags(_ flags: [String]) {
        let flags = flags.filter { $0 != "-Xfrontend" }
        for (flag, value) in zip(flags, flags.dropFirst()) {
            switch flag {
            case "-enable-upcoming-feature": upcomingFeatures.append(value)
            case "-enable-experimental-feature": experimentalFeatures.append(value)
            case "-default-isolation": isOnMainActor = value == "MainActor"
            default: break
            }
        }
    }

    mutating func add(_ kind: String, _ a: ManifestReader.Arguments, from list: String, traits: Set<String>) {
        let condition = a.all.map(\.value).first { if case .call("when", _) = $0 { return true } else { return false } }
        guard PackageManifest.applies(condition, traits: traits), let first = a.unnamed.first else { return }
        if kind == "swiftLanguageMode" || kind == "swiftLanguageVersion" { language = PackageManifest.languageMode(first) }
        if kind == "defaultIsolation" { isOnMainActor = first == .member("MainActor") }
        if kind == "unsafeFlags", list == "swiftSettings", case .list(let flags) = first { addSwiftFlags(flags.compactMap(\.string)) }
        if kind == "unsafeFlags", case .list(let flags) = first {
            if list == "cSettings" { clangFlags = (clangFlags ?? []) + flags.compactMap(\.string) }
            if list == "cxxSettings" { cPlusPlusFlags = (cPlusPlusFlags ?? []) + flags.compactMap(\.string) }
        }
        if kind == "interoperabilityMode" { usesCPlusPlus = first == .member("Cxx") }
        guard let value = first.string else { return }
        switch kind {
        case "define" where list == "swiftSettings": swiftDefines.append(value)
        case "define": clangDefines.append(a["to"]?.string.map { "\(value)=\($0)" } ?? value)
        case "headerSearchPath": headerFolders.append(value)
        case "enableUpcomingFeature": upcomingFeatures.append(value)
        case "enableExperimentalFeature": experimentalFeatures.append(value)
        case "linkedFramework": frameworks.append(value)
        case "linkedLibrary": libraries.append(value)
        default: break
        }
    }
}

/// What the code in a manifest made, in a simple form.
enum ManifestReader {
    struct Argument: Equatable { let label: String?; let value: Value }
    struct Arguments: Equatable {
        var all: [Argument] = []
        subscript(label: String) -> Value? { all.first { $0.label == label }?.value }
        var unnamed: [Value] { all.filter { $0.label == nil }.map(\.value) }
    }
    indirect enum Value: Equatable {
        case text(String), list([Value]), member(String), call(String, Arguments), range(String, String, Bool), unknown
        var string: String? {
            switch self {
            case .text(let s), .range(let s, _, _): return s
            default: return nil
            }
        }
    }

    static func value(_ value: ScriptValue) -> Value {
        switch value {
        case .text(let s): return .text(s)
        case .number(let n): return .text("\(n)")
        case .list(let items): return .list(items.map(self.value))
        case .type(let name): return .member(name)
        case .member(let name, _, let values): return values.isEmpty ? .member(name) : .call(name, arguments(values))
        case .object(let object): return .call(object.kind, arguments(object.fields))
        case .range(.text(let a), .text(let b), let isClosed): return .range(a, b, isClosed)
        default: return .unknown
        }
    }

    static func arguments(_ fields: [(String?, ScriptValue)]) -> Arguments {
        Arguments(all: fields.filter { !$0.1.isNone }.map { Argument(label: $0.0, value: value($0.1)) })
    }
}
