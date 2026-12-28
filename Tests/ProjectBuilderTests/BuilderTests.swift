import XCTest
@testable import ProjectImporter
@testable import ProjectBuilder

final class BuilderTests: XCTestCase {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbb-" + UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Examples/HelloPhone"), to: folder.appendingPathComponent("Hello"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func plan() throws -> BuildPlan {
        let project = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first)
        return try XCTUnwrap(ProjectImporter.plans(for: project, importedFolder: folder).first)
    }

    var miniSDK: URL { repo.appendingPathComponent("Engine/MiniSDK") }

    func testMissingSDKIsExplained() throws {
        try Data("import SwiftUI".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/App.swift"))
        XCTAssertEqual(ProjectBuilder.obstacle(for: try plan(), sdk: miniSDK)?.contains("needs SwiftUI"), true)
    }

    func testApplesSDKLeavesModulesToTheCompiler() throws {
        let sdk = folder.appendingPathComponent("Apple")
        var plan = try plan()
        plan.imports = ["SQLite3"]
        XCTAssertTrue(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("SQLite3") == true)
        try FileManager.default.createDirectory(at: sdk.appendingPathComponent("usr/include"), withIntermediateDirectories: true)
        XCTAssertFalse(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("SQLite3") == true)
    }

    func testInstallsAnSDK() throws {
        func zip(_ canonicalName: String, _ root: String) throws -> Data {
            var zip = ZipWriter()
            let settings = ["Version": "26.5", "CanonicalName": canonicalName]
            try zip.add(root + "SDKSettings.plist", PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0))
            for path in ["usr/lib/swift/Swift.swiftmodule/arm64-apple-ios.swiftinterface", "usr/share/man/a.1"] {
                try zip.add(root + path, Data("x".utf8))
            }
            return try zip.finish()
        }
        let place = folder.appendingPathComponent("Support/SDK/iPhoneOS.sdk")
        let good = try zip("iphoneos26.5", "iPhoneOS.sdk/")
        let location = try XCTUnwrap(PhoneSDK.location(inZip: good))
        XCTAssertEqual(try PhoneSDK.install(zip: good, location: location, to: place).version, "26.5")
        let module = place.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: module.path), ["arm64-apple-ios.swiftinterface"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.appendingPathComponent("usr/share").path))
        // A wrong one is refused, and the good one stays.
        XCTAssertThrowsError(try PhoneSDK.install(zip: try zip("macosx26.5", "MacOSX.sdk/"), location: "MacOSX.sdk/", to: place))
        XCTAssertEqual(PhoneSDK(folder: place)?.version, "26.5")
        var project = ZipWriter()
        try project.add("App/App.xcodeproj/project.pbxproj", Data("x".utf8))
        XCTAssertNil(try PhoneSDK.location(inZip: project.finish()))
    }

    func testLanguageModes() {
        XCTAssertEqual(["5.0", "5.9", "6.0", "4.2", "4.0", ""].map(ProjectBuilder.languageMode), ["5", "5", "6", "4.2", "4", "5"])
    }

    /// Needs the local engine, a swift-frontend for this computer, and the output of Engine/build-stdlib.sh.
    func testBuildsSwift() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        let sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        let output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> String {
            let text = Text()
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        var log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        if let keep = environment["KEEP_IPA"] {
            try? files.removeItem(atPath: keep)
            try files.copyItem(atPath: output.path, toPath: keep)
        }
        // Checking for a newer iOS needs a function that Xcode normally adds to apps.
        let message = try String(contentsOf: repo.appendingPathComponent("Examples/HelloSwift/HelloSwift/Message.swift"), encoding: .utf8)
            .replacingOccurrences(of: "    var i = 0\n", with: "    var i = 0\n    if #available(iOS 18, *) { buffer[0] = 65 }\n")
        XCTAssertTrue(message.contains("#available"))
        try Data((message + "\n#Preview { Missing() }\n").utf8).write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // Apple's SDK says its version, and only comes with a text description of each module, sometimes just for arm64e.
        let module = sdk.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        let interface = try String(contentsOf: module.appendingPathComponent("arm64-apple-ios.swiftinterface"), encoding: .utf8)
        try files.removeItem(at: module)
        try files.createDirectory(at: module, withIntermediateDirectories: true)
        try Data(interface.replacingOccurrences(of: "-target arm64-", with: "-target arm64e-").utf8)
            .write(to: module.appendingPathComponent("arm64e-apple-ios.swiftinterface"))
        try Data(#"{"CanonicalName":"iphoneos26.5","Version":"26.5","MaximumDeploymentTarget":"26.5.99","SupportedTargets":{}}"#.utf8)
            .write(to: sdk.appendingPathComponent("SDKSettings.json"))
        try PropertyListSerialization.data(fromPropertyList: ["Version": "26.5", "CanonicalName": "iphoneos26.5"], format: .xml, options: 0)
            .write(to: sdk.appendingPathComponent("SDKSettings.plist"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // PhotosPicker is in a module that's only loaded when an app uses both PhotosUI and SwiftUI.
        let frameworks = sdk.appendingPathComponent("System/Library/Frameworks")
        func addModule(_ name: String, _ code: String) throws {
            let folder = frameworks.appendingPathComponent("\(name).framework/Modules/\(name).swiftmodule")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("""
            // swift-interface-format-version: 1.0
            // swift-compiler-version: Swift version 6.4
            // swift-module-flags: -target arm64e-apple-ios17.0 -module-name \(name) -enable-library-evolution -swift-version 5 -O \
            -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import
            import Swift
            \(code)
            """.utf8).write(to: folder.appendingPathComponent("arm64e-apple-ios.swiftinterface"))
        }
        try addModule("Screens", "")
        try addModule("Pictures", "")
        try addModule("_Pictures_Screens", "@_exported import Pictures\n@_alwaysEmitIntoClient public func picker() -> Int { return 5 }")
        let combined = frameworks.appendingPathComponent("Pictures.framework/Modules/Pictures.swiftcrossimport")
        try files.createDirectory(at: combined, withIntermediateDirectories: true)
        try Data("---\nversion: 1\nmodules:\n- name: _Pictures_Screens\n".utf8).write(to: combined.appendingPathComponent("Screens.swiftoverlay"))
        try Data(("import Pictures\nimport Screens\n" + message.replacingOccurrences(of: "= 65 }", with: "= CChar(picker()) }")).utf8)
            .write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // @Entry comes from SwiftUI, but the code behind it is PocketBuild's. This only works with the macro libraries next to the engine.
        try addModule("SwiftUI", """
        public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }
        public struct EnvironmentValues { public subscript<K>(key: K.Type) -> K.Value where K : SwiftUI.EnvironmentKey { get set } }
        @attached(accessor) @attached(peer, names: prefixed(__Key_)) public macro Entry() = #externalMacro(module: "SwiftUIMacros", type: "EntryMacro")
        """)
        try Data(("import SwiftUI\nextension EnvironmentValues { @Entry var size = 5 }\n" + message).utf8)
            .write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        try Data("func broken() -> Int { return \"text\" }".utf8).write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Hello/HelloSwift/Message.swift:1:31: error: cannot convert return expression"), log)
        XCTAssertTrue(log.contains("FAILED: The Swift code didn't compile"), log)
    }

    func testFrameworkFlags() {
        XCTAssertEqual(ProjectBuilder.frameworks(in: "-framework UIKit -ObjC -framework MapKit -framework"), ["UIKit", "MapKit"])
    }

    /// Needs the engine built for this computer: see Engine/build-local.sh.
    func testBuildsAProjectFromStartToFinish() async throws {
        guard let path = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("BUILD_ENGINE isn't set") }
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: path)), sdk: miniSDK,
                                     swiftResources: miniSDK, moduleCache: self.folder)
        let folder = self.folder!, output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
        let source = folder.appendingPathComponent("Hello/HelloPhone/main.c"), good = try Data(contentsOf: source)
        final class Text: @unchecked Sendable { var value = "" }

        func build() async throws -> String {
            let plan = try plan(), text = Text()
            do {
                try await ProjectBuilder.runWithLargeStack {
                    try builder.build(plan, importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
                }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        // Two files that share a header, in different folders.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Hello/HelloPhone/More"), withIntermediateDirectories: true)
        try Data("int more(void);".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/More/more.h"))
        try Data("#include \"more.h\"\nint more(void) { return 1; }".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/More/main.c"))
        try (Data("#include \"more.h\"\n".utf8) + good).write(to: source)
        var log = try await build()
        XCTAssertTrue(log.contains("Done in"), log)
        let out = folder.appendingPathComponent("out")
        try ZipArchive.extract(Data(contentsOf: output), to: out)
        for file in ["HelloPhone", "message.txt", "Info.plist"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("Payload/HelloPhone.app/\(file)").path), file)
        }

        try Data("int main(void) { return missing; }".utf8).write(to: source)
        log = try await build()
        XCTAssertTrue(log.contains("Hello/HelloPhone/main.c:1:25: error"), log)
        XCTAssertTrue(log.contains("FAILED: main.c didn't compile"), log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path)) // An old IPA must not look like a new one.

        try good.write(to: source)
        log = try await build()
        XCTAssertTrue(log.contains("Done in"), log)
    }
}
