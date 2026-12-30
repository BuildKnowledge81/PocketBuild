import Foundation
import ImporterBase

/// A Core Data model: a `.xcdatamodeld` with one or more versions, or a single `.xcdatamodel`.
/// Apple's `momc` compiles these on a Mac. Here they're read directly, and Core Data itself makes the compiled form.
public struct DataModel {
    public struct Attribute {
        var name, type: String
        var settings: [String: String]
        var info: [String: String]
        func isOn(_ key: String) -> Bool { settings[key] == "YES" }
    }
    public struct Relationship {
        var name: String
        var settings: [String: String]
        var info: [String: String]
        var isToMany: Bool { settings["toMany"] == "YES" || settings["maxCount"].flatMap { Int($0) } != 1 }
        var isOrdered: Bool { settings["ordered"] == "YES" }
    }
    struct FetchRequest { var settings: [String: String] }
    struct FetchedProperty { var name: String; var settings: [String: String]; var request: FetchRequest?; var info: [String: String] }
    struct Index { var name: String; var predicate: String?; var elements: [[String: String]] }
    public struct Entity {
        var name: String
        var settings: [String: String]
        var info: [String: String]
        var attributes: [Attribute] = [], relationships: [Relationship] = [], fetched: [FetchedProperty] = []
        var constraints: [[String]] = [], indexes: [Index] = []
        var parent: String? { settings["parentEntity"] }
        /// The class name for code. A leading dot means that it's looked up in the app's own module.
        var className: String { String((settings["representedClassName"] ?? "").drop { $0 == "." }) }
        /// The name that iOS knows the class by. The classes made here have the same name in every module.
        func fullClassName(module: String) -> String {
            guard !className.isEmpty else { return "NSManagedObject" }
            return settings["representedClassName"]?.hasPrefix(".") == true && settings["codeGenerationType"] != "class" ? "\(module).\(className)" : className
        }
    }
    public struct Version {
        public let name: String
        var identifier: String, language: String?
        public var entities: [Entity] = []
        var configurations: [(name: String, entities: [String])] = [], requests: [FetchRequest] = []
    }

    /// The name that code loads it by.
    public let name: String
    public private(set) var versions: [Version] = []
    public let current: String
    let isBundle: Bool
    /// Things that won't work the same.
    public private(set) var unsupported: [String] = []

    public init(_ file: URL) throws {
        name = file.deletingPathExtension().lastPathComponent
        isBundle = file.pathExtension == "xcdatamodeld"
        let files = isBundle ? ((try? FileManager.default.contentsOfDirectory(atPath: file.path)) ?? []).filter { $0.hasSuffix(".xcdatamodel") }.sorted()
            .map { file.appendingPathComponent($0) } : [file]
        guard !files.isEmpty else { throw ImportError("\(file.lastPathComponent) has no models in it") }
        let choice = (try? Data(contentsOf: file.appendingPathComponent(".xccurrentversion")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }?["_XCCurrentVersionName"] as? String
        let names = files.map { $0.deletingPathExtension().lastPathComponent }
        let chosen = choice.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        current = chosen.flatMap { names.contains($0) ? $0 : nil } ?? (names.contains(name) ? name : names[0])
        for (file, name) in zip(files, names) {
            let contents = file.appendingPathComponent("contents")
            guard FileManager.default.fileExists(atPath: contents.path) else {
                throw ImportError("\(file.lastPathComponent) is in an old format. Opening and saving it once in Xcode updates it.")
            }
            do { try versions.append(read(MarkupNode.parse(Data(contentsOf: contents)), name: name)) } catch let error as ImportError {
                throw ImportError("\(file.lastPathComponent) \(error.description)")
            }
        }
        unsupported = Set(unsupported).sorted()
    }

    static let types: [String: UInt] = ["Integer 16": 100, "Integer 32": 200, "Integer 64": 300, "Decimal": 400, "Double": 500, "Float": 600, "String": 700, "Boolean": 800,
                                        "Date": 900, "Binary": 1000, "UUID": 1100, "URI": 1200, "Transformable": 1800]

    private mutating func read(_ model: MarkupNode, name: String) throws -> Version {
        guard model.name == "model" else { throw ImportError("isn't a data model") }
        var version = Version(name: name, identifier: model["userDefinedModelVersionIdentifier"] ?? "", language: model["sourceLanguage"])
        func info(_ node: MarkupNode) -> [String: String] {
            Dictionary((node.first("userInfo")?.all("entry") ?? []).map { ($0["key"] ?? "", $0["value"] ?? "") }, uniquingKeysWith: { a, _ in a })
        }
        for node in model.all("entity") {
            var entity = Entity(name: node["name"] ?? "", settings: node.attributes, info: info(node))
            for child in node.children {
                let name = child["name"] ?? ""
                switch child.name {
                case "attribute":
                    let type = child["attributeType"] ?? ""
                    guard Self.types[type] != nil else { throw ImportError("has the \(type.isEmpty ? "untyped" : type) attribute \(name), which isn't supported") }
                    entity.attributes.append(Attribute(name: name, type: type, settings: child.attributes, info: info(child)))
                case "relationship": entity.relationships.append(Relationship(name: name, settings: child.attributes, info: info(child)))
                case "fetchedProperty":
                    entity.fetched.append(FetchedProperty(name: name, settings: child.attributes, request: child.first("fetchRequest").map { FetchRequest(settings: $0.attributes) }, info: info(child)))
                case "uniquenessConstraints":
                    entity.constraints = child.all("uniquenessConstraint").map { $0.all("constraint").compactMap { $0["value"] } }.filter { !$0.isEmpty }
                case "fetchIndex":
                    let elements = child.all("fetchIndexElement").map(\.attributes)
                    // Indexes only make searches faster, so one that can't be made is left out.
                    if elements.allSatisfy({ $0["property"] != nil }) { entity.indexes.append(Index(name: name, predicate: child["partialIndexPredicate"], elements: elements)) }
                case "compoundIndexes", "userInfo": break
                default: unsupported.append(child.name)
                }
            }
            version.entities.append(entity)
        }
        let known = Set(version.entities.map(\.name))
        for entity in version.entities {
            for other in entity.relationships.map({ $0.settings["destinationEntity"] ?? "" }) + (entity.parent.map { [$0] } ?? []) where !known.contains(other) {
                throw ImportError("links \(entity.name) to \(other.isEmpty ? "nothing" : other), which isn't in it")
            }
        }
        version.configurations = model.all("configuration").map { ($0["name"] ?? "", $0.all("memberEntity").compactMap { $0["name"] }) }
        version.requests = model.all("fetchRequest").map { FetchRequest(settings: $0.attributes) }
        return version
    }

    // MARK: Classes

    /// Whether Xcode would write Objective-C classes for this model.
    package var makesObjectiveC: Bool {
        guard let version = versions.first(where: { $0.name == current }) else { return false }
        return version.language == "Objective-C" && version.entities.contains { $0.settings["codeGenerationType"] != nil }
    }

    /// The Swift classes that Xcode writes while building, by file name.
    public func swiftSources() -> [(name: String, text: String)] {
        guard let version = versions.first(where: { $0.name == current }), !makesObjectiveC else { return [] }
        let byName = Dictionary(version.entities.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        func type(_ entity: String?) -> String {
            let name = entity.flatMap { byName[$0]?.className } ?? ""
            return name.isEmpty ? "NSManagedObject" : name
        }
        var result: [(String, String)] = []
        for entity in version.entities {
            let kind = entity.settings["codeGenerationType"], name = entity.className
            guard kind == "class" || kind == "category", !name.isEmpty, name != "NSManagedObject" else { continue }
            let parent = type(entity.parent), start = "// Made by PocketBuild from the data model \(self.name).\n\nimport Foundation\nimport CoreData\n\n"
            if kind == "class" {
                result.append(("\(name)+CoreDataClass.swift", start + "@objc(\(name))\npublic class \(name): \(parent) {\n\n}\n"))
            }
            var lines = ["extension \(name) {", "", "    @nonobjc public class func fetchRequest() -> NSFetchRequest<\(name)> {",
                         "        return NSFetchRequest<\(name)>(entityName: \"\(entity.name)\")", "    }", ""]
            var variables: [(String, String)] = entity.attributes.map { ($0.name, Self.swiftType($0)) }
            variables += entity.relationships.map { ($0.name, $0.isToMany ? ($0.isOrdered ? "NSOrderedSet?" : "NSSet?") : type($0.settings["destinationEntity"]) + "?") }
            variables += entity.fetched.map { ($0.name, "[\(type($0.request?.settings["entity"]))]") }
            lines += variables.sorted { $0.0 < $1.0 }.map { "    @NSManaged public var \(Self.word($0.0)): \($0.1)" } + ["", "}", ""]
            for link in entity.relationships where link.isToMany {
                let upper = link.name.prefix(1).uppercased() + link.name.dropFirst(), other = type(link.settings["destinationEntity"])
                lines += ["// MARK: Generated accessors for \(link.name)", "extension \(name) {", ""]
                func accessor(_ selector: String, _ function: String) { lines += ["    @objc(\(selector))", "    @NSManaged public func \(function)", ""] }
                if link.isOrdered {
                    accessor("insertObject:in\(upper)AtIndex:", "insertInto\(upper)(_ value: \(other), at idx: Int)")
                    accessor("removeObjectFrom\(upper)AtIndex:", "removeFrom\(upper)(at idx: Int)")
                    accessor("insert\(upper):atIndexes:", "insertInto\(upper)(_ values: [\(other)], at indexes: NSIndexSet)")
                    accessor("remove\(upper)AtIndexes:", "removeFrom\(upper)(at indexes: NSIndexSet)")
                    accessor("replaceObjectIn\(upper)AtIndex:withObject:", "replace\(upper)(at idx: Int, with value: \(other))")
                    accessor("replace\(upper)AtIndexes:with\(upper):", "replace\(upper)(at indexes: NSIndexSet, with values: [\(other)])")
                }
                accessor("add\(upper)Object:", "addTo\(upper)(_ value: \(other))")
                accessor("remove\(upper)Object:", "removeFrom\(upper)(_ value: \(other))")
                accessor("add\(upper):", "addTo\(upper)(_ values: \(link.isOrdered ? "NSOrderedSet" : "NSSet"))")
                accessor("remove\(upper):", "removeFrom\(upper)(_ values: \(link.isOrdered ? "NSOrderedSet" : "NSSet"))")
                lines += ["}", ""]
            }
            if parent == "NSManagedObject" { lines += ["extension \(name) : Identifiable {", "", "}"] }
            result.append(("\(name)+CoreDataProperties.swift", start + lines.joined(separator: "\n") + "\n"))
        }
        return result
    }

    /// Names can also be words in Swift.
    static func word(_ name: String) -> String {
        let words: Set<String> = ["default", "in", "is", "as", "class", "return", "self", "switch", "case", "public", "private", "internal", "repeat", "where", "for", "while", "if", "else",
                                  "func", "var", "let", "init", "enum", "struct", "protocol", "extension", "operator", "import", "static", "true", "false", "nil", "continue", "break", "do", "try", "throw", "super", "guard"]
        return words.contains(name) ? "`\(name)`" : name
    }

    private static func swiftType(_ attribute: Attribute) -> String {
        let scalar = ["Integer 16": "Int16", "Integer 32": "Int32", "Integer 64": "Int64", "Double": "Double", "Float": "Float", "Boolean": "Bool", "Date": "TimeInterval"][attribute.type]
        if attribute.isOn("usesScalarValueType"), let scalar { return scalar }
        switch attribute.type {
        case "String": return "String?"
        case "Date": return "Date?"
        case "Binary": return "Data?"
        case "UUID": return "UUID?"
        case "URI": return "URL?"
        case "Decimal": return "NSDecimalNumber?"
        case "Transformable": return (attribute.settings["customClassName"].flatMap { $0.isEmpty ? nil : $0 } ?? "NSObject") + "?"
        default: return "NSNumber?"
        }
    }
}
