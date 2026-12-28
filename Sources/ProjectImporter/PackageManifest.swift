import Foundation

/// What a `Package.swift` declares, worked out by reading it. Xcode compiles and runs the file, which a phone can't do,
/// so packages that calculate their contents with code can't be fully understood.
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
    }

    public private(set) var name = ""
    /// The Swift version to compile as.
    public private(set) var language = "5"
    public private(set) var products: [String: [String]] = [:]
    public private(set) var targets: [Target] = []
    public private(set) var packages: [Source] = []
    /// Parts that depend on code this reader can't run.
    public private(set) var notUnderstood: [String] = []

    public init(source: String) throws {
        var reader = ManifestReader(source)
        guard let package = try reader.package() else { throw ImportError("Package.swift has no Package in it") }
        notUnderstood += reader.laterChanges()
        name = package["name"]?.string ?? ""
        if let tools = source.range(of: "swift-tools-version:"),
           let major = source[tools.upperBound...].drop(while: { $0 == " " }).split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
            language = major >= 6 ? "6" : "5"
        }
        if case .list(let modes)? = package["swiftLanguageModes"] ?? package["swiftLanguageVersions"],
           let newest = modes.compactMap(Self.languageMode).max() { language = newest }
        for product in list(package["products"], "products") {
            guard case .call(_, let arguments) = product, let name = arguments["name"]?.string else { continue }
            products[name] = strings(arguments["targets"], "targets of \(name)")
        }
        for item in list(package["dependencies"], "dependencies") {
            if case .call(_, let arguments) = item, let source = Self.source(arguments) { packages.append(source) }
        }
        // Some packages choose between places with code. Those are remembered too, in case one is needed.
        for case .call(_, let arguments) in try reader.otherPackages() {
            if let source = Self.source(arguments), !packages.contains(where: { $0.location == source.location }) { packages.append(source) }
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
            target.checksum = a["checksum"]?.string
            for key in ["swiftSettings", "cSettings", "cxxSettings", "linkerSettings"] {
                for setting in list(a[key], "\(key) of \(name)") {
                    if case .call(let kind, let values) = setting { target.options.add(kind, values, from: key) }
                }
            }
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

    /// Whether a condition such as `.when(platforms: [.iOS], configuration: .release)` is true for an iPhone app.
    fileprivate static func applies(_ condition: ManifestReader.Value?) -> Bool {
        guard case .call("when", let c)? = condition else { return true }
        if case .list(let platforms)? = c["platforms"] ?? c.unnamed.first, !platforms.contains(.member("iOS")) { return false }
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
            guard Self.applies(d["condition"]) else { continue }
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
    /// Folders relative to the target.
    public var headerFolders: [String] = []
    public var frameworks: [String] = []
    public var libraries: [String] = []

    public init() {}

    mutating func add(_ kind: String, _ a: ManifestReader.Arguments, from list: String) {
        let condition = a.all.map(\.value).first { if case .call("when", _) = $0 { return true } else { return false } }
        guard PackageManifest.applies(condition), let first = a.unnamed.first else { return }
        if kind == "swiftLanguageMode" || kind == "swiftLanguageVersion" { language = PackageManifest.languageMode(first) }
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

/// Reads the simple Swift that manifests are made of: strings, lists, calls, constants and `+`.
struct ManifestReader {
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
    private enum Token: Equatable { case word(String), text(String), symbol(Character), calculated }

    private static let operators = Set("=!&|<>-*/")

    private var tokens: [Token]
    private var pos = 0
    private var depth = 0
    private var constants: [String: Value] = [:]

    init(_ source: String) { tokens = Self.tokenize(source) }

    private static func tokenize(_ source: String) -> [Token] {
        let c = Array(source)
        var out: [Token] = [], i = 0
        func at(_ i: Int) -> Character? { i < c.count ? c[i] : nil }
        func isWord(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "_" || ch == "`" }
        func isTripleQuote(_ i: Int) -> Bool { at(i) == "\"" && at(i + 1) == "\"" && at(i + 2) == "\"" }
        while i < c.count {
            if c[i].isWhitespace {
                i += 1
            } else if c[i] == "/", at(i + 1) == "/" {
                while i < c.count, !c[i].isNewline { i += 1 }
            } else if c[i] == "/", at(i + 1) == "*" {
                var level = 1
                i += 2
                while i < c.count, level > 0 {
                    if c[i] == "/", at(i + 1) == "*" { level += 1; i += 2 }
                    else if c[i] == "*", at(i + 1) == "/" { level -= 1; i += 2 }
                    else { i += 1 }
                }
            } else if isTripleQuote(i) {
                i += 3
                while i < c.count, !isTripleQuote(i) { i += 1 }
                i += 3
                out.append(.calculated)
            } else if c[i] == "\"" {
                var text = "", calculated = false
                i += 1
                while i < c.count, c[i] != "\"", !c[i].isNewline {
                    if c[i] == "\\" {
                        if at(i + 1) == "(" { calculated = true }
                        i += 1
                    }
                    if i < c.count { text.append(c[i]); i += 1 }
                }
                i += 1
                out.append(calculated ? .calculated : .text(text))
            } else if isWord(c[i]) || c[i] == "#" || c[i] == "@" {
                let start = i
                i += 1
                while i < c.count, isWord(c[i]) { i += 1 }
                out.append(.word(String(c[start..<i].filter { $0 != "`" })))
            } else {
                out.append(.symbol(c[i]))
                i += 1
            }
        }
        return out
    }

    private func peek(_ n: Int = 0) -> Token? { pos + n < tokens.count ? tokens[pos + n] : nil }

    private func isEnd(_ token: Token?) -> Bool {
        guard let token else { return true }
        if case .symbol(let s) = token { return s == "," || s == ")" || s == "]" || s == "}" }
        return false
    }

    private mutating func take(_ s: Character) -> Bool {
        guard peek() == .symbol(s) else { return false }
        pos += 1
        return true
    }

    /// Looks through the top level for constants and the package itself. Code inside braces is skipped.
    mutating func package() throws -> Arguments? {
        var found: Arguments?
        while let token = peek() {
            guard token == .word("let") || token == .word("var"), case .word(let name)? = peek(1) else {
                if token == .symbol("{") { skipBlock() } else { pos += 1 }
                continue
            }
            pos += 2
            if take(":") { // Skip a type such as [Target.Dependency].
                while let t = peek(), t != .symbol("="), t != .symbol("{") { pos += 1 }
            }
            guard take("=") else { continue }
            let value = try expression()
            if case .call("Package", let arguments) = value { found = arguments } else { constants[name] = value }
        }
        return found
    }

    /// Lists that code changes after the package is declared, such as `package.dependencies += [...]`.
    func laterChanges() -> [String] {
        let changers: Set<String> = ["append", "insert", "remove", "removeAll", "removeFirst", "removeLast"]
        var found: Set<String> = []
        for i in tokens.indices.dropLast(4) {
            guard case .word = tokens[i], tokens[i + 1] == .symbol("."), case .word(let list) = tokens[i + 2],
                  ["dependencies", "targets", "products"].contains(list) else { continue }
            switch (tokens[i + 3], tokens[i + 4]) {
            case (.symbol("+"), .symbol("=")), (.symbol("-"), .symbol("=")): found.insert(list)
            case (.symbol("="), let next) where next != .symbol("="): found.insert(list)
            case (.symbol("."), .word(let method)) where changers.contains(method): found.insert(list)
            default: break
            }
        }
        return found.sorted().map { "changes to \($0)" }
    }

    /// Every `.package(url: ...)` in the file, even inside code.
    mutating func otherPackages() throws -> [Value] {
        defer { pos = 0 }
        var found: [Value] = []
        for i in tokens.indices.dropLast(4) where tokens[i] == .symbol(".") && tokens[i + 1] == .word("package")
            && tokens[i + 2] == .symbol("(") && [.word("url"), .word("name")].contains(tokens[i + 3]) {
            pos = i
            let value = try term()
            if case .call("package", let a) = value, a["url"] != nil { found.append(value) }
        }
        return found
    }

    private mutating func skipBlock() {
        var level = 0
        while let t = peek() {
            pos += 1
            if t == .symbol("{") { level += 1 }
            if t == .symbol("}") { level -= 1; if level == 0 { return } }
        }
    }

    private mutating func expression() throws -> Value {
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw ImportError("Package.swift is nested too deeply") }
        var value = try term()
        while case .symbol(let s)? = peek() {
            if s == "+" {
                pos += 1
                value = Self.join(value, try term())
            } else if s == ".", peek(1) == .symbol(".") { // A version range.
                let isClosed = peek(2) == .symbol(".")
                pos += 3
                if let from = value.string, let to = try term().string { value = .range(from, to, isClosed) } else { value = .unknown }
            } else if s == "?" { // condition ? a : b
                pos += 1
                if !isEnd(peek()) { _ = try expression() }
                if take(":") { _ = try expression() }
                value = .unknown
            } else if Self.operators.contains(s) {
                while case .symbol(let next)? = peek(), Self.operators.contains(next) { pos += 1 }
                if !isEnd(peek()) { _ = try term() }
                value = .unknown
            } else { break }
        }
        return value
    }

    private static func join(_ left: Value, _ right: Value) -> Value {
        switch (left, right) {
        case (.list(let a), .list(let b)): return .list(a + b)
        case (.text(let a), .text(let b)): return .text(a + b)
        // Keep the part that was understood, and note that something is missing.
        case (.list(let a), _): return .list(a + [.unknown])
        case (_, .list(let b)): return .list([.unknown] + b)
        default: return .unknown
        }
    }

    private mutating func term() throws -> Value {
        var value: Value
        switch peek() {
        case .text(let s)?:
            pos += 1
            value = .text(s)
        case .symbol("[")?:
            value = try listLiteral()
        case .symbol("(")?:
            value = try arguments().unnamed.first ?? .unknown
        case .symbol(".")?:
            guard case .word(let name)? = peek(1) else { pos += 1; return .unknown }
            pos += 2
            value = .member(name)
        case .word(let name)?:
            pos += 1
            value = constants[name] ?? .member(name)
        default:
            if !isEnd(peek()) { pos += 1 }
            return .unknown
        }
        while true {
            if peek() == .symbol("(") {
                let inside = try arguments()
                if case .member(let name) = value { value = .call(name, inside) } else { value = .unknown }
            } else if peek() == .symbol("."), case .word(let name)? = peek(1) {
                pos += 2
                // Target.target is just a longer way to write .target. After any other value, it's code.
                if case .member = value { value = .member(name) } else { value = .unknown }
            } else if peek() == .symbol("{") {
                skipBlock()
                value = .unknown
            } else { return value }
        }
    }

    private mutating func listLiteral() throws -> Value {
        pos += 1
        var items: [Value] = []
        while let t = peek(), t != .symbol("]") {
            let before = pos
            items.append(try expression())
            if take(":") { _ = try expression() } // A dictionary.
            _ = take(",")
            if pos == before { pos += 1 }
        }
        _ = take("]")
        return .list(items)
    }

    private mutating func arguments() throws -> Arguments {
        pos += 1
        var result = Arguments()
        while let t = peek(), t != .symbol(")") {
            let before = pos
            var label: String?
            if case .word(let name) = t, peek(1) == .symbol(":") { label = name; pos += 2 }
            result.all.append(Argument(label: label, value: try expression()))
            _ = take(",")
            if pos == before { pos += 1 }
        }
        _ = take(")")
        return result
    }
}
