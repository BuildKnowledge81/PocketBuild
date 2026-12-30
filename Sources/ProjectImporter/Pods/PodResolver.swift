import Foundation

/// What a pod needs beyond what the project's own frameworks have.
public struct PodDetails: Codable, Equatable {
    /// Where headers go, such as "SDWebImage/SDWebImage.h", by their path. Other code only sees the public ones.
    public var publicPlaces: [String: String] = [:]
    public var privatePlaces: [String: String] = [:]
    /// A module map that the pod brings itself.
    public var moduleMap: String?
    /// Code that goes before every C and Objective-C file.
    public var prefix = ""
}

/// Works out which pods an app needs, what to download for them, and how to compile each one.
struct PodResolver {
    /// In the order they need compiling.
    private(set) var plans: [BuildPlan] = []
    private(set) var downloads: [PackageDownload] = []
    private(set) var missing: [String] = []
    private(set) var problems: [String] = []

    /// Where pods and their descriptions are kept.
    static let folderName = PackageDownloader.folderName + "/pods"

    private struct Found { let spec: Podspec; let folder: URL }
    private let podfile: Podfile, minimumOS: String, base: URL
    private let sources: [String: [String: String]]
    private var rules: [String: Set<String>] = [:], tooNew: [String: Set<String>] = [:]
    private var found: [String: Found] = [:], parts: [String: [[[String: Any]]]] = [:], links: [String: [String]] = [:], visited: Set<String> = []

    init(_ pods: [Podfile.Pod], podfile: Podfile, minimumOS: String, importedFolder: URL) {
        (self.podfile, self.minimumOS) = (podfile, minimumOS)
        base = importedFolder.standardizedFileURL
        sources = Dictionary(pods.filter { !$0.source.isEmpty }.map { (Podfile.mainName($0.name), $0.source) }, uniquingKeysWith: { a, _ in a })
        for pod in pods { rules[Podfile.mainName(pod.name), default: []].formUnion(pod.rules) }
        // Pods found later can limit the versions of earlier ones, so start again until nothing changes.
        for _ in 0..<20 {
            let before = (rules, tooNew)
            (downloads, missing, problems, found, parts, links, visited) = ([], [], [], [:], [:], [:], [])
            for pod in pods { visit(pod.name) }
            if before.0 == rules && before.1 == tooNew { break }
        }
        guard downloads.isEmpty, missing.isEmpty else { return }
        var done: Set<String> = []
        func add(_ name: String) {
            guard done.insert(name).inserted else { return }
            for other in links[name] ?? [] { add(other) }
            if let plan = plan(for: name) { plans.append(plan) }
        }
        for pod in pods { add(Podfile.mainName(pod.name)) }
    }

    private mutating func report(_ problem: String) { if !problems.contains(problem) { problems.append(problem) } }

    private mutating func want(_ download: PackageDownload, for name: String) {
        if !downloads.contains(download) { downloads.append(download) }
        if !missing.contains(name) { missing.append(name) }
    }

    private mutating func visit(_ fullName: String) {
        guard visited.insert(fullName).inserted else { return }
        let name = Podfile.mainName(fullName)
        guard let pod = find(name) else { return }
        guard let chains = pod.spec.parts(for: fullName) else { report("\(name) has no part called \(fullName)"); return }
        for chain in chains {
            let path = chain.compactMap { $0["name"] as? String }.joined(separator: "/")
            guard visited.insert("\n" + path).inserted else { continue }
            parts[name, default: []].append(chain)
            for (other, limits) in Podspec.dependencies(of: chain) {
                let main = Podfile.mainName(other)
                if main != name {
                    rules[main, default: []].formUnion(limits)
                    if links[name]?.contains(main) != true { links[name, default: []].append(main) }
                }
                visit(other)
            }
        }
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func isInside(_ url: URL, _ folder: URL) -> Bool { url.path == folder.path || url.path.hasPrefix(folder.path + "/") }
    private func relative(_ url: URL) -> String { isInside(url, base) ? String(url.path.dropFirst(base.path.count + 1)) : url.path }

    private mutating func find(_ name: String) -> Found? {
        if let known = found[name] { return known }
        guard PackageDownloader.isSafeName(name) else { report("\(name) isn't a usable name"); return nil }
        let result = sources[name].map { listed(name, in: $0) } ?? published(name)
        if let result {
            found[name] = result
            if !Podspec.runsOnPhones(result.spec.attributes) { report("\(name) isn't made for \(Platform.current.name)") }
            for part in result.spec.unreadable { report("\(name): its \(part.replacingOccurrences(of: "_", with: " ")) can't be read") }
        }
        return result
    }

    /// A pod whose place is in the Podfile.
    private mutating func listed(_ name: String, in source: [String: String]) -> Found? {
        var folder: URL, file: URL?
        if let path = source["path"] {
            folder = podfile.folder.appendingPathComponent(path).standardizedFileURL
            if folder.pathExtension == "podspec" || folder.pathExtension == "json" { file = folder; folder.deleteLastPathComponent() }
            guard isInside(folder, base), exists(folder) else { report("\(name) should be in \(path), but that isn't in the project"); return nil }
        } else if let git = source["git"] {
            folder = base.appendingPathComponent("\(Self.folderName)/\(name)")
            let included = podfile.folder.appendingPathComponent("Pods/\(name)")
            if exists(included), exists(included.appendingPathComponent(name + ".podspec")) { folder = included }
            guard exists(folder) else {
                want(PackageDownload(location: git, requirement: Self.requirement(source), folder: relative(folder)), for: name)
                return nil
            }
        } else { report("\(name) comes from a place that isn't supported"); return nil }
        let choices = [file, folder.appendingPathComponent(name + ".podspec.json"), folder.appendingPathComponent(name + ".podspec")].compactMap { $0 }
        guard let file = choices.first(where: exists), let data = try? Data(contentsOf: file) else { report("\(name) has no description (podspec)"); return nil }
        do { return Found(spec: try Podspec(data, isRuby: file.pathExtension != "json"), folder: folder) } catch { report("\(name): \(error)"); return nil }
    }

    private static func requirement(_ source: [String: String]) -> PackageRequirement {
        if let commit = source["commit"] { return .revision(commit) }
        if let tag = source["tag"] { return .tag(tag) }
        return .branch(source["branch"] ?? "HEAD")
    }

    /// A pod from the public list.
    private mutating func published(_ name: String) -> Found? {
        let notes = base.appendingPathComponent(Self.folderName + "/Descriptions"), code = MD5.hex(Data(name.utf8)).prefix(3).map(String.init)
        var version = podfile.versions[name]
        let isLocked = version != nil
        if version == nil {
            let file = notes.appendingPathComponent("versions_\(code.joined(separator: "_")).txt")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                want(PackageDownload(location: "https://cdn.cocoapods.org/all_pods_versions_\(code.joined(separator: "_")).txt", file: relative(file)), for: name)
                return nil
            }
            let line = text.split(separator: "\n").map { $0.split(separator: "/").map(String.init) }.first { $0.first == name }
            guard let line else { report("\(name) isn't in the public list of pods"); return nil }
            let fitting = line.dropFirst().filter { tooNew[name]?.contains($0) != true }.map { PodVersion($0) }.filter { $0.fits(Array(rules[name] ?? [])) }
            guard let best = fitting.max() else { report("\(name) has no version that fits this project"); return nil }
            version = best.text
        }
        guard let version, PackageDownloader.isSafeName(version) else { return nil }
        let file = notes.appendingPathComponent("\(name)-\(version).json")
        guard let data = try? Data(contentsOf: file) else {
            let site = URL(string: "https://raw.githubusercontent.com/CocoaPods/Specs/master/Specs")!
            let place = site.appendingPathComponent((code + [name, version, name + ".podspec.json"]).joined(separator: "/"))
            want(PackageDownload(location: place.absoluteString, file: relative(file)), for: name)
            return nil
        }
        guard let spec = try? Podspec(data, isRuby: false) else { report("\(name): its description can't be read"); return nil }
        if !isLocked, let needed = spec.minimumOS, PodVersion(needed) > PodVersion(minimumOS.isEmpty ? "999" : minimumOS) {
            tooNew[name, default: []].insert(version)
            return published(name)
        }
        // Some projects include the code of their pods.
        let included = podfile.folder.appendingPathComponent("Pods/\(name)").standardizedFileURL
        if exists(included), (try? FileManager.default.contentsOfDirectory(atPath: included.path))?.contains(where: { !$0.hasPrefix(".") }) == true { return Found(spec: spec, folder: included) }
        let folder = base.appendingPathComponent("\(Self.folderName)/\(name)-\(version)").standardizedFileURL
        if !exists(folder) {
            let source = (spec.attributes["source"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
            if let git = source["git"] {
                want(PackageDownload(location: git, requirement: Self.requirement(source), folder: relative(folder)), for: name)
            } else if let http = source["http"], let url = URL(string: http.replacingOccurrences(of: "http://", with: "https://")), url.pathExtension.lowercased() == "zip" {
                want(PackageDownload(location: url.absoluteString, libraryFolder: relative(folder), checksum: source["sha256"]), for: name)
            } else { report("\(name) is offered in a form that isn't supported"); return nil }
        }
        return Found(spec: spec, folder: folder)
    }

    // MARK: Plans

    private mutating func plan(for name: String) -> BuildPlan? {
        guard let pod = found[name], let chains = parts[name] else { return nil }
        let files = PodFiles(folder: pod.folder), root = pod.folder.path + "/"
        func path(_ file: String) -> String { relative(URL(fileURLWithPath: root + file)) }
        func texts(_ names: String..., in chain: [[String: Any]]) -> [String] { Podspec.texts(names, in: chain) }
        let everything = chains.flatMap { $0 }
        let custom = pod.spec.attributes["module_name"] as? String ?? (pod.spec.attributes[Platform.current.shortName] as? [String: Any])?["module_name"] as? String
        // NSObject+Rx becomes NSObject_Rx.
        let module = custom ?? String(name.enumerated().map { $1.isASCII && ($1.isLetter || $1.isNumber && $0 > 0) || $1 == "_" ? $1 : "_" })

        var plan = BuildPlan(project: "Pods", target: name, bundleID: "", minimumOS: minimumOS, swiftVersion: "5.0")
        var details = PodDetails(), code: Set<String> = [], folders: Set<String> = [], resources: [String] = [], prefixes: [String] = []
        var settings: [String: [String]] = [:], imports: Set<String> = [], macros: Set<String> = [], unmatched: [String] = []

        for chain in chains {
            let excluded = files.matching(texts("exclude_files", in: chain))
            func match(_ patterns: [String]) -> Set<String> {
                let result = files.matching(patterns)
                if !patterns.isEmpty, result.isEmpty { unmatched += patterns }
                return result.subtracting(excluded)
            }
            let sources = files.expandingFolders(match(texts("source_files", in: chain)))
            let flags = texts("compiler_flags", in: chain), arc = Podspec.values(["requires_arc"], in: chain).last
            let arcFiles = (arc as? Bool) == nil && arc != nil ? files.expandingFolders(files.matching(Podspec.list(arc))) : nil
            for file in sources {
                let ext = URL(fileURLWithPath: file).pathExtension.lowercased()
                if ext == "swift" { if code.insert(file).inserted { plan.swiftFiles.append(path(file)) } }
                guard ["m", "mm", "c", "cc", "cpp", "cxx", "s"].contains(ext) else { continue }
                if code.insert(file).inserted { plan.clangFiles.append(path(file)) }
                var mine = flags
                if ext == "m" || ext == "mm", (arc as? Bool) == false || arcFiles?.contains(file) == false { mine.append("-fno-objc-arc") }
                if !mine.isEmpty { plan.fileFlags[path(file)] = mine }
            }

            // Every header is public unless the pod says otherwise.
            func isHeader(_ file: String) -> Bool { ["h", "hh", "hpp", "hxx", "def", "inc", "ipp", "tpp"].contains(URL(fileURLWithPath: file).pathExtension.lowercased()) }
            let headers = sources.filter(isHeader), shown = texts("public_header_files", in: chain)
            let hidden = files.matching(texts("private_header_files", "project_header_files", in: chain))
            let open = shown.isEmpty ? headers.subtracting(hidden) : files.expandingFolders(files.matching(shown)).filter(isHeader).subtracting(hidden)
            let place = texts("header_dir", in: chain).last ?? module, mapping = texts("header_mappings_dir", in: chain).last.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
            for file in headers.union(open) {
                folders.insert(String(file.dropLast(URL(fileURLWithPath: file).lastPathComponent.count)))
                let inside = mapping.flatMap { file.hasPrefix($0) ? String(file.dropFirst($0.count)) : nil } ?? URL(fileURLWithPath: file).lastPathComponent
                details.privatePlaces[path(file)] = place + "/" + inside
                if open.contains(file) { details.publicPlaces[path(file)] = place + "/" + inside }
            }

            resources += match(texts("resources", "resource", in: chain))
            for value in Podspec.values(["resource_bundles", "resource_bundle"], in: chain) {
                for (bundle, patterns) in value as? [String: Any] ?? [:] where PackageDownloader.isSafeName(bundle) {
                    let items = files.resources(match(Podspec.list(patterns))).map(path)
                    plan.resourceBundles[bundle + ".bundle"] = Set((plan.resourceBundles[bundle + ".bundle"] ?? []) + items).sorted()
                }
            }
            for library in match(texts("vendored_frameworks", "vendored_framework", "vendored_libraries", "vendored_library", in: chain)).sorted()
            where !plan.libraries.contains(path(library)) { plan.libraries.append(path(library)) }
            for text in texts("prefix_header_contents", in: chain) where !prefixes.contains(text) { prefixes.append(text) }
            for file in files.matching(Podspec.values(["prefix_header_file"], in: chain).compactMap { $0 as? String }) {
                prefixes.append("#include \"\(root + file)\"")
            }
            for value in Podspec.values(["xcconfig", "pod_target_xcconfig", "user_target_xcconfig"], in: chain) {
                for (key, value) in value as? [String: Any] ?? [:] {
                    let text = Podspec.list(value).joined(separator: " ")
                    if !text.isEmpty, settings[key]?.contains(text) != true { settings[key, default: []].append(text) }
                }
            }
        }
        for item in Podspec.texts(["frameworks", "framework"], in: everything) { plan.linkerArguments += ["-framework", item] }
        for item in Podspec.texts(["weak_frameworks", "weak_framework"], in: everything) { plan.linkerArguments += ["-weak_framework", item] }
        for item in Podspec.texts(["libraries", "library"], in: everything) { plan.linkerArguments.append("-l" + item) }

        if plan.swiftFiles.isEmpty, plan.clangFiles.isEmpty, plan.libraries.isEmpty, details.publicPlaces.isEmpty {
            if !unmatched.isEmpty { report(pod.spec.attributes["prepare_command"] != nil ? "\(name) runs a script to get its files" : "The files of \(name) are missing") }
            if resources.isEmpty, plan.resourceBundles.isEmpty { return nil }
        } else if pod.spec.attributes["prepare_command"] != nil, !unmatched.isEmpty { report("\(name) runs a script to get some of its files") }

        for file in plan.swiftFiles {
            guard let data = try? Data(contentsOf: base.file(file)) else { continue }
            let scanned = SourceScanner.scan(String(decoding: data, as: UTF8.self))
            imports.formUnion(scanned.imports)
            macros.formUnion(scanned.macros)
        }
        plan.imports = imports.subtracting([module]).sorted()
        plan.macros = macros.sorted()
        plan.swiftFiles.sort()
        plan.clangFiles.sort()
        // Apple only checks privacy files in the App Store, and every pod has one with the same name.
        plan.resources = files.resources(Set(resources)).filter { !$0.hasSuffix(".xcprivacy") }.map(path)
        plan.headerFolders = folders.sorted().map { path($0) }
        plan.publicHeaders = details.publicPlaces.keys.sorted()
        if let map = Podspec.values(["module_map", "modulemap_file"], in: everything).compactMap({ $0 as? String }).first, files.all.contains(map) { details.moduleMap = path(map) }
        details.prefix = "#ifdef __OBJC__\n#import <UIKit/UIKit.h>\n#else\n#ifndef FOUNDATION_EXPORT\n#if defined(__cplusplus)\n#define FOUNDATION_EXPORT extern \"C\"\n#else\n#define FOUNDATION_EXPORT extern\n#endif\n#endif\n#endif\n"
            + prefixes.map { $0 + "\n" }.joined()
        plan.pod = details

        let languages = Podspec.list(pod.spec.attributes["swift_versions"] ?? pod.spec.attributes["swift_version"]).map { PodVersion($0) }
        plan.swiftVersion = (languages.max() ?? PodVersion("5.0")).text
        var known = ["PODS_TARGET_SRCROOT": pod.folder.path, "SRCROOT": pod.folder.path, "PRODUCT_MODULE_NAME": module, "PRODUCT_NAME": module, "TARGET_NAME": name,
                     "CLANG_ENABLE_OBJC_ARC": "YES", "PODS_ROOT": base.appendingPathComponent(Self.folderName).path, "SDKROOT": Platform.current.sdkName]
        for (key, values) in settings where key != "SRCROOT" {
            guard let key = XcodeProject.phoneKey(key) else { continue }
            var text = (values.joined(separator: " ")).replacingOccurrences(of: "$(inherited)", with: "").replacingOccurrences(of: "${inherited}", with: "")
            // Pods refer to each other's folders the way CocoaPods places them.
            for (other, place) in found where text.contains("PODS_ROOT") {
                for root in ["$(PODS_ROOT)", "${PODS_ROOT}"] {
                    text = text.replacingOccurrences(of: "\(root)/\(other)/", with: place.folder.path + "/").replacingOccurrences(of: "\(root)/\(other)\"", with: place.folder.path + "\"")
                }
            }
            known[key] = [known[key].flatMap { ["PRODUCT_MODULE_NAME", "CLANG_ENABLE_OBJC_ARC", "PRODUCT_NAME"].contains(key) ? nil : $0 }, text].compactMap { $0 }.joined(separator: " ")
        }
        known["GCC_PREPROCESSOR_DEFINITIONS"] = "COCOAPODS=1 " + (known["GCC_PREPROCESSOR_DEFINITIONS"] ?? "")
        known["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "COCOAPODS " + (known["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] ?? "")
        plan.settings = known.mapValues { XcodeProject.expand($0, using: known) }
        return plan
    }
}

/// The files of a pod, found by patterns such as `Sources/**/*.{h,m}`.
struct PodFiles {
    let all: Set<String>
    private let folders: Set<String>

    init(folder: URL) {
        var files: Set<String> = [], folders: Set<String> = []
        func read(_ place: String) {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(place).path)) ?? []) where name != ".git" {
                let path = place + name
                switch (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path))?[.type] as? FileAttributeType {
                case .typeDirectory?: folders.insert(path); read(path + "/")
                case .typeRegular?: files.insert(path)
                case .typeSymbolicLink?:
                    // A link to a file counts as a file, but one to a folder could go around in circles.
                    var isFolder: ObjCBool = false
                    if FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path, isDirectory: &isFolder), !isFolder.boolValue { files.insert(path) }
                default: break
                }
            }
        }
        read("")
        (all, self.folders) = (files, folders)
    }

    func matching(_ patterns: [String]) -> Set<String> {
        var result: Set<String> = []
        for pattern in patterns.flatMap(Self.alternatives) {
            var pattern = pattern
            while pattern.hasPrefix("./") { pattern.removeFirst(2) }
            while pattern.hasSuffix("/") { pattern.removeLast() }
            if all.contains(pattern) || folders.contains(pattern) { result.insert(pattern); continue }
            guard let expression = try? NSRegularExpression(pattern: Self.expression(pattern), options: .caseInsensitive) else { continue }
            for path in all.union(folders) where expression.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil { result.insert(path) }
        }
        return result
    }

    /// A folder stands for the files directly in it.
    func expandingFolders(_ paths: Set<String>) -> Set<String> {
        let chosen = paths.intersection(folders)
        guard !chosen.isEmpty else { return paths }
        return paths.subtracting(chosen).union(all.filter { file in file.lastIndex(of: "/").map { chosen.contains(String(file[..<$0])) } ?? false })
    }

    /// Resources to copy, without ones that are already inside another. Folders of translations are listed file by file.
    func resources(_ paths: Set<String>) -> [String] {
        let whole = paths.filter { folders.contains($0) && !$0.hasSuffix(".lproj") }
        func isInside(_ path: String) -> Bool {
            var parts = path.split(separator: "/")
            while parts.count > 1 {
                parts.removeLast()
                if whole.contains(parts.joined(separator: "/")) { return true }
                if let ext = parts.last?.split(separator: ".").dropFirst().last, XcodeProject.opaqueFolders.contains(ext.lowercased()) { return true }
            }
            return false
        }
        return expandingFolders(paths.subtracting(whole)).union(whole).filter { !isInside($0) && !$0.hasSuffix(".DS_Store") }.sorted()
    }

    /// Writes out {a,b}.
    static func alternatives(_ pattern: String) -> [String] {
        guard let open = pattern.firstIndex(of: "{") else { return [pattern] }
        var depth = 0, pieces: [String] = [], start = pattern.index(after: open)
        for i in pattern[open...].indices {
            switch pattern[i] {
            case "{": depth += 1
            case ",": if depth == 1 { pieces.append(String(pattern[start..<i])); start = pattern.index(after: i) }
            case "}":
                depth -= 1
                if depth == 0 {
                    pieces.append(String(pattern[start..<i]))
                    let rest = pattern[pattern.index(after: i)...]
                    return pieces.flatMap { alternatives(pattern[..<open] + $0.trimmingCharacters(in: .whitespaces) + rest) }
                }
            default: break
            }
        }
        return [pattern]
    }

    private static func expression(_ pattern: String) -> String {
        var result = "^", rest = Substring(pattern)
        while let c = rest.first {
            if rest.hasPrefix("**/") { result += "(?:[^/]+/)*"; rest = rest.dropFirst(3); continue }
            if c == "[", let close = rest.firstIndex(of: "]") {
                let choices = String(rest[rest.index(after: rest.startIndex)..<close]).replacingOccurrences(of: "\\", with: "\\\\")
                result += "[\(choices)]"
                rest = rest[rest.index(after: close)...]
                continue
            }
            switch c {
            case "*": result += "[^/]*"
            case "?": result += "[^/]"
            default: result += NSRegularExpression.escapedPattern(for: String(c))
            }
            rest = rest.dropFirst()
        }
        return result + "$"
    }
}

/// CocoaPods sorts its public list into folders by this old checksum. It isn't used to protect anything.
enum MD5 {
    static func hex(_ data: Data) -> String {
        let shifts = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
        let table = (0..<64).map { UInt32(abs(sin(Double($0 + 1))) * 4_294_967_296) }
        var state: [UInt32] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
        var bytes = [UInt8](data) + [0x80]
        while bytes.count % 64 != 56 { bytes.append(0) }
        let length = UInt64(data.count) * 8
        bytes += (0..<8).map { UInt8(truncatingIfNeeded: length >> (8 * UInt64($0))) }
        for start in stride(from: 0, to: bytes.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 16)
            for i in 0..<64 { words[i / 4] |= UInt32(bytes[start + i]) << UInt32(8 * (i % 4)) }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            for i in 0..<64 {
                let mix: UInt32, index: Int
                switch i / 16 {
                case 0: (mix, index) = ((b & c) | (~b & d), i)
                case 1: (mix, index) = ((d & b) | (~d & c), (5 * i + 1) % 16)
                case 2: (mix, index) = (b ^ c ^ d, (3 * i + 5) % 16)
                default: (mix, index) = (c ^ (b | ~d), (7 * i) % 16)
                }
                let sum = a &+ mix &+ table[i] &+ words[index], shift = UInt32(shifts[i / 16 * 4 + i % 4])
                (a, d, c, b) = (d, c, b, b &+ (sum << shift | sum >> (32 - shift)))
            }
            state = [state[0] &+ a, state[1] &+ b, state[2] &+ c, state[3] &+ d]
        }
        var result = ""
        for word in state {
            for i in 0..<4 { result += String(format: "%02x", Int(word >> UInt32(8 * i)) & 0xff) }
        }
        return result
    }
}
