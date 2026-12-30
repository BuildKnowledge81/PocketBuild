import XCTest
@testable import ImporterBase
@testable import ImporterFiles
@testable import ImporterPictures
@testable import ImporterScripts
@testable import ProjectImporter

final class PackageCodeTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("code-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A package can move to a new name, and the old one then only passes on what's in the new one.
    func testRenamedPackage() throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent("\(PackageDownloader.folderName)/\(path)")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try write("a-old/Package.swift", """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "a-old", products: [.library(name: "Report", targets: ["_Report"])], dependencies: [.package(url: "https://github.com/x/b-new", from: "2.1.0")],
            targets: [.target(name: "_Report", dependencies: [.product(name: "Report", package: "b-new")])])
        """)
        try write("a-old/Sources/_Report/a.swift", "@_exported import Report")
        let before = PackageResolver(products: ["Report"], importedFolder: folder)
        XCTAssertEqual(before.missing, ["Report"])
        XCTAssertEqual(before.downloads.map(\.identity), ["b-new"])
        try write("b-new/Package.swift", """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "b-new", products: [.library(name: "Report", targets: ["Report"])], targets: [.target(name: "Report")])
        """)
        try write("b-new/Sources/Report/a.swift", "public let a = 1")
        let after = PackageResolver(products: ["Report"], importedFolder: folder)
        XCTAssertEqual(after.missing + after.problems, [])
        XCTAssertEqual(after.modules.map(\.name), ["Report", "_Report"])
        XCTAssertEqual(after.modules.last?.dependencies, ["Report"])
    }

    func testMacrosChooseVersions() throws {
        XCTAssertTrue(PackageMacros.isTooOld("swift-debug-snapshots", "0.1.1"))
        for (name, version) in [("swift-debug-snapshots", "0.5.1"), ("swift-debug-snapshots", "0.6.0"), ("swift-debug-snapshots", ""), ("swift-case-paths", "1.7.3"), ("other", "0.1.0")] {
            XCTAssertFalse(PackageMacros.isTooOld(name, version), name)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), lists = folder.appendingPathComponent("A.xcodeproj/project.xcworkspace/xcshareddata/swiftpm")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: true)
        func pins(_ version: String) throws -> Set<String> {
            let list = [("PointFreeCo/swift-debug-snapshots.git", version), ("pointfreeco/swift-navigation", "2.8.0"), ("apple/swift-collections", "1.5.1")]
                .map { "{\"location\":\"https://github.com/\($0)\",\"state\":{\"revision\":\"ab\",\"version\":\"\($1)\"}}" }.joined(separator: ",")
            try Data("{\"pins\":[\(list)]}".utf8).write(to: lists.appendingPathComponent("Package.resolved"))
            return Set(PackageDownloader(importedFolder: folder, log: { _ in }).pins.keys)
        }
        XCTAssertEqual(try pins("0.1.1"), ["swift-collections"])
        XCTAssertEqual(try pins("0.5.4").count, 3)
    }

    func write(_ path: String, _ text: String = "x") throws {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// Package.swift files that work out their contents with code, in the ways that well-known packages do.
    func testRunsPackageCode() throws {
        try write("Pkg/here.txt", "yes")
        try write("secret.txt", "no")
        let m = try PackageManifest(source: #"""
        // swift-tools-version: 6.0
        import Foundation
        import PackageDescription
        #if canImport(Darwin) && !os(Linux)
        let extra = true
        #elseif swift(>=5)
        let extra = false
        #endif
        let isLocal = ProcessInfo.processInfo.environment["LOCAL"] != nil, prefix = "K"
        func flag(_ name: String) -> Bool { getenv(name).map { String(cString: $0) == "1" } ?? false }
        let kinds: KeyValuePairs<String, String> = ["Swift 5": "iOS 12", "Swift 6": "iOS 18"]
        let shared: [SwiftSetting] = kinds.map { name, value in .enableExperimentalFeature("Macro=\(name): \(value)") }
        struct Part {
            enum Kind { case shown, hidden, test }
            var kind: Kind
            var name: String
            var needs: [Target.Dependency] = []
            var folder: String?
            static func part(kind: Kind, name: String, needs: [Target.Dependency] = [], folder: String? = nil) -> Part {
                Part(kind: kind, name: name, needs: needs, folder: folder ?? name)
            }
            func target() -> Target {
                switch kind {
                case .shown, .hidden: return .target(name: name, dependencies: needs, path: kind.path(for: folder!), swiftSettings: shared)
                case .test: return .testTarget(name: name, dependencies: needs)
                }
            }
        }
        extension Part.Kind { func path(for name: String) -> String { self == .hidden ? "Hidden/\(name)" : "Sources/\(name)" } }
        extension String { static let core = "Core"; enum Prefixed { static let core = "KCore" } }
        extension Target.Dependency { static let core = byName(name: .core) }
        extension Target {
            static let core = target(name: .core, dependencies: [.byName(name: .Prefixed.core)])
            static func target(name: String, dependencies: [Target.Dependency]) -> Target {
                .target(name: name, dependencies: dependencies, resources: [.copy("P.xcprivacy")])
            }
            static func more() -> [Target] { if extra { [.target(name: "More")] } else { [] } }
        }
        extension Array where Element == Target.Dependency { func adding(_ other: Element, if test: Bool) -> [Element] { test ? self + [other] : self } }
        let parts: [Part] = [
            .part(kind: .hidden, name: "Util", folder: "U"),
            .part(kind: .shown, name: "Kit", needs: ["Util", .core].adding(.product(name: "Log", package: "log"), if: !isLocal)),
            .part(kind: .test, name: "KitTests", needs: ["Kit"]),
        ]
        var products: [Product] = parts.compactMap { p in
            guard p.kind == .shown else { return nil }
            return .library(name: p.name, targets: [p.name])
        }
        products.append(.library(name: "All", targets: parts.filter { $0.kind != .test }.map(\.name)))
        let package = Package(name: prefix + "it", products: products,
                              traits: ["Web", .trait(name: "Extra", enabledTraits: ["Web"]), .default(enabledTraits: ["Extra"])],
                              targets: ([parts.map { $0.target() }, [.core], Target.more()] as [[Target]]).flatMap { $0 })
        package.dependencies += [.package(url: "https://example.com/log", from: "1.0.0")]
        if FileManager.default.fileExists(atPath: Context.packageDirectory + "/here.txt") { package.targets.append(.binaryTarget(name: "Bin", url: "https://x.com/\(prefix).zip", checksum: "00")) }
        if FileManager.default.fileExists(atPath: "../secret.txt") || flag("X") { fatalError() }
        for target in package.targets where target.type != .binary {
            var settings = target.swiftSettings ?? []
            settings.append(.enableUpcomingFeature("ExistentialAny"))
            target.swiftSettings = settings
        }
        package.targets.first { $0.name == "More" }?.dependencies.append(.target(name: "Kit", condition: .when(traits: ["Web"])))
        package.targets.first { $0.name == "More" }?.dependencies.append(.target(name: "Util", condition: .when(traits: ["Off"])))
        """#, folder: folder.appendingPathComponent("Pkg"))
        XCTAssertEqual(m.problems, [])
        XCTAssertEqual(m.notUnderstood, [])
        XCTAssertEqual(m.name, "Kit")
        XCTAssertEqual(m.products, ["Kit": ["Kit"], "All": ["Util", "Kit"]])
        XCTAssertEqual(m.packages.map(\.location), ["https://example.com/log"])
        XCTAssertEqual(m.targets.map(\.name), ["Util", "Kit", "KitTests", "Core", "More", "Bin"])
        XCTAssertEqual(m.targets.map(\.path), ["Hidden/U", "Sources/Kit", nil, nil, nil, nil])
        XCTAssertEqual(m.targets.map { $0.dependencies.map(\.name) }, [[], ["Util", "Core", "Log"], ["Kit"], ["KCore"], ["Kit"], []])
        guard m.targets.count == 6 else { return }
        XCTAssertEqual(m.targets[0].options.experimentalFeatures, ["Macro=Swift 5: iOS 12", "Macro=Swift 6: iOS 18"])
        XCTAssertEqual(m.targets.map(\.options.upcomingFeatures.count), [1, 1, 1, 1, 1, 0])
        XCTAssertEqual(m.targets[1].options.swiftDefines, ["Extra", "Web"])
        XCTAssertEqual(m.targets[3].copies, ["P.xcprivacy"])
        XCTAssertEqual(m.targets[5].url, "https://x.com/K.zip")
    }

    /// Code from the internet mustn't crash or freeze PocketBuild.
    func testSurvivesBadPackageCode() {
        for code in ["func f() -> Int { f() }\nlet package = Package(name: \"\\(f())\")", "while true {}", "var a = [1]\nwhile true { a = [a] }", "func f(_ x: Int) -> Int { [1].map { f($0) }.count }\nlet a = f(1)", "let a: " + String(repeating: "[", count: 9000), "let a = " + String(repeating: "[", count: 9000), "var a = [1]\nwhile true { a += a }", "var a = \"x\"\nwhile true { a += a }",
                     "let a = 1 / 0", "let a = [1][5]", "let a = [1][(-1)...0]", "}}}", "#if", "#else", "#if os(", "let a = \"\\(", "\"\"\"", "#/", "case x",
                     "struct A { var a: A = A() }\nlet b = A()", "let a: [[[", "{ $0 }", "let x = 0x", "a.b.c = 1", "switch 1 {", "let a: A<B<C>> = 1", "typealias A = B\ntypealias B = A\nlet a: A = .x",
                     "let a = 9223372036854775807 + 1", "let a = (0..<99999999999).map { $0 }", "let a = [1].reduce(0)", "extension X { static let a = b; static let b = a }\nlet c = X.a",
                     "let a = \"abc\".prefix(-1)", "let a = [1, 2].sorted { $0 }", "let a = " + String(repeating: "!", count: 5000), String(repeating: "{", count: 5000)] {
            _ = try? PackageManifest(source: code)
            _ = try? PackageManifest(source: code + "\nlet package = Package(name: \"A\")")
        }
    }

    func testPackagesOfSystemLibrariesAndLinks() throws {
        try write("App/DB/Package.swift", #"""
        let package = Package(name: "DB", products: [.library(name: "DB", targets: ["DB"])], targets: [.target(name: "DB", dependencies: ["CSQL"]), .systemLibrary(name: "CSQL")])
        """#)
        try write("App/DB/Sources/CSQL/module.modulemap", "module CSQL [system] {\n  header \"shim.h\"\n  link \"sqlite3\"\n  link framework \"Security\"\n}")
        try write("App/DB/Other/Real.swift")
        try write("App/DB/Sources/DB/.keep")
        let links = folder.appendingPathComponent("App/DB/Sources/DB")
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("A.swift").path, withDestinationPath: "../../Other/Real.swift")
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("Loop").path, withDestinationPath: "../..")
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("Out.swift").path, withDestinationPath: "/etc/hostname")
        let r = PackageResolver(products: ["DB"], importedFolder: folder)
        XCTAssertEqual(r.problems, [])
        XCTAssertEqual(r.modules.map(\.name), ["CSQL", "DB"])
        guard r.modules.count == 2 else { return }
        XCTAssertEqual(r.modules[0].headers, "App/DB/Sources/CSQL")
        XCTAssertEqual(r.modules[0].options.libraries, ["sqlite3"])
        XCTAssertEqual(r.modules[0].options.frameworks, ["Security"])
        XCTAssertEqual(r.modules[1].swiftFiles, ["App/DB/Sources/DB/A.swift"])
    }

    /// The app, or another package, can ask for optional features of a package.
    func testPackagesAskForFeatures() throws {
        try write("App/Nav/Package.swift", #"""
        let package = Package(name: "Nav", products: [.library(name: "Nav", targets: ["Nav"])], traits: ["Paths", "Dump", .default(enabledTraits: ["Dump"])],
            dependencies: [.package(path: "../Tables", traits: [.trait(name: "Paths", condition: .when(traits: ["Paths"])), .trait(name: "Dump", condition: .when(traits: ["Off"]))])],
            targets: [.target(name: "Nav", dependencies: [.product(name: "Tables", package: "Tables", condition: .when(traits: ["Paths"]))])])
        """#)
        try write("App/Tables/Package.swift", #"""
        let package = Package(name: "Tables", products: [.library(name: "Tables", targets: ["Tables"])], traits: ["Paths", "Dump", .default(enabledTraits: ["Dump"])], targets: [.target(name: "Tables")])
        """#)
        try write("App/Nav/Sources/Nav/A.swift")
        try write("App/Tables/Sources/Tables/A.swift")
        func defines(_ traits: [String: [String]]) -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: PackageResolver(products: ["Nav"], traits: traits, importedFolder: folder).modules.map { ($0.name, $0.options.swiftDefines) })
        }
        XCTAssertEqual(defines([:]), ["Nav": ["Dump"]])
        XCTAssertEqual(defines(["nav": []]), ["Nav": []])
        XCTAssertEqual(defines(["nav": ["Paths"]]), ["Nav": ["Paths"], "Tables": ["Paths"]])
        XCTAssertEqual(defines(["nav": ["default", "Paths", "Unknown"]]), ["Nav": ["Dump", "Paths"], "Tables": ["Paths"]])
        XCTAssertEqual(defines(["nav": ["Paths"], "tables": ["default"]]), ["Nav": ["Paths"], "Tables": ["Dump", "Paths"]])
    }

    func testMacrosOfPackages() throws {
        try write("App/P/Package.swift", #"""
        let package = Package(name: "P", products: [.library(name: "Known", targets: ["Known"]), .library(name: "Own", targets: ["Own"])], dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax", from: "600.0.0")], targets: [
            .target(name: "Known", dependencies: ["PerceptionMacros"]), .target(name: "Own", dependencies: ["OwnMacros"]),
            .macro(name: "PerceptionMacros", dependencies: [.product(name: "SwiftSyntaxMacros", package: "swift-syntax")]), .macro(name: "OwnMacros")])
        """#)
        for name in ["Known", "Own", "PerceptionMacros", "OwnMacros"] { try write("App/P/Sources/\(name)/A.swift") }
        let known = PackageResolver(products: ["Known"], importedFolder: folder)
        XCTAssertEqual(known.modules.map(\.name), ["Known"])
        XCTAssertEqual(known.modules.first?.dependencies, [])
        XCTAssertEqual(known.problems + known.missing, [])
        XCTAssertEqual(known.downloads, [])
        XCTAssertEqual(known.notes, ["PerceptionMacros is from version 2.0.12 of P"])
        XCTAssertEqual(PackageResolver(products: ["Own"], importedFolder: folder).problems.count, 1)
        // With the tools for it, PocketBuild makes the others itself. Those are the same for all projects, so they're only downloaded once.
        try write("App/P/Package.swift", #"""
        let package = Package(name: "P", products: [.library(name: "Own", targets: ["Own"])], dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax", from: "600.0.0")], targets: [
            .target(name: "Own", dependencies: ["OwnMacros", "Shared"]), .target(name: "Shared"),
            .macro(name: "OwnMacros", dependencies: ["Shared", "Other-Macros", .product(name: "SwiftCompilerPlugin", package: "swift-syntax")]),
            .macro(name: "Other-Macros", dependencies: ["SwiftSyntax"])])
        """#)
        try write("App/P/Sources/Shared/A.swift")
        try write("App/P/Sources/Other-Macros/A.swift")
        MacroKit.folder = folder.appendingPathComponent("Tools")
        defer { MacroKit.folder = nil }
        var own = PackageResolver(products: ["Own"], importedFolder: folder)
        XCTAssertEqual(own.problems, [])
        XCTAssertEqual(own.modules.map(\.name), ["Shared", "Own"])
        XCTAssertEqual(own.modules.last?.dependencies, ["Shared"])
        XCTAssertEqual(own.macros.map(\.name), ["OwnMacros"])
        XCTAssertEqual(own.macros.first?.modules.map(\.name), ["Shared", "Other_Macros", "OwnMacros"])
        XCTAssertEqual(own.downloads, [MacroKit.download])
        XCTAssertEqual(own.missing, ["the tools for macros"])
        try write("Tools/Kit \(MacroKit.version)/version.txt")
        try write("Tools/Kit 0/version.txt")
        MacroKit.removeOldKits()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Tools").path), ["Kit \(MacroKit.version)"])
        own = PackageResolver(products: ["Own"], importedFolder: folder)
        XCTAssertEqual(own.downloads, [])
        XCTAssertEqual(own.missing, [])
        // The code that the build script works out, for files in alphabetical order.
        let files = ["b", "a"].map { folder.appendingPathComponent($0) }
        try write("a", "1234")
        try write("b", "56789")
        XCTAssertTrue(PackageMacros(package: "a", version: "1", code: 0xcbf4_3926).match(files))
    }

    /// The compiler can be newer than the SDK, and then code mustn't use what only a newer SDK has.
    func testVersionChecksFollowTheSDK() throws {
        let old = try XCTUnwrap(SwiftVersion(interface: "// swift-interface-format-version: 1.0\n// swift-compiler-version: Apple Swift version 6.3.1 (swiftlang-6.3.1.1.2 clang-1)\n"))
        XCTAssertEqual(old, SwiftVersion(major: 6, minor: 3))
        XCTAssertNil(SwiftVersion(interface: "nothing"))
        for (source, expected) in [
            ("#if compiler(>=6.4) && A\nlet a = 1\n#endif", "#if compiler(>=9.9) && A\nlet a = 1\n#endif"),
            ("#if compiler(<6.4)", "#if compiler(<9.9)"), ("#elseif swift( >= 6.4.1 )", "#elseif swift( >= 9.9.9 )"), ("#if compiler(>=7)", "#if compiler(>=9)"),
        ] { XCTAssertEqual(BuildPlan.prepared(source, sdkSwift: old), expected) }
        for source in ["#if compiler(>=6.3)", "#if compiler(>=6)", "#if swift(<5.10)", "#if compiler(>=6.3.2)", "let a = mycompiler(>=6.4)"] { XCTAssertNil(BuildPlan.prepared(source, sdkSwift: old), source) }
        XCTAssertNil(BuildPlan.prepared("#if compiler(>=6.4)", sdkSwift: SwiftVersion(major: 6, minor: 4)))
        XCTAssertNil(BuildPlan.prepared("#if compiler(>=6.4)"))
    }

    func testDocumentationIsNotCode() throws {
        try write("App/P/Package.swift", #"let package = Package(name: "P", products: [.library(name: "P", targets: ["P"])], targets: [.target(name: "P")])"#)
        for path in ["A.swift", "Sub.Folder/B.swift", "P.docc/Tutorials/C.swift", "Try.playground/D.swift", "M.xcdatamodeld/M.xcdatamodel/contents"] { try write("App/P/Sources/P/" + path) }
        let module = try XCTUnwrap(PackageResolver(products: ["P"], importedFolder: folder).modules.first)
        XCTAssertEqual(module.swiftFiles, ["App/P/Sources/P/A.swift", "App/P/Sources/P/Sub.Folder/B.swift"])
        XCTAssertEqual(module.resources, ["App/P/Sources/P/M.xcdatamodeld"])
    }

    func testMainLanguageOfPackages() throws {
        func language(_ text: String) throws -> String? { try PackageManifest(source: "// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: \"A\"\(text), targets: [])").mainLanguage }
        XCTAssertEqual(try [language(", defaultLocalization: \"pt-BR\""), language(", defaultLocalization: LanguageTag(\"nl\")"), language("")], ["pt-BR", "nl", nil])
    }

    func testPackageSettings() throws {
        func manifest(_ platforms: String) throws -> PackageManifest {
            try PackageManifest(source: #"""
            let package = Package(name: "A", platforms: [\#(platforms)], targets: [.target(name: "A", swiftSettings: [.defaultIsolation(MainActor.self), .unsafeFlags(["-Xfrontend", "-enable-experimental-feature", "-Xfrontend", "Extern"])]),
                .target(name: "B", swiftSettings: [.defaultIsolation(nil)])])
            """#)
        }
        XCTAssertEqual(try ["", ".macOS(.v13)", ".macOS(.v13), .iOS(.v16)", ".iOS(.v13_4)", #".iOS("17.2")"#, #".iOS("x; y")"#].map { try manifest($0).minimumOS }, [nil, nil, "16.0", "13.4", "17.2", nil])
        let made = try manifest("")
        XCTAssertEqual(made.targets.map(\.options.isOnMainActor), [true, false])
        XCTAssertEqual(made.targets[0].options.experimentalFeatures, ["Extern"])
        XCTAssertEqual(made.notUnderstood, [])
    }

    func testTokenOnlyGoesToGitHub() throws {
        func header(_ url: String, _ token: String? = "secret") -> String? { PackageDownloader.request(URL(string: url)!, token: token).value(forHTTPHeaderField: "Authorization") }
        let kit = try XCTUnwrap(PackageDownloader.Repository("git@github.com:me/Kit.git")), sha = String(repeating: "a", count: 40)
        XCTAssertEqual(kit.privateZip?(sha).absoluteString, "https://api.github.com/repos/me/Kit/zipball/\(sha)")
        XCTAssertEqual(header(kit.privateZip!(sha).absoluteString), "Bearer secret")
        XCTAssertEqual(header(kit.versions.absoluteString), "Basic " + Data("x-access-token:secret".utf8).base64EncodedString())
        for other in ["https://gitlab.com/a/b", "https://github.com.evil.com/a", "http://github.com/a", "https://evil.com/github.com", "https://codeload.github.com/a", "https://github.com:444/a", "https://a@github.com/b"] {
            XCTAssertNil(header(other), other)
        }
        XCTAssertNil(header("https://api.github.com/a", nil))
        XCTAssertNil(PackageDownloader.Repository("https://gitlab.com/x/kit")?.privateZip)
        XCTAssertTrue("\(PackageDownloader.hidden("kit", hasToken: false))".contains("add a key"))
    }

    /// Some packages look for a copy of another package next to them, before they ask for a download.
    func testPackagesThatLookAroundThem() throws {
        try write("App/P/Package.swift", #"""
        let package = Package(name: "P", products: [.library(name: "P", targets: ["P"])], targets: [.target(name: "P")])
        var kitPath = FileManager.default.currentDirectoryPath + "/Kit"
        if !FileManager.default.fileExists(atPath: kitPath) {
            kitPath = FileManager.default.currentDirectoryPath + "/../Kit"
        }

        if !FileManager.default.fileExists(atPath: kitPath), let url = URL(string: #file) {
            let path = url.deletingLastPathComponent().path
            if !path.contains("/checkouts/") {
                kitPath = path + "/../Kit"
            }
        }

        if FileManager.default.fileExists(atPath: kitPath + "/Package.swift") {
            package.dependencies += [
                .package(path: kitPath),
            ]
        } else {
            package.dependencies += [
                .package(url: "https://github.com/a/Kit.git", from: "6.1.3"),
            ]
        }
        """#)
        try write("App/P/Sources/P/A.swift")
        let place = folder.appendingPathComponent("App/P")
        let manifest = try PackageManifest(source: String(contentsOf: place.appendingPathComponent("Package.swift"), encoding: .utf8), folder: place)
        XCTAssertEqual(manifest.problems, [])
        XCTAssertEqual(manifest.notUnderstood, [])
        XCTAssertEqual(manifest.packages.map(\.location), ["https://github.com/a/Kit.git"])
        // Code that can't be followed is no reason to refuse the package.
        try write("App/P/Package.swift", #"let package = Package(name: "P", products: [.library(name: "P", targets: ["P"])], targets: [.target(name: "P")])"# + "\nsomething.odd(package)\n")
        let r = PackageResolver(products: ["P"], importedFolder: folder)
        XCTAssertEqual(r.problems, [])
        XCTAssertEqual(r.uncertain, ["P"])
        XCTAssertEqual(r.modules.map(\.name), ["P"])
    }

    func testPluginsAreMentioned() throws {
        try write("App/P/Package.swift", #"let package = Package(name: "P", products: [.library(name: "P", targets: ["P"])], targets: [.target(name: "P", plugins: [.plugin(name: "Lint", package: "lint"), "Own"]), .plugin(name: "Own", capability: .buildTool())])"#)
        try write("App/P/Sources/P/A.swift")
        let r = PackageResolver(products: ["P"], importedFolder: folder)
        XCTAssertEqual(r.plugins, ["Lint", "Own"])
        XCTAssertEqual(r.problems, [])
    }

    func testFindsRepositoriesInsidePackages() throws {
        try write("P/Package.swift", #"let package = Package(name: "P", targets: [.target(name: "web", path: ".", sources: ["web/src"], publicHeadersPath: "inc"), .testTarget(name: "T", path: "Tests")])"#)
        try write("P/.gitmodules", "[submodule \"web\"]\n\tpath = web\n\turl = https://github.com/a/web\n[submodule \"t\"]\n\tpath = Tests/data\n\turl = https://github.com/a/data\n[submodule \"x\"]\n\tpath = ../x\n\turl = https://github.com/a/x\n")
        XCTAssertEqual(PackageDownloader.missingParts(of: folder.appendingPathComponent("P")).map(\.path), ["web"])
        let sha = String(repeating: "a1", count: 20)
        XCTAssertEqual(PackageDownloader.partVersion(in: Data(#"{"type":"submodule","sha":"\#(sha)","name":"web"}"#.utf8)), sha)
        XCTAssertNil(PackageDownloader.partVersion(in: Data(#"[{"type":"file","sha":"\#(sha)"}]"#.utf8)))
        XCTAssertEqual(PackageDownloader.Repository("https://github.com/a/b.git")?.details(sha, "web")?.absoluteString, "https://api.github.com/repos/a/b/contents/web?ref=\(sha)")
    }
}

final class AppleTVTests: XCTestCase {
    func testReadsWhatIsForAppleTV() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbtv-" + UUID().uuidString).standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Examples/TVCheck"), to: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("A.xcodeproj/xcuserdata"), withIntermediateDirectories: true)
        let projects = ProjectImporter.findProjects(in: folder)
        XCTAssertEqual(projects.map(\.lastPathComponent), ["TVCheck.xcodeproj", "A.xcodeproj"])
        let plans = try ProjectImporter.plans(for: projects[0], importedFolder: folder)
        XCTAssertEqual(plans.map(\.platform), [.appleTV])
        XCTAssertEqual(plans[0].minimumOS, "17.0")
        XCTAssertEqual(plans[0].packageModules.first?.options.swiftDefines, ["FOR_TV"])
        // Outside of Apple TV projects, the same package has the settings for iPhones.
        XCTAssertEqual(try PackageManifest(source: String(contentsOf: folder.appendingPathComponent("Shared/Package.swift"), encoding: .utf8)).targets[0].options.swiftDefines, [])
        // These colors aren't in tvOS.
        func color(_ name: String) throws -> String {
            let catalog = folder.appendingPathComponent("\(name).xcassets"), set = catalog.appendingPathComponent("Mine.colorset")
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
            try Data(#"{"colors":[{"idiom":"universal","color":{"platform":"ios","reference":"\#(name)Color"}}]}"#.utf8).write(to: set.appendingPathComponent("Contents.json"))
            return try AssetCatalog(catalogs: [catalog], icon: nil).swiftSource()
        }
        XCTAssertTrue(try color("systemBackground").contains("UIColor.systemBackground"))
        try Platform.$current.withValue(.appleTV) {
            XCTAssertFalse(try color("systemBackground").contains("UIColor.systemBackground"))
            XCTAssertTrue(try color("label").contains("UIColor.label"))
        }
    }
}
