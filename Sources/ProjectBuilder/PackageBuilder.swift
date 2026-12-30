import Foundation
import ProjectImporter

/// What has been built so far, and how later parts of the app find it.
struct Products {
    var objects: [String] = []
    var hasCPlusPlus = false
    /// Whether there's a main function. Every app has one, but not every extension.
    var hasMain = false
    /// Frameworks that go inside the app.
    var embedded: [URL] = []
    var libraryFolders: [String] = []
    var frameworkFolders: [String] = []
    private var libraries: [PrebuiltLibrary] = []
    private var systemLibraries: [String] = []
    private var swiftFolders: [String] = []
    private var headerFolders: [String] = []
    private var moduleMaps: [String] = []
    /// Folders of pods' headers, for code that doesn't say which pod a header is from.
    var podFolders: [String] = []
    /// The fingerprints of all Swift code so far, because the next code can use it.
    var fingerprints: [String] = []
    /// Where code can include files from.
    var headerPlaces: [String] { headerFolders + podFolders + frameworkFolders }

    mutating func add(_ library: PrebuiltLibrary) {
        guard !libraries.contains(where: { $0.file == library.file }) else { return }
        libraries.append(library)
        if library.isFramework {
            let folder = library.file.deletingLastPathComponent().path
            if !frameworkFolders.contains(folder) { frameworkFolders.append(folder) }
            if library.isDynamic { embedded.append(library.file) }
        } else if let headers = library.headers {
            addHeaders(headers, moduleMap: headers.appendingPathComponent("module.modulemap"))
        }
    }

    mutating func addSwift(folder: URL) { if !swiftFolders.contains(folder.path) { swiftFolders.append(folder.path) } }

    mutating func addHeaders(_ folder: URL, moduleMap: URL) {
        if !headerFolders.contains(folder.path) { headerFolders.append(folder.path) }
        if FileManager.default.fileExists(atPath: moduleMap.path) { moduleMaps.append(moduleMap.path) }
    }

    mutating func link(_ options: CompileOptions) {
        for name in options.frameworks { systemLibraries += ["-framework", name] }
        for name in options.libraries { systemLibraries.append("-l" + name) }
    }

    var headerArguments: [String] {
        (headerFolders + podFolders).flatMap { ["-I", $0] } + frameworkFolders.map { "-F" + $0 } + moduleMaps.map { "-fmodule-map-file=" + $0 }
    }

    var swiftArguments: [String] {
        (swiftFolders + headerFolders).flatMap { ["-I", $0] } + frameworkFolders.flatMap { ["-F", $0] }
            + moduleMaps.flatMap { ["-Xcc", "-fmodule-map-file=" + $0] }
    }

    var linkerArguments: [String] {
        libraryFolders.map { "-L" + $0 } + frameworkFolders.map { "-F" + $0 }
            + libraries.flatMap { $0.isFramework ? ["-framework", $0.file.deletingPathExtension().lastPathComponent] : [$0.file.path] }
            + systemLibraries + (hasCPlusPlus ? ["-lc++"] : [])
    }
}

extension ProjectBuilder {
    /// Compiles one module of a package, so that the modules after it and the app can use it.
    func build(_ module: PackageModule, minimumOS: String, url: (String) -> URL, scratch: URL,
               products: inout Products, log: @escaping (String) -> Void) throws {
        if let library = module.library { return products.add(try PrebuiltLibrary(url(library))) }
        let files = FileManager.default, modules = scratch.appendingPathComponent("Modules")
        let folder = scratch.appendingPathComponent("Packages/\(module.name)")
        try files.createDirectory(at: modules, withIntermediateDirectories: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        products.link(module.options)
        products.addSwift(folder: modules)

        guard module.swiftFiles.isEmpty else {
            let sdkSwift = PhoneSDK.swift(in: sdk)
            var sources = module.swiftFiles.map { url($0).path }, hasIntents = false, names: Set<String> = [], frameworks: Set<String> = []
            let catalogs = module.resources.filter { $0.hasSuffix(".xcassets") }.map(url)
            for (index, path) in module.swiftFiles.enumerated() {
                guard let data = try? Data(contentsOf: url(path)) else { throw ImportError("Can't read \(path)") }
                if data.range(of: Data("AppIntents".utf8)) != nil { hasIntents = true }
                if !catalogs.isEmpty {
                    let code = String(decoding: data, as: UTF8.self)
                    names.formUnion(Self.usedNames(in: code))
                    frameworks.formUnion(code.matches(of: #/import\s+(SwiftUI|UIKit)\b/#).map { String($0.output.1) })
                }
                guard let text = BuildPlan.prepared(String(decoding: data, as: UTF8.self), hasShaders: !module.shaders.isEmpty, sdkSwift: sdkSwift) else { continue }
                let copy = scratch.appendingPathComponent("Prepared/\(path)") // Messages leave out the first part.
                try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: copy)
                sources[index] = copy.path
            }
            if !module.shaders.isEmpty {
                let file = folder.appendingPathComponent("PocketBuildShaders.swift")
                try Data(Shaders.swiftSource.utf8).write(to: file)
                sources.append(file.path)
            }
            if module.hasBundle {
                let file = folder.appendingPathComponent("PocketBuildBundle.swift")
                try Data(Self.bundleSource(module.bundle).utf8).write(to: file)
                sources.append(file.path)
            }
            if !frameworks.isEmpty {
                // iOS can't find the catalog's pictures and colors by itself, just like an app's.
                var assets = try AssetCatalog(catalogs: catalogs, icon: nil)
                assets.system = minimumOS
                if assets.needsSwiftSource {
                    let file = folder.appendingPathComponent("PocketBuildAssetNames.swift")
                    let code = frameworks.contains("SwiftUI") ? assets.swiftSource(skipping: names, bundle: "Foundation.Bundle.module")
                        : assets.uiKitSource(extending: true, skipping: names, bundle: "Foundation.Bundle.module")
                    try Data(code.utf8).write(to: file)
                    sources.append(file.path)
                }
                if assets.needsLookup || !assets.colorValues.isEmpty {
                    let file = folder.appendingPathComponent("PocketBuildColors.c"), object = folder.appendingPathComponent("colors.o").path
                    try Data(assets.colorLookupSource(bundle: module.bundle).utf8).write(to: file)
                    guard engine.clang(clangArguments(file, minimumOS: minimumOS, object: object, arc: false, extra: []), log: log) else {
                        throw ImportError("The asset catalog of \(module.name) didn't compile")
                    }
                    products.objects.append(object)
                }
            }
            for source in try BuildPlan.dataModelSources(module.resources.map { url($0).path }, importedFolder: folder) {
                let file = folder.appendingPathComponent(source.name)
                try Data(source.text.utf8).write(to: file)
                sources.append(file.path)
            }
            let models = module.resources.filter { !module.copiedModels.contains($0) }.map { url($0).path }
            if models.contains(where: { $0.hasSuffix(".mlmodel") || $0.hasSuffix(".mlpackage") }) {
                let code = sources.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
                for source in try BuildPlan.machineModelSources(models, importedFolder: folder, code: code, bundle: "Foundation.Bundle.module") {
                    let file = folder.appendingPathComponent(source.name)
                    try Data(source.text.utf8).write(to: file)
                    sources.append(file.path)
                }
            }
            let options = module.options, object = folder.appendingPathComponent("module.o").path
            var extra = products.swiftArguments + [
                "-emit-module-path", modules.appendingPathComponent(module.name + ".swiftmodule").path,
                "-package-name", module.package.lowercased(), "-D", "SWIFT_PACKAGE", "-suppress-warnings",
            ]
            if hasIntents { extra += try intentArguments(object: object) }
            for name in options.swiftDefines { extra += ["-D", name] }
            for name in options.upcomingFeatures { extra += ["-enable-upcoming-feature", name] }
            for name in options.experimentalFeatures { extra += ["-enable-experimental-feature", name] }
            if options.isOnMainActor { extra += ["-default-isolation", "MainActor"] }
            if options.usesCPlusPlus { extra.append("-cxx-interoperability-mode=default") }
            let arguments = swiftArguments(module: module.name, language: Self.languageMode(module.language), files: sources,
                                           minimumOS: minimumOS, object: object, extra: extra)
            let result = compileSwift(arguments, sources: sources, context: products.fingerprints + context(for: url(module.folder), with: products),
                                      outputs: [modules.appendingPathComponent(module.name + ".swiftmodule").path], object: object, log: log)
            guard result.worked else { throw ImportError("The package \(module.name) didn't compile") }
            products.fingerprints.append(result.key)
            products.objects += swiftObjects(object, files: sources.count)
            return
        }

        if let path = module.headers {
            let headers = url(path)
            var map = headers.appendingPathComponent("module.modulemap")
            if !files.fileExists(atPath: map.path) {
                map = folder.appendingPathComponent("module.modulemap")
                try Data(Self.moduleMap(name: module.name, headers: headers).utf8).write(to: map)
            }
            products.addHeaders(headers, moduleMap: map)
        }
        // Everything in a package may include files from its own folder. It reads its own headers directly, because the ones that
        // the main header leaves out would seem empty otherwise.
        var extra = products.headerArguments + ["-I", url(module.folder).path, "-DSWIFT_PACKAGE=1", "-w", "-fmodule-name=" + module.name]
        for path in module.options.headerFolders { extra += ["-I", url(module.folder).appendingPathComponent(path).standardizedFileURL.path] }
        extra += module.options.clangDefines.map { "-D" + $0 }
        let flags = Self.clangFlags(module.options.clangFlags ?? []), plusFlags = Self.clangFlags(module.options.cPlusPlusFlags ?? [])
        // Like Xcode, only Objective-C gets the way to find the package's resources, because it's no use to C.
        func isObjectiveC(_ path: String) -> Bool { ["m", "mm"].contains(url(path).pathExtension.lowercased()) }
        var bundle: [String] = []
        if module.hasBundle, module.clangFiles.contains(where: isObjectiveC) {
            let code = Self.bundleCode(module.bundle, module: module.name)
            let header = folder.appendingPathComponent("PocketBuildBundle.h"), file = folder.appendingPathComponent("PocketBuildBundle.m"), object = folder.appendingPathComponent("bundle.o").path
            try Data(code.header.utf8).write(to: header)
            try Data(code.source.utf8).write(to: file)
            guard engine.clang(clangArguments(file, minimumOS: minimumOS, object: object, arc: true, extra: ["-w"]), log: log) else {
                throw ImportError("The resources of the package \(module.name) can't be used")
            }
            products.objects.append(object)
            bundle = ["-include", header.path]
        }
        let context = context(for: url(module.folder), with: products)
        for (index, path) in module.clangFiles.enumerated() {
            let file = url(path), object = folder.appendingPathComponent("\(index).o").path
            let own = Self.isCPlusPlus(file) ? plusFlags : flags
            guard compile(file, minimumOS: minimumOS, object: object, arc: own.arc ?? true, extra: (isObjectiveC(path) ? bundle : []) + extra + own.arguments, context: context, log: log) else {
                throw ImportError("\(file.lastPathComponent) in the package \(module.name) didn't compile")
            }
            products.objects.append(object)
            products.hasCPlusPlus = products.hasCPlusPlus || Self.isCPlusPlus(file)
        }
    }

    /// Lets a package find its own resources, like the file Xcode adds.
    static func bundleSource(_ bundle: String) -> String {
        """
        import class Foundation.Bundle

        extension Foundation.Bundle {
            nonisolated static let module: Foundation.Bundle = {
                guard let url = Foundation.Bundle.main.resourceURL?.appendingPathComponent(\(String(reflecting: bundle))), let bundle = Foundation.Bundle(url: url) else {
                    Swift.fatalError("The app is missing " + \(String(reflecting: bundle)))
                }
                return bundle
            }()
        }

        """
    }

    /// The same for a package in Objective-C, which calls it SWIFTPM_MODULE_BUNDLE.
    static func bundleCode(_ bundle: String, module: String) -> (header: String, source: String) {
        let name = String(module.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }) + "_SWIFTPM_MODULE_BUNDLE"
        let header = """
        #pragma once
        #if __has_include(<Foundation/Foundation.h>)
        #import <Foundation/Foundation.h>
        #else
        @class NSBundle;
        #endif
        #ifdef __cplusplus
        extern "C"
        #endif
        NSBundle *PocketBuild_\(name)(void);
        #define SWIFTPM_MODULE_BUNDLE PocketBuild_\(name)()

        """
        // Only what it needs, so that it doesn't have to read all of Foundation.
        let source = """
        __attribute__((objc_root_class)) @interface NSObject
        @end
        @interface NSString : NSObject
        @end
        @interface NSURL : NSObject
        - (NSURL *)URLByAppendingPathComponent:(NSString *)name;
        @end
        @interface NSBundle : NSObject
        + (NSBundle *)mainBundle;
        + (NSBundle *)bundleWithURL:(NSURL *)url;
        - (NSURL *)resourceURL;
        @end
        NSBundle *PocketBuild_\(name)(void) {
            return [NSBundle bundleWithURL:[[[NSBundle mainBundle] resourceURL] URLByAppendingPathComponent:@\(String(reflecting: bundle))]];
        }

        """
        return (header, source)
    }

    /// Describes a C module to Swift, using the header with the module's name if there is one.
    static func moduleMap(name: String, headers: URL) -> String {
        let choices = ["\(name).h", "\(name)/\(name).h"].map { headers.appendingPathComponent($0) }
        let main = choices.first { FileManager.default.fileExists(atPath: $0.path) }
        let umbrella = main.map { "umbrella header \"\($0.path)\"" } ?? "umbrella \"\(headers.path)\""
        return "module \(name) {\n    \(umbrella)\n    export *\n}\n"
    }

    static func isCPlusPlus(_ file: URL) -> Bool { ["mm", "cc", "cpp", "cxx"].contains(file.pathExtension.lowercased()) }

    private func context(for folder: URL, with products: Products) -> [String] { memory?.context(for: folder, with: products) ?? [] }

    /// Compiles Swift code, unless the result of an earlier time can be used.
    /// - Returns: whether it worked, and a fingerprint of the code and everything it uses.
    func compileSwift(_ arguments: [String], sources: [String], context: [String], outputs: [String], object: String, willCompile: () -> Void = {},
                      log: @escaping (String) -> Void) -> (worked: Bool, key: String) {
        guard !progress.isCancelled else { return (false, "") }
        guard let memory else { return (engine.swift(arguments, log: log), "") }
        let module = arguments.firstIndex(of: "-module-name").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } ?? ""
        return progress.runSwift(module, sources, worked: \.worked) {
            memory.run(arguments, sources: sources, context: context, outputs: swiftObjects(object, files: sources.count) + [Self.intentValues(object: object)] + outputs, object: object,
                       log: log, willCompile: { progress.compiles(); willCompile() }) { engine.swift(arguments, log: $0) }
        }
    }

    /// Compiles a file in C, Objective-C, C++ or assembly, unless the result of an earlier time can be used.
    /// - Parameter context: fingerprints of the files that it can include.
    func compile(_ file: URL, minimumOS: String, object: String, arc: Bool, extra: [String], context: [String] = [], willCompile: () -> Void = {},
                 log: @escaping (String) -> Void) -> Bool {
        guard !progress.isCancelled else { return false }
        return progress.runClang(file.path) {
            compileOrReuse(file, minimumOS: minimumOS, object: object, arc: arc, extra: extra, context: context, willCompile: { progress.compiles(); willCompile() }, log: log)
        }
    }

    private func compileOrReuse(_ file: URL, minimumOS: String, object: String, arc: Bool, extra: [String], context: [String], willCompile: () -> Void,
                                log: @escaping (String) -> Void) -> Bool {
        guard let memory, memory.cache != nil else {
            var isSafe = false
            willCompile()
            return compile(file, minimumOS: minimumOS, object: object, arc: arc, extra: extra, isSafe: &isSafe, log: log)
        }
        var isSafe = true
        return memory.run(clangArguments(file, minimumOS: minimumOS, object: object, arc: arc, extra: extra), sources: [file.path], context: context,
                          outputs: [object], object: object, log: log, willCompile: willCompile, isSafe: { isSafe }) {
            compile(file, minimumOS: minimumOS, object: object, arc: arc, extra: extra, isSafe: &isSafe, log: $0)
        }.worked
    }

    /// - Parameter isSafe: whether changes in everything it uses would be noticed.
    private func compile(_ file: URL, minimumOS: String, object: String, arc: Bool, extra: [String], isSafe: inout Bool, log: @escaping (String) -> Void) -> Bool {
        guard file.pathExtension.lowercased() == "s" else {
            let list = object + ".d"
            defer { try? FileManager.default.removeItem(atPath: list) }
            let arguments = clangArguments(file, minimumOS: minimumOS, object: object, arc: arc, extra: (isSafe ? ["-dependency-file", list, "-MT", "x"] : []) + extra)
            let worked = engine.clang(arguments, log: log)
            isSafe = isSafe && worked && BuildMemory.isCovered(by: list, for: file, sdk: sdk)
            return worked
        }
        var search: [String] = [], folders: [String] = [], previous = ""
        for argument in extra {
            // Prefix files have code that isn't assembly.
            if previous == "-include" || argument == "-include" { previous = previous == "-include" ? "" : argument; continue }
            if ["-I", "-iquote"].contains(previous) { folders.append(argument) }
            if !["-std=", "-fobjc", "-fmodule"].contains(where: argument.hasPrefix) { search.append(argument) }
            previous = argument
        }
        let scratch = URL(fileURLWithPath: object + ".asm")
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            var assembly = Assembly(search: folders, output: scratch)
            let wrapped = try assembly.convert(file)
            isSafe = isSafe && assembly.hasOnlyHeaders
            return engine.clang(clangArguments(wrapped, minimumOS: minimumOS, object: object, arc: false,
                                               extra: ["-D__ASSEMBLER__=1", "-w"] + search), log: log)
        } catch {
            log("\(file.lastPathComponent) can't be read\n")
            return false
        }
    }

    /// The same settings that Xcode's compiler works out for each kind of file.
    func clangArguments(_ file: URL, minimumOS: String, object: String, arc: Bool, extra: [String]) -> [String] {
        let type = file.pathExtension.lowercased(), isObjectiveC = type == "m" || type == "mm", isCPlusPlus = Self.isCPlusPlus(file)
        let headers = sdk.appendingPathComponent("usr/include").path
        var arguments = [
            "-triple", Platform.current.triple(minimumOS), "-emit-obj", "-mrelocation-model", "pic", "-pic-level", "2",
            "-mframe-pointer=non-leaf", "-target-cpu", "apple-a12", "-target-abi", "darwinpcs", "-funwind-tables=1",
            "-Os", "-Werror=implicit-function-declaration", "-ferror-limit", "10", "-fblocks", "-fencode-extended-block-signature",
            "-stack-protector", "1", "-fmax-type-align=16", "-fgnuc-version=4.2.1", "-fdefine-target-os-macros",
            "-fregister-global-dtors-with-atexit", "-D__GCC_HAVE_DWARF2_CFI_ASM=1", "-vectorize-loops", "-vectorize-slp", "-isysroot", sdk.path,
        ]
        if isObjectiveC {
            arguments += ["-fobjc-runtime=ios-\(minimumOS)", "-fobjc-exceptions", "-fexceptions"]
            if arc { arguments.append("-fobjc-arc") }
        }
        if isCPlusPlus {
            arguments += ["-std=gnu++17", "-fcxx-exceptions", "-fexceptions", "-fdeprecated-macro"]
            if isObjectiveC && arc { arguments += ["-fobjc-arc-cxxlib=libc++", "-fobjc-arc-exceptions"] }
        }
        // The bundled SDK has no headers, so files that work with it declare everything themselves.
        if FileManager.default.fileExists(atPath: headers) {
            if isCPlusPlus { arguments += ["-internal-isystem", headers + "/c++/v1"] }
            arguments += ["-internal-isystem", swiftResources.appendingPathComponent("clang/include").path, "-internal-externc-isystem", headers]
            // Modules also tell the linker which of Apple's frameworks a file uses.
            if !isCPlusPlus {
                arguments += ["-fmodules", "-fimplicit-module-maps", "-fmodules-cache-path=" + moduleCache.appendingPathComponent("clang").path]
            }
        } else { arguments.append("-ffreestanding") }
        let language = (isObjectiveC ? "objective-" : "") + (isCPlusPlus ? "c++" : "c")
        return arguments + extra + ["-main-file-name", file.lastPathComponent, "-o", object, "-x", language, file.path]
    }

    /// The flags from a project that mean something to the part of the compiler that PocketBuild uses.
    static func clangFlags(_ flags: [String]) -> (arguments: [String], arc: Bool?) {
        var arguments: [String] = [], arc: Bool?, isValue = false
        for (index, flag) in flags.enumerated() {
            if isValue { isValue = false; continue }
            if flag == "-fobjc-arc" || flag == "-fno-objc-arc" { arc = flag == "-fobjc-arc"; continue }
            if ["-D", "-U", "-I", "-include", "-iquote", "-isystem"].contains(flag) {
                isValue = true
                if index + 1 < flags.count { arguments += [flag, flags[index + 1]] }
            } else if ["-D", "-U", "-I", "-std="].contains(where: flag.hasPrefix) || flag == "-w"
                        || flag.hasPrefix("-W") && ![",", "="].contains(where: flag.contains) { arguments.append(flag) }
        }
        return (arguments, arc)
    }

    /// Splits a build setting into its parts. Quotes keep spaces.
    static func words(_ text: String) -> [String] {
        var result: [String] = [], current = "", quote: Character?, isEscaped = false, hasWord = false
        for c in text {
            if isEscaped { current.append(c); isEscaped = false; hasWord = true; continue }
            if c == "\\" { isEscaped = true; continue }
            if let open = quote { if c == open { quote = nil } else { current.append(c) }; continue }
            if c == "\"" || c == "'" { quote = c; hasWord = true; continue }
            if c.isWhitespace {
                if hasWord { result.append(current) }
                current = ""
                hasWord = false
            } else { current.append(c); hasWord = true }
        }
        if hasWord { result.append(current) }
        return result
    }

    /// The parts of a project's linker flags that make sense here: libraries and frameworks.
    static func linkerFlags(_ text: String) -> [String] {
        var result: [String] = [], rest = words(text)[...]
        while let flag = rest.popFirst() {
            if ["-framework", "-weak_framework"].contains(flag), let name = rest.popFirst() { result += [flag, name] }
            if flag.hasPrefix("-l") || flag.hasPrefix("-weak-l") || ["-ObjC", "-all_load"].contains(flag) { result.append(flag) }
        }
        return result
    }
}
