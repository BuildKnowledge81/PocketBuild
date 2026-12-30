import Foundation
import ImporterBase

/// Describes an app's App Intents, so that iOS finds them: for Shortcuts, Siri, and widgets with buttons or choices.
///
/// Xcode does this with a tool that only Macs have. That tool reads what the Swift compiler knows about the code without running it,
/// which PocketBuild's compiler can write too. The rules here come from Paron by Matin Zadeh Dolatabad (MIT license, in Licenses.txt),
/// which were compared with what Xcode makes.
public struct IntentsMetadata {
    /// Ask the compiler to write down the types that have one of these.
    public static let protocols = [
        "AnyResolverProviding", "AppEntity", "AppEnum", "AppExtension", "AppIntent", "AppIntentsPackage", "AppShortcutProviding",
        "AppShortcutsProvider", "DynamicOptionsProvider", "EntityQuery", "ExtensionPointDefining", "IntentValueQuery", "Resolver",
        "TransientEntity", "_AssistantIntentsProvider", "_GenerativeFunctionExtractable", "_IntentValueRepresentable",
    ]

    /// The files for the app's Metadata.appintents folder. Empty if it has no App Intents.
    public private(set) var files: [String: Data] = [:]
    /// What iOS won't find, and why.
    public private(set) var problems: [String] = []
    private(set) var content: [String: Any] = [:]

    /// The version of Xcode that this claims to be.
    static let xcode = "27B52"

    /// - Parameter values: the files that the compiler wrote.
    public init(values: [Data], minimumOS: String) throws {
        let entries = try values.flatMap { try JSONSerialization.jsonObject(with: $0) as? [[String: Any]] ?? [] }
        var all = CodeType.joined(entries).filter { $0.protocols.contains { _ in true } }
        for (name, same) in Dictionary(grouping: all, by: \.name) where same.count > 1 {
            problems.append("\(name): more than one type has this name")
            all.removeAll { $0.name == name }
        }
        var known = KnownTypes(minimumOS: minimumOS)
        func leaveOut(_ type: CodeType, _ error: Error) { problems.append("\(type.name): \(error)") }

        var enums: [String: Any] = [:]
        for type in all where type.has("AppEnum") {
            do {
                let (value, description) = try type.describeEnum(known)
                guard enums[value.identifier] == nil else { throw Problem("another one has the same name") }
                enums[value.identifier] = description
                known.enums[type.name] = value
            } catch { leaveOut(type, error) }
        }
        // Entities and queries name each other, so leaving one out can mean that others have to be too.
        var parts = all.filter { !$0.has("AppEnum") && ($0.isEntity || $0.isQuery) }
        var entities: [String: Any] = [:], queries: [String: Any] = [:]
        while true {
            known.types = Dictionary(parts.map { ($0.name, $0) }) { first, _ in first }
            (entities, queries) = ([:], [:])
            var usable: [CodeType] = [], notes: [String] = []
            for type in parts {
                do {
                    let name = try type.identifier()
                    guard (type.isEntity ? entities : queries)[name] == nil else { throw Problem("another one has the same name") }
                    if type.isEntity {
                        entities[name] = try type.describeEntity(known) { notes.append("\(type.name).\($0)") }
                    } else {
                        queries[name] = try type.describeQuery(known)
                    }
                    usable.append(type)
                } catch { leaveOut(type, error) }
            }
            if usable.count == parts.count { problems += notes; break }
            parts = usable
        }
        var actions: [String: Any] = [:]
        for type in all where type.has("AppIntent") {
            do {
                let name = type.intentIdentifier
                guard actions[name] == nil else { throw Problem("another one has the same name") }
                var action = try type.describeIntent(known)
                do { try type.addSummary(to: &action, known) } catch { problems.append("\(type.name).parameterSummary: \(error)") }
                actions[name] = action
            } catch { leaveOut(type, error) }
        }
        var shortcuts: [Any] = []
        let provider = all.first { $0.has("AppShortcutsProvider") }
        for shortcut in provider?.property("appShortcuts")?.members ?? [] {
            do {
                let (name, description) = try shortcut.shortcut()
                guard actions[name] != nil else { throw Problem("the shortcut for \(name) is left out too") }
                shortcuts.append(description)
            } catch { leaveOut(provider!, error) }
        }
        guard !actions.isEmpty || !enums.isEmpty || !entities.isEmpty || !queries.isEmpty else { return }
        content = [
            "actions": actions, "entities": entities, "queries": queries, "enums": enums.sorted { $0.key < $1.key }.map(\.value), "autoShortcuts": shortcuts,
            "assistantEntities": [Any](), "assistantIntentNegativePhrases": [Any](), "assistantIntents": [Any](), "negativePhrases": [Any](),
            "generator": ["name": "xcode-tools", "version": Self.xcode], "shortcutTileColor": 14, "version": 1,
        ]
        if !shortcuts.isEmpty { content["autoShortcutProviderMangledName"] = provider?.mangledName }
        files["extract.actionsdata"] = try JSONSerialization.data(withJSONObject: content, options: .sortedKeys)
        files["version.json"] = Data("{\n  \"toolsVersion\" : \"\(Self.xcode)\",\n  \"version\" : \"3.0\"\n}".utf8)
    }
}

/// Why something isn't described.
private struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private typealias Object = [String: Any]
private let nothing: [Any] = []
private let visible: Object = ["assistantOnly": false, "isDiscoverable": true]

private func key(_ text: String) -> Object { ["alternatives": nothing, "key": text] }

/// The place of a name in a list, which is its number in the description.
private func number(of value: CodeValue, in cases: [String], _ what: String) throws -> Int {
    guard let name = value.member, let place = cases.firstIndex(of: name) else { throw Problem("this \(what) isn't supported") }
    return place
}

private func numberValue(_ number: Any) -> Object { ["int": ["wrapper": number]] }

/// The types that a description of another one names.
private struct KnownTypes {
    struct Enum {
        let identifier: String, cases: [(name: String, raw: String)]
        func find(_ value: CodeValue) -> (name: String, raw: String)? { value.member.flatMap { name in cases.first { $0.name == name } } }
    }
    let minimumOS: String
    var enums: [String: Enum] = [:]
    var types: [String: CodeType] = [:]

    func hasQuery(_ name: String) -> Bool { name.hasPrefix("AppIntents.") || types[name]?.isQuery == true }
    /// 1 if the app lists the values to choose from, and 2 if it can search them too.
    func options(_ query: String) -> Int { types[query].map { $0.has("EntityStringQuery") ? 2 : 1 } ?? 0 }
}

// MARK: - What the compiler wrote

/// A type in the app's code.
private struct CodeType {
    let object: Object
    let protocols: Set<String>

    /// The compiler writes a type once for each file with a part of it.
    static func joined(_ entries: [Object]) -> [CodeType] {
        var all: [String: Object] = [:]
        for entry in entries {
            let name = "\(entry["typeName"] ?? "") \(entry["mangledTypeName"] ?? "")"
            guard var first = all[name] else { all[name] = entry; continue }
            for key in ["associatedTypeAliases", "cases", "properties"] { first[key] = (first[key] as? [Any] ?? []) + (entry[key] as? [Any] ?? []) }
            all[name] = first
        }
        return all.sorted { $0.key < $1.key }.map { CodeType($0.value) }
    }

    init(_ object: Object) {
        self.object = object
        protocols = Set((object["conformances"] as? [String] ?? []).filter { $0.hasPrefix("AppIntents.") }.map { String($0.dropFirst(11)) })
    }

    func has(_ name: String) -> Bool { protocols.contains(name) }
    var isEntity: Bool { has("AppEntity") || has("TransientAppEntity") }
    var isQuery: Bool { has("EntityQuery") }
    var name: String { object["typeName"] as? String ?? "" }
    var mangledName: String { object["mangledTypeName"] as? String ?? "" }
    private var ownName: String { name.split(separator: ".").last.map(String.init) ?? "" }
    var properties: [CodeValue] { (object["properties"] as? [Object] ?? []).map(CodeValue.init) }
    /// A static property.
    func property(_ name: String) -> CodeValue? { properties.first { $0.label == name && $0.object["isStatic"] as? String == "true" } }
    var cases: [(name: String, raw: String)] {
        (object["cases"] as? [Object] ?? []).map { ($0["name"] as? String ?? "", ($0["rawValue"] ?? $0["name"]) as? String ?? "") }
    }

    func associated(_ name: String) -> Object? { (object["associatedTypeAliases"] as? [Object])?.first { $0["typeAliasName"] as? String == name } }
    /// The query that an entity names itself, and not one that iOS gives it.
    var defaultQuery: String? { property("defaultQuery") == nil ? nil : associated("DefaultQuery")?["substitutedTypeName"] as? String }

    func identifier() throws -> String {
        guard let given = property("persistentIdentifier"), given.kind != "MemberReference" else { return ownName }
        guard let text = given.literal else { throw Problem("its persistentIdentifier isn't a plain text") }
        return text
    }
    var intentIdentifier: String { property("persistentIdentifier")?.literal ?? ownName }

    func check(_ allowed: Set<String>) throws {
        if let other = protocols.subtracting(allowed).sorted().first { throw Problem("\(other) isn't supported yet") }
        if name.contains("<") { throw Problem("generic types aren't supported") }
    }
}

/// A value in the app's code, as far as the compiler knows it. A property or an argument is one too.
private struct CodeValue {
    let object: Object
    var kind: String { object["valueKind"] as? String ?? "" }
    var label: String { object["label"] as? String ?? "" }
    var type: String { object["type"] as? String ?? "" }
    private var call: Object { object["value"] as? Object ?? [:] }

    var literal: String? { kind == "RawLiteral" ? object["value"] as? String : nil }
    var isText: Bool { ["RawLiteral", "InterpolatedStringLiteral"].contains(kind) }
    /// The type that an initializer makes.
    var made: String? { kind == "InitCall" ? call["type"] as? String : nil }
    var elements: [CodeValue]? { ["Array", "Tuple"].contains(kind) ? (object["value"] as? [Object] ?? []).map(CodeValue.init) : nil }
    var entries: [(key: CodeValue, value: CodeValue)]? {
        kind != "Dictionary" ? nil : (object["value"] as? [Object] ?? []).map { (CodeValue(object: $0["key"] as? Object ?? [:]), CodeValue(object: $0["value"] as? Object ?? [:])) }
    }
    /// The name after the dot in `.background`.
    var member: String? {
        switch kind {
        case "Enum": return call["name"] as? String
        case "MemberReference", "StaticFunctionCall": return call["memberLabel"] as? String
        default: return nil
        }
    }
    static func given(_ call: Object) -> [CodeValue] { (call["arguments"] as? [Object] ?? []).map(CodeValue.init).filter { !["NilLiteral", "Runtime"].contains($0.kind) } }
    /// The arguments of a call that have a value.
    var arguments: [CodeValue] { Self.given(call) }
    func hasArgument(_ label: String) -> Bool { (call["arguments"] as? [Object] ?? []).contains { $0["label"] as? String == label } }
    /// What's in the braces of a result builder.
    var members: [CodeValue]? {
        kind != "Builder" ? nil : (call["members"] as? [Object] ?? []).map { CodeValue(object: $0["kind"] as? String == "buildExpression" ? $0["element"] as? Object ?? [:] : [:]) }
    }
    /// What's in the braces of a call.
    var braces: [CodeValue] { arguments.lazy.compactMap(\.members).first ?? [] }
    var segments: [CodeValue] { (call["segments"] as? [Object] ?? []).map(CodeValue.init) }
    var path: String { call["path"] as? String ?? "" }
    /// The name and type in `\.$name`.
    func keyPath(_ wrapper: String = "IntentParameter") -> (name: String, type: String)? {
        guard let parts = call["components"] as? [Object], parts.count == 1, let name = parts[0]["label"] as? String, name.hasPrefix("$"),
              let type = parts[0]["type"] as? String, type.hasPrefix("AppIntents.\(wrapper)<"), type.hasSuffix(">") else { return nil }
        return (String(name.dropFirst()), String(type.dropFirst(wrapper.count + 12).dropLast()))
    }
    /// The property wrapper, such as `@Parameter`.
    var wrapper: Object? { (object["propertyWrappers"] as? [Object])?.first { ($0["type"] as? String)?.hasPrefix("AppIntents.") == true } }

    func known() throws -> CodeValue {
        if kind == "Runtime" { throw Problem("\(label) isn't a fixed value in the code") }
        return self
    }
    func boolean() throws -> Bool {
        guard let literal, let value = Bool(literal) else { throw Problem("\(label) isn't true or false in the code") }
        return value
    }

    /// A number with decimals. JSON has no hexadecimal ones.
    var decimal: Any? {
        guard let literal, let value = Double(literal), value.isFinite else { return nil }
        return value == value.rounded() && abs(value) < 9_007_199_254_740_992 ? Int(value) : value
    }

    /// A text. A parameter in it, or the name of the app, becomes `${name}`.
    func words() throws -> String {
        if let literal { return literal }
        guard kind == "InterpolatedStringLiteral" else { throw Problem("a text isn't written directly in the code") }
        return try segments.map { part in
            if let text = part.literal { return text }
            guard let name = part.keyPath()?.name ?? part.member else { throw Problem("a text has a value in it that's only known later") }
            return "${\(name)}"
        }.joined()
    }

    /// A text that can be translated.
    func localized() throws -> Object {
        guard made == "Foundation.LocalizedStringResource" else { return key(try words()) }
        var out: Object = ["alternatives": nothing]
        for argument in arguments {
            switch argument.label {
            case "", "stringLiteral": out["key"] = try argument.words()
            case "defaultValue", "table": out[argument.label] = try argument.words()
            // Frameworks are part of the app here, so their texts are too.
            case "comment", "locale", "bundle": break
            default: throw Problem("a text with \(argument.label) isn't supported")
            }
        }
        guard out["key"] != nil else { throw Problem("a text isn't written directly in the code") }
        return out
    }

    func texts() throws -> [Object] {
        guard let elements else { throw Problem("\(label) isn't a list in the code") }
        return try elements.map { try $0.localized() }
    }
}

// MARK: - Types and values

/// The type of a parameter or a result.
private struct ValueType {
    enum Kind {
        case primitive(Int), choice(KnownTypes.Enum), entity(String, query: String)

        var description: Object {
            switch self {
            case .primitive(let number): return ["primitive": ["wrapper": ["typeIdentifier": number]]]
            case .choice(let choice): return ["linkEnumeration": ["wrapper": ["identifier": choice.identifier]]]
            case .entity(let name, _): return ["entity": ["wrapper": ["typeName": name]]]
            }
        }
    }
    static let primitives = ["Swift.String": 0, "Swift.Bool": 1, "Swift.Int": 2, "Swift.Double": 7, "Foundation.Date": 8, "Foundation.URL": 11]
    let isOptional: Bool, isArray: Bool, kind: Kind

    private static func inside(_ name: String, _ outer: String) -> String? {
        name.hasPrefix("Swift.\(outer)<") && name.hasSuffix(">") ? String(name.dropFirst(outer.count + 7).dropLast()) : nil
    }

    init(_ name: String, _ known: KnownTypes) throws {
        let value = Self.inside(name, "Optional") ?? name, member = Self.inside(value, "Array")
        let one = member.map { Self.inside($0, "Optional") ?? $0 } ?? value
        (isOptional, isArray) = (value != name, member != nil)
        if let number = Self.primitives[one] {
            kind = .primitive(number)
        } else if let choice = known.enums[one] {
            kind = .choice(choice)
        } else if let entity = known.types[one], entity.isEntity {
            kind = .entity(try entity.identifier(), query: entity.defaultQuery ?? "")
        } else {
            throw Problem("the type \(one.split(separator: ".").last ?? "") isn't supported yet")
        }
    }

    static func array(_ description: Object) -> Object { ["array": ["wrapper": ["capabilities": 3, "memberValueType": description] as Object]] }
    var description: Object { isArray ? Self.array(kind.description) : kind.description }

    /// The types that iOS can make a value of this type from.
    var sources: [Object] {
        guard !isArray, case .primitive(let number) = kind else { return [] }
        func one(_ number: Int) -> Object { Kind.primitive(number).description }
        let all: [Object]
        switch number {
        case 0: all = [one(2), Self.array(one(2)), one(0)]
        case 2, 7: all = [one(2), one(7), one(0)]
        case 11: all = [one(11), one(0)]
        default: all = [one(number)]
        }
        return all.map { ["kindValue": 0, "valueType": $0] }
    }
}

extension ValueType.Kind {
    /// The value of an argument such as `default:`.
    fileprivate func value(_ given: CodeValue) throws -> Any? {
        if let elements = given.elements { return ["array": ["elements": try elements.compactMap { try value($0) }]] }
        if case .choice(let choice) = self, let one = choice.find(given) { return ["string": ["wrapper": one.raw]] }
        guard let text = given.literal, case .primitive(let number) = self else { throw Problem("this default value isn't supported") }
        switch number {
        case 0: return ["string": ["wrapper": text]]
        case 1: return numberValue(try given.boolean() ? 1 : 0)
        case 2: return Int(text).map(numberValue)
        case 7: return given.decimal.map { ["double": ["wrapper": $0]] }
        default: throw Problem("this default value isn't supported")
        }
    }

    /// What a condition compares a parameter with.
    fileprivate func compared(_ given: CodeValue) throws -> Any? {
        if let elements = given.elements {
            guard case .primitive(0) = self else { return try list(given) }
            // Only here, a text can have another fixed text in it.
            let texts = elements.compactMap { one in one.literal ?? (one.isText && one.segments.allSatisfy { $0.literal != nil } ? try? one.words() : nil) }
            return texts.count < elements.count ? nil : ["array": ["valueType": description, "values": texts.map { ["string": ["value": $0]] }] as Object]
        }
        if case .choice(let choice) = self { return choice.find(given).map { ["enumeration": ["identifier": choice.identifier, "value": $0.name]] } }
        guard case .primitive(let number) = self, let text = given.literal else { return nil }
        let name = [0: "string", 1: "bool", 2: "int", 7: "double"][number]
        guard let name else { return nil }
        guard let value: Any = number == 0 ? text : number == 1 ? Bool(text) : number == 2 ? Int(text) : given.decimal else {
            throw Problem("\(text) isn't the right kind of value")
        }
        return [name: ["value": value]]
    }

    fileprivate func list(_ given: CodeValue) throws -> Any? {
        let values = try (given.elements ?? [given]).map { try compared($0) }
        return values.contains { $0 == nil } ? nil : ["array": ["valueType": description, "values": values.compactMap { $0 }] as Object]
    }
}

// MARK: - Availability and names

extension CodeType {
    /// The versions of iOS that have a type, and whether the app also runs on ones that don't.
    fileprivate func availability(_ minimumOS: String) -> (description: Object, isNewer: Bool) {
        let lines = object["availabilityAttributes"] as? [Object] ?? []
        func introduced(_ platform: String) -> String? {
            lines.filter { $0["platform"] as? String == platform }.compactMap { $0["introducedVersion"] as? String }
                .min { $0.compare($1, options: .numeric) == .orderedAscending }
        }
        func pair(_ version: String) -> (Int, Int)? {
            let parts = version.split(separator: ".").map { Int($0) }
            guard (1...2).contains(parts.count), let major = parts[0], let minor = parts.count == 2 ? parts[1] : 0 else { return nil }
            return (major, minor)
        }
        // Xcode compares versions as decimal numbers, and only below 17.2.
        var isNewer = false
        if let first = introduced("iOS").flatMap(Double.init), !(pair(minimumOS).map { $0 >= (17, 2) } ?? false) {
            let major = minimumOS.split(separator: ".").first.flatMap { Double($0) } ?? 0
            if let least = major < 16 ? 16 : Double(minimumOS) { isNewer = first > least }
        }
        var out: Object = ["LNPlatformNameWildcard": ["introducedVersion": "*"]]
        let platforms: [String: (name: String, first: (Int, Int)?)] = [
            "iOS": ("IOS", (17, 2)), "macOS": ("MACOS", (14, 2)), "tvOS": ("TVOS", (17, 2)), "watchOS": ("WATCHOS", (10, 2)), "visionOS": ("VISIONOS", nil), "*": ("Wildcard", nil),
        ]
        for line in lines {
            guard let platform = line["platform"] as? String, let (name, first) = platforms[platform] else { continue }
            var all = name == "Wildcard" ? [:] : out["LNPlatformName" + name] as? Object ?? [:]
            if let version = introduced(platform) {
                var version = version
                if isNewer, let first, let given = pair(version), given.0 == first.0, given < first { version = "\(first.0).\(first.1)" }
                all["introducedVersion"] = version
            }
            for (key, always) in [("deprecatedVersion", "isDeprecated"), ("obsoletedVersion", "isUnavailable")] {
                if let version = line[key] as? String ?? (line[always] as? Bool == true ? "*" : nil) { all[key] = version }
            }
            out["LNPlatformName" + name] = all
        }
        return (out, isNewer)
    }
}

/// The title of a property that has none: "noteText" is "Note Text".
func intentTitle(_ name: String) -> String {
    func capitalized(_ word: String) -> String {
        var out = "", isFirst = true
        for letter in word {
            if !isFirst { out += letter.lowercased() } else {
                out += letter.lowercased() != String(letter) ? String(letter) : letter.unicodeScalars.map(\.properties.titlecaseMapping).joined()
            }
            isFirst = !letter.isLetter
        }
        return out
    }
    if name.contains("_") {
        let words = name.split(separator: "_").map(String.init)
        return words.isEmpty ? name : words.count == 1 ? words[0] : words.map(capitalized).joined(separator: " ")
    }
    let letters = Array(name)
    var words = [""]
    for (i, letter) in letters.enumerated() {
        if i > 0 {
            let before = letters[i - 1], starts: Bool
            if letter.isNumber {
                starts = before.isLowercase
            } else if letter.isUppercase && before.isUppercase {
                starts = i + 2 < letters.count && !letters[i + 1].isUppercase
            } else {
                starts = letter.isUppercase || before.isNumber
            }
            if starts { words.append("") }
        }
        words[words.count - 1].append(letter)
    }
    return words.map { $0.allSatisfy(\.isUppercase) ? $0 : capitalized($0) }.joined(separator: " ")
}

// MARK: - How things look

private func addTypeName(_ value: CodeValue, to out: inout Object) throws {
    if value.isText { out["displayTypeName"] = try value.localized(); return }
    guard value.made == "AppIntents.TypeDisplayRepresentation" else { throw Problem("typeDisplayRepresentation isn't a fixed value in the code") }
    let arguments = value.arguments
    if arguments.count == 1, arguments[0].label == "name", arguments[0].isText { out["numericFormatTypeName"] = try arguments[0].localized() }
    for argument in arguments {
        switch argument.label {
        case "name", "", "stringLiteral": out["displayTypeName"] = try argument.localized()
        case "numericFormat": out["numericFormatTypeName"] = try argument.localized()
        case "synonyms": out["synonyms"] = try argument.texts()
        default: throw Problem("a name with \(argument.label) isn't supported")
        }
    }
}

private func representation(_ value: CodeValue) throws -> Object {
    if value.isText { return ["title": try value.localized()] }
    guard value.made == "AppIntents.DisplayRepresentation" else { throw Problem("a DisplayRepresentation isn't written directly in the code") }
    var out: Object = [:]
    for argument in value.arguments {
        switch argument.label {
        case "title", "", "stringLiteral": out["title"] = try argument.localized()
        case "subtitle": out["subtitle"] = try argument.localized()
        case "synonyms": out["synonyms"] = try argument.texts()
        case "image":
            guard let first = argument.arguments.first, let name = first.literal else { break }
            let image: Object? = first.label == "systemName" ? ["systemImageName": ["_0": name]]
                : first.label == "named" ? ["imageName": ["_0": name, "displayStyle": 0] as Object] : nil
            if let image { (out["image"], out["imageV2"]) = (image, image) }
        default: throw Problem("a title with \(argument.label) isn't supported")
        }
    }
    return out
}

extension CodeType {
    fileprivate func addText(_ name: String, to out: inout Object) throws {
        guard let value = property(name), !["NilLiteral", "MemberReference"].contains(value.kind) else { return }
        var text: Object = ["searchKeywords": nothing]
        if try value.known().isText {
            text["descriptionText"] = try value.localized()
        } else {
            guard value.made == "AppIntents.IntentDescription" else { throw Problem("\(name) isn't written directly in the code") }
            for argument in value.arguments {
                switch argument.label {
                case "", "stringLiteral": text["descriptionText"] = try argument.localized()
                case "categoryName": text["categoryName"] = ["title": try argument.localized()]
                case "resultValueName": text["resultValueName"] = try argument.localized()
                case "searchKeywords": text["searchKeywords"] = try argument.texts()
                default: throw Problem("a description with \(argument.label) isn't supported")
                }
            }
        }
        out["descriptionMetadata"] = text
    }

    fileprivate func describeEnum(_ known: KnownTypes) throws -> (KnownTypes.Enum, Object) {
        try check(["AppEnum", "AppValue", "CaseDisplayRepresentable", "PersistentlyIdentifiable", "StaticDisplayRepresentable", "TypeDisplayRepresentable", "_IntentValue"])
        guard let name = property("typeDisplayRepresentation"), let titles = property("caseDisplayRepresentations")?.entries else {
            throw Problem("caseDisplayRepresentations isn't a fixed list in the code")
        }
        let cases = self.cases, id = try identifier()
        var out: Object = [
            "assistantDefinedSchemas": nothing, "availabilityAnnotations": availability(known.minimumOS).description, "effectiveBundleIdentifiers": nothing,
            "fullyQualifiedTypeName": self.name, "identifier": id, "isSystem": false, "mangledTypeName": mangledName,
            "mangledTypeNameByBundleIdentifier": Object(), "systemProtocolMetadata": nothing, "visibilityMetadata": visible,
            "cases": try cases.map { one -> Object in
                guard let title = titles.last(where: { $0.key.member == one.name }) else { throw Problem("caseDisplayRepresentations has no \(one.name)") }
                return ["displayRepresentation": try representation(title.value), "identifier": one.raw]
            },
        ]
        try addTypeName(name, to: &out)
        return (KnownTypes.Enum(identifier: id, cases: cases), out)
    }

    // MARK: - Intents

    private static let plain: Set<String> = [
        "AppIntent", "PersistentlyIdentifiable", "SystemIntent", "_SupportsAppDependencies", "DeprecatedAppIntent", "CustomIntentMigratedAppIntent",
        "PredictableIntent", "ControlConfigurationIntent",
    ]
    /// What iOS has to know about special intents, in Xcode's order.
    private static let special = [
        ("UndoableIntent", "Undoable"), ("WidgetConfigurationIntent", "WidgetConfiguration"), ("ForegroundContinuableIntent", "ForegroundContinuable"),
        ("AudioRecordingIntent", "AudioRecording"), ("AudioPlaybackIntent", "AudioStarting"), ("AudioStartingIntent", "AudioStarting"),
        ("LiveActivityIntent", "SessionStarting"), ("LiveActivityStartingIntent", "SessionStarting"), ("CameraCaptureIntent", "CameraCapture"),
        ("PushToTalkTransmissionIntent", "PushToTalkTransmission"), ("ProgressReportingIntent", "ProgressReporting"),
    ]
    private static let background = 1, foreground = 2, later = 4, ifNeeded = 8

    private static func modes(_ value: CodeValue) throws -> Int {
        if let elements = value.elements {
            let all = try elements.reduce(0) { $0 | (try modes($1)) }
            return all == 0 ? background : all
        }
        let argument = try value.known().arguments.first?.member
        switch (value.kind == "InitCall" ? nil : value.member, argument) {
        case ("background", nil): return background
        case ("foreground", nil), ("foreground", "immediate"): return foreground
        case ("foreground", "deferred"): return later
        case ("foreground", "dynamic"): return ifNeeded
        default: throw Problem("this supportedModes isn't supported")
        }
    }

    fileprivate func describeIntent(_ known: KnownTypes) throws -> Object {
        try check(Self.plain.union(Self.special.map(\.0)))
        func flag(_ name: String) throws -> Bool? { try property(name)?.boolean() }
        // Shortcuts doesn't list the settings of a widget.
        let given = try flag("isDiscoverable"), isDiscoverable = given ?? !has("WidgetConfigurationIntent")
        var modes = Self.background
        if let given = property("supportedModes") {
            modes = try Self.modes(given)
        } else if try flag("openAppWhenRun") == true || has("CameraCaptureIntent") {
            modes = Self.foreground
        } else if has("ForegroundContinuableIntent") {
            modes = Self.ifNeeded
        }
        var parameters: [Object] = []
        for property in properties {
            guard let wrapper = property.wrapper else { continue }
            switch wrapper["type"] as? String {
            case "AppIntents.IntentParameter": parameters.append(try Self.parameter(property, CodeValue.given(wrapper), known))
            case "AppIntents.AppDependency": break
            default: throw Problem("the property wrapper of \(property.label) isn't supported")
            }
        }
        guard let title = property("title") else { throw Problem("it has no title that's fixed in the code") }
        let policy = property("authenticationPolicy"), (versions, isNewer) = availability(known.minimumOS)
        var names: [String] = []
        for (name, short) in Self.special where has(name) || (short == "ForegroundContinuable" && modes & (Self.later | Self.ifNeeded) != 0) {
            let name = "com.apple.link.systemProtocol." + short
            if !names.contains(name) { names.append(name) }
        }
        let details = names.flatMap { [$0, ["empty": Object()]] as [Any] }
        var out: Object = [
            "assistantDefinedSchemaTraits": nothing, "assistantDefinedSchemas": nothing, "availabilityAnnotations": versions, "effectiveBundleIdentifiers": nothing,
            "authenticationPolicy": try policy.map { try number(of: $0.known(), in: ["alwaysAllowed", "requiresAuthentication", "requiresLocalDeviceAuthentication"], "authenticationPolicy") } ?? 0,
            "fullyQualifiedTypeName": name, "identifier": intentIdentifier, "isAuthPolExplicit": policy != nil, "isDiscoverable": isDiscoverable,
            // iOS can't look for a type by its name on a version that doesn't have it.
            "mangledTypeName": isNewer ? "" : mangledName, "mangledTypeNameV2": mangledName,
            "mangledTypeNameByBundleIdentifier": Object(), "mangledTypeNameByBundleIdentifierV2": Object(),
            "openAppWhenRun": modes & (Self.foreground | Self.later) != 0, "outputFlags": 0, "parameters": parameters, "presentationStyle": 0,
            "requiredCapabilities": nothing, "supportedModes": modes, "systemProtocolMetadata": details, "systemProtocolMetadataV2": details, "systemProtocols": names,
            "title": try title.localized(), "typeSpecificMetadata": nothing, "visibilityMetadata": ["assistantOnly": false, "isDiscoverable": given ?? true],
        ]
        try addText("description", to: &out)
        // The choices of a widget have nothing to run.
        if has("WidgetConfigurationIntent") || has("ControlConfigurationIntent") {
            out["outputFlags"] = 8
            return out
        }
        guard let result = associated("PerformResult") else {
            throw Problem("the compiler doesn't say what perform() returns")
        }
        let resultName = result["substitutedTypeName"] as? String ?? ""
        guard resultName.hasPrefix("some ") || resultName == "AppIntents.IntentResultContainer<Swift.Never, Swift.Never, Swift.Never, Swift.Never>" else {
            throw Problem("what perform() returns isn't supported yet")
        }
        var flags = 0
        for name in result["opaqueTypeProtocolRequirements"] as? [String] ?? [] {
            let bits = ["IntentResult": 0, "ReturnsValue": 0, "OpensIntent": 1, "ShowsSnippetView": 2, "ProvidesDialog": 4]
            guard let bit = bits[name.replacingOccurrences(of: "AppIntents.", with: "")] else { throw Problem("a result with \(name) isn't supported yet") }
            flags |= bit
        }
        out["outputFlags"] = flags
        if let value = (result["opaqueTypeSameTypeRequirements"] as? [Object])?.first(where: { $0["typeAliasName"] as? String == "AppIntents.IntentResult.Value" }) {
            out["outputType"] = try ValueType(value["substitutedTypeName"] as? String ?? "", known).description
        }
        return out
    }

    /// `@Parameter(title: "Name", default: "x") var name: String`
    private static func parameter(_ property: CodeValue, _ arguments: [CodeValue], _ known: KnownTypes) throws -> Object {
        let type = try ValueType(property.type, known)
        var out: Object = [
            "dynamicOptionsSupport": 0, "inputConnectionBehavior": 0, "isInput": false, "isOptional": type.isOptional, "name": property.label,
            "resolvableInputTypes": type.sources, "valueType": type.description, "title": key(intentTitle(property.label)),
        ]
        if case .entity(_, let query) = type.kind { out["dynamicOptionsSupport"] = known.options(query) }
        var capabilities = 0, details: [Any] = []
        func add(_ key: String, _ value: Any?) { if let value { details += ["LNValueTypeMetadataKey" + key, value] } }
        for argument in arguments {
            switch argument.label {
            case "title": out["title"] = try argument.localized()
            case "description": out["parameterDescription"] = try argument.localized()
            case "default":
                capabilities |= 1
                if let value = try type.kind.value(argument) { details += ["LNValueTypeSpecificMetadataKeyDefaultValue", value] }
            case "inclusiveRange":
                let ends = argument.elements?.compactMap(\.decimal) ?? []
                guard ends.count == 2 else { throw Problem("the range of \(property.label) isn't two numbers") }
                add("NumberRangeType", numberValue(0))
                add("NumberLowerBound", ["double": ["wrapper": ends[0]]])
                add("NumberUpperBound", ["double": ["wrapper": ends[1]]])
            case "controlStyle": add("NumberControlStyle", numberValue(try number(of: argument, in: ["stepper", "field", "slider"], "controlStyle")))
            case "kind": add("DateFormat", numberValue(try number(of: argument, in: ["date", "time", "dateTime"], "kind of date")))
            case "displayName":
                for text in argument.arguments {
                    guard ["true", "false"].contains(text.label) else { throw Problem("the displayName of \(property.label) isn't supported") }
                    add("Bool\(text.label.capitalized)DisplayName", ["staticDeferredLocalizedString": ["wrapper": try text.localized()]])
                }
            case "inputOptions":
                guard argument.made == "Swift.String.IntentInputOptions" else { throw Problem("the inputOptions of \(property.label) aren't supported") }
                for option in argument.arguments {
                    let value: Int
                    switch option.label {
                    case "keyboardType": value = try number(of: option, in: ["asciiCapable", "numbersAndPunctuation", "URL", "numberPad", "default"], "keyboard")
                    case "capitalizationType": value = try number(of: option, in: ["none", "words", "sentences", "allCharacters"], "capitalizationType")
                    default: value = try option.boolean() ? 1 : 0
                    }
                    add("String" + option.label.prefix(1).uppercased() + option.label.dropFirst(), numberValue(value))
                }
            case "inputConnectionBehavior":
                let value = try number(of: argument, in: ["default", "never", "connectToPreviousIntentResult"], "inputConnectionBehavior")
                (out["inputConnectionBehavior"], out["isInput"]) = (value, value == 2)
            case "supportedValues":
                guard case .choice = type.kind else { throw Problem("the supportedValues of \(property.label) aren't supported") }
                add("LinkEnumerationSupportedValues", try type.kind.value(argument))
            case "query":
                guard let query = argument.made, known.hasQuery(query) else { throw Problem("the query of \(property.label) isn't supported") }
                capabilities |= 4
                (out["queryIdentifier"], out["dynamicOptionsSupport"]) = (query, known.options(query))
            case "optionsProvider":
                capabilities |= 8
                out["dynamicOptionsSupport"] = 1
            case "requestValueDialog", "requestDisambiguationDialog": break
            default: throw Problem("\(property.label) with \(argument.label) isn't supported yet")
            }
        }
        out["capabilities"] = capabilities
        out["typeSpecificMetadata"] = details
        return out
    }

    // MARK: - Entities and queries

    private var entityProperties: [CodeValue] { properties.filter { $0.label.hasPrefix("_") && $0.type.hasPrefix("AppIntents.EntityProperty<") } }

    private static func describe(property: CodeValue, _ known: KnownTypes) throws -> Object {
        let name = String(property.label.dropFirst()), type = try ValueType(String(property.type.dropFirst(26).dropLast()), known)
        var out: Object = [
            "capabilities": property.hasArgument("asyncGetter") ? 2 : 0, "identifier": name, "isOptional": type.isOptional,
            "title": key(intentTitle(name)), "valueType": type.description,
        ]
        for argument in property.arguments {
            switch argument.label {
            case "title": out["title"] = try argument.localized()
            case "indexingKey": out["spotlightAttributeKey"] = argument.path
            case "customIndexingKey":
                guard let key = argument.arguments.first(where: { $0.label == "keyName" })?.literal else { throw Problem("this customIndexingKey isn't supported") }
                out["spotlightCustomAttributeKey"] = key
            case "identifier", "getter": break
            default: throw Problem("\(argument.label) isn't supported yet")
            }
        }
        return out
    }

    fileprivate func describeEntity(_ known: KnownTypes, leftOut: (String) -> Void) throws -> Object {
        let special = [("UniqueAppEntity", "SingleEntity"), ("URLRepresentableEntity", "URLRepresentable"), ("IndexedEntity", "Indexed")]
        try check(Set([
            "AppEntity", "AppValue", "CustomURLRepresentationParameterConvertible", "DisplayRepresentable", "InstanceDisplayRepresentable",
            "PersistentlyIdentifiable", "TransientAppEntity", "TypeDisplayRepresentable", "_IntentValue",
        ] + special.map(\.0)))
        guard let name = property("typeDisplayRepresentation") else { throw Problem("it has no typeDisplayRepresentation that's fixed in the code") }
        let details = special.filter { has($0.0) }.flatMap { ["com.apple.appintents.entity." + $0.1, ["empty": Object()]] as [Any] }
        var described: [Object] = []
        for property in entityProperties {
            do { described.append(try Self.describe(property: property, known)) } catch { leftOut("\(property.label.dropFirst()): \(error)") }
        }
        var out: Object = [
            "assistantDefinedSchemas": nothing, "availabilityAnnotations": availability(known.minimumOS).description, "effectiveBundleIdentifiers": nothing,
            "entitySyncMetadata": ["entitySyncType": 0], "fullyQualifiedTypeName": self.name, "mangledTypeName": mangledName,
            "mangledTypeNameByBundleIdentifier": Object(), "properties": described, "requiredCapabilities": nothing, "systemProtocolMetadata": details,
            "systemProtocolMetadataV2": details, "transient": has("TransientAppEntity"), "typeName": try identifier(), "typeSpecificMetadata": nothing,
            "visibilityMetadata": visible,
        ]
        try addTypeName(name, to: &out)
        if let query = defaultQuery {
            guard known.hasQuery(query) else { throw Problem("its query \(query) isn't supported") }
            out["defaultQueryIdentifier"] = query
        }
        return out
    }

    fileprivate func describeQuery(_ known: KnownTypes) throws -> Object {
        let special = [("EnumerableEntityQuery", 1), ("EntityStringQuery", 4), ("EntityPropertyQuery", 8), ("IndexedEntityQuery", 256)]
        try check(Set(["DynamicOptionsProvider", "EntityQuery", "PersistentlyIdentifiable", "UniqueAppEntityQuery", "_SupportsAppDependencies"] + special.map(\.0)))
        guard let entity = (associated("Entity")?["substitutedTypeName"] as? String).flatMap({ known.types[$0] }), entity.isEntity else {
            throw Problem("what it finds isn't supported")
        }
        let id = try identifier(), entityID = try entity.identifier()
        var out: Object = [
            "availabilityAnnotations": availability(known.minimumOS).description, "capabilities": special.filter { has($0.0) }.reduce(66) { $0 | $1.1 },
            "defaultQueryForEntity": entity.defaultQuery == name, "effectiveBundleIdentifiers": nothing, "entityType": entityID, "fullyQualifiedIdentifier": name,
            "identifier": id, "mangledTypeName": mangledName, "mangledTypeNameByBundleIdentifier": Object(), "parameters": nothing, "queryType": id,
            "resultValueType": ["entity": ["wrapper": ["typeName": entityID]]], "sortingOptions": nothing, "visibilityMetadata": visible,
        ]
        try addText("findIntentDescription", to: &out)
        guard has("EntityPropertyQuery") else { return out }
        func described(_ value: CodeValue) throws -> Object? {
            guard let name = value.arguments.lazy.compactMap({ $0.keyPath("EntityProperty") }).first?.name else { throw Problem("a property in it isn't supported") }
            return entity.entityProperties.first { $0.label == "_" + name }.flatMap { try? Self.describe(property: $0, known) }
        }
        let comparators = ["EqualTo", "NotEqualTo", "GreaterThan", "GreaterThanOrEqualTo", "LessThan", "LessThanOrEqualTo", "Contains", "HasPrefix", "HasSuffix", "IsBetween"]
        out["parameters"] = try (property("properties")?.braces ?? []).compactMap { value -> Object? in
            guard let property = try described(value) else { return nil }
            return [
                "localizedTitle": property["title"]!, "propertyIdentifier": property["identifier"]!,
                "comparators": try value.braces.map { one -> Object in
                    let name = one.made?.split(separator: "<").first.map(String.init) ?? ""
                    guard let number = comparators.firstIndex(where: { name == "AppIntents.\($0)Comparator" }) else { throw Problem("a comparator in it isn't supported") }
                    return ["comparatorTypeValue": number, "resolvableInputTypes": nothing, "valueType": property["valueType"]!]
                },
            ]
        }
        out["sortingOptions"] = try (property("sortingOptions")?.braces ?? []).compactMap { value -> Object? in
            try described(value).map { ["entityType": entityID, "propertyIdentifier": $0["identifier"]!, "title": key("")] }
        }
        return out
    }

    // MARK: - The sentence with the parameters

    fileprivate func addSummary(to out: inout Object, _ known: KnownTypes) throws {
        if let summary = property("parameterSummary") { out["actionConfiguration"] = try summary.summary(known) }
    }
}

extension CodeValue {
    fileprivate func summary(_ known: KnownTypes) throws -> Object {
        func parameter(_ value: CodeValue?) throws -> (name: String, type: String) {
            guard let path = value?.keyPath() else { throw Problem("a parameter in it isn't supported") }
            return path
        }
        func only(_ value: CodeValue) throws -> Object {
            guard let members = value.members, members.count == 1 else { throw Problem("a condition without exactly one Summary isn't supported") }
            return try members[0].summary(known)
        }
        switch made?.split(separator: "<").first {
        case "AppIntents.IntentParameterSummary":
            var out: Object = ["otherParameterIdentifiers": nothing]
            for argument in arguments {
                if argument.label == "table" {
                    out["table"] = argument.literal
                } else if let members = argument.members {
                    out["otherParameterIdentifiers"] = try members.map { try parameter($0).name }
                } else {
                    out["summaryString"] = ["formatString": try argument.words(), "parameterIdentifiers": argument.segments.compactMap { $0.keyPath()?.name }] as Object
                }
            }
            return ["actionSummary": ["wrapper": out]]
        case "AppIntents.ParameterSummaryWhenCondition":
            let arguments = self.arguments, (name, type) = try parameter(arguments.first)
            guard arguments.count > 1 else { throw Problem("a condition isn't supported") }
            let comparisons = ["hasAnyValue", "notEqualTo", "equalTo", "lessThan", "lessThanOrEqualTo", "greaterThan", "greaterThanOrEqualTo", "oneOf", "hasNoValue"]
            var condition: Object = ["comparisonOperator": try number(of: arguments[1], in: comparisons, "comparison"), "parameterIdentifier": name], summaries: [Object] = []
            for argument in arguments.dropFirst(2) {
                if argument.members != nil { summaries.append(try only(argument)) } else if let value = try ValueType(type, known).kind.compared(argument) { condition["value"] = value }
            }
            guard summaries.count == 2 else { throw Problem("a condition without two summaries isn't supported") }
            return ["whenClause": ["wrapper": ["condition": condition, "when": summaries[0], "otherwise": summaries[1]] as Object]]
        case "AppIntents.ParameterSummarySwitchCondition":
            let arguments = self.arguments, (name, type) = try parameter(arguments.first)
            guard arguments.count > 1, let cases = arguments[1].members else { throw Problem("the cases of a Switch aren't supported") }
            let described = try cases.compactMap { one -> Object? in
                var isDefault = one.made?.hasPrefix("AppIntents.ParameterSummaryDefaultCaseCondition<") == true, isKnown = isDefault, out: Object = [:]
                for argument in one.arguments {
                    if argument.members != nil { out["configuration"] = try only(argument) } else if let value = try ValueType(type, known).kind.list(argument) {
                        out["value"] = value
                        isKnown = true
                    } else if argument.elements != nil { (isDefault, isKnown) = (true, true) }
                }
                out["isDefaultCase"] = isDefault
                return isKnown ? out : nil
            }
            return ["switchStatement": ["wrapper": ["cases": described, "parameterIdentifier": name] as Object]]
        default: throw Problem("it isn't a fixed value in the code")
        }
    }

    /// `AppShortcut(intent: Ping(), phrases: ["Ping with \(.applicationName)"])`
    fileprivate func shortcut() throws -> (intent: String, description: Object) {
        guard made == "AppIntents.AppShortcut" else { throw Problem("an `if` around a shortcut isn't supported") }
        // The initializer without a picture gives an empty name.
        var out: Object = ["availabilityAnnotations": ["LNPlatformNameWildcard": ["introducedVersion": "*"]], "systemImageName": ""], name = ""
        for argument in arguments {
            switch argument.label {
            case "intent": name = argument.type.split(separator: ".").last.map(String.init) ?? ""
            case "phrases": out["phraseTemplates"] = try argument.texts()
            case "shortTitle": out["shortTitle"] = try argument.localized()
            case "systemImageName": out["systemImageName"] = try argument.words()
            // Only for Siri's suggestions.
            default: break
            }
        }
        out["actionIdentifier"] = name
        return (name, out)
    }
}
