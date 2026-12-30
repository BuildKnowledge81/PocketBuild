import XCTest
@testable import ProjectBuilder

final class HistoryTests: XCTestCase {
    func testQueue() throws {
        var list = BuildList()
        func names() -> [String] { list.apps.map { "\($0.target)\($0.platform == .appleTV ? " TV" : "") \($0.state)" } }
        list.add("P", "A", .iPhone)
        list.add("P", "A", .appleTV)
        list.add("Q", "B", .iPhone)
        list.add("P", "A", .iPhone)
        XCTAssertEqual(names(), ["A waiting", "A TV waiting", "B waiting"])
        list.moveWaiting(from: [0], to: 3)
        XCTAssertEqual(names(), ["A TV waiting", "B waiting", "A waiting"])
        list.moveWaiting(from: [2], to: 0)
        XCTAssertEqual(names(), ["A waiting", "A TV waiting", "B waiting"])
        let first = try XCTUnwrap(list.begin())
        XCTAssertNil(list.begin(), "Only one is built at a time")
        // What's being built stays, and others can only go behind it.
        list.add("P", "A", .iPhone, isNext: true)
        list.add("Q", "B", .iPhone, isNext: true)
        list.remove([first.id])
        list.remove(projects: ["P"])
        XCTAssertEqual(names(), ["A working", "B waiting"])
        XCTAssertEqual(list.state(of: "P", "A", .iPhone), .working)
        list.add("P", "A", .appleTV)
        list.moveWaiting(from: [1], to: 0)
        XCTAssertEqual(names(), ["A working", "A TV waiting", "B waiting"])
        let record = UUID()
        list.finish(first.id, record: record, problem: nil)
        XCTAssertEqual([list.open, list.finished.count], [2, 1])
        XCTAssertEqual(list.finished.first?.record, record)
        XCTAssertNil(list.state(of: "P", "A", .iPhone))
        // It can be built again after that.
        list.add("P", "A", .iPhone)
        let second = try XCTUnwrap(list.begin())
        list.putBack(second.id)
        XCTAssertEqual(list.begin(), { var app = second; app = list.apps.first { $0.id == second.id }!; return app }())
        // Closing PocketBuild ends the build, and the others keep waiting.
        list = BuildList(saved: try JSONEncoder().encode(list))
        XCTAssertEqual(names(), ["A TV failed", "B waiting", "A waiting"])
        list.retry(second.id)
        XCTAssertEqual(names(), ["B waiting", "A waiting", "A TV waiting"])
        list.removeFinished()
        list.cancelled(list.apps[0].id)
        XCTAssertEqual(names(), ["A waiting", "A TV waiting"])
        XCTAssertEqual(BuildList(saved: nil), BuildList())
        XCTAssertEqual(BuildList(saved: Data("x".utf8)), BuildList())
    }

    func testKeepsTheNewest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbh-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ipa = folder.appendingPathComponent("My App.ipa"), history = BuildHistory(folder: folder.appendingPathComponent("Builds/App"))
        try Data("app".utf8).write(to: ipa)
        XCTAssertEqual(history.records, [])
        func add(_ day: Int, works: Bool = true) throws -> BuildRecord {
            try history.add(date: Date(timeIntervalSince1970: Double(day) * 86_400), seconds: 2, version: "1.\(day) (0e80163)", log: "log \(day)", ipa: works ? ipa : nil)
        }
        let first = try add(1)
        XCTAssertEqual(history.ipa(of: first)?.lastPathComponent, "My App 1.1.ipa")
        // One that was pinned before 0.21.1.
        let details = history.logFile(of: first).deletingLastPathComponent().appendingPathComponent("build.json")
        try Data(String(contentsOf: details, encoding: .utf8).replacingOccurrences(of: "\"isPinned\":false", with: "\"isPinned\":true").utf8).write(to: details)
        for day in 2...5 { _ = try add(day) }
        _ = try add(6, works: false)
        var records = history.records
        XCTAssertEqual(records.map(\.version), (1...6).reversed().map { "1.\($0) (0e80163)" })
        // Failed builds don't count, and pinned ones are extra.
        XCTAssertEqual(records.map { history.ipa(of: $0) != nil }, [false, true, true, true, false, true])
        XCTAssertEqual(records.map(\.worked), [false, true, true, true, true, true])
        XCTAssertEqual(history.size, 12)
        XCTAssertEqual(history.log(of: records[4]), "log 2")
        // One without an app in it has no details.
        XCTAssertNil(history.app(of: records[1]))
        // Deleting an IPA keeps its log.
        let other = BuildHistory(folder: folder.appendingPathComponent("Builds/Other")), old = try other.add(date: Date(), seconds: 2, version: "1.0", log: "old", ipa: ipa)
        try other.deleteIPA(of: old)
        XCTAssertNil(other.ipa(of: old))
        XCTAssertEqual(other.records.map(\.ipa), [nil])
        XCTAssertEqual(other.log(of: other.records[0]), "old")
        // The IPA is a copy.
        try FileManager.default.removeItem(at: ipa)
        XCTAssertEqual(try history.ipa(of: records[1]).map { try Data(contentsOf: $0) }, Data("app".utf8))
        // One that can't be saved leaves nothing behind.
        XCTAssertThrowsError(try add(7))
        XCTAssertEqual(history.records.count, 6)
        for day in 8...40 { _ = try add(day, works: false) }
        records = history.records
        XCTAssertEqual(records.count, BuildHistory.logLimit + 1)
        XCTAssertEqual(records.last?.version, "1.1 (0e80163)")
        try history.delete(records[30])
        XCTAssertEqual(history.records.count, BuildHistory.logLimit)
    }
}

final class BuildSpeedTests: XCTestCase {
    func testCores() {
        let large: UInt64 = 8 << 30, small: UInt64 = 4 << 30
        XCTAssertEqual(BuildSpeed.allCases.map { $0.cores(memory: large, all: 6) }, [4, 1, 6])
        XCTAssertEqual(BuildSpeed.allCases.map { $0.cores(memory: small, all: 6) }, [1, 1, 6])
        XCTAssertEqual(BuildSpeed.fast.cores(memory: large, all: 10), 6)
    }

    /// A clean build doesn't use what's saved, and only deletes what belongs to the project.
    func testCleanBuild() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("a.o"), place = folder.appendingPathComponent("Built")
        try Data("a".utf8).write(to: file)
        var cache = BuildCache(folder: place, tools: "")
        for name in ["One", "Two"] { cache.save(name, outputs: [file.path], messages: name, label: .init(name: "Kit", project: name, platform: "iPhone")) }
        cache.isClean = true
        XCTAssertNil(cache.restore("Two", to: [file.path]))
        BuildCache.delete(project: "One", in: place)
        XCTAssertEqual(BuildCache.parts(in: place).map(\.project), ["Two"])
        cache.isClean = false
        XCTAssertEqual(cache.restore("Two", to: [file.path]), "Two")
    }
}
