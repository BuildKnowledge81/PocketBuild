import Foundation
import ProjectImporter

/// Makes the macros that packages bring along. They become WebAssembly, which Engine/MacroServer carries out while the compiler runs.
/// Each is made once and then kept for every project that has the same macro. They never become part of an app.
extension ProjectBuilder {
    /// What the libraries of macros are called, which is where the compiler gets their names from.
    static var libraryType: String {
        #if canImport(Darwin)
        "dylib"
        #else
        "so"
        #endif
    }

    /// - Returns: the finished macros.
    func makeMacros(_ macros: [PackageMacro], url: (String) -> URL, scratch: URL, log: @escaping (String) -> Void, tidy: @escaping (String) -> Void) throws -> [URL] {
        guard !macros.isEmpty else { return [] }
        guard let kit = MacroKit.place, MacroKit.isInstalled else { throw ImportError("The tools for macros are missing. Tap Download packages first") }
        let store = macroFolder ?? scratch.appendingPathComponent("Macros")
        defer { Self.trimMacros(in: store, keeping: macros.count) }
        return try macros.enumerated().map { number, macro in
            try progress.checkCancellation()
            return try progress.runMacro(macro.name) {
                let place = store.appendingPathComponent(try Self.fingerprint(of: macro, kit: kit, url: url))
                let library = place.appendingPathComponent("lib\(macro.name).\(Self.libraryType)")
                if FileManager.default.fileExists(atPath: library.path) {
                    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: place.path)
                    return library
                }
                progress.compiles()
                log("Macro \(macro.name) (\(number + 1) of \(macros.count))\n")
                try Self.timed(log) { try make(macro, kit: kit, as: library, url: url, scratch: scratch.appendingPathComponent("Macros/\(macro.name)"), log: tidy) }
                return library
            }
        }
    }

    static func seconds(for macro: PackageMacro, url: (String) -> URL) -> Double {
        macro.modules.reduce(2) { $0 + BuildProgress.swift($1.swiftFiles.map { url($0).path }) }
    }

    /// Changes with anything that makes a difference to the finished macro, but not with where the project is.
    private static func fingerprint(of macro: PackageMacro, kit: URL, url: (String) -> URL) throws -> String {
        var parts = [kit.lastPathComponent, macro.name]
        for module in macro.modules {
            parts += [module.name, module.language, module.package] + module.options.swiftDefines + ["-"] + module.options.upcomingFeatures + ["-"] + module.options.experimentalFeatures
            parts.append("\(module.options.isOnMainActor)")
            for path in module.swiftFiles {
                guard FileManager.default.isReadableFile(atPath: url(path).path) else { throw ImportError("Can't read \(path)") }
                parts.append(BuildMemory.hash(contentsOf: url(path).path))
            }
        }
        return BuildMemory.hash(parts.map { "\($0.utf8.count) \($0)\n" }.joined())
    }

    private func make(_ macro: PackageMacro, kit: URL, as library: URL, url: (String) -> URL, scratch: URL, log: @escaping (String) -> Void) throws {
        let files = FileManager.default, modules = kit.appendingPathComponent("modules").path, resources = kit.appendingPathComponent("resources").path
        let sdk = kit.appendingPathComponent("sdk").path
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        var objects: [String] = []
        for module in macro.modules {
            let object = scratch.appendingPathComponent(module.name + ".o").path, options = module.options
            var arguments = [
                "-c", "-target", "wasm32-unknown-wasip1", "-sdk", sdk, "-resource-dir", resources, "-use-static-resource-dir",
                "-Xcc", "--sysroot=" + sdk, "-Xcc", "-fmodule-map-file=" + modules + "/_SwiftSyntaxCShims/include/module.modulemap",
                "-I", modules, "-I", scratch.path, "-module-cache-path", moduleCache.appendingPathComponent("Macros").path,
                "-module-name", module.name, "-package-name", module.package.lowercased(), "-swift-version", Self.languageMode(module.language),
                "-Osize", "-function-sections", "-parse-as-library", "-D", "SWIFT_PACKAGE", "-suppress-warnings", "-diagnostic-style", "llvm", "-no-color-diagnostics",
                "-emit-module-path", scratch.appendingPathComponent(module.name + ".swiftmodule").path,
            ]
            for name in options.swiftDefines { arguments += ["-D", name] }
            for name in options.upcomingFeatures { arguments += ["-enable-upcoming-feature", name] }
            for name in options.experimentalFeatures { arguments += ["-enable-experimental-feature", name] }
            if options.isOnMainActor { arguments += ["-default-isolation", "MainActor"] }
            guard engine.swift(arguments + module.swiftFiles.map { url($0).path } + ["-o", object], log: log) else {
                throw ImportError("The macro \(macro.name) didn't compile. Macros can only use Swift, Foundation and swift-syntax, because they run while the app is being built")
            }
            objects.append(object)
        }
        log("  Compiled, now linking\n")
        let c = sdk + "/lib/wasm32-wasip1", swift = resources + "/wasi", finished = scratch.appendingPathComponent("finished").path
        // Foundation is much larger than all the rest, so it's only added for macros that use it.
        let usesFoundation = objects.contains { path in
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return true }
            return data.range(of: Data("-lFoundation".utf8)) != nil
        }
        let libraries = ["swiftCore", "swift_Concurrency", "swift_StringProcessing", "swift_RegexParser", "swiftRegexBuilder", "swiftSynchronization", "swiftObservation",
                         "swift_Builtin_float", "swiftWASILibc", "swiftSwiftOnoneSupport"]
            + (usesFoundation ? ["Foundation", "FoundationInternationalization", "FoundationEssentials", "_FoundationCollections", "_FoundationCShims", "_FoundationICU", "CoreFoundation"] : [])
            + ["dl", "c++", "c++abi", "m", "wasi-emulated-mman", "wasi-emulated-signal", "wasi-emulated-process-clocks", "wasi-emulated-getpid", "c"]
        let arguments = ["-m", "wasm32", "-L" + c, "-L" + swift, c + "/crt1-command.o", swift + "/wasm32/swiftrt.o"] + objects + [modules + "/libSwiftSyntax.a"]
            + libraries.map { "-l" + $0 } + [
                resources + "/clang/lib/wasip1/libclang_rt.builtins-wasm32.a", "--global-base=4096", "--table-base=4096", "-z", "stack-size=1048576",
                "--gc-sections", "-s", "--threads=1", "-o", finished,
            ]
        guard try engine.linkMacro(arguments, messages: scratch.appendingPathComponent("messages.txt"), log: log) else { throw ImportError("The macro \(macro.name) couldn't be linked") }
        // Moved when it's complete, so a build that was interrupted never leaves half a macro.
        try files.createDirectory(at: library.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: library)
        try files.moveItem(atPath: finished, toPath: library.path)
    }

    /// Removes the macros that weren't used for the longest time.
    static func trimMacros(in store: URL, keeping count: Int, limit: Int = 600 << 20) {
        let files = FileManager.default
        let found = ((try? files.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)) ?? []).map { place -> (place: URL, date: Date, size: Int) in
            let date = (try? files.attributesOfItem(atPath: place.path))?[.modificationDate] as? Date
            let size = ((try? files.contentsOfDirectory(atPath: place.path)) ?? []).reduce(0) {
                $0 + (((try? files.attributesOfItem(atPath: place.appendingPathComponent($1).path))?[.size] as? NSNumber)?.intValue ?? 0)
            }
            return (place, date ?? .distantPast, size)
        }
        var total = 0
        for (index, macro) in found.sorted(by: { $0.date > $1.date }).enumerated() {
            total += macro.size
            // The first ones are the current project's.
            if total > limit, index >= count { try? files.removeItem(at: macro.place) }
        }
    }
}
