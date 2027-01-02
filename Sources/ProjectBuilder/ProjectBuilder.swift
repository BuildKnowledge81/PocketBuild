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
    /// What was compiled before, to use again. Without it, everything is compiled every time.
    public var cache: BuildCache?
    /// How far the current build is.
    public var progress = BuildProgress()
    /// Only during a build.
    var memory: BuildMemory?
    /// What a new version of PocketBuild gets, if that's what is being built.
    public var ownCompiler: OwnCompiler?
    /// How many of the chip's cores turn Swift code into a program together. Every one of them needs some memory.
    public var cores = 4
    /// Libraries that aren't in the project, which the person chose to do without. Their functions do nothing.
    public var leftOutLibraries: Set<String> = []
    /// A folder with parts of Swift that apps need inside them on older versions of iOS.
    public var swiftLibraries: URL?
    /// Where to keep finished macros of packages, for every project that uses them.
    public var macroFolder: URL?

    public init(engine: BuildEngine, sdk: URL, swiftResources: URL, moduleCache: URL) {
        self.engine = engine
        self.sdk = sdk
        self.swiftResources = swiftResources
        self.moduleCache = moduleCache
    }

    /// Why this version can't build the project, or nil if it can try.
    /// - Parameters:
    ///   - leavingOut: missing libraries that the build does without.
    ///   - added: the folder with libraries that someone added.
    public static func obstacle(for plan: BuildPlan, sdk: URL, leavingOut: Set<String> = [], added: URL? = nil) -> String? {
        // Apple's SDK keeps modules in many places and code can check for them itself, so the compiler decides.
        let isApples = FileManager.default.fileExists(atPath: sdk.appendingPathComponent("usr/include").path)
        let own = Set(plan.packageModules.map(\.name) + plan.frameworks.map(\.moduleName))
        let missing = isApples ? [] : plan.imports.filter { !own.contains($0) && !hasModule($0, in: sdk) }
        if !missing.isEmpty { return "This project needs \(missing.joined(separator: ", ")), which comes with Apple's SDK. Import your copy of \(plan.platform.sdkFile) as a zip." }
        if isApples, let library = missingLibraries(for: plan, sdk: sdk, added: added).first(where: { !leavingOut.contains($0) }) {
            return "The library lib\(library).a isn't in the project, and it isn't a package that can be downloaded. A script on a computer probably makes it. Add the file, or turn on Build without it."
        }
        return plan.issues.first { $0.level == .blocked }.map { "\($0.title): \($0.detail)" }
    }

    /// Libraries that the project links but that are neither in its own folders nor in Apple's SDK.
    public static func missingLibraries(for plan: BuildPlan, sdk: URL, added: URL? = nil) -> [String] {
        // Without Apple's SDK, there's no telling which ones are part of iOS.
        guard FileManager.default.fileExists(atPath: sdk.appendingPathComponent("usr/include").path) else { return [] }
        let root = URL(fileURLWithPath: plan.settings["SRCROOT"] ?? "/")
        // Libraries in deeper folders would need a search, so leave those to the linker.
        let folders = words(plan.settings["LIBRARY_SEARCH_PATHS"] ?? "")
        if folders.contains(where: { $0.hasSuffix("**") }) { return [] }
        let places = folders.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : root.appendingPathComponent($0) }
            + ["usr/lib", "usr/lib/swift"].map { sdk.appendingPathComponent($0) } + (added.map { [$0] } ?? [])
        return linkerFlags(plan.settings["OTHER_LDFLAGS"] ?? "").filter { $0.hasPrefix("-l") }.map { String($0.dropFirst(2)) }.filter { name in
            !places.contains { place in
                ["a", "tbd", "dylib"].contains { FileManager.default.fileExists(atPath: place.appendingPathComponent("lib\(name).\($0)").path) }
            }
        }
    }

    private static var phoneVersion: String? {
        #if os(iOS)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
        #else
        return nil
        #endif
    }

    /// Xcode builds for the SDK's version of iOS if a project doesn't choose one. It can't be newer than the phone, or the app couldn't be installed on it.
    static func settingMinimumOS(of plan: BuildPlan, sdk: String?, phone: String?) -> BuildPlan {
        var version = sdk ?? "15.0"
        if let phone, phone.compare(version, options: .numeric) == .orderedAscending { version = phone }
        var plan = plan
        if plan.minimumOS.isEmpty { plan.minimumOS = version }
        for i in plan.extensions.indices where plan.extensions[i].minimumOS.isEmpty { plan.extensions[i].minimumOS = version }
        return plan
    }

    static func hasModule(_ name: String, in sdk: URL) -> Bool {
        ["usr/lib/swift/\(name).swiftmodule", "System/Library/Frameworks/\(name).framework/Modules"]
            .contains { FileManager.default.fileExists(atPath: sdk.appendingPathComponent($0).path) }
    }

    /// Builds in a scratch folder that is emptied first. Call from a thread with a large stack; see `runWithLargeStack`.
    public func build(_ plan: BuildPlan, importedFolder: URL, scratch: URL, output: URL, log: @escaping (String) -> Void) throws {
        try Platform.$current.withValue(plan.platform) { try buildForPlatform(plan, importedFolder: importedFolder, scratch: scratch, output: output, log: log) }
    }

    private func buildForPlatform(_ plan: BuildPlan, importedFolder: URL, scratch: URL, output: URL, log: @escaping (String) -> Void) throws {
        let plan = Self.settingMinimumOS(of: plan, sdk: PhoneSDK.version(of: sdk), phone: plan.platform == .iPhone ? Self.phoneVersion : nil)
        if let obstacle = Self.obstacle(for: plan, sdk: sdk, leavingOut: leftOutLibraries, added: AddedLibraries.folder(in: importedFolder, for: plan.platform)) { throw ImportError(obstacle) }
        guard let memory else {
            var builder = self
            builder.memory = BuildMemory(cache: cache, project: importedFolder, downloads: importedFolder.appendingPathComponent(PackageDownloader.folderName), scratch: scratch,
                                         places: [(scratch.path, "<scratch>"), (sdk.path, "<sdk>"), (swiftResources.path, "<swift>"),
                                                  (moduleCache.path, "<modules>"), (macroFolder?.path ?? scratch.path, "<macros>"), (importedFolder.path, "<project>")])
            return try builder.build(plan, importedFolder: importedFolder, scratch: scratch, output: output, log: log)
        }
        defer { cache?.trim() }
        let files = FileManager.default
        try? files.removeItem(at: scratch)
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        try? files.removeItem(at: output)
        let start = Date()
        // Also in the log, because that's what people look at when something in the app doesn't work.
        if let keys = plan.issues.first(where: { $0.title == Issue.emptyKeys }) { log("\(keys.title): \(keys.detail)\n") }

        func url(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path) }
        // Compiler messages include the long path of the project folder, which only gets in the way.
        func tidy(_ text: String) {
            let text = Self.withoutSystemMessages(text)
            guard !text.isEmpty else { return }
            log([importedFolder.path + "/", scratch.appendingPathComponent("Prepared").path + "/", scratch.path + "/", sdk.path + "/"]
                .reduce(text) { $0.replacingOccurrences(of: $1, with: "") })
        }
        try IPAPackager.check(plan, importedFolder: importedFolder)
        let times = cache.map { BuildTimes.file(for: importedFolder.lastPathComponent, platform: plan.platform.name, in: $0.folder) }
        progress.begin(plan, times: BuildTimes(file: times), tools: cache?.tools ?? "", reuses: cache.map { !$0.isClean } ?? false, root: importedFolder.path, url: url)
        defer { if let times { progress.learned.save(to: times) } }
        let minimumOS = plan.minimumOS
        let hasSwift = !plan.swiftFiles.isEmpty || (plan.packageModules.map(\.swiftFiles) + plan.frameworks.map(\.swiftFiles)).contains { !$0.isEmpty }
        if hasSwift && !engine.hasSwift { throw ImportError("This copy of PocketBuild has no Swift compiler") }
        let watch = hasSwift ? MemoryWatch(log) : nil
        defer { watch?.stop() }

        // An extension uses the same packages and frameworks as the app, so each is compiled once: the object files, by name.
        var products = Products(), made: [String: [String]] = [:], packageMinimums: [String: String] = [:]
        func objects(for program: BuildPlan) -> [String] {
            (program.packageModules.map { "Package " + $0.name } + program.frameworks.map { "Framework " + $0.target }).flatMap { made[$0] ?? [] }
        }
        func make(_ name: String, _ work: () throws -> Void) throws {
            guard made[name] == nil else { return }
            try progress.checkCancellation()
            let before = products.objects.count
            try work()
            made[name] = Array(products.objects[before...])
        }

        var macros: [PackageMacro] = []
        for macro in ([plan] + plan.extensions).flatMap(\.packageMacros) where !macros.contains(where: { $0.name == macro.name }) { macros.append(macro) }
        memory.macros = try makeMacros(macros, url: url, scratch: scratch, log: log, tidy: tidy)

        // The app's code for Siri can be in a different part of the project than the file that describes it.
        let hasIntents = plan.resources.contains { $0.hasSuffix(".intentdefinition") }
        let intentCode = !hasIntents ? [] : ([plan] + plan.frameworks).flatMap(\.swiftFiles).compactMap { try? String(contentsOf: url($0), encoding: .utf8) }.filter { $0.contains("Intent") }
        let modules = scratch.appendingPathComponent("Modules")
        func makeParts(of program: BuildPlan, minimumOS: String) throws {
            for path in program.libraries { try products.add(PrebuiltLibrary(url(path))) }
            for (number, module) in program.packageModules.enumerated() {
                try make("Package " + module.name) {
                    log("Package \(module.name) (\(number + 1) of \(program.packageModules.count))\n")
                    let least = Self.minimumOS(of: module, app: minimumOS, made: packageMinimums)
                    packageMinimums[module.name] = least
                    try Self.timed(log) { try build(module, minimumOS: least, url: url, scratch: scratch, products: &products, log: tidy) }
                }
            }
            for (number, framework) in program.frameworks.enumerated() {
                try make("Framework " + framework.target) {
                    log("Framework \(framework.target) (\(number + 1) of \(program.frameworks.count))\n")
                    try compile(framework, isFramework: true, intentCode: intentCode, minimumOS: minimumOS, importedFolder: importedFolder,
                                scratch: scratch.appendingPathComponent("Framework " + framework.target.replacingOccurrences(of: "/", with: "-")), modules: modules, products: &products, log: log, tidy: tidy)
                }
            }
        }
        /// Describes the App Intents in a program's own code and in the packages and frameworks that are part of it.
        func describeIntents(_ products: Products, minimumOS: String) throws -> [String: Data] {
            let values = try products.objects.map(Self.intentValues).filter { files.fileExists(atPath: $0) }.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
            guard !values.isEmpty else { return [:] }
            let metadata = try IntentsMetadata(values: values, minimumOS: minimumOS)
            for problem in metadata.problems { log("  Shortcuts and Siri won't know \(problem)\n") }
            return metadata.files
        }

        try makeParts(of: plan, minimumOS: minimumOS)
        var own = products
        try compile(plan, isFramework: false, intentCode: intentCode, minimumOS: minimumOS, importedFolder: importedFolder, scratch: scratch,
                    modules: modules, products: &own, log: log, tidy: tidy)
        let program = scratch.appendingPathComponent("program")
        try link(plan, own, minimumOS: minimumOS, importedFolder: importedFolder, to: program, log: log, tidy: tidy)

        var intents = [plan.target: try describeIntents(own, minimumOS: minimumOS)]
        var extensions: [String: URL] = [:], embedded = own.embedded, leftOut: [String] = []
        for (number, part) in plan.extensions.enumerated() {
            log("Extension \(part.target) (\(number + 1) of \(plan.extensions.count))\n")
            do {
                if let obstacle = Self.obstacle(for: part, sdk: sdk, leavingOut: leftOutLibraries, added: AddedLibraries.folder(in: importedFolder, for: plan.platform)) { throw ImportError(obstacle) }
                // It can't be for an older iOS than the app, whose compiled frameworks it uses.
                let least = part.minimumOS.compare(minimumOS, options: .numeric) == .orderedDescending ? part.minimumOS : minimumOS
                let folder = scratch.appendingPathComponent("Extension \(number)"), program = folder.appendingPathComponent("program")
                try makeParts(of: part, minimumOS: least)
                var own = products
                own.objects = objects(for: part)
                try compile(part, isFramework: false, intentCode: intentCode, minimumOS: least, importedFolder: importedFolder, scratch: folder,
                            modules: modules, products: &own, log: log, tidy: tidy)
                try link(part, own, minimumOS: least, importedFolder: importedFolder, to: program, log: log, tidy: tidy)
                intents[part.target] = try describeIntents(own, minimumOS: least)
                extensions[part.target] = program
                embedded += own.embedded.filter { !embedded.contains($0) }
            } catch {
                try progress.checkCancellation()
                log("\(error)\n")
                leftOut.append(part.target)
            }
        }

        embedded = try completed(embedded, for: [program] + extensions.sorted { $0.key < $1.key }.map(\.value), log: log)
        try progress.checkCancellation()
        log("Packaging\n")
        if ownCompiler != nil, OwnCompiler.isNeeded(by: plan) { log("Copying this PocketBuild's compiler into the new version\n") }
        let skipped = try Self.timed(log) {
            try progress.runPackaging {
                try IPAPackager.package(plan, importedFolder: importedFolder, executable: program, frameworks: embedded, extensions: extensions, intents: intents,
                                        compiler: ownCompiler, to: output)
            }
        }
        for skipped in skipped {
            log("  Left out: \(skipped)\n")
        }
        if !leftOut.isEmpty { log("The app was built WITHOUT \(leftOut.joined(separator: ", ")). See above for why.\n") }
        if memory.reused > 0 { log("Reused \(memory.reused) \(memory.reused == 1 ? "part" : "parts") from earlier, because nothing changed there\n") }
        if let watch { log("  Most memory used: \(watch.peak >> 20) MB\n") }
        progress.finish()
        log(String(format: "Done in %.1f seconds\n", Date().timeIntervalSince(start)))
    }

    /// Says how long something took, if that was long enough to notice.
    static func timed<Result>(_ log: (String) -> Void, _ work: () throws -> Result) rethrows -> Result {
        let start = Date()
        defer {
            let time = Date().timeIntervalSince(start)
            if time >= 1 { log(String(format: "  Took %.1f seconds\n", time)) }
        }
        return try work()
    }

    /// Joins everything that was compiled for the app or an extension into a program.
    private func link(_ plan: BuildPlan, _ products: Products, minimumOS: String, importedFolder: URL, to program: URL, log: (String) -> Void,
                      tidy: @escaping (String) -> Void) throws {
        try progress.checkCancellation()
        log("Linking\n")
        final class Text: @unchecked Sendable { var text = "" }
        var arguments = [
            "-arch", "arm64", "-platform_version", plan.platform.shortName, minimumOS, PhoneSDK.version(of: sdk) ?? "17.0", "-headerpad", "0x1000", "-dead_strip",
            "-syslibroot", sdk.path, "-o", program.path,
        ] + products.objects + ["-L" + sdk.appendingPathComponent("usr/lib/swift").path, "-lSystem", "-lobjc"]
        let added = AddedLibraries.folder(in: importedFolder, for: plan.platform)
        if FileManager.default.fileExists(atPath: added.path) { arguments.append("-L" + added.path) }
        arguments += products.linkerArguments + plan.linkerArguments
        var leftOut: [String] = []
        for part in [plan] + plan.frameworks {
            let missing = Set(Self.missingLibraries(for: part, sdk: sdk, added: added)).intersection(leftOutLibraries).map { "-l" + $0 }
            leftOut += missing.filter { !leftOut.contains($0) }
            arguments += Self.linkerFlags(part.settings["OTHER_LDFLAGS"] ?? "").filter { !missing.contains($0) }
        }
        // Where to look for libraries, in the same order as Xcode: first in iOS and then in the app.
        for place in ["/usr/lib/swift", "@executable_path/Frameworks"] + (plan.isExtension ? ["@executable_path/../../Frameworks"] : []) { arguments += ["-rpath", place] }
        if plan.isExtension {
            // iOS starts an extension in its own way, and that then looks for the main function by name if there is one.
            arguments += ["-e", "_NSExtensionMain", "-framework", "Foundation", "-dead_strip_dylibs"]
            if products.hasMain { arguments += ["-u", "_main"] }
        }
        if !leftOut.isEmpty {
            // Linking says which functions are missing. Only ones that the project's own headers mention can be from a missing library.
            let messages = Text()
            if engine.link(arguments + ["--error-limit=0"], log: { messages.text += $0 }) { return }
            let declared = Self.declaredNames(in: importedFolder)
            let names = Self.undefinedNames(in: messages.text).filter(declared.contains)
            if !names.isEmpty {
                let source = program.deletingLastPathComponent().appendingPathComponent("PocketBuildMissing.c"), object = source.deletingPathExtension().appendingPathExtension("o").path
                try Data(names.map { "long \($0)(void) { return 0; }\n" }.joined().utf8).write(to: source)
                guard engine.clang(clangArguments(source, minimumOS: minimumOS, object: object, arc: false, extra: ["-fno-builtin", "-w"]), log: tidy) else {
                    throw ImportError("The stand-ins for the missing library didn't compile")
                }
                arguments.append(object)
            }
            log("  Built WITHOUT \(leftOut.map { "lib" + $0.dropFirst(2) }.joined(separator: ", ")). These functions do nothing, so what needs them won't work: \(names.joined(separator: ", "))\n")
        }
        let worked = Self.timed(log) {
            let messages = Text()
            if engine.link(arguments, log: { messages.text += $0 }) { tidy(messages.text); return true }
            let marks = Self.missingMarks(in: messages.text)
            guard !marks.isEmpty else { tidy(messages.text); return false }
            // Libraries that were made with Xcode can ask for its extra files with fixes for older versions of iOS, by using a name that's only
            // there for that. The fixes themselves aren't needed to run, so it's enough that the name exists.
            let source = program.deletingLastPathComponent().appendingPathComponent("PocketBuildMarks.c"), object = source.deletingPathExtension().appendingPathExtension("o").path
            let code = marks.enumerated().map { "void mark\($0)(void) __asm__(\"\($1)\");\nvoid mark\($0)(void) {}\n" }.joined()
            guard (try? Data(code.utf8).write(to: source)) != nil,
                  engine.clang(clangArguments(source, minimumOS: minimumOS, object: object, arc: false, extra: ["-w"]), log: tidy) else { tidy(messages.text); return false }
            return engine.link(arguments + [object], log: tidy)
        }
        guard worked else { throw ImportError("The program couldn't be linked") }
    }

    /// Names that Swift only uses to make sure that a library is linked, for libraries that aren't there.
    static func missingMarks(in messages: String) -> [String] {
        Set(messages.matches(of: #/undefined symbol: (__swift_FORCE_LOAD_\$_[A-Za-z0-9_]+)/#).map { String($0.1) }).sorted()
    }

    /// C functions that a program uses but doesn't have.
    static func undefinedNames(in messages: String) -> [String] {
        Set(messages.matches(of: #/undefined symbol: _?([A-Za-z_][A-Za-z0-9_]*)/#).map { String($0.1) }).sorted()
    }

    /// Every word in the project's own headers.
    static func declaredNames(in folder: URL) -> Set<String> {
        var result: Set<String> = []
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        while let file = found?.nextObject() as? URL {
            if file.lastPathComponent == PackageDownloader.folderName { found?.skipDescendants(); continue }
            guard file.pathExtension.lowercased() == "h", let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            result.formUnion(text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
        }
        return result
    }

    /// Compiles the app's own code, or one of the project's frameworks.
    private func compile(_ plan: BuildPlan, isFramework: Bool, intentCode: [String], minimumOS: String, importedFolder: URL, scratch: URL, modules: URL,
                         products: inout Products, log: @escaping (String) -> Void, tidy: @escaping (String) -> Void) throws {
        let files = FileManager.default
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        func url(_ path: String) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path) }
        let settings = plan.settings, root = URL(fileURLWithPath: settings["SRCROOT"] ?? importedFolder.path)
        func folders(_ key: String) -> [String] {
            Self.words(settings[key] ?? "").map { folder in
                // Some projects look inside Apple's SDK themselves, for example for libxml2.
                let name = Platform.current.sdkName
                if folder.hasPrefix(name + "/usr/") { return sdk.path + folder.dropFirst(name.count) }
                return folder.hasPrefix("/usr/include") ? sdk.path + folder : folder
            }.map { $0.hasPrefix("/") ? $0 : root.appendingPathComponent($0).standardizedFileURL.path }
                .map { $0.hasSuffix("/**") ? String($0.dropLast(3)) : $0 }
        }
        products.libraryFolders += folders("LIBRARY_SEARCH_PATHS")
        products.frameworkFolders += folders("FRAMEWORK_SEARCH_PATHS")
        var search = products.headerArguments
        for folder in folders("HEADER_SEARCH_PATHS") + folders("USER_HEADER_SEARCH_PATHS") { search += ["-I", folder] }
        let own = Set(plan.clangFiles.map { url($0).deletingLastPathComponent().path }).sorted()
        for folder in own + plan.headerFolders.map({ url($0).path }).filter({ !own.contains($0) }) { search += ["-iquote", folder, "-I", folder] }
        let flags = Self.clangFlags(Self.words(settings["OTHER_CFLAGS"] ?? ""))
        let defines = Self.words(settings["GCC_PREPROCESSOR_DEFINITIONS"] ?? "").map { "-D" + $0 } + flags.arguments
        // Without these, C++ files get the ones for C.
        let plusFlags = settings["OTHER_CPLUSPLUSFLAGS"].map { Self.clangFlags(Self.words($0).filter { $0 != "$(OTHER_CFLAGS)" }) }
        let moduleName = plan.moduleName, soFar = products
        func context() -> [String] { memory?.context(for: importedFolder, with: soFar) ?? [] }

        // A framework's public headers are found as <Name/Header.h>, and describe its Objective-C code to Swift.
        let publicFolder = modules.appendingPathComponent(moduleName)
        if isFramework {
            try files.createDirectory(at: publicFolder, withIntermediateDirectories: true)
            if let pod = plan.pod {
                search += try preparePod(pod, module: moduleName, modules: modules, scratch: scratch, url: url)
                for folder in Set(pod.publicPlaces.values.map { $0.split(separator: "/").first.map(String.init) ?? "" }) { products.podFolders.append(modules.appendingPathComponent(folder).path) }
                products.podFolders.sort()
            }
            for path in plan.pod == nil ? plan.publicHeaders : [] {
                let copy = publicFolder.appendingPathComponent(url(path).lastPathComponent)
                try? files.removeItem(at: copy)
                try files.copyItem(at: url(path), to: copy)
            }
            products.addSwift(folder: modules)
            if !plan.publicHeaders.isEmpty {
                let map = publicFolder.appendingPathComponent("module.modulemap")
                if !files.fileExists(atPath: map.path) { try Data(Self.moduleMap(name: moduleName, headers: publicFolder).utf8).write(to: map) }
                products.addHeaders(modules, moduleMap: map)
                search += products.headerArguments
            }
        }

        // Swift goes first, because Objective-C can use a header that describes the Swift code.
        if !plan.swiftFiles.isEmpty {
            let object = scratch.appendingPathComponent("swift.o").path
            let sources = try swiftSources(plan, importedFolder: importedFolder, scratch: scratch, code: intentCode)
            var extra = products.swiftArguments, outputs: [String] = []
            if isFramework {
                outputs.append(modules.appendingPathComponent(moduleName + ".swiftmodule").path)
                extra += ["-emit-module-path", modules.appendingPathComponent(moduleName + ".swiftmodule").path]
                if !plan.publicHeaders.isEmpty { extra.append("-import-underlying-module") }
            }
            if let header = settings["SWIFT_OBJC_BRIDGING_HEADER"], !header.isEmpty {
                extra += ["-import-objc-header", header.hasPrefix("/") ? header : root.appendingPathComponent(header).path]
                extra += (search + defines).flatMap { ["-Xcc", $0] }
            }
            for name in Self.words(settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] ?? "") { extra += ["-D", name] }
            extra += Self.swiftSettings(settings, language: Self.languageMode(plan.swiftVersion))
            let flags = Self.words(settings["OTHER_SWIFT_FLAGS"] ?? "")
            for (flag, name) in zip(flags, flags.dropFirst()) where flag == "-D" { extra += ["-D", name] }
            for flag in flags where flag.hasPrefix("-D") && flag.count > 2 { extra += ["-D", String(flag.dropFirst(2))] }
            if plan.clangFiles.contains(where: { ["m", "mm"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }) {
                let headers = isFramework ? publicFolder : scratch.appendingPathComponent("Headers")
                try files.createDirectory(at: headers, withIntermediateDirectories: true)
                let name = settings["SWIFT_OBJC_INTERFACE_HEADER_NAME"] ?? "\(moduleName)-Swift.h"
                outputs.append(headers.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent).path)
                extra += ["-emit-objc-header-path", outputs[outputs.count - 1]]
                search += ["-I", headers.path]
            }
            let texts = sources.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            // With this, Swift is so strict that it can't use some of Apple's own frameworks, such as CoreNFC. It's only needed for code that
            // asks for a version of iOS in the way that's just for extensions.
            if plan.isExtension, texts.contains(where: { $0.contains("ApplicationExtension") }) { extra.append("-application-extension") }
            if texts.contains(where: { $0.contains("AppIntents") }) { extra += try intentArguments(object: object) }
            if !isFramework {
                products.hasMain = sources.contains { $0.hasSuffix("/main.swift") } || texts.contains { $0.contains("@main") && SourceScanner.strip($0).contains(#/@main\b/#) }
            }
            let arguments = swiftArguments(module: moduleName, language: Self.languageMode(plan.swiftVersion),
                                           files: sources, minimumOS: minimumOS, object: object, extra: extra)
            let result = Self.timed(log) {
                compileSwift(arguments, sources: sources, context: products.fingerprints + context(), outputs: outputs, object: object, willCompile: {
                    log("Compiling \(plan.swiftFiles.count) Swift \(plan.swiftFiles.count == 1 ? "file" : "files")\n")
                }, log: tidy)
            }
            products.fingerprints.append(result.key)
            guard result.worked else { throw ImportError(isFramework ? "The framework \(plan.target) didn't compile" : "The Swift code didn't compile") }
            products.objects += swiftObjects(object, files: sources.count)
        }

        // UIKit can't find the asset catalog's colors by itself, or images that are more than a picture.
        if !isFramework {
            let assets = try plan.assets(importedFolder: importedFolder, includingIcon: false)
            if assets.needsLookup || plan.usesUIKit && !assets.colorValues.isEmpty {
                let source = scratch.appendingPathComponent("PocketBuildColors.c"), object = scratch.appendingPathComponent("colors.o").path
                try Data(assets.colorLookupSource().utf8).write(to: source)
                guard engine.clang(clangArguments(source, minimumOS: minimumOS, object: object, arc: false, extra: []), log: tidy) else {
                    throw ImportError("The asset catalog didn't compile")
                }
                products.objects.append(object)
            }
        }

        // The names of shared folders belong to whoever wrote the app, so someone else's signature has a different one.
        if !isFramework, usesAppGroups(plan, importedFolder: importedFolder) {
            let source = scratch.appendingPathComponent("PocketBuildGroups.c"), object = scratch.appendingPathComponent("groups.o").path
            try Data(AppGroups.source.utf8).write(to: source)
            guard engine.clang(clangArguments(source, minimumOS: minimumOS, object: object, arc: false, extra: []), log: tidy) else {
                throw ImportError("The code for shared folders didn't compile")
            }
            products.objects.append(object)
        }

        // Code can look for a framework by its name.
        if !isFramework, let code = FrameworkBundles.source(for: plan.frameworks.map(\.bundleID)) {
            let source = scratch.appendingPathComponent("PocketBuildFrameworks.c"), object = scratch.appendingPathComponent("frameworks.o").path
            try Data(code.utf8).write(to: source)
            guard engine.clang(clangArguments(source, minimumOS: minimumOS, object: object, arc: false, extra: []), log: tidy) else {
                throw ImportError("The code for finding frameworks didn't compile")
            }
            products.objects.append(object)
        }

        // A framework's own files read its headers directly, so that they see the one that describes its Swift code.
        if isFramework { search += ["-fmodule-name=" + moduleName, "-Wno-incomplete-umbrella"] }
        if let prefix = settings["GCC_PREFIX_HEADER"], !prefix.isEmpty {
            search += ["-include", prefix.hasPrefix("/") ? prefix : root.appendingPathComponent(prefix).path]
        }
        if plan.isExtension { search.append("-fapplication-extension") }
        // The header that describes the Swift code is there now.
        let headers = plan.clangFiles.isEmpty ? [] : context()
        for (number, file) in plan.clangFiles.enumerated() {
            // Files in different folders can share a name.
            let object = scratch.appendingPathComponent("\(number).o").path
            let own = Self.clangFlags((plan.fileFlags[file] ?? []).flatMap(Self.words))
            let isCPlusPlus = Self.isCPlusPlus(url(file)), arc = own.arc ?? (isCPlusPlus ? plusFlags?.arc : nil) ?? flags.arc ?? (settings["CLANG_ENABLE_OBJC_ARC"] == "YES")
            var language: [String] = []
            if let standard = settings[isCPlusPlus ? "CLANG_CXX_LANGUAGE_STANDARD" : "GCC_C_LANGUAGE_STANDARD"],
               !["", "compiler-default"].contains(standard) { language.append("-std=" + standard) }
            // Lets code that counts references itself have weak ones. Automatic counting always has them.
            if !arc, settings["CLANG_ENABLE_OBJC_WEAK"] == "YES" { language.append("-fobjc-weak") }
            guard compile(url(file), minimumOS: minimumOS, object: object, arc: arc,
                          extra: search + language + defines + (isCPlusPlus ? plusFlags?.arguments ?? [] : []) + own.arguments, context: headers,
                          willCompile: { log("Compiling \(url(file).lastPathComponent) (\(number + 1) of \(plan.clangFiles.count))\n") }, log: tidy) else { throw ImportError("\(url(file).lastPathComponent) didn't compile") }
            products.objects.append(object)
            products.hasCPlusPlus = products.hasCPlusPlus || Self.isCPlusPlus(url(file))
        }
    }

    /// Whether an app shares files or settings with its extensions.
    private func usesAppGroups(_ plan: BuildPlan, importedFolder: URL) -> Bool {
        ([plan] + plan.frameworks).flatMap { $0.swiftFiles + $0.clangFiles }.contains { path in
            guard let data = try? Data(contentsOf: path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path)) else { return false }
            return AppGroups.areUsed(in: String(decoding: data, as: UTF8.self))
        }
    }

    /// Puts a pod's headers where code expects them, and returns the arguments for compiling the pod itself.
    private func preparePod(_ pod: PodDetails, module: String, modules: URL, scratch: URL, url: (String) -> URL) throws -> [String] {
        let files = FileManager.default, folder = modules.appendingPathComponent(module), everything = scratch.appendingPathComponent("Headers")
        func place(_ headers: [String: String], in folder: URL) throws {
            for (path, name) in headers.sorted(by: { $0.key < $1.key }) {
                // Links, because the compiler has to notice that a header it finds in two places is the same one.
                let link = folder.appendingPathComponent(name)
                try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? files.removeItem(at: link)
                try files.createSymbolicLink(at: link, withDestinationURL: url(path))
            }
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try place(pod.publicPlaces, in: modules)
        try place(pod.privatePlaces, in: everything)
        if !pod.publicPlaces.isEmpty {
            let map = folder.appendingPathComponent("module.modulemap")
            if let own = pod.moduleMap, let data = try? Data(contentsOf: url(own)) {
                try Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "framework module", with: "module").utf8).write(to: map)
            } else {
                let umbrella = folder.appendingPathComponent("\(module)-umbrella.h")
                let list = Set(pod.publicPlaces.values).sorted().map { "#import \"" + ($0.hasPrefix(module + "/") ? String($0.dropFirst(module.count + 1)) : "../" + $0) + "\"\n" }
                try Data(("#ifdef __OBJC__\n#import <UIKit/UIKit.h>\n#endif\n\n" + list.joined()).utf8).write(to: umbrella)
                // The header that describes a pod's Swift code asks for this one.
                let main = folder.appendingPathComponent(module + ".h")
                if !files.fileExists(atPath: main.path) { try Data("#import \"\(umbrella.lastPathComponent)\"\n".utf8).write(to: main) }
                try Data("module \(module) {\n    umbrella header \"\(umbrella.path)\"\n    export *\n    module * { export * }\n}\n".utf8).write(to: map)
            }
        }
        let prefix = scratch.appendingPathComponent("Prefix.pch")
        try Data(pod.prefix.utf8).write(to: prefix)
        return ["-I", everything.path, "-include", prefix.path]
    }

    /// iOS writes its own messages to the same place as the compiler, such as
    /// "2026-01-31 10:20:30.123 PocketBuild[12:345] …", so those lines are left out.
    static func withoutSystemMessages(_ text: String) -> String {
        // Packages often have headers that aren't in their list, and there's a long warning for each. It doesn't matter for building.
        let headers = #"(?:^<module-includes>:\d+:\d+: note: in file included from <module-includes>:\d+:\n[^\n]*\n[^\n]*\n)?^[^\n]*: warning: umbrella header for module '[^\n]*' does not include header '[^\n]*\n[^\n]*\n *\^\n?"#
        let text = text.contains("umbrella header for module") ? text.replacingOccurrences(of: "(?m)" + headers, with: "", options: .regularExpression) : text
        let pattern = #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+[^ ]* [^\n\[]+\[\d+:\d+\][^\n]*(\n|$)"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    /// Names that generated code shouldn't declare again.
    static func usedNames(in code: String) -> [String] {
        let values = #/(?:static|class)\s+(?:(?:weak|unowned|lazy|override|final|public|private|fileprivate|internal|package|nonisolated)(?:\(\w+\))?\s+)*(?:let|var)\s+`?(\w+)/#
        var names = code.matches(of: values).map { String($0.output.1) }
        // Types inside other ones. An ordinary type isn't in the way, unless it's one of the two for catalogs.
        let types = #/(?m)^([ \t]*)(?:[@\w().]+[ \t]+)*?(?:struct|class|enum|actor|protocol|typealias)[ \t]+`?(\w+)/#
        for match in code.matches(of: types) where !match.output.1.isEmpty || ["ImageResource", "ColorResource"].contains(match.output.2) { names.append(String(match.output.2)) }
        // Code that makes one of these itself has a type of its own in mind.
        if code.contains(#/\bImageResource\s*\(/#) { names.append("ImageResource") }
        return names
    }

    /// The files to compile. Ones that need changes are copied, so the project itself stays as it was.
    func swiftSources(_ plan: BuildPlan, importedFolder: URL, scratch: URL, code: [String] = []) throws -> [String] {
        let prepared = scratch.appendingPathComponent("Prepared")
        func save(_ text: String, as path: String) throws -> String {
            let file = prepared.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            return file.path
        }
        let sdkSwift = PhoneSDK.swift(in: sdk)
        var result: [String] = [], names: Set<String> = []
        for path in plan.swiftFiles {
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : importedFolder.appendingPathComponent(path)
            guard let data = try? Data(contentsOf: file) else { throw ImportError("Can't read \(path)") }
            names.formUnion(Self.usedNames(in: String(decoding: data, as: UTF8.self)))
            if !path.hasPrefix("/"), let text = BuildPlan.prepared(String(decoding: data, as: UTF8.self), hasShaders: !plan.shaders.isEmpty, sdkSwift: sdkSwift) {
                result.append(try save(text, as: path))
            } else { result.append(file.path) }
        }
        if !plan.shaders.isEmpty { result.append(try save(Shaders.swiftSource, as: "PocketBuildShaders.swift")) }
        // An app's list includes its frameworks' models, but each class belongs to one module.
        let shared = Set(plan.frameworks.flatMap(\.resources))
        for file in try BuildPlan.dataModelSources(plan.resources.filter { !shared.contains($0) }, importedFolder: importedFolder) {
            result.append(try save(file.text, as: "DataModels/\(file.name)"))
        }
        if plan.settings["COREML_CODEGEN_LANGUAGE"] != "None" {
            for file in try BuildPlan.machineModelSources(plan.resources.filter { !shared.contains($0) }, importedFolder: importedFolder) {
                result.append(try save(file.text, as: "Models/\(file.name)"))
            }
        }
        for file in try plan.intentSources(plan.resources.filter { !shared.contains($0) }, importedFolder: importedFolder, code: code) {
            result.append(try save(file.text, as: "Intents/\(file.name)"))
        }
        let assets = try plan.assets(importedFolder: importedFolder, includingIcon: false)
        if assets.needsSwiftSource {
            // The engine adds an older version of the code for images if there's a file named PocketBuildAssets.swift.
            // Xcode adds these names to new projects only, so older ones may have their own.
            let isOn = plan.settings["ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS"]
            let used = isOn == "YES" ? names.intersection(["ImageResource", "ColorResource"]) : names
            if plan.imports.contains("SwiftUI") { result.append(try save(assets.swiftSource(skipping: used, extendingImages: isOn == "YES"), as: "PocketBuildAssetNames.swift")) }
            else if plan.imports.contains("UIKit") { result.append(try save(assets.uiKitSource(extending: isOn != "NO", skipping: used), as: "PocketBuildAssetNames.swift")) }
        }
        return result
    }

    /// Compiles all the files together, which uses less memory than one at a time and needs no helper programs.
    func swiftArguments(module: String, language: String, files: [String], minimumOS: String, object: String, extra: [String]) -> [String] {
        var arguments = [
            "-c", "-target", Platform.current.triple(minimumOS), "-sdk", sdk.path, "-resource-dir", swiftResources.path,
            "-module-name", module, "-module-cache-path", moduleCache.path, "-swift-version", language,
            // The helper code for older versions of iOS comes with Xcode, not with the SDK.
            "-runtime-compatibility-version", "none",
            "-O", "-enable-objc-interop", "-diagnostic-style", "llvm", "-no-color-diagnostics",
        ]
        if let version = PhoneSDK.version(of: sdk) { arguments += ["-target-sdk-version", version] }
        for macro in memory?.macros ?? [] { arguments += ["-load-plugin-library", macro.path] }
        // Only main.swift may have code outside functions.
        if !files.contains(where: { $0.hasSuffix("/main.swift") }) { arguments.append("-parse-as-library") }
        for module in ["_Concurrency", "_StringProcessing"] where !Self.hasModule(module, in: sdk) {
            arguments.append(module == "_Concurrency" ? "-disable-implicit-concurrency-module-import" : "-disable-implicit-string-processing-module-import")
        }
        let objects = swiftObjects(object, files: files.count)
        // The files are still compiled together, but each has its own result, so several cores can work on them.
        if objects.count > 1 { arguments += ["-num-threads", String(cores)] }
        return arguments + extra + files + objects.flatMap { ["-o", $0] }
    }

    /// What Swift files are compiled to. The first one has the name that's asked for.
    func swiftObjects(_ object: String, files: Int) -> [String] {
        guard cores > 1, files > 1 else { return [object] }
        return [object] + (1..<files).map { object.dropLast(2) + ".\($0).o" }
    }

    /// Where the compiler writes what it knows about App Intents, next to the object file.
    static func intentValues(object: String) -> String { object + ".values.json" }

    func intentArguments(object: String) throws -> [String] {
        let protocols = object + ".protocols.json"
        try JSONSerialization.data(withJSONObject: IntentsMetadata.protocols).write(to: URL(fileURLWithPath: protocols))
        return ["-emit-const-values-path", Self.intentValues(object: object), "-const-gather-protocols-file", protocols]
    }

    /// The compiler takes 4, 4.2, 5 or 6, but projects say "5.0" or even "5.9".
    static func languageMode(_ version: String) -> String {
        if version.hasPrefix("4.2") { return "4.2" }
        return ["4", "5", "6"].first { version.hasPrefix($0) } ?? "5"
    }

    /// How much memory this app uses now, and how much more iOS allows, in bytes. iOS closes apps that use too much.
    static func memoryUse() -> (used: Int, left: Int)? {
        #if os(iOS)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? (Int(info.phys_footprint), Int(os_proc_available_memory())) : nil
        #else
        return nil
        #endif
    }

    /// Compilers need more stack than iOS gives background threads.
    public static func runWithLargeStack(_ work: @escaping () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let thread = Thread {
                do { try work(); continuation.resume() } catch { continuation.resume(throwing: error) }
            }
            // Apple's modules import each other many levels deep.
            thread.stackSize = 64 << 20
            // Someone is waiting for it, so the fast cores can be used.
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}
