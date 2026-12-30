import Foundation
import ImporterBase

/// A version of a pod. They can have more parts than package versions, such as 3.1.15.7.
package struct PodVersion: Comparable {
    package let text: String
    private let parts: [Substring]

    package init(_ text: String) {
        self.text = text
        parts = text.split { $0 == "." || $0 == "-" }.flatMap { part -> [Substring] in
            // 1.0b2 has the parts 1, 0, b and 2.
            var result: [Substring] = [], rest = part
            while let first = rest.first {
                let piece = rest.prefix { $0.isNumber == first.isNumber }
                result.append(piece)
                rest = rest.dropFirst(piece.count)
            }
            return result
        }
    }

    var isTest: Bool { parts.contains { $0.first?.isNumber == false } }

    package static func < (a: PodVersion, b: PodVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : "0", y = i < b.parts.count ? b.parts[i] : "0"
            if x == y { continue }
            switch (Int(x), Int(y)) {
            case let (m?, n?): if m != n { return m < n }
            case (nil, nil): return x < y
            // Words mean a test version, which comes before the finished one.
            case (nil, _): return true
            case (_, nil): return false
            }
        }
        return false
    }
    package static func == (a: PodVersion, b: PodVersion) -> Bool { !(a < b) && !(b < a) }

    /// - Parameter rules: such as "~> 1.2", ">= 1.0, < 3" or "2.0".
    package func fits(_ rules: [String]) -> Bool {
        let rules = rules.flatMap { $0.split(separator: ",") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if isTest, !rules.contains(where: { PodVersion(String($0.drop { !$0.isNumber })).isTest }) { return false }
        return rules.allSatisfy { rule in
            let sign = String(rule.prefix { "<>=~!".contains($0) }), other = PodVersion(rule.dropFirst(sign.count).trimmingCharacters(in: .whitespaces))
            switch sign {
            case "", "=": return self == other
            case "!=": return self != other
            case ">": return self > other
            case ">=": return self >= other
            case "<": return self < other
            case "<=": return self <= other
            case "~>":
                // "~> 1.2.3" allows 1.2.9 but not 1.3, and "~> 1.2" allows 1.9 but not 2.
                var numbers = other.text.split(separator: ".").prefix { Int($0) != nil }.compactMap { Int($0) }
                if numbers.count > 1 { numbers.removeLast() }
                guard let last = numbers.popLast() else { return false }
                return self >= other && self < PodVersion((numbers + [last + 1]).map(String.init).joined(separator: "."))
            default: return false
            }
        }
    }
}

/// Which pods each target uses, from the `Podfile`, and their exact versions, from `Podfile.lock`.
package struct Podfile {
    package struct Pod: Equatable {
        /// With the part after the slash, such as "Moya/RxSwift".
        package var name: String
        package var rules: [String] = []
        /// Where it comes from, when that isn't the public list: `git`, `tag`, `path` and so on.
        package var source: [String: String] = [:]
    }
    private struct Target { var name: String, parent: Int?, pods: [Pod] = [], inherits = true }

    package let folder: URL
    /// By the pod's main name.
    package private(set) var versions: [String: String] = [:]
    /// Commands that this can't follow.
    package private(set) var problems: [String] = []
    private var targets = [Target(name: "", parent: nil)]
    private var lockedSources: [String: [String: String]] = [:]

    package init(folder: URL) throws {
        self.folder = folder
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Podfile")) else { throw ImportError("The Podfile can't be read") }
        read(String(decoding: data, as: UTF8.self))
        if let lock = try? Data(contentsOf: folder.appendingPathComponent("Podfile.lock")) { read(lock: String(decoding: lock, as: UTF8.self)) }
    }

    /// The Podfile for a project, which can be in a folder above it.
    package static func find(for project: URL, in importedFolder: URL) -> URL? {
        let base = importedFolder.standardizedFileURL.path
        var folder = project.deletingLastPathComponent().standardizedFileURL
        while folder.path.hasPrefix(base) {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("Podfile").path) { return folder }
            if folder.path == base || folder.path == "/" { return nil }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    package static func mainName(_ name: String) -> String { String(name.prefix { $0 != "/" }) }

    /// The pods that a target lists, including ones from the blocks around it.
    package func pods(for name: String) -> [Pod] {
        guard var index = targets.firstIndex(where: { $0.name == name }) else { return [] }
        var result: [Pod] = []
        while true {
            result += targets[index].pods.filter { !result.contains($0) }
            guard targets[index].inherits, let parent = targets[index].parent else { break }
            index = parent
        }
        return result.map { pod in
            var pod = pod
            // The lock file knows which commit a branch was at.
            if pod.source["git"] != nil, let commit = lockedSources[Self.mainName(pod.name)]?["commit"] { pod.source["commit"] = commit }
            return pod
        }
    }

    private mutating func read(_ source: String) {
        enum Block { case target(Int), function(String), other, ignored }
        var ruby = RubyScanner(source), blocks: [Block] = [], functions: [String: [Pod]] = [:]
        while true {
            ruby.skipSpace(lines: true)
            if ruby.isAtEnd { break }
            let word = ruby.name()
            let current = blocks.reversed().compactMap { block -> Int? in if case .target(let index) = block { return index } else { return nil } }.first ?? 0
            let isIgnored = blocks.contains { if case .ignored = $0 { return true } else { return false } }
            func isBlock(_ ruby: inout RubyScanner) -> Bool { ruby.skipStatement(until: "do") }
            switch word {
            case "end": _ = blocks.popLast(); ruby.skipStatement()
            case "target", "abstract_target":
                let name = (try? ruby.arguments())?.values.first as? String ?? ""
                if ruby.block().opens {
                    targets.append(Target(name: name, parent: current))
                    blocks.append(.target(targets.count - 1))
                }
            case "def":
                ruby.skipSpace()
                let name = ruby.name()
                functions[name] = []
                blocks.append(.function(name))
                ruby.skipStatement()
            case "pod" where !isIgnored:
                guard let (values, options) = try? ruby.arguments(), let name = values.first as? String else {
                    problems.append("a pod line that can't be read")
                    ruby.skipStatement()
                    continue
                }
                ruby.skipStatement()
                let only = ((options["configurations"] ?? options["configuration"]) as? [Any])?.compactMap { $0 as? String }
                    ?? ((options["configurations"] ?? options["configuration"]) as? String).map { [$0] }
                if let only, !only.contains(where: { $0.lowercased() != "debug" }) { continue }
                var pod = Pod(name: name, rules: values.dropFirst().compactMap { $0 as? String })
                for key in ["git", "tag", "branch", "commit", "path", "podspec"] { pod.source[key] = options[key] as? String }
                let parts = (options["subspecs"] as? [Any])?.compactMap { $0 as? String } ?? []
                let found = parts.isEmpty ? [pod] : parts.map { var part = pod; part.name += "/" + $0; return part }
                if case .function(let name)? = blocks.last(where: { if case .other = $0 { return false } else { return true } }) { functions[name]? += found }
                else { targets[current].pods += found }
            case "inherit":
                ruby.skipStatement()
            case "inherit!":
                if ((try? ruby.arguments())?.values.first as? String) == "none" { targets[current].inherits = false }
                ruby.skipStatement()
            case "if", "unless", "case", "begin", "while": blocks.append(.other); ruby.skipStatement()
            case "post_install", "pre_install", "post_integrate", "pre_integrate":
                if isBlock(&ruby) { blocks.append(.ignored) }
            case "": ruby.skipStatement()
            default:
                if !isIgnored, let pods = functions[word] {
                    if case .function(let name)? = blocks.last { functions[name]? += pods } else { targets[current].pods += pods }
                } else if !isIgnored, ["use_react_native!", "use_expo_modules!", "use_native_modules!", "flutter_install_all_ios_pods"].contains(word) {
                    problems.append("\(word), which needs tools that only run on a computer")
                }
                if isBlock(&ruby) { blocks.append(.other) }
            }
        }
    }

    /// The lock file is a list with indented parts.
    private mutating func read(lock: String) {
        var section = "", pod = ""
        for line in lock.split(whereSeparator: \.isNewline) {
            func clean(_ text: some StringProtocol) -> String { text.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            if !line.hasPrefix(" ") { section = String(line.prefix { $0 != ":" }); continue }
            if section == "PODS", line.hasPrefix("  - ") {
                var text = clean(line.dropFirst(4))
                if text.hasSuffix(":") { text = clean(text.dropLast()) }
                guard let open = text.lastIndex(of: "("), text.hasSuffix(")") else { continue }
                versions[Self.mainName(clean(text[..<open]))] = String(text[text.index(after: open)...].dropLast())
            } else if section == "EXTERNAL SOURCES" || section == "CHECKOUT OPTIONS" {
                if line.hasPrefix("    :"), let colon = line.dropFirst(5).firstIndex(of: ":") {
                    lockedSources[pod, default: [:]][String(line.dropFirst(5)[..<colon])] = clean(line[line.index(after: colon)...])
                } else if !line.hasPrefix("   ") { pod = clean(clean(line).dropLast()) }
            }
        }
    }
}

extension RubyScanner {
    /// Skips a statement, and returns whether it opens a block that needs an `end`.
    mutating func skipStatement(until word: String) -> Bool {
        let start = position
        skipStatement()
        return line(from: start).split { $0.isWhitespace || $0 == "|" }.contains(Substring(word))
    }
}
