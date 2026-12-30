import Foundation
import ImporterBase

/// The description of a pod, from the public list (JSON) or from a `.podspec` in a project (Ruby).
package struct Podspec {
    let name: String
    let version: String
    package private(set) var attributes: [String: Any] = [:]
    /// Parts of the description that can't be read and that matter.
    package private(set) var unreadable: [String] = []

    package init(_ data: Data, isRuby: Bool) throws {
        if isRuby { (attributes, unreadable) = try Self.read(String(decoding: data, as: UTF8.self)) }
        else if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { attributes = object }
        guard let name = attributes["name"] as? String, !name.isEmpty else { throw ImportError("A pod's description can't be read") }
        self.name = name
        version = attributes["version"] as? String ?? "0"
    }

    package static func list(_ value: Any?) -> [String] {
        if let text = value as? String { return [text] }
        return (value as? [Any])?.flatMap { list($0) } ?? []
    }

    /// The description and its parts that a name asks for, each with the ones around it. "none" is a way to say no parts by default.
    package func parts(for fullName: String) -> [[[String: Any]]]? {
        var chain = [attributes]
        for name in fullName.split(separator: "/").dropFirst() {
            guard let part = Self.parts(of: chain[chain.count - 1]).first(where: { $0["name"] as? String == String(name) }) else { return nil }
            chain.append(part)
        }
        var result: [[[String: Any]]] = []
        func add(_ chain: [[String: Any]]) {
            result.append(chain)
            let last = chain[chain.count - 1], parts = Self.parts(of: last)
            let chosen = chain.count == 1 ? Self.list(last["default_subspecs"] ?? last["default_subspec"]) : []
            for part in parts where Self.runsOnPhones(part) {
                let name = part["name"] as? String ?? ""
                if chosen.isEmpty || chosen.contains(name) { add(chain + [part]) }
            }
            // A default can also be deeper, such as "Core/Images".
            for deep in chosen where deep.contains("/") {
                if let found = self.parts(for: "\(self.name)/\(deep)") { result += found }
            }
        }
        add(chain)
        return result
    }

    private static func parts(of spec: [String: Any]) -> [[String: Any]] {
        (spec["subspecs"] as? [[String: Any]] ?? []).filter { $0["test_type"] == nil && $0["app_host_name"] == nil }
    }

    package static func runsOnPhones(_ spec: [String: Any]) -> Bool {
        guard let platforms = spec["platforms"] else { return true }
        if let platforms = platforms as? [String: Any] { return platforms.isEmpty || platforms[Platform.current.shortName] != nil }
        return list(platforms).isEmpty || list(platforms).contains(Platform.current.shortName)
    }
    package var minimumOS: String? { (attributes["platforms"] as? [String: Any])?[Platform.current.shortName] as? String }

    /// All the values of an attribute, from a part, the section for its system and the parts around it.
    /// - Parameter names: the ways it can be written, such as `resource` and `resources`.
    package static func values(_ names: [String], in chain: [[String: Any]]) -> [Any] {
        chain.flatMap { spec in ([spec, spec[Platform.current.shortName] as? [String: Any] ?? [:]]).flatMap { place in names.compactMap { place[$0] } } }
    }
    package static func texts(_ names: [String], in chain: [[String: Any]]) -> [String] {
        var seen: Set<String> = []
        return values(names, in: chain).flatMap { list($0) }.filter { seen.insert($0).inserted }
    }

    /// What a part needs, with version rules.
    package static func dependencies(of chain: [[String: Any]]) -> [(name: String, rules: [String])] {
        values(["dependencies"], in: chain).flatMap { ($0 as? [String: Any] ?? [:]).map { ($0.key, list($0.value)) } }.sorted { $0.0 < $1.0 }
    }

    // MARK: Ruby

    private final class Node { var values: [String: Any] = [:], children: [Node] = []
        var all: [String: Any] {
            var result = values
            if !children.isEmpty { result["subspecs"] = children.map(\.all) }
            return result
        }
    }

    private static func read(_ source: String) throws -> ([String: Any], [String]) {
        // Only these change what gets built.
        let important: Set<String> = ["name", "source_files", "exclude_files", "public_header_files", "resources", "resource", "resource_bundles", "resource_bundle", "frameworks", "framework",
                                      "libraries", "library", "vendored_frameworks", "vendored_framework", "vendored_libraries", "vendored_library", "requires_arc", "module_name", "dependency"]
        var ruby = RubyScanner(source), root: Node?, unreadable: [String] = []
        var blocks: [(name: String?, node: Node?)] = []
        while true {
            ruby.skipSpace(lines: true)
            if ruby.isAtEnd { break }
            let word = ruby.name()
            if word.isEmpty { ruby.skipStatement(); continue }
            if word == "end" { _ = blocks.popLast(); ruby.skipStatement(); continue }
            if ["if", "unless", "case", "def", "begin", "while"].contains(word) { blocks.append((nil, blocks.last?.node)); ruby.skipStatement(); continue }
            if word == "Pod::Spec.new" || word == "Pod::Specification.new" {
                root = Node()
                blocks.append((ruby.block().name, root))
                continue
            }
            var path = word.split(separator: ".").map(String.init)
            let owner = blocks.last { $0.name == path[0] }
            ruby.skipSpace()
            guard let owner else {
                // A name for a value that's used later.
                if path.count == 1, ruby.take("="), let value = try? ruby.value() { ruby.variables[word] = value; ruby.skipStatement() }
                else if ruby.skipStatement(until: "do") { blocks.append((nil, nil)) }
                continue
            }
            path.removeFirst()
            guard let attribute = path.last else { ruby.skipStatement(); continue }
            if ["subspec", "test_spec", "app_spec"].contains(attribute) {
                let name = (try? ruby.arguments())?.values.first as? String ?? ""
                let block = ruby.block()
                guard block.opens else { ruby.skipStatement(); continue }
                let node = Node()
                node.values["name"] = name
                if attribute == "subspec" { owner.node?.children.append(node) }
                blocks.append((block.name, node))
                continue
            }
            func store(_ key: String, _ value: Any) {
                guard let node = owner.node else { return }
                guard path.count > 1 else { node.values[key] = value; return }
                guard path[0] == Platform.current.shortName else { return }
                var place = node.values[Platform.current.shortName] as? [String: Any] ?? [:]
                place[key] = value
                node.values[Platform.current.shortName] = place
            }
            if ruby.take("="), let (values, options) = try? ruby.arguments() {
                let value: Any = !options.isEmpty ? options : values.count == 1 ? values[0] : values
                if attribute == "deployment_target", let value = value as? String { if path[0] == Platform.current.shortName { owner.node?.values["platforms"] = [Platform.current.shortName: value] } }
                else if attribute == "platform" {
                    let list = Self.list(value)
                    if let first = (options.first.map { ($0.key, Self.list($0.value).first ?? "") }) ?? list.first.map({ ($0, list.dropFirst().first ?? "") }) { owner.node?.values["platforms"] = [first.0: first.1] }
                } else { store(attribute, value) }
                if path.count == 1 { ruby.variables[word] = value }
            } else if attribute == "dependency", let (values, _) = try? ruby.arguments(), let name = values.first as? String {
                let old = (path.count > 1 ? owner.node?.values[Platform.current.shortName] as? [String: Any] : owner.node?.values)?["dependencies"] as? [String: Any] ?? [:]
                store("dependencies", old.merging([name: values.dropFirst().compactMap { $0 as? String }]) { _, new in new })
            } else if important.contains(attribute), path.count == 1 || path[0] == Platform.current.shortName { unreadable.append(attribute) }
            ruby.skipStatement()
        }
        guard let root else { throw ImportError("A pod's description can't be read") }
        return (root.all, unreadable)
    }
}
