import Foundation
import ProjectImporter

/// Turns an imported project into an unsigned IPA.
public struct ProjectBuilder {
    public let engine: BuildEngine
    /// A folder laid out like Apple's iPhone SDK.
    public let sdk: URL

    public init(engine: BuildEngine, sdk: URL) {
        self.engine = engine
        self.sdk = sdk
    }

    /// Why this version can't build the project, or nil if it can try.
    public static func obstacle(for plan: BuildPlan) -> String? {
        if !plan.swiftFiles.isEmpty { return "This project uses Swift, and the Swift compiler isn't in PocketBuild yet." }
        let other = plan.clangFiles.filter { !$0.lowercased().hasSuffix(".c") }
        if let first = other.first { return "Only plain C files can be compiled so far, not \(URL(fileURLWithPath: first).lastPathComponent)." }
        return plan.issues.first { $0.level == .blocked }.map { "\($0.title): \($0.detail)" }
    }

    /// Builds in a scratch folder that is emptied first. Call from a thread with a large stack; see `runWithLargeStack`.
    public func build(_ plan: BuildPlan, importedFolder: URL, scratch: URL, output: URL, log: @escaping (String) -> Void) throws {
        if let obstacle = Self.obstacle(for: plan) { throw ImportError(obstacle) }
        let files = FileManager.default
        try? files.removeItem(at: scratch)
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        try? files.removeItem(at: output)
        let start = Date()

        func url(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path) }
        // Compiler messages include the long path of the project folder, which only gets in the way.
        func tidy(_ text: String) {
            log(text.replacingOccurrences(of: importedFolder.path + "/", with: "").replacingOccurrences(of: scratch.path + "/", with: ""))
        }
        let minimumOS = plan.minimumOS.isEmpty ? "15.0" : plan.minimumOS
        let includes = Set(plan.clangFiles.map { url($0).deletingLastPathComponent().path }).sorted()

        var objects: [String] = []
        for (number, file) in plan.clangFiles.enumerated() {
            log("Compiling \(url(file).lastPathComponent) (\(number + 1) of \(plan.clangFiles.count))\n")
            // Files in different folders can share a name.
            let object = scratch.appendingPathComponent("\(number).o").path
            var arguments = [
                "-triple", "arm64-apple-ios\(minimumOS)", "-emit-obj", "-mrelocation-model", "pic", "-pic-level", "2",
                "-mframe-pointer=non-leaf", "-ffreestanding", "-target-cpu", "apple-a12", "-target-abi", "darwinpcs",
                "-Os", "-Werror=implicit-function-declaration", "-ferror-limit", "10", "-fblocks",
                "-stack-protector", "1", "-fmax-type-align=16", "-isysroot", sdk.path,
            ]
            for folder in includes { arguments += ["-iquote", folder] }
            arguments += ["-main-file-name", url(file).lastPathComponent, "-o", object, "-x", "c", url(file).path]
            guard engine.clang(arguments, log: tidy) else { throw ImportError("\(url(file).lastPathComponent) didn't compile") }
            objects.append(object)
        }

        log("Linking\n")
        let program = scratch.appendingPathComponent("program")
        var arguments = [
            "-arch", "arm64", "-platform_version", "ios", minimumOS, "17.0", "-headerpad", "0x1000", "-dead_strip",
            "-syslibroot", sdk.path, "-o", program.path,
        ] + objects + ["-lSystem", "-lobjc"]
        for framework in Self.frameworks(in: plan.settings["OTHER_LDFLAGS"] ?? "") { arguments += ["-framework", framework] }
        guard engine.link(arguments, log: tidy) else { throw ImportError("The program couldn't be linked") }

        log("Packaging\n")
        for skipped in try IPAPackager.package(plan, importedFolder: importedFolder, executable: program, to: output) {
            log("  Left out: \(skipped)\n")
        }
        log(String(format: "Done in %.1f seconds\n", Date().timeIntervalSince(start)))
    }

    static func frameworks(in flags: String) -> [String] {
        let words = flags.split(separator: " ").map(String.init)
        return zip(words, words.dropFirst()).filter { $0.0 == "-framework" }.map(\.1)
    }

    /// Compilers need more stack than iOS gives background threads.
    public static func runWithLargeStack(_ work: @escaping () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let thread = Thread {
                do { try work(); continuation.resume() } catch { continuation.resume(throwing: error) }
            }
            thread.stackSize = 16 << 20
            thread.start()
        }
    }
}
