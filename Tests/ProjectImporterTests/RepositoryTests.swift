import XCTest
@testable import ImporterBase
@testable import ImporterFiles
@testable import ImporterPictures
@testable import ImporterScripts
@testable import ProjectImporter

final class RepositoryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbr-" + UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ path: String, _ text: String = "") throws {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func testLinks() throws {
        for text in ["https://github.com/name/app", "github.com/name/app/", "name/app", " http://www.github.com/name/app.git\n", "git@github.com:name/app.git",
                     "https://github.com/name/app?tab=readme#top", "https://github.com/name/app/issues/3"] {
            XCTAssertEqual(RepositoryLink(text)?.location, "https://github.com/name/app", text)
            XCTAssertNil(RepositoryLink(text)?.rest, text)
        }
        for text in ["", "app", "https://github.com/name", "https://example.com/name/app", "ftp://github.com/name/app", "https://me:pass@github.com/name/app", "https://github.com/../app"] {
            XCTAssertNil(RepositoryLink(text), text)
        }
        XCTAssertEqual(RepositoryLink("https://gitlab.com/group/team/app/-/tree/main")?.location, "https://gitlab.com/group/team/app")
        let commit = String(repeating: "a", count: 40)
        let branches = ["main", "fix", "fix/one"].map { RepositoryBranches.Branch(name: $0, commit: commit) }
        XCTAssertEqual(RepositoryLink("https://github.com/name/app/tree/fix/one/Sources")?.branch(in: branches), "fix/one")
        XCTAssertEqual(RepositoryLink("https://github.com/name/app/tree/main")?.branch(in: branches), "main")
        XCTAssertNil(RepositoryLink("https://github.com/name/app/tree/gone")?.branch(in: branches))
    }

    func testBranches() {
        let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
        let text = "001e# service=git-upload-pack\n0000015b\(a) HEAD\0multi_ack symref=HEAD:refs/heads/main object-format=sha1\n003d\(b) refs/heads/fix/one\n003d\(a) refs/heads/main\n003d\(b) refs/pull/1/head\n003e\(b) refs/tags/v1\n0000"
        let found = RepositoryBranches(refs: Data(text.utf8))
        XCTAssertEqual(found.main, "main")
        XCTAssertEqual(found.branches, [.init(name: "fix/one", commit: b), .init(name: "main", commit: a)])
        XCTAssertEqual(RepositoryBranches(refs: Data("nothing".utf8)).branches, [])
    }

    func testUpdates() throws {
        let old = folder.appendingPathComponent("App"), new = folder.appendingPathComponent("New/App")
        for name in ["App", "New/App"] {
            try write(name + "/Two/B.xcodeproj/project.pbxproj", "// !$*UTF8*$!\n{ objects = { P = { isa = PBXProject; }; }; rootObject = P; }")
            try write(name + "/A.xcodeproj/project.pbxproj", "// !$*UTF8*$!\n{ objects = { P = { isa = PBXProject; }; }; rootObject = P; }")
            try write(name + "/A.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "one")
        }
        try write("App/PocketBuild Packages/kit/Package.swift")
        try write("App/a.swift", "old")
        try write("New/App/a.swift", "new")
        XCTAssertEqual(RepositoryImporter.editedFiles(in: old), [])
        let source = ProjectSource(location: "https://github.com/name/app", branch: "main", commit: String(repeating: "a", count: 40), date: Date().addingTimeInterval(1))
        try source.write(to: old)
        XCTAssertEqual(ProjectSource.read(from: old)?.commit, source.commit)
        XCTAssertEqual(RepositoryImporter.editedFiles(in: old), [])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: old.appendingPathComponent("a.swift").path)
        XCTAssertEqual(RepositoryImporter.editedFiles(in: old), ["a.swift"])
        XCTAssertEqual(ProjectImporter.findProjects(in: old).map(\.lastPathComponent), ["A.xcodeproj", "B.xcodeproj"])
        try ProjectImporter.choose(old.appendingPathComponent("Two/B.xcodeproj"), in: old)

        try RepositoryImporter.replace(old, with: new)
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("a.swift"), encoding: .utf8), "new")
        XCTAssertEqual(ProjectImporter.findProjects(in: old).map(\.lastPathComponent), ["B.xcodeproj", "A.xcodeproj"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.appendingPathComponent("PocketBuild Packages/kit/Package.swift").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["App", "New"])

        // Other packages have to be downloaded again.
        try write("New/App/A.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "two")
        try RepositoryImporter.replace(old, with: new)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("PocketBuild Packages").path))
        // A new version that isn't there leaves the old one alone.
        XCTAssertThrowsError(try RepositoryImporter.replace(old, with: new))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.appendingPathComponent("A.xcodeproj").path))
    }

    func testFindsTheVersion() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../App/PocketBuild.xcodeproj/project.pbxproj")
        let data = try Data(contentsOf: file)
        XCTAssertNotNil(RepositoryImporter.appVersion(in: data, target: "PocketBuild")?.wholeMatch(of: #/[0-9.]+/#))
        XCTAssertNil(RepositoryImporter.appVersion(in: data, target: "Other"))
        XCTAssertNil(RepositoryImporter.appVersion(in: Data("<html>".utf8), target: "PocketBuild"))
    }

    func testMissingParts() throws {
        try write(".gitmodules", "[submodule \"a\"]\n\tpath = libs/a\n\turl = https://github.com/x/a.git\n[submodule \"b\"]\n\turl = ../b.git\n\tpath = b\n")
        XCTAssertEqual(PackageDownloader.parts(of: folder).map(\.path), ["libs/a", "b"])
        XCTAssertNil(RepositoryImporter.largeFile(in: folder))
        try write("big.png", "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "a", count: 64))\nsize 12345\n")
        XCTAssertEqual(RepositoryImporter.largeFile(in: folder), "big.png")
    }

    /// Needs the internet, so it only runs when asked to.
    func testDownloadsAProject() async throws {
        guard let text = ProcessInfo.processInfo.environment["TEST_REPOSITORY"] else { throw XCTSkip("TEST_REPOSITORY isn't set") }
        let link = try XCTUnwrap(RepositoryLink(text)), found = try await RepositoryImporter.branches(of: link.location, token: nil)
        let name = try XCTUnwrap(link.branch(in: found.branches) ?? found.main), branch = try XCTUnwrap(found.branches.first { $0.name == name })
        let place = folder.appendingPathComponent("App")
        let notes = try await RepositoryImporter.download(ProjectSource(location: link.location, branch: name, commit: branch.commit, date: Date()), to: place, token: nil) { _ in }
        if let file = ProjectImporter.findProjects(in: place).first, let plan = try ProjectImporter.plans(for: file, importedFolder: place).first {
            print("DOWNLOADED", await RepositoryImporter.appVersion(of: ProjectSource(location: link.location, branch: name, commit: branch.commit), project: ProjectImporter.relativePath(of: file, in: place), target: plan.target, token: nil) ?? "no version")
        }
        print("DOWNLOADED", found.branches.count, name, branch.commit, ProjectImporter.findProjects(in: place).map(\.lastPathComponent), notes, RepositoryImporter.editedFiles(in: place))
        XCTAssertEqual(RepositoryImporter.editedFiles(in: place), [])

    }
}
