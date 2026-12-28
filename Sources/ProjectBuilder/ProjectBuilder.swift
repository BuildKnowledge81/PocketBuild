import Foundation
#if canImport(Darwin)
import os
#endif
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
        // Apple's SDK keeps modules in many places and code can check for them itself, so the compiler decides.
        let isApples = FileManager.default.fileExists(atPath: sdk.appendingPathComponent("usr/include").path)
        let missing = isApples ? [] : plan.imports.filter { !hasModule($0, in: sdk) }
        if !missing.isEmpty { return "This project needs \(missing.joined(separator: ", ")), which comes with Apple's SDK. Import your copy of iPhoneOS.sdk as a zip." }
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
            log([importedFolder.path + "/", scratch.appendingPathComponent("Prepared").path + "/", scratch.path + "/", sdk.path + "/"]
                .reduce(text) { $0.replacingOccurrences(of: $1, with: "") })
        }
        let minimumOS = plan.minimumOS.isEmpty ? "15.0" : plan.minimumOS
        let includes = Set(plan.clangFiles.map { url($0).deletingLastPathComponent().path }).sorted()

        var objects: [String] = []
        for (number, file) in plan.clangFiles.enumerated() {
            log("Compiling \(url(file).lastPathComponent) (\(number + 1) of \(plan.clangFiles.count))\n")
            // Files in different folders can share a name.
            let object = scratch.appendingPathComponent("\(number).o").path
            // The bundled SDK has no headers, so files that work with it declare everything themselves.
            let headers = sdk.appendingPathComponent("usr/include").path
            let system = files.fileExists(atPath: headers) ? [
                "-internal-isystem", swiftResources.appendingPathComponent("clang/include").path, "-internal-externc-isystem", headers,
            ] : ["-ffreestanding"]
            var arguments = [
                "-triple", "arm64-apple-ios\(minimumOS)", "-emit-obj", "-mrelocation-model", "pic", "-pic-level", "2",
                "-mframe-pointer=non-leaf", "-target-cpu", "apple-a12", "-target-abi", "darwinpcs",
                "-Os", "-Werror=implicit-function-declaration", "-ferror-limit", "10", "-fblocks",
                "-stack-protector", "1", "-fmax-type-align=16", "-isysroot", sdk.path,
            ] + system
            for folder in includes { arguments += ["-iquote", folder] }
            arguments += ["-main-file-name", url(file).lastPathComponent, "-o", object, "-x", "c", url(file).path]
            guard engine.clang(arguments, log: tidy) else { throw ImportError("\(url(file).lastPathComponent) didn't compile") }
            objects.append(object)
        }

        if !plan.swiftFiles.isEmpty {
            log("Compiling \(plan.swiftFiles.count) Swift \(plan.swiftFiles.count == 1 ? "file" : "files")\n")
            let object = scratch.appendingPathComponent("swift.o").path
            let sources = try swiftSources(plan, importedFolder: importedFolder, scratch: scratch)
            let watcher = Self.watchMemory(log)
            defer { watcher?.cancel() }
            guard engine.swift(swiftArguments(plan, files: sources, minimumOS: minimumOS, object: object), log: tidy) else {
                throw ImportError("The Swift code didn't compile")
            }
            objects.append(object)
            if let peak = Self.peakMemory() { log("  Most memory used so far: \(peak >> 20) MB\n") }
        }

        log("Linking\n")
        let program = scratch.appendingPathComponent("program")
        var arguments = [
            "-arch", "arm64", "-platform_version", "ios", minimumOS, PhoneSDK.version(of: sdk) ?? "17.0", "-headerpad", "0x1000", "-dead_strip",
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

    /// The files to compile. Ones that need changes are copied, so the project itself stays as it was.
    func swiftSources(_ plan: BuildPlan, importedFolder: URL, scratch: URL) throws -> [String] {
        let prepared = scratch.appendingPathComponent("Prepared")
        func save(_ text: String, as path: String) throws -> String {
            let file = prepared.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            return file.path
        }
        var result: [String] = []
        for path in plan.swiftFiles {
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path)
            guard let data = try? Data(contentsOf: file) else { throw ImportError("Can't read \(path)") }
            if !path.hasPrefix("/"), let text = BuildPlan.prepared(String(decoding: data, as: UTF8.self)) {
                result.append(try save(text, as: path))
            } else { result.append(file.path) }
        }
        let assets = try plan.assets(importedFolder: importedFolder, includingIcon: false)
        if plan.imports.contains("SwiftUI"), assets.needsSwiftSource {
            result.append(try save(assets.swiftSource, as: "PocketBuildAssets.swift"))
        }
        return result
    }

    /// Compiles all the files together, which uses less memory than one at a time and needs no helper programs.
    func swiftArguments(_ plan: BuildPlan, files: [String], minimumOS: String, object: String) -> [String] {
        let name = String((plan.settings["PRODUCT_MODULE_NAME"] ?? plan.target).map { $0.isLetter || $0.isNumber ? $0 : "_" })
        var arguments = [
            "-c", "-target", "arm64-apple-ios\(minimumOS)", "-sdk", sdk.path, "-resource-dir", swiftResources.path,
            "-module-name", name, "-module-cache-path", moduleCache.path, "-swift-version", Self.languageMode(plan.swiftVersion),
            // The helper code for older versions of iOS comes with Xcode, not with the SDK.
            "-runtime-compatibility-version", "none",
            "-O", "-enable-objc-interop", "-diagnostic-style", "llvm", "-no-color-diagnostics",
        ]
        if let version = PhoneSDK.version(of: sdk) { arguments += ["-target-sdk-version", version] }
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

    /// Logs how much memory is in use whenever it has grown a lot, so it's clear how close iOS is to closing the app.
    private static func watchMemory(_ log: @escaping (String) -> Void) -> DispatchSourceTimer? {
        #if os(iOS)
        func report() { log("  Memory: \((peakMemory() ?? 0) >> 20) MB used, \(os_proc_available_memory() >> 20) MB left\n") }
        report()
        var last = peakMemory() ?? 0
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "memory"))
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler {
            guard let now = peakMemory(), now - last >= 200 << 20 else { return }
            last = now
            report()
        }
        timer.resume()
        return timer
        #else
        return nil
        #endif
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
            // Apple's modules import each other many levels deep.
            thread.stackSize = 64 << 20
            thread.start()
        }
    }
}
