import XCTest
@testable import ProjectBuilder

final class StepsTests: XCTestCase {
    func testFollowsALog() {
        var steps = BuildSteps()
        func after(_ line: String) -> BuildSteps.Step { steps.add(line); return steps.current }
        XCTAssertEqual(after("Loading the compiler\n"), .read)
        XCTAssertEqual(after("Macro Case (1 of 2)\n"), .packages)
        XCTAssertEqual(after("Package Catcher (1 of 3)\n"), .packages)
        XCTAssertEqual(after("  Took 1.2 seconds\n"), .packages)
        XCTAssertEqual(steps.text, "Package Catcher (1 of 3)")
        XCTAssertEqual(after("Compiling 8 Swift files\n"), .app)
        XCTAssertEqual(after("Linking\n"), .app)
        XCTAssertEqual(after("Extension Widget (1 of 1)\n"), .app)
        XCTAssertEqual(after("Package Other (1 of 1)\n"), .app)
        XCTAssertEqual(after("Packaging\n"), .ipa)
    }

    func testTimeLeft() {
        XCTAssertNil(BuildSteps.timeLeft(after: 1, fraction: 0.5))
        XCTAssertNil(BuildSteps.timeLeft(after: 10, fraction: 0.01))
        XCTAssertNil(BuildSteps.timeLeft(after: 10, fraction: 1))
        XCTAssertEqual(BuildSteps.timeLeft(after: 30, fraction: 0.9), "A few seconds left")
        XCTAssertEqual(BuildSteps.timeLeft(after: 30, fraction: 0.5), "About 1 minute left")
        XCTAssertEqual(BuildSteps.timeLeft(after: 60, fraction: 0.25), "About 3 minutes left")
    }

    func testFindsTheProblem() {
        func problem(_ log: String) -> String { BuildProblem(log: log).map { "\($0.place ?? "-")|\($0.message)" } ?? "none" }
        XCTAssertEqual(problem("Compiling\nApp/Views/Home View.swift:42:8: warning: old\nApp/Views/Home View.swift:43:8: error: no such module 'WebKit'\nA.swift:1:1: error: other\n"),
                       "Home View.swift, line 43|no such module 'WebKit'")
        XCTAssertEqual(problem("Linking\nld64.lld: error: undefined symbol: _x\n"), "-|undefined symbol: _x")
        XCTAssertEqual(problem("error: something\n"), "-|something")
        XCTAssertEqual(problem("Loading the compiler\n  Memory: 1 MB\nThere's no SDK\n"), "-|There's no SDK")
        XCTAssertEqual(problem(""), "none")
    }
}
