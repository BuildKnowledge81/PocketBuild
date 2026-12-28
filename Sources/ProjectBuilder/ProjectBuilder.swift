import Foundation
import ProjectImporter

/// Turns an imported project into an unsigned IPA.
public struct ProjectBuilder {
    public let engine: BuildEngine
    /// A folder laid out like Apple's iPhone SDK.
    public let sdk: URL
    /// The Swift compiler's own support files.
    public let swiftResources: URL
    /// Where the compiler keeps prepared modules, so later builds are faster.
    public let moduleCache: URL

    public init(engine: BuildEngine, sdk: URL, swiftResources: URL, moduleCache: URL) {
        self.engine = engine
        self.sdk = sdk
        self.swiftResources = swiftResources
        self.moduleCache = moduleCache
    }

    /// Why this version can't build the project, or nil if it can try.
    public static func obstacle(for plan: BuildPlan, sdk: URL) -> String? {
        let missing = plan.imports.filter { !hasModule($0, in: sdk) }
        if !missing.isEmpty { return "This project needs \(missing.joined(separator: ", ")), which comes with Apple's SDK. PocketBuild can't use that yet." }
        let other = plan.clangFiles.filter { !$0.lowercased().hasSuffix(".c") }
        if let first = other.first { return "Only plain C files can be compiled so far, not \(URL(fileURLWithPath: first).lastPathComponent)." }
        return plan.issues.first { $0.level == .blocked }.map { "\($0.title): \($0.detail)" }
    }

    static func hasModule(_ name: String, in sdk: URL) -> Bool {
        ["usr/lib/swift/\(name).swiftmodule", "System/Library/Frameworks/\(name).framework/Modules"]
            .contains { FileManager.default.fileExists(atPath: sdk.appendingPathComponent($0).path) }
    }

    /// Builds in a scratch folder that is emptied first. Call from a thread with a large stack; see `runWithLargeStack`.
    public func build(_ plan: BuildPlan, importedFolder: URL, scratch: URL, output: URL, log: @escaping (String) -> Void) throws {
        if let obstacle = Self.obstacle(for: plan, sdk: sdk) { throw ImportError(obstacle) }
        if !plan.swiftFiles.isEmpty && !engine.hasSwift { throw ImportError("This copy of PocketBuild has no Swift compiler") }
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

        if !plan.swiftFiles.isEmpty {
            log("Compiling \(plan.swiftFiles.count) Swift \(plan.swiftFiles.count == 1 ? "file" : "files")\n")
            let object = scratch.appendingPathComponent("swift.o").path
            guard engine.swift(swiftArguments(plan, files: plan.swiftFiles.map { url($0).path }, minimumOS: minimumOS, object: object), log: tidy) else {
                throw ImportError("The Swift code didn't compile")
            }
            objects.append(object)
            if let peak = Self.peakMemory() { log("  Most memory used so far: \(peak >> 20) MB\n") }
        }

        log("Linking\n")
        let program = scratch.appendingPathComponent("program")
        var arguments = [
            "-arch", "arm64", "-platform_version", "ios", minimumOS, "17.0", "-headerpad", "0x1000", "-dead_strip",
            "-syslibroot", sdk.path, "-o", program.path,
        ] + objects + ["-L" + sdk.appendingPathComponent("usr/lib/swift").path, "-lSystem", "-lobjc"]
        for framework in Self.frameworks(in: plan.settings["OTHER_LDFLAGS"] ?? "") { arguments += ["-framework", framework] }
        guard engine.link(arguments, log: tidy) else { throw ImportError("The program couldn't be linked") }

        log("Packaging\n")
        for skipped in try IPAPackager.package(plan, importedFolder: importedFolder, executable: program, to: output) {
            log("  Left out: \(skipped)\n")
        }
        log(String(format: "Done in %.1f seconds\n", Date().timeIntervalSince(start)))
    }

    /// Compiles all the files together, which uses less memory than one at a time and needs no helper programs.
    func swiftArguments(_ plan: BuildPlan, files: [String], minimumOS: String, object: String) -> [String] {
        let name = String((plan.settings["PRODUCT_MODULE_NAME"] ?? plan.target).map { $0.isLetter || $0.isNumber ? $0 : "_" })
        var arguments = [
            "-frontend", "-c", "-target", "arm64-apple-ios\(minimumOS)", "-sdk", sdk.path, "-resource-dir", swiftResources.path,
            "-module-name", name, "-module-cache-path", moduleCache.path, "-swift-version", Self.languageMode(plan.swiftVersion),
            "-O", "-enable-objc-interop", "-diagnostic-style", "llvm", "-no-color-diagnostics",
        ]
        // Only main.swift may have code outside functions.
        if !files.contains(where: { $0.hasSuffix("/main.swift") }) { arguments.append("-parse-as-library") }
        for module in ["_Concurrency", "_StringProcessing"] where !Self.hasModule(module, in: sdk) {
            arguments.append(module == "_Concurrency" ? "-disable-implicit-concurrency-module-import" : "-disable-implicit-string-processing-module-import")
        }
        return arguments + files + ["-o", object]
    }

    /// The compiler takes 4, 4.2, 5 or 6, but projects say "5.0" or even "5.9".
    static func languageMode(_ version: String) -> String {
        if version.hasPrefix("4.2") { return "4.2" }
        return ["4", "5", "6"].first { version.hasPrefix($0) } ?? "5"
    }

    /// The most memory this app has used since it opened, in bytes. iOS closes apps that use too much.
    static func peakMemory() -> Int64? {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.ledger_phys_footprint_peak : nil
        #else
        return nil
        #endif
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
