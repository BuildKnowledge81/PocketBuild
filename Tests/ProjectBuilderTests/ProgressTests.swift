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
        progress.run(seconds, at: start) {
            // Even at ten times the usual time, iOS sees it going on.
            for time in stride(from: 0.5, to: seconds * 10, by: 0.5) {
                let now = progress.fraction(at: start.addingTimeInterval(time))
                XCTAssertGreaterThan(Int(now * 1_000_000), Int(last * 1_000_000))
                last = now
            }
        }
        XCTAssertLessThan(last, 0.8)
        progress.run(BuildProgress.finishing) {}
        XCTAssertEqual(progress.fraction, 0.99, accuracy: 0.0001)
        progress.finish()
        XCTAssertEqual(progress.fraction, 1)
    }
}
