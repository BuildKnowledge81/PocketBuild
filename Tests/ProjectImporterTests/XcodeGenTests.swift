import XCTest
@testable import ProjectImporter

final class XcodeGenTests: XCTestCase {
    private func folder(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("XcodeGen-" + UUID().uuidString)
        for (path, text) in files {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func info(_ plan: BuildPlan, in folder: URL) throws -> [String: Any] {
        let file = folder.appendingPathComponent(try XCTUnwrap(plan.infoPlist))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
    }

    func testReadsYaml() throws {
        let value = try YamlParser.parse("""
        # A comment
        ---
        name: My App   # another one
        quoted: 'it''s "here"'
        escaped: "a\\tb\\u00e9"
        base: &base {on: yes, list: [1, two, "three, four"], empty: }
        copy:
          <<: *base
          list:
          - a: 1
            b: 2.50
          -
            c: '3'
        link: https://a.b/c#d
        script: |
          if [ x ]; then
            echo "a: b"
          fi

        folded: >-
          one
          two

          three
        last:
        """)
        XCTAssertEqual(value.map?.keys, ["name", "quoted", "escaped", "base", "copy", "link", "script", "folded", "last"])
        XCTAssertEqual(value["name"], .string("My App"))
        XCTAssertEqual(value["quoted"], .string("it's \"here\""))
        XCTAssertEqual(value["escaped"], .string("a\tbé"))
        XCTAssertEqual(value["base"]?["list"], .array([.int(1), .string("two"), .string("three, four")]))
        XCTAssertEqual(value["copy"]?["on"], .bool(true))
        XCTAssertEqual(value["copy"]?["list"]?.array?.first?["b"]?.text, "2.5")
        XCTAssertEqual(value["copy"]?["list"]?.array?.last?["c"], .string("3"))
        XCTAssertEqual(value["link"], .string("https://a.b/c#d"))
        XCTAssertEqual(value["script"], .string("if [ x ]; then\n  echo \"a: b\"\nfi\n"))
        XCTAssertEqual(value["folded"], .string("one two\nthree"))
        XCTAssertEqual(value["last"], .string(""))
        for broken in ["a: b: c", "a: [1, 2", "a: *none", "a: 'x", "a: 1\n   b: 2"] { XCTAssertThrowsError(try YamlParser.parse(broken), broken) }
        // Each line repeats the one before it many times.
        let bomb = "a0: &a0 [x]\n" + (1..<9).map { n in "a\(n): &a\(n) [" + Array(repeating: "*a\(n - 1)", count: 10).joined(separator: ", ") + "]" }.joined(separator: "\n")
        XCTAssertThrowsError(try YamlParser.parse(bomb))
    }

    func testMakesProjects() throws {
        let folder = try folder([
            "project.yml": """
            name: Demo
            include:
              - shared/settings.yml
            options:
              bundleIdPrefix: com.demo
              deploymentTarget: {iOS: 17.0, tvOS: 17.0}
            settingGroups:
              fast: {OTHER_SWIFT_FLAGS: -DFAST}
            targetTemplates:
              Part:
                platform: iOS
                sources: ["${target_name}"]
                settings:
                  base: {PRODUCT_MODULE_NAME: "${prefix}${target_name}"}
                templateAttributes: {prefix: My}
            targets:
              App:
                type: application
                platform: [iOS, tvOS]
                sources:
                  - path: App
                    excludes: ["**/Old", "*.{md,txt}"]
                  - path: Extra/${platform}
                    optional: true
                info:
                  path: App/Info.plist
                  properties:
                    CFBundleDisplayName: The Demo
                    UILaunchScreen: {}
                    Numbers: [1, 2]
                settings:
                  groups: [fast]
                  base: {MARKETING_VERSION: "2.10"}
                  configs:
                    debug: {ONLY: debug}
                    release: {ONLY: release}
                dependencies:
                  - target: Kit
                    platforms: [iOS]
                  - {target: Widget, platforms: [iOS]}
                  - sdk: MapKit.framework
                  - package: Colors
                    product: ColorsUI
              Kit:
                type: framework
                templates: [Part]
              Widget:
                type: app-extension
                templates: [Part]
                sources:REPLACE: [WidgetCode]
                entitlements:
                  path: Widget.entitlements
                  properties: {com.apple.security.application-groups: [group.demo]}
                info: {path: Widget.plist}
            """,
            "shared/settings.yml": """
            settings: {SWIFT_VERSION: 6.0, FROM: shared}
            packages:
              Colors: {url: https://github.com/a/Colors, from: 1.2.0}
            targetTemplates:
              Part:
                sources: [Common]
            """,
            "App/App.swift": "import SwiftUI", "App/Info.plist": "<plist version=\"1.0\"><dict><key>Old</key><string>x</string></dict></plist>", "App/Deep/Old/Gone.swift": "import Gone",
            "App/en.lproj/Localizable.strings": "\"a\" = \"b\";", "App/notes.md": "", "App/data.json": "{}", "App/Deep/B.swift": "", "App/Kit.xcconfig": "",
            "Extra/tvOS/TV.swift": "", "Kit/Kit.swift": "", "Kit/Kit.h": "", "shared/Common/Shared.swift": "", "WidgetCode/W.swift": "",
        ])
        let project = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first)
        XCTAssertEqual(project.lastPathComponent, "Demo.xcodeproj")
        let plans = try ProjectImporter.plans(for: project, importedFolder: folder)
        XCTAssertEqual(plans.map(\.target), ["App_iOS", "App_tvOS"])
        let phone = plans[0], tv = plans[1]
        XCTAssertEqual(phone.swiftFiles, ["App/App.swift", "App/Deep/B.swift"])
        XCTAssertEqual(tv.swiftFiles, ["App/App.swift", "App/Deep/B.swift", "Extra/tvOS/TV.swift"])
        XCTAssertEqual(phone.resources, ["App/data.json", "App/en.lproj/Localizable.strings"])
        XCTAssertEqual(phone.bundleID, "com.demo.App-iOS")
        XCTAssertEqual([phone.minimumOS, phone.swiftVersion, tv.minimumOS], ["17.0", "6.0", "17.0"])
        XCTAssertEqual(["PRODUCT_NAME", "MARKETING_VERSION", "ONLY", "FROM", "OTHER_SWIFT_FLAGS"].map { phone.settings[$0] ?? "" }, ["App", "2.10", "release", "shared", "-DFAST"])
        XCTAssertEqual(phone.packageProducts, ["ColorsUI"])
        XCTAssertEqual(phone.downloads.map(\.location), ["https://github.com/a/Colors"])
        XCTAssertTrue(phone.linkerArguments.contains("MapKit"))
        XCTAssertEqual(phone.frameworks.map(\.moduleName), ["MyKit"])
        XCTAssertEqual(phone.frameworks.first?.swiftFiles, ["Kit/Kit.swift", "shared/Common/Shared.swift"])
        XCTAssertEqual(phone.frameworks.first?.publicHeaders, ["Kit/Kit.h"])
        XCTAssertEqual(phone.extensions.map(\.target), ["Widget"])
        XCTAssertEqual(phone.extensions.first?.swiftFiles, ["WidgetCode/W.swift"])
        XCTAssertEqual([tv.frameworks.count, tv.extensions.count], [0, 0])

        // The project's own files stay as they are.
        let made = try info(phone, in: folder)
        XCTAssertEqual(made["CFBundleDisplayName"] as? String, "The Demo")
        XCTAssertEqual(made["CFBundleIdentifier"] as? String, "$(PRODUCT_BUNDLE_IDENTIFIER)")
        XCTAssertEqual(made["Numbers"] as? [Int], [1, 2])
        XCTAssertNil(made["Old"])
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent("App/Info.plist"), encoding: .utf8).contains("Old"))
        let widget = try XCTUnwrap(phone.extensions.first)
        XCTAssertEqual(try info(widget, in: folder)["CFBundlePackageType"] as? String, "XPC!")
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent(XCTUnwrap(widget.entitlements)), encoding: .utf8).contains("group.demo"))

        // A project that's really there counts more, and a broken description isn't one.
        try Data("name: Demo\ntargets: [".utf8).write(to: folder.appendingPathComponent("project.yml"))
        XCTAssertEqual(ProjectImporter.findProjects(in: folder), [])
    }

    /// Some projects only need another one that has a project.yml.
    func testMakesPartsOfOtherProjects() throws {
        let folder = try folder([
            "App/project.yml": """
            name: Main
            projectReferences:
              Lib: {path: ../Lib/Lib.xcodeproj}
            targets:
              Main:
                type: application
                platform: iOS
                sources: [Code]
                settings: {PRODUCT_BUNDLE_IDENTIFIER: a.b}
                dependencies: [{target: Lib/LibKit}]
            """,
            "App/Code/Main.swift": "import LibKit",
            "App/Main.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved": "{}",
            "Lib/project.yml": "name: Lib\ntargets:\n  LibKit:\n    type: framework\n    platform: iOS\n    sources: Sources\n    preBuildScripts:\n    - {name: Lint, script: swiftlint}\n",
            "Lib/Sources/Lib.swift": "",
        ])
        XCTAssertEqual(ProjectImporter.findProjects(in: folder).map(\.lastPathComponent), ["Main.xcodeproj", "Lib.xcodeproj"])
        let plan = try XCTUnwrap(ProjectImporter.plans(for: ProjectImporter.findProjects(in: folder)[0], importedFolder: folder).first)
        XCTAssertEqual(plan.frameworks.map(\.moduleName), ["LibKit"])
        XCTAssertEqual(plan.frameworks.first?.swiftFiles, ["Lib/Sources/Lib.swift"])
        XCTAssertTrue(plan.issues.contains { $0.title == "Build scripts" && $0.detail.contains("Lint") })
        XCTAssertFalse(plan.issues.contains { $0.level == .blocked }, "\(plan.issues)")
    }

    /// The code of a package's only target can be in Sources itself.
    func testFindsCodeWithoutItsOwnFolder() throws {
        let folder = try folder([
            "project.yml": "name: A\npackages: {One: {path: One}}\ntargets:\n  A:\n    type: application\n    platform: iOS\n    sources: Code\n    settings: {PRODUCT_BUNDLE_IDENTIFIER: a.b}\n    dependencies: [{package: One}]\n",
            "Code/A.swift": "import One",
            "One/Package.swift": "// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: \"One\", products: [.library(name: \"One\", targets: [\"One\"])], targets: [.target(name: \"One\"), .testTarget(name: \"OneTests\", dependencies: [\"One\"])])",
            "One/Sources/Folder/One.swift": "", "One/Tests/T.swift": "", "One/Sources/Folder/en.lproj/Localizable.strings": "\"a\" = \"b\";", "One/Sources/Screen.xib": "", "One/Sources/notes.json": "",
        ])
        let plan = try XCTUnwrap(ProjectImporter.plans(for: ProjectImporter.findProjects(in: folder)[0], importedFolder: folder).first)
        XCTAssertEqual(plan.packageModules.map(\.name), ["One"])
        XCTAssertEqual(plan.packageModules.first?.swiftFiles, ["One/Sources/Folder/One.swift"])
        // Translations and screens don't have to be listed, but other files do. Older packages had to list everything.
        XCTAssertEqual(plan.packageModules.first?.resources, ["One/Sources/Folder/en.lproj/Localizable.strings", "One/Sources/Screen.xib"])
        let manifest = folder.appendingPathComponent("One/Package.swift")
        try Data(String(contentsOf: manifest, encoding: .utf8).replacingOccurrences(of: "5.9", with: "5.2").utf8).write(to: manifest)
        XCTAssertEqual(try ProjectImporter.plans(for: ProjectImporter.findProjects(in: folder)[0], importedFolder: folder).first?.packageModules.first?.resources, [])
    }
}
