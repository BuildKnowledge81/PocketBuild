import XCTest
import ProjectImporter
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

    func testSwiftProjectsAreExplained() throws {
        try Data("import SwiftUI".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/App.swift"))
        XCTAssertEqual(ProjectBuilder.obstacle(for: try plan())?.contains("Swift compiler"), true)
    }

    func testFrameworkFlags() {
        XCTAssertEqual(ProjectBuilder.frameworks(in: "-framework UIKit -ObjC -framework MapKit -framework"), ["UIKit", "MapKit"])
    }

    /// Needs the engine built for this computer: see Engine/build-local.sh.
    func testBuildsAProjectFromStartToFinish() async throws {
        guard let path = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("BUILD_ENGINE isn't set") }
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: path)), sdk: repo.appendingPathComponent("Engine/MiniSDK"))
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
