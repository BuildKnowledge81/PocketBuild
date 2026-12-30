import XCTest
@testable import ProjectBuilder
@testable import ImporterBase
@testable import ImporterFiles
@testable import ImporterPictures
@testable import ImporterScripts
@testable import ProjectImporter

final class ProgressTests: XCTestCase {
    func testGoesOnAndNeverBack() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pbp-\(UUID().uuidString).swift")
        try Data(repeating: 32, count: 140_000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var plan = BuildPlan(project: "App", target: "App", bundleID: "a.b", minimumOS: "17.0", swiftVersion: "5.0")
        plan.swiftFiles = [file.path]
        let progress = BuildProgress(), start = Date(), seconds = BuildProgress.swift([file.path])
        XCTAssertEqual(progress.fraction, 0)
        progress.begin(plan) { URL(fileURLWithPath: $0) }
        var last = 0.0
        progress.runSwift("App", [file.path], at: start, worked: { true }) {
            progress.compiles()
            // Even at ten times the usual time, iOS sees it going on.
            for time in stride(from: 0.5, to: seconds * 10, by: 0.5) {
                let now = progress.fraction(at: start.addingTimeInterval(time))
                XCTAssertGreaterThan(Int(now * 1_000_000), Int(last * 1_000_000))
                last = now
            }
        }
        XCTAssertLessThan(last, 0.8)
        XCTAssertNotNil(progress.secondsLeft)
        progress.runPackaging {}
        XCTAssertEqual(progress.fraction, 0.99, accuracy: 0.0001)
        progress.finish()
        XCTAssertEqual(progress.fraction, 1)
    }

    /// A build where only the app's own code changed doesn't count the time for its packages.
    func testLearnsFromTheLastBuild() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Big", "Other", "App"] { try Data(repeating: 32, count: 2_000_000).write(to: folder.appendingPathComponent(name + ".swift")) }
        var plan = BuildPlan(project: "App", target: "App", bundleID: "a.b", minimumOS: "17.0", swiftVersion: "5.0")
        plan.swiftFiles = ["App.swift"]
        for name in ["Big", "Other"] {
            var module = PackageModule(name: name, package: name)
            module.swiftFiles = [name + ".swift"]
            plan.packageModules.append(module)
        }
        func begin(_ times: BuildTimes, tools: String = "1", reuses: Bool = true) -> BuildProgress {
            let progress = BuildProgress()
            progress.begin(plan, times: times, tools: tools, reuses: reuses, root: folder.path) { folder.appendingPathComponent($0) }
            return progress
        }
        let first = begin(BuildTimes())
        XCTAssertGreaterThan(try XCTUnwrap(first.secondsLeft), 150)
        for name in ["Big", "Other", "App"] {
            let before = first.fraction
            first.runSwift(name, [], worked: { true }) {
                first.compiles()
                XCTAssertEqual(first.fraction, before, accuracy: 0.01)
            }
        }
        XCTAssertGreaterThan(first.fraction, 0.9)
        var times = first.learned
        XCTAssertEqual(Set(times.parts.keys), ["Swift Big", "Swift Other", "Swift App"])
        for key in times.parts.keys { times.parts[key]?.seconds = 60 }
        let file = BuildTimes.file(for: "App", platform: "iPhone", in: folder)
        times.save(to: file)
        times = BuildTimes(file: file)

        // Nothing changed.
        XCTAssertLessThan(try XCTUnwrap(begin(times).secondsLeft), 5)
        // Another compiler, or a clean build.
        XCTAssertGreaterThan(try XCTUnwrap(begin(times, tools: "2").secondsLeft), 180)
        XCTAssertGreaterThan(try XCTUnwrap(begin(times, reuses: false).secondsLeft), 180)
        // Only the app changed.
        try Data(repeating: 32, count: 2_000_001).write(to: folder.appendingPathComponent("App.swift"))
        let second = begin(times), left = try XCTUnwrap(second.secondsLeft)
        XCTAssertGreaterThan(left, 60)
        XCTAssertLessThan(left, 65)
        // A package has to be compiled after all, so the other one is counted too, and the bar doesn't go back.
        second.runSwift("Big", [], worked: { true }) {
            let before = second.fraction
            second.compiles()
            XCTAssertGreaterThan(second.secondsLeft ?? 0, 170)
            XCTAssertGreaterThanOrEqual(second.fraction, before)
        }
    }
}
