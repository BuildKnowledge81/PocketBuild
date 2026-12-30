import Foundation
import ImporterBase

/// A value while the code of a Package.swift runs.
package indirect enum ScriptValue {
    case none, bool(Bool), number(Int), decimal(Double), text(String), list([ScriptValue]), table([(ScriptValue, ScriptValue)]), tuple([(String?, ScriptValue)])
    /// A name whose meaning depends on where it's used, such as `.iOS`, or a case of the code's own enums.
    case member(String, type: String, [(String?, ScriptValue)])
    case object(ScriptObject), function(ScriptClosure), type(String), range(ScriptValue, ScriptValue, Bool), builtin(String)
    /// Something that couldn't be worked out.
    case unknown(String)

    package var isNone: Bool { if case .none = self { return true } else { return false } }
    var string: String? { if case .text(let s) = self { return s } else { return nil } }
    var items: [ScriptValue]? {
        switch self {
        case .list(let items): return items
        case .table(let pairs): return pairs.map { .tuple([("key", $0.0), ("value", $0.1)]) }
        case .range(.number(let a), .number(let b), let closed) where b >= a && b - a < 100_000: return (a..<(closed ? b + 1 : b)).map { .number($0) }
        case .text(let s): return s.map { .text(String($0)) }
        default: return nil
        }
    }

    static func same(_ a: ScriptValue, _ b: ScriptValue) -> Bool {
        switch (a, b) {
        case (.none, .none): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.number(let x), .number(let y)): return x == y
        case (.decimal(let x), .decimal(let y)): return x == y
        case (.number(let x), .decimal(let y)), (.decimal(let y), .number(let x)): return Double(x) == y
        case (.text(let x), .text(let y)): return x == y
        case (.list(let x), .list(let y)): return x.count == y.count && zip(x, y).allSatisfy(same)
        case (.tuple(let x), .tuple(let y)), (.member(_, _, let x), .member(_, _, let y)):
            if case .member(let m, _, _) = a, case .member(let n, _, _) = b, m != n { return false }
            return x.count == y.count && zip(x, y).allSatisfy { same($0.1, $1.1) }
        case (.object(let x), .object(let y)):
            return x === y || x.kind == y.kind && x.fields.count == y.fields.count && zip(x.fields, y.fields).allSatisfy { $0.0 == $1.0 && same($0.1, $1.1) }
        // A plain dependency can be written as a text or as .byName or .target.
        case (.text(let s), .object(let o)), (.object(let o), .text(let s)): return ["byName", "target"].contains(o.kind) && o["name"]?.string == s
        case (.type(let x), .type(let y)): return x == y
        default: return false
        }
    }
}

/// A value of one of the code's own types, or something from PackageDescription such as a target, which code can change later.
package final class ScriptObject {
    /// The name of its type, if known.
    var type: String
    /// How it was made, such as `testTarget`.
    package var kind: String
    package var fields: [(String?, ScriptValue)]
    /// Changing a copy must not change the original.
    var isCopied: Bool

    init(type: String, kind: String, fields: [(String?, ScriptValue)], isCopied: Bool) {
        (self.type, self.kind, self.fields, self.isCopied) = (type, kind, fields, isCopied)
    }

    subscript(name: String) -> ScriptValue? {
        get { fields.first { $0.0 == name }?.1 }
        set {
            fields.removeAll { $0.0 == name && newValue == nil }
            guard let newValue else { return }
            if let i = fields.firstIndex(where: { $0.0 == name }) { fields[i].1 = newValue } else { fields.append((name, newValue)) }
        }
    }
}

package final class ScriptClosure {
    let function: ScriptFunction, scope: ScriptScope?, me: ScriptValue?, owner: String
    init(_ function: ScriptFunction, scope: ScriptScope?, me: ScriptValue? = nil, owner: String = "") {
        (self.function, self.scope, self.me, self.owner) = (function, scope, me, owner)
    }
}

final class ScriptScope {
    var values: [String: (value: ScriptValue, type: String)] = [:]
    var functions: [String: [ScriptFunction]] = [:]
    var computed: [String: ScriptProperty] = [:]
    let parent: ScriptScope?
    /// `self`, and the type that the code belongs to.
    var me: ScriptValue?
    var owner: String

    init(parent: ScriptScope?, me: ScriptValue? = nil, owner: String? = nil) {
        self.parent = parent
        self.me = me ?? parent?.me
        self.owner = owner ?? parent?.owner ?? ""
    }
    func holder(of name: String) -> ScriptScope? { values[name] != nil ? self : parent?.holder(of: name) }
}

/// Carries out the code of a Package.swift.
package final class ScriptRunner {
    private enum Flow { case on, value(ScriptValue), give(ScriptValue), leave, next }
    private struct Thrown: Error {}

    private let global = ScriptScope(parent: nil)
    private var types: [String: ScriptType] = [:]
    private var extensions: [String: [ScriptType]] = [:]
    private var aliases: [String: String] = [:]
    private var statics: [String: ScriptValue] = [:]
    private var evaluating: Set<String> = []
    private var running: [ObjectIdentifier] = []
    private var steps = 0, depth = 0
    private let folder: URL?
    /// Parts of the code that couldn't be carried out.
    package private(set) var problems: [String] = []
    /// Whether code that may change the package later didn't run.
    package private(set) var hasSkippedSteps = false
    /// The packages that were made. Normally that's one.
    package private(set) var packages: [ScriptObject] = []

    package init(_ source: String, folder: URL?, host: ScriptHost = ScriptHost()) throws {
        self.folder = folder
        let (statements, unreadable) = ScriptParser.program(try ScriptLexer.tokens(source, host: host))
        problems = unreadable
        hasSkippedSteps = !unreadable.isEmpty
        try declare(statements, in: global)
        for statement in statements {
            do { _ = try run(statement, in: global) } catch {
                problems.append(error is Thrown ? "code that stops with an error" : "\(error)")
                if case .variable(let pattern, _, _) = statement { bindUnknown(pattern, in: global) } else { hasSkippedSteps = true }
                if steps > Self.limit { break }
            }
        }
    }

    private static let limit = 400_000

    private func step() throws {
        steps += 1
        if steps > Self.limit { throw ScriptError("code that takes too long") }
    }

    // MARK: Types

    /// Functions and types can be used before the place where they're written.
    private func declare(_ statements: [ScriptStatement], in scope: ScriptScope) throws {
        for statement in statements {
            switch statement {
            case .function(let function): scope.functions[function.name, default: []].append(function)
            case .type(let type): declare(type, in: "")
            case .alias(let name, let type): aliases[name] = type
            case .computed(let property): scope.computed[property.name] = property
            default: break
            }
        }
    }

    private func declare(_ type: ScriptType, in outer: String) {
        let name = outer.isEmpty ? type.name : outer + "." + type.name
        if type.isExtension { extensions[Self.plain(type.name), default: []].append(type) } else { types[name] = type; extensions[name, default: []].append(type) }
        let path = type.isExtension ? Self.plain(type.name) : name
        for (alias, target) in type.aliases { aliases[path + "." + alias] = target }
        for inner in type.inner { declare(inner, in: path) }
    }

    /// Different ways to write the same type become one.
    private static func plain(_ type: String) -> String {
        var type = type
        if type.hasPrefix("PackageDescription.") { type.removeFirst(19) }
        for name in ["Array<", "Set<", "Optional<"] where type.hasPrefix(name) && type.hasSuffix(">") {
            let inner = plain(String(type.dropFirst(name.count).dropLast()))
            return name == "Optional<" ? inner : "[\(inner)]"
        }
        if type.hasPrefix("["), type.hasSuffix("]"), !type.contains(":") { return "[\(plain(String(type.dropFirst().dropLast())))]" }
        return ["TargetDependency": "Target.Dependency", "PackageDescription.Target": "Target"][type] ?? type
    }

    /// The full name of a type as it's written inside another one.
    private func resolve(_ type: String, in owner: String, tries: Int = 0) -> String {
        guard !type.isEmpty, tries < 20 else { return "" }
        let type = Self.plain(type)
        if type.hasPrefix("["), !type.contains(":") { return "[\(resolve(String(type.dropFirst().dropLast()), in: owner, tries: tries + 1))]" }
        if type == "Self" { return owner }
        if type.hasPrefix("Self.") { return resolve(String(type.dropFirst(5)), in: owner, tries: tries + 1) }
        var place = owner
        while true {
            let name = place.isEmpty ? type : place + "." + type
            if let target = aliases[name], target != type { return resolve(target, in: place, tries: tries + 1) }
            if types[name] != nil || !place.isEmpty && extensions[name] != nil { return name }
            guard !place.isEmpty else { return type }
            place = place.lastIndex(of: ".").map { String(place[..<$0]) } ?? ""
        }
    }

    private static func element(_ type: String) -> String {
        type.hasPrefix("[") && type.hasSuffix("]") && !type.contains(":") ? String(type.dropFirst().dropLast()) : ""
    }

    private func typeName(of value: ScriptValue) -> [String] {
        switch value {
        case .text: return ["String", "StringProtocol"]
        case .number: return ["Int"]
        case .bool: return ["Bool"]
        case .list: return extensions.keys.filter { $0.hasPrefix("[") }.sorted() + ["Array", "Set", "Collection", "Sequence"]
        case .table: return ["Dictionary"] + extensions.keys.filter { $0.hasPrefix("[") && $0.contains(":") }.sorted()
        case .member(_, let type, _): return type.isEmpty ? extensions.keys.sorted() : [type]
        case .object(let object): return object.type.isEmpty ? extensions.keys.filter { types[$0] == nil }.sorted() : [object.type]
        default: return []
        }
    }

    private func members<T>(_ names: [String], _ find: (ScriptType) -> T?) -> (T, owner: String)? {
        for name in names { for part in extensions[name] ?? [] { if let found = find(part) { return (found, name) } } }
        return nil
    }

    /// A static property or an enum case, if the code has one with this name.
    private func staticMember(_ name: String, of type: String) throws -> ScriptValue? {
        for part in extensions[type] ?? [] {
            if part.cases.contains(where: { $0.name == name }) { return .member(name, type: type, []) }
            guard let property = part.staticProperties.first(where: { $0.name == name }) else { continue }
            let key = type + "." + name
            if let known = statics[key] { return known }
            // "static let core = core" can only mean something else than itself.
            guard evaluating.insert(key).inserted else { return nil }
            defer { evaluating.remove(key) }
            let scope = ScriptScope(parent: global, me: .type(type), owner: type), hint = resolve(property.type, in: type)
            if let getter = property.getter { return try value(of: getter, in: scope, hint: hint) }
            let value = try property.value.map { try evaluate($0, in: scope, hint: hint) } ?? ScriptValue.none
            statics[key] = value
            return value
        }
        if let inner = types[type + "." + name].map({ _ in type + "." + name }) ?? (extensions[type + "." + name] != nil ? type + "." + name : nil) { return .type(inner) }
        if name == "allCases", let type = types[type], !type.cases.isEmpty { return .list(type.cases.map { .member($0.name, type: resolve(type.name, in: ""), []) }) }
        return nil
    }

    private func staticFunction(_ name: String, of type: String, for arguments: [ScriptArgument]) -> ScriptFunction? {
        for part in extensions[type] ?? [] {
            if let found = part.staticFunctions.first(where: { $0.name == name && fits($0, arguments) }), !isRunning(found, in: type) { return found }
        }
        return nil
    }

    /// Inside a function that adds to Target.target, "target(" can also mean the original one.
    private func isRunning(_ function: ScriptFunction, in type: String) -> Bool { types[type] == nil && running.contains(ObjectIdentifier(function)) }

    /// Whether a call's labels match a function's.
    private func fits(_ function: ScriptFunction, _ arguments: [ScriptArgument]) -> Bool { match(function, arguments) != nil }

    /// Which argument each parameter gets.
    private func match(_ function: ScriptFunction, _ arguments: [ScriptArgument]) -> [[ScriptArgument]]? {
        var i = 0, out: [[ScriptArgument]] = []
        for (number, parameter) in function.parameters.enumerated() {
            var mine: [ScriptArgument] = []
            if i < arguments.count {
                let isTrailing: Bool = { if case .closure = arguments[i].value { return arguments[i].label == nil && i == arguments.count - 1 } else { return false } }()
                // A closure after the call has no label, and belongs to the last parameters that have none yet.
                if arguments[i].label == parameter.label || isTrailing && function.parameters[(number + 1)...].allSatisfy({ $0.standard != nil }) {
                    mine.append(arguments[i])
                    i += 1
                    if parameter.isVariadic { while i < arguments.count, arguments[i].label == nil { mine.append(arguments[i]); i += 1 } }
                }
            }
            if mine.isEmpty, parameter.standard == nil, !parameter.isVariadic { return nil }
            out.append(mine)
        }
        return i == arguments.count ? out : nil
    }

    // MARK: Statements

    private func run(_ statements: [ScriptStatement], in scope: ScriptScope, hint: String = "") throws -> Flow {
        try declare(statements, in: scope)
        var last = Flow.on
        for statement in statements {
            last = try run(statement, in: scope, hint: hint)
            switch last {
            case .on, .value: continue
            default: return last
            }
        }
        return last
    }

    /// What a function or a calculated property gives back.
    private func value(of statements: [ScriptStatement], in scope: ScriptScope, hint: String) throws -> ScriptValue {
        guard running.count < 60 else { throw ScriptError("functions that call each other too deeply") }
        switch try run(statements, in: ScriptScope(parent: scope), hint: hint) {
        case .value(let value): return statements.count == 1 ? value : .none
        case .give(let value): return value
        default: return .none
        }
    }

    private func run(_ statement: ScriptStatement, in scope: ScriptScope, hint: String = "") throws -> Flow {
        try step()
        switch statement {
        case .nothing, .function, .type, .alias, .computed: return .on
        case .several(let all):
            for one in all { _ = try run(one, in: scope) }
            return .on
        case .expression(let expression): return .value(try evaluate(expression, in: scope, hint: hint))
        case .variable(let pattern, let type, let expression):
            let type = resolve(type, in: scope.owner)
            let value = try expression.map { copy(try evaluate($0, in: scope, hint: type)) } ?? .none
            if case .bind(let name) = pattern { scope.values[name] = (value, type.isEmpty ? listType(of: value) : type) } else { _ = try bind(pattern, to: value, in: scope) }
            return .on
        case .assign(let place, let mark, let expression):
            if mark == "=" {
                if case .name("_") = place { _ = try evaluate(expression, in: scope); return .on }
                try assign(copy(try evaluate(expression, in: scope, hint: type(of: place, in: scope))), to: place, in: scope)
            } else {
                let old = try evaluate(place, in: scope), new = try evaluate(expression, in: scope, hint: type(of: place, in: scope))
                try assign(combine(String(mark.dropLast()), old, new), to: place, in: scope)
            }
            return .on
        case .conditional(let conditions, let yes, let no):
            let inner = ScriptScope(parent: scope)
            return try holds(conditions, in: inner) ? run(yes, in: inner, hint: hint) : run(no, in: ScriptScope(parent: scope), hint: hint)
        case .guarded(let conditions, let no): return try holds(conditions, in: scope) ? .on : run(no, in: ScriptScope(parent: scope), hint: hint)
        case .choose(let subject, let cases):
            let value = try evaluate(subject, in: scope)
            for item in cases {
                for pattern in item.patterns {
                    let inner = ScriptScope(parent: scope)
                    guard try bind(pattern, to: value, in: inner), try item.condition.map({ try isTrue($0, in: inner) }) ?? true else { continue }
                    let flow = try run(item.body, in: inner, hint: hint)
                    if case .leave = flow { return .on }
                    return flow
                }
            }
            return .on
        case .loop(let pattern, let items, let filter, let body):
            guard let items = try evaluate(items, in: scope).items else { throw ScriptError("a loop over something unknown") }
            loop: for item in items {
                try step()
                let inner = ScriptScope(parent: scope)
                guard try bind(pattern, to: item, in: inner), try filter.map({ try isTrue($0, in: inner) }) ?? true else { continue }
                switch try run(body, in: inner) {
                case .give(let value): return .give(value)
                case .leave: break loop
                default: break
                }
            }
            return .on
        case .repeating(let conditions, let body):
            loop: while true {
                try step()
                let inner = ScriptScope(parent: scope)
                guard try holds(conditions, in: inner) else { break }
                switch try run(body, in: inner) {
                case .give(let value): return .give(value)
                case .leave: break loop
                default: break
                }
            }
            return .on
        case .attempt(let main, let other):
            do { return try run(main, in: ScriptScope(parent: scope), hint: hint) } catch is Thrown {
                let inner = ScriptScope(parent: scope)
                inner.values["error"] = (.text("error"), "")
                return try run(other, in: inner, hint: hint)
            }
        case .give(let expression): return .give(try expression.map { try evaluate($0, in: scope, hint: hint) } ?? .none)
        case .leave: return .leave
        case .next: return .next
        case .fail: throw Thrown()
        }
    }

    private func holds(_ conditions: [ScriptCondition], in scope: ScriptScope) throws -> Bool {
        for condition in conditions {
            switch condition {
            case .test(let expression): guard try isTrue(expression, in: scope) else { return false }
            case .bind(let pattern, let expression, let type):
                guard try bind(pattern, to: evaluate(expression, in: scope, hint: resolve(type, in: scope.owner)), in: scope) else { return false }
            }
        }
        return true
    }

    private func isTrue(_ expression: ScriptExpression, in scope: ScriptScope) throws -> Bool {
        let value = try evaluate(expression, in: scope)
        guard case .bool(let answer) = value else {
            if case .unknown(let why) = value { throw ScriptError(why) }
            throw ScriptError("a condition that isn't clear")
        }
        return answer
    }

    private func bind(_ pattern: ScriptPattern, to value: ScriptValue, in scope: ScriptScope) throws -> Bool {
        switch pattern {
        case .any: return true
        case .bind(let name): scope.values[name] = (value, listType(of: value)); return true
        case .present(let inner): return try !value.isNone && bind(inner, to: value, in: scope)
        case .value(let expression):
            let other = try evaluate(expression, in: scope)
            if case .range(let low, let high, let closed) = other, let below = order(low, value), let above = order(value, high) {
                return below != .orderedDescending && (above == .orderedAscending || closed && above == .orderedSame)
            }
            return ScriptValue.same(value, other)
        case .member(let name, let parts):
            var inside: [(String?, ScriptValue)] = []
            switch value {
            case .member(name, _, let values): inside = values
            case .object(let object) where object.kind == name || name == "byNameItem" && object.kind == "byName": inside = object.fields
            case .none where name == "none": return true
            case .object, .member, .none: return false
            default: guard name == "some" else { return false }; inside = [(nil, value)]
            }
            if parts.count == 1, inside.count > 1 { return try bind(parts[0], to: .tuple(inside), in: scope) }
            for (number, part) in parts.enumerated() { guard try bind(part, to: number < inside.count ? inside[number].1 : .none, in: scope) else { return false } }
            return true
        case .tuple(let parts):
            guard case .tuple(let values) = value, values.count == parts.count else { throw ScriptError("values that don't fit") }
            for (part, value) in zip(parts, values) { guard try bind(part, to: value.1, in: scope) else { return false } }
            return true
        }
    }

    private func bindUnknown(_ pattern: ScriptPattern, in scope: ScriptScope) {
        switch pattern {
        case .bind(let name): scope.values[name] = (.unknown(problems.last ?? name), "")
        case .tuple(let parts): for part in parts { bindUnknown(part, in: scope) }
        default: break
        }
    }

    // MARK: Changing values

    /// The code's own structs are copied when they get another name. Targets and packages are shared.
    private func copy(_ value: ScriptValue) -> ScriptValue {
        guard case .object(let object) = value, object.isCopied else { return value }
        return .object(ScriptObject(type: object.type, kind: object.kind, fields: object.fields, isCopied: true))
    }

    private func listType(of value: ScriptValue) -> String {
        switch value {
        case .object(let object): return object.type
        case .member(_, let type, _): return type
        case .list(let items): return items.first.map { "[\(listType(of: $0))]" }.flatMap { $0 == "[]" ? "" : $0 } ?? ""
        default: return ""
        }
    }

    /// What kind of value belongs in a place, to understand names such as `.basics`.
    private func type(of place: ScriptExpression, in scope: ScriptScope) -> String {
        switch place {
        case .name(let name):
            if let holder = scope.holder(of: name) { return holder.values[name]?.type ?? "" }
            if case .object(let object)? = scope.me { return fieldType(name, of: object.type) }
            return ""
        case .member(let base, let name):
            if case .name("self") = base, case .object(let object)? = scope.me { return fieldType(name, of: object.type) }
            let owner = type(of: base, in: scope)
            return owner.isEmpty ? Self.fieldTypes[name] ?? "" : fieldType(name, of: owner)
        case .optional(let inner): return type(of: inner, in: scope)
        case .item(let base, _): return Self.element(type(of: base, in: scope))
        default: return ""
        }
    }

    private func fieldType(_ name: String, of owner: String) -> String {
        if let (property, place) = members([owner], { $0.properties.first { $0.name == name } }) { return resolve(property.type, in: place) }
        if owner == "Package", name == "dependencies" { return "[Package.Dependency]" }
        return types[owner] == nil ? Self.fieldTypes[name] ?? "" : ""
    }

    private static let fieldTypes = [
        "name": "String", "path": "String", "url": "String", "products": "[Product]", "dependencies": "[Target.Dependency]", "swiftSettings": "[SwiftSetting]",
        "cSettings": "[CSetting]", "cxxSettings": "[CXXSetting]", "linkerSettings": "[LinkerSetting]", "resources": "[Resource]", "platforms": "[SupportedPlatform]",
        "plugins": "[Target.PluginUsage]", "exclude": "[String]", "sources": "[String]", "package": "String", "publicHeadersPath": "String", "traits": "[Trait]",
        "swiftLanguageModes": "[SwiftLanguageMode]", "swiftLanguageVersions": "[SwiftVersion]", "condition": "TargetDependencyCondition",
    ]

    private func assign(_ value: ScriptValue, to place: ScriptExpression, in scope: ScriptScope) throws {
        switch place {
        case .name(let name):
            if name == "self" {
                if case .object(let mine)? = scope.me, case .object(let other) = value { (mine.kind, mine.fields) = (other.kind, other.fields) }
                var outer: ScriptScope? = scope
                while let this = outer { this.me = value; outer = this.parent === global ? nil : this.parent }
            } else if let holder = scope.holder(of: name) { holder.values[name]?.value = value }
            else if case .object(let object)? = scope.me { object[name] = value }
            else if statics[scope.owner + "." + name] != nil { statics[scope.owner + "." + name] = value }
            else { throw ScriptError("a change to \(name)") }
        case .optional(let inner): try assign(value, to: inner, in: scope)
        case .member(let base, let name):
            switch try evaluate(base, in: scope) {
            case .object(let object): object[name] = value
            case .tuple(var parts):
                guard let i = parts.firstIndex(where: { $0.0 == name }) ?? Int(name), parts.indices.contains(i) else { throw ScriptError("a change to \(name)") }
                parts[i].1 = value
                try assign(.tuple(parts), to: base, in: scope)
            case .type(let type): statics[type + "." + name] = value
            case .none: break
            default: throw ScriptError("a change to \(name)")
            }
        case .item(let base, let arguments):
            guard let key = try arguments.first.map({ try evaluate($0.value, in: scope) }) else { throw ScriptError("an unusual change") }
            switch (try evaluate(base, in: scope), key) {
            case (.list(var items), .number(let i)) where items.indices.contains(i): items[i] = value; try assign(.list(items), to: base, in: scope)
            case (.table(var pairs), _):
                pairs.removeAll { ScriptValue.same($0.0, key) }
                if !value.isNone { pairs.append((key, value)) }
                try assign(.table(pairs), to: base, in: scope)
            default: throw ScriptError("a change to part of a list")
            }
        default: throw ScriptError("an unusual change")
        }
    }

    // MARK: Expressions

    private func evaluate(_ expression: ScriptExpression, in scope: ScriptScope, hint: String = "") throws -> ScriptValue {
        try step()
        depth += 1
        defer { depth -= 1 }
        guard depth < 500 else { throw ScriptError("code that is nested too deeply") }
        // Names such as T and Element stand for any type.
        let hint = hint == "Element" || hint.count == 1 || hint == "[Element]" ? "" : hint
        switch expression {
        case .text(let pieces):
            var text = ""
            for piece in pieces { text += try piece.code.map { describe(try evaluate($0, in: scope)) } ?? piece.plain }
            guard text.count < 200_000 else { throw ScriptError("a text that is too long") }
            return .text(text)
        case .number(let text):
            if let whole = Int(text) { return .number(whole) }
            if text.hasPrefix("0x"), let whole = Int(text.dropFirst(2), radix: 16) { return .number(whole) }
            return Double(text).map { .decimal($0) } ?? .unknown("the number \(text)")
        case .bool(let value): return .bool(value)
        case .none: return .none
        case .list(let items): return .list(try items.map { copy(try known($0, in: scope, hint: Self.element(hint))) })
        case .table(let pairs):
            let types = hint.hasPrefix("[") ? hint.dropFirst().dropLast().split(separator: ":").map(String.init) : []
            return .table(try pairs.map { (try evaluate($0.0, in: scope, hint: types.first ?? ""), try evaluate($0.1, in: scope, hint: types.count == 2 ? types[1] : "")) })
        case .tuple(let parts):
            let types = hint.hasPrefix("(") ? hint.dropFirst().dropLast().split(separator: ",").map(String.init) : []
            return .tuple(try parts.enumerated().map { ($1.label, try evaluate($1.value, in: scope, hint: types.count == parts.count ? types[$0] : "")) })
        case .choice(let test, let yes, let no): return try evaluate(isTrue(test, in: scope) ? yes : no, in: scope, hint: hint)
        case .closure(let function): return .function(ScriptClosure(function, scope: scope, me: scope.me, owner: scope.owner))
        case .block(let statement):
            switch try run(statement, in: scope, hint: hint) {
            case .value(let value), .give(let value): return value
            default: return .none
            }
        case .path(let names):
            let body = names.reduce(ScriptExpression.name("$0")) { $1 == "self" ? $0 : .member($0, $1) }
            return .function(ScriptClosure(ScriptFunction(name: "", parameters: [], result: "", body: [.expression(body)]), scope: scope))
        case .cast(let inner, let type): return try evaluate(inner, in: scope, hint: resolve(type, in: scope.owner))
        case .typed(let name): return .type(resolve(name, in: scope.owner))
        case .optional(let inner): return try evaluate(inner, in: scope, hint: hint)
        case .prefix(let mark, let inner):
            switch mark {
            case "!": return .bool(!(try isTrue(inner, in: scope)))
            case "-":
                switch try evaluate(inner, in: scope) {
                case .number(let n): return .number(-n)
                case .decimal(let n): return .decimal(-n)
                default: throw ScriptError("an unusual minus")
                }
            case "try?": do { return try evaluate(inner, in: scope, hint: hint) } catch is Thrown { return .none }
            default: return try evaluate(inner, in: scope, hint: hint)
            }
        case .binary(let mark, let left, let right):
            switch mark {
            case "&&": return .bool(try isTrue(left, in: scope) && isTrue(right, in: scope))
            case "||": return .bool(try isTrue(left, in: scope) || isTrue(right, in: scope))
            case "??":
                let value = try evaluate(left, in: scope, hint: hint)
                return value.isNone ? try evaluate(right, in: scope, hint: hint) : value
            default:
                let first = mark == "+" ? try known(left, in: scope, hint: hint) : try evaluate(left, in: scope)
                let type = mark == "+" ? (hint.isEmpty ? self.type(of: left, in: scope) : hint) : listType(of: first)
                let other = type.isEmpty && mark == "+" ? listType(of: first) : type
                return try combine(mark, first, mark == "+" ? known(right, in: scope, hint: other) : evaluate(right, in: scope, hint: other))
            }
        case .name(let name): return try named(name, in: scope)
        case .implicit(let name): return try implicit(name, hint: hint)
        case .member(let base, let name):
            if case .member(.name("ProcessInfo"), _) = base, name == "environment" { return .table([]) }
            // In ".Names.core", the kind of the whole decides what the first part means.
            return try member(name, of: evaluate(base, in: scope, hint: Self.startsWithDot(base) ? hint : ""))
        case .item(let base, let arguments):
            guard let first = arguments.first else { throw ScriptError("an empty [ ]") }
            let value = try evaluate(base, in: scope), key = try evaluate(first.value, in: scope)
            switch (value, key) {
            case (.none, _): return .none
            case (.table(let pairs), _):
                if let found = pairs.first(where: { ScriptValue.same($0.0, key) }) { return found.1 }
                return try arguments.first { $0.label == "default" }.map { try evaluate($0.value, in: scope) } ?? .none
            case (.list(let items), .number(let i)):
                guard items.indices.contains(i) else { throw Thrown() }
                return items[i]
            case (.list(let items), .range(.number(let a), .number(let b), let closed)):
                let last = closed ? b + 1 : b
                guard a >= 0, last <= items.count, a <= last else { throw Thrown() }
                return .list(Array(items[a..<last]))
            default: throw ScriptError("an unusual [ ]")
            }
        case .call(let function, let arguments): return try call(function, arguments, in: scope, hint: hint)
        }
    }

    /// Like `evaluate`, but when part of a list can't be worked out, the rest of the list is still useful.
    private func known(_ expression: ScriptExpression, in scope: ScriptScope, hint: String) throws -> ScriptValue {
        do { return try evaluate(expression, in: scope, hint: hint) } catch let error as ScriptError where steps < Self.limit && running.isEmpty {
            problems.append(error.description)
            return .unknown(error.description)
        }
    }

    private static func startsWithDot(_ expression: ScriptExpression) -> Bool {
        switch expression {
        case .implicit: return true
        case .member(let base, _): return startsWithDot(base)
        default: return false
        }
    }

    private func describe(_ value: ScriptValue) -> String {
        switch value {
        case .text(let s): return s
        case .number(let n): return "\(n)"
        case .decimal(let n): return "\(n)"
        case .bool(let b): return "\(b)"
        case .none: return "nil"
        case .member(let name, _, _): return name
        case .list(let items): return "[" + items.map { $0.string.map { "\"\($0)\"" } ?? describe($0) }.joined(separator: ", ") + "]"
        case .object(let object): return object["name"].map(describe) ?? object.kind
        default: return "?"
        }
    }

    private func order(_ a: ScriptValue, _ b: ScriptValue) -> ComparisonResult? {
        func compare<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame }
        switch (a, b) {
        case (.number(let x), .number(let y)): return compare(x, y)
        case (.decimal(let x), .decimal(let y)): return compare(x, y)
        case (.text(let x), .text(let y)): return compare(x, y)
        default: return nil
        }
    }

    private func combine(_ mark: String, _ a: ScriptValue, _ b: ScriptValue) throws -> ScriptValue {
        if case .unknown(let why) = a, mark != "+" { throw ScriptError(why) }
        if case .unknown(let why) = b, mark != "+" { throw ScriptError(why) }
        switch (mark, a, b) {
        case ("==", _, _), ("===", _, _): return .bool(ScriptValue.same(a, b))
        case ("!=", _, _), ("!==", _, _): return .bool(!ScriptValue.same(a, b))
        case ("+", .text(let x), .text(let y)):
            guard x.count + y.count < 200_000 else { throw ScriptError("a text that is too long") }
            return .text(x + y)
        case ("+", .list(let x), .list(let y)):
            guard x.count + y.count < 50_000 else { throw ScriptError("a list that is too long") }
            return .list(x + y)
        // The part that was understood is still useful.
        case ("+", .list(let x), .unknown): return .list(x + [b])
        case ("+", .unknown, .list(let y)): return .list([a] + y)
        case ("+", .none, .list): return b
        case ("+", .list, .none): return a
        case ("-", .list(let x), .list(let y)): return .list(x.filter { item in !y.contains { ScriptValue.same(item, $0) } })
        case ("..<", _, _): return .range(a, b, false)
        case ("...", _, _): return .range(a, b, true)
        case (_, .number(let x), .number(let y)):
            var result = (partialValue: 0, overflow: false)
            switch mark {
            case "+": result = x.addingReportingOverflow(y)
            case "-": result = x.subtractingReportingOverflow(y)
            case "*": result = x.multipliedReportingOverflow(by: y)
            case "/": result = x.dividedReportingOverflow(by: y)
            case "%": result = x.remainderReportingOverflow(dividingBy: y)
            case "<": return .bool(x < y)
            case ">": return .bool(x > y)
            case "<=": return .bool(x <= y)
            case ">=": return .bool(x >= y)
            default: throw ScriptError("“\(mark)” with these values")
            }
            if result.overflow { throw Thrown() }
            return .number(result.partialValue)
        default:
            guard let order = order(a, b) else { throw ScriptError("“\(mark)” with these values") }
            switch mark {
            case "<": return .bool(order == .orderedAscending)
            case ">": return .bool(order == .orderedDescending)
            case "<=": return .bool(order != .orderedDescending)
            case ">=": return .bool(order != .orderedAscending)
            default: throw ScriptError("“\(mark)” with these values")
            }
        }
    }

    // MARK: Names

    private func named(_ name: String, in scope: ScriptScope) throws -> ScriptValue {
        if name == "self" || name == "Self", let me = scope.me { return name == "Self" ? .type(scope.owner) : me }
        let holder = scope.holder(of: name)
        if let holder, holder !== global { return holder.values[name]!.value }
        if let mine = try ownMember(name, in: scope) { return mine }
        if let holder { return holder.values[name]!.value }
        var place: ScriptScope? = scope
        while let this = place {
            if let property = this.computed[name] { return try value(of: property.getter ?? [], in: this, hint: resolve(property.type, in: this.owner)) }
            if let function = this.functions[name]?.first { return .function(ScriptClosure(function, scope: this, me: this.me, owner: this.owner)) }
            place = this.parent
        }
        if ["#file", "#filePath", "#fileID"].contains(name) { return .text((folder?.path ?? "") + "/Package.swift") }
        if ["+", "<", ">", "==", "&&", "||"].contains(name) { return .builtin(name) }
        let type = resolve(name, in: scope.owner)
        if types[type] != nil || extensions[type] != nil || name.first?.isUppercase == true { return .type(type) }
        throw ScriptError("“\(name)”, which isn't known")
    }

    /// Something that belongs to the type that the running code is part of.
    private func ownMember(_ name: String, in scope: ScriptScope) throws -> ScriptValue? {
        guard let me = scope.me else { return nil }
        if case .type = me {} else {
            if case .object(let object) = me, let value = object[name] { return value }
            if let value = try userMember(name, of: me) { return value }
            if case .object(let object) = me, types[object.type] == nil, Self.fieldTypes[name] != nil { return try member(name, of: me) }
        }
        var owner = scope.owner
        while !owner.isEmpty {
            if let value = try staticMember(name, of: owner) { return value }
            owner = owner.lastIndex(of: ".").map { String(owner[..<$0]) } ?? ""
        }
        return nil
    }

    /// A calculated property or a function that the code adds to a type.
    private func userMember(_ name: String, of value: ScriptValue) throws -> ScriptValue? {
        let names = typeName(of: value)
        if let (property, owner) = members(names, { $0.properties.first { $0.name == name && $0.getter != nil } }) {
            return try self.value(of: property.getter ?? [], in: ScriptScope(parent: global, me: value, owner: owner), hint: resolve(property.type, in: owner))
        }
        if let (function, owner) = members(names, { $0.functions.first { $0.name == name } }) { return .function(ScriptClosure(function, scope: global, me: value, owner: owner)) }
        return nil
    }

    private func implicit(_ name: String, hint: String) throws -> ScriptValue {
        for type in [hint, Self.element(hint)] where !type.isEmpty { if let found = try staticMember(name, of: type) { return found } }
        if hint.isEmpty {
            for type in extensions.keys.sorted() { if let found = try staticMember(name, of: type) { if case .type = found { continue }; return found } }
        }
        if name == "none" { return .none }
        return .member(name, type: "", [])
    }

    private func member(_ name: String, of value: ScriptValue) throws -> ScriptValue {
        switch value {
        case .none: return .none
        case .unknown(let why): throw ScriptError(why)
        case .type(let type):
            if name == "self" { return value }
            if name == "init" {
                let call = ScriptExpression.call(.member(.typed(type), "init"), [ScriptArgument(label: nil, value: .name("$0"))])
                return .function(ScriptClosure(ScriptFunction(name: "", parameters: [], result: "", body: [.expression(call)]), scope: global))
            }
            if let found = try staticMember(name, of: type) { return found }
            switch (type, name) {
            case ("Context", "environment"): return .table([])
            case ("Context", "packageDirectory"): return .text(folder?.path ?? "")
            case ("Context", _): return .none
            case ("ProcessInfo", _): return .builtin("ProcessInfo")
            case ("FileManager", _): return .builtin("FileManager")
            case ("CommandLine", "arguments"): return .list([])
            default: break
            }
            if types[type] != nil { throw ScriptError("\(type).\(name)") }
            return .member(name, type: "", [])
        case .object(let object):
            if let field = object[name] { return field }
            if let found = try userMember(name, of: value) { return found }
            guard types[object.type] == nil else { return .none }
            switch name {
            case "type":
                let kinds = ["target": "regular", "executableTarget": "executable", "testTarget": "test", "systemLibrary": "system", "binaryTarget": "binary"]
                return .member(kinds[object.kind] ?? object.kind, type: "", [])
            case "isTest": return .bool(object.kind == "testTarget")
            case "dependencies", "exclude", "resources", "targets", "products": return .list([])
            default: return .none
            }
        case .member(let label, let type, let values):
            if name == "rawValue" {
                guard let item = types[type]?.cases.first(where: { $0.name == label }) else { return .text(label) }
                return try item.raw.map { try evaluate($0, in: global) } ?? .text(label)
            }
            if let found = values.first(where: { $0.0 == name }) { return found.1 }
        case .tuple(let parts):
            if let found = parts.first(where: { $0.0 == name }) ?? Int(name).flatMap({ parts.indices.contains($0) ? parts[$0] : nil }) { return found.1 }
            if parts.count == 2, let i = ["key": 0, "value": 1, "offset": 0, "element": 1][name] { return parts[i].1 }
        // Xcode runs this code in a folder of its own choice. Files next to the package are never found, as when it was downloaded.
        case .builtin("FileManager") where name == "currentDirectoryPath": return .text(folder?.path ?? "/")
        case .builtin("ProcessInfo"): return name == "environment" ? .table([]) : .unknown("ProcessInfo.\(name)")
        default: break
        }
        if let found = try userMember(name, of: value) { return found }
        if case .table(let pairs) = value, ["keys", "values"].contains(name) { return .list(pairs.map { name == "keys" ? $0.0 : $0.1 }) }
        if let items = value.items {
            switch name {
            case "count": return .number(items.count)
            case "isEmpty": return .bool(items.isEmpty)
            case "first": return items.first ?? .none
            case "last": return items.last ?? .none
            case "indices": return .range(.number(0), .number(items.count), false)
            case "lazy": return value
            default: break
            }
        }
        if let text = value.string {
            switch name {
            case "path", "description": return value
            case "major", "minor", "patch", "prereleaseIdentifiers", "buildMetadataIdentifiers":
                guard let version = PackageVersion(text) else { break }
                if let i = ["major", "minor", "patch"].firstIndex(of: name) { return .number(version.numbers[i]) }
                return .list(name.hasPrefix("p") ? version.suffix.split(separator: ".").map { .text(String($0)) } : [])
            case "lastPathComponent": return .text((text as NSString).lastPathComponent)
            case "pathExtension": return .text((text as NSString).pathExtension)
            default: break
            }
        }
        if name == "description" { return .text(describe(value)) }
        // Used as a function: "strings.map(Int.init)" or "list.append".
        return .unknown("“\(name)”, which isn't supported")
    }

    // MARK: Calls

    private func call(_ function: ScriptExpression, _ arguments: [ScriptArgument], in scope: ScriptScope, hint: String) throws -> ScriptValue {
        switch function {
        case .name(let name):
            if let holder = scope.holder(of: name), case .function(let closure)? = holder.values[name]?.value { return try call(closure, arguments, in: scope) }
            var place: ScriptScope? = scope
            while let this = place, this !== global {
                if let found = this.functions[name]?.first(where: { fits($0, arguments) }) { return try call(found, arguments, in: scope, home: this, me: this.me, owner: this.owner) }
                place = this.parent
            }
            if let me = scope.me {
                if case .type = me {} else {
                    if let (found, owner) = members(typeName(of: me), { $0.functions.first { $0.name == name && fits($0, arguments) } }) { return try call(found, arguments, in: scope, me: me, owner: owner) }
                    if case .object(let object) = me, case .function(let closure)? = object[name] { return try call(closure, arguments, in: scope) }
                }
                var owner = scope.owner
                while !owner.isEmpty {
                    if let found = staticFunction(name, of: owner, for: arguments) { return try call(found, arguments, in: scope, me: .type(owner), owner: owner) }
                    owner = owner.lastIndex(of: ".").map { String(owner[..<$0]) } ?? ""
                }
            }
            if let found = global.functions[name]?.first(where: { fits($0, arguments) }) { return try call(found, arguments, in: scope) }
            if case .list? = scope.me { return try method(name, of: scope.me ?? .none, at: .name("self"), arguments, in: scope) }
            let type = name == "Self" ? scope.owner : resolve(name, in: scope.owner)
            if types[type] != nil { return try make(type, arguments, in: scope) }
            if !name.isEmpty, name.first?.isUppercase == false, let me = scope.me, case .type = me {
                // Inside "extension Target", "target(" is the one from PackageDescription.
                var owner = scope.owner
                while types[owner] != nil { owner = owner.lastIndex(of: ".").map { String(owner[..<$0]) } ?? "" }
                if !owner.isEmpty { return try describe(name, arguments, type: owner, in: scope) }
            }
            return try standard(name, arguments, in: scope, hint: hint)
        case .implicit(let name):
            var choices = [hint, Self.element(hint)].filter { !$0.isEmpty }
            if hint.isEmpty { choices = extensions.keys.sorted() }
            if name == "init", !hint.isEmpty { return types[hint] != nil ? try make(hint, arguments, in: scope) : try standard(hint, arguments, in: scope, hint: hint) }
            for type in choices { if let value = try staticCall(name, of: type, arguments, in: scope) { return value } }
            return try describe(name, arguments, type: hint, in: scope)
        case .member(let base, let name):
            let owner = try evaluate(base, in: scope, hint: Self.startsWithDot(base) ? hint : "")
            if case .type(let type) = owner {
                if name == "init" { return types[type] != nil ? try make(type, arguments, in: scope) : try standard(type, arguments, in: scope, hint: hint) }
                if let value = try staticCall(name, of: type, arguments, in: scope) { return value }
                if types[type] != nil { throw ScriptError("\(type).\(name)") }
                return try describe(name, arguments, type: type, in: scope)
            }
            return try method(name, of: owner, at: base, arguments, in: scope)
        case .typed(let name) where name.hasPrefix("["): return try arguments.first.map { try listed(evaluate($0.value, in: scope, hint: resolve(name, in: scope.owner))) } ?? (name.contains(":") ? .table([]) : .list([]))
        case .typed(let name):
            let type = resolve(name, in: scope.owner)
            if type.hasPrefix("[") { return try call(.typed(type), arguments, in: scope, hint: hint) }
            return try standard(String(name.prefix { $0 != "<" }), arguments, in: scope, hint: hint)
        case .optional(let inner):
            if try evaluate(inner, in: scope).isNone { return .none }
            return try call(inner, arguments, in: scope, hint: hint)
        default:
            guard case .function(let closure) = try evaluate(function, in: scope) else { throw ScriptError("an unusual call") }
            return try call(closure, arguments, in: scope)
        }
    }

    private func staticCall(_ name: String, of type: String, _ arguments: [ScriptArgument], in scope: ScriptScope) throws -> ScriptValue? {
        if let found = staticFunction(name, of: type, for: arguments) { return try call(found, arguments, in: scope, me: .type(type), owner: type) }
        if types[type]?.cases.contains(where: { $0.name == name }) == true { return .member(name, type: type, try arguments.map { ($0.label, try evaluate($0.value, in: scope)) }) }
        if case .function(let closure)? = try staticMember(name, of: type) { return try call(closure, arguments, in: scope) }
        return nil
    }

    private func call(_ closure: ScriptClosure, _ arguments: [ScriptArgument], in scope: ScriptScope) throws -> ScriptValue {
        if !closure.function.name.isEmpty { return try call(closure.function, arguments, in: scope, home: closure.scope, me: closure.me, owner: closure.owner) }
        return try call(closure, try arguments.map { try evaluate($0.value, in: scope) })
    }

    /// Calls a closure with values that were already worked out.
    private func call(_ closure: ScriptClosure, _ given: [ScriptValue], changed: ((ScriptValue) -> Void)? = nil) throws -> ScriptValue {
        let inner = ScriptScope(parent: closure.scope, me: closure.me, owner: closure.owner), function = closure.function
        running.append(ObjectIdentifier(function))
        defer { running.removeLast() }
        var given = given
        let names = function.parameters.map(\.name)
        // A pair can be taken apart into two parameters.
        if given.count == 1, names.count > 1 || names.isEmpty && function.usesSecond, case .tuple(let parts) = given[0] { given = parts.map(\.1) }
        for (number, value) in given.enumerated() {
            let type = number < names.count ? resolve(function.parameters[number].type, in: closure.owner) : ""
            inner.values[number < names.count ? names[number] : "$\(number)"] = (value, type.isEmpty ? listType(of: value) : type)
        }
        let result = try value(of: function.body, in: inner, hint: resolve(function.result, in: closure.owner))
        if let changed, let first = inner.values[names.first ?? "$0"] { changed(first.value) }
        return result
    }

    private func call(_ function: ScriptFunction, _ arguments: [ScriptArgument], in scope: ScriptScope, home: ScriptScope? = nil, me: ScriptValue? = nil, owner: String = "") throws -> ScriptValue {
        guard let given = match(function, arguments) else { throw ScriptError("a call to \(function.name) that doesn't fit") }
        let inner = ScriptScope(parent: home ?? global, me: me, owner: owner)
        for (parameter, values) in zip(function.parameters, given) {
            let type = resolve(parameter.type, in: owner)
            if parameter.isVariadic { inner.values[parameter.name] = (.list(try values.map { copy(try evaluate($0.value, in: scope, hint: type)) }), "[\(type)]") }
            else if let value = values.first { inner.values[parameter.name] = (copy(try evaluate(value.value, in: scope, hint: type)), type) }
            else if let standard = parameter.standard { inner.values[parameter.name] = (try evaluate(standard, in: inner, hint: type), type) }
        }
        running.append(ObjectIdentifier(function))
        defer { running.removeLast() }
        let result = try value(of: function.body, in: inner, hint: resolve(function.result, in: owner))
        for (parameter, values) in zip(function.parameters, given) where parameter.isInOut {
            if case .prefix("&", let place)? = values.first?.value, let value = inner.values[parameter.name]?.value { try assign(value, to: place, in: scope) }
        }
        return result
    }

    /// Makes a value of one of the code's own types.
    private func make(_ name: String, _ arguments: [ScriptArgument], in scope: ScriptScope) throws -> ScriptValue {
        guard let type = types[name] else { throw ScriptError(name) }
        let own = ScriptScope(parent: global, me: .type(name), owner: name)
        if !type.cases.isEmpty, arguments.count == 1, arguments[0].label == "rawValue" {
            let raw = try evaluate(arguments[0].value, in: scope)
            for item in type.cases where ScriptValue.same(try item.raw.map { try evaluate($0, in: own) } ?? .text(item.name), raw) { return .member(item.name, type: name, []) }
            return .none
        }
        let object = ScriptObject(type: name, kind: name, fields: [], isCopied: !type.isClass)
        let stored = type.properties.filter { $0.getter == nil }
        if let (function, _) = members([name], { $0.functions.first { $0.name == "init" && fits($0, arguments) } }), let given = match(function, arguments) {
            for property in stored { object[property.name] = try property.value.map { try evaluate($0, in: own, hint: resolve(property.type, in: name)) } ?? .none }
            let inner = ScriptScope(parent: global, me: .object(object), owner: name)
            for (parameter, values) in zip(function.parameters, given) {
                let type = resolve(parameter.type, in: name)
                inner.values[parameter.name] = (try (values.first?.value).map { copy(try evaluate($0, in: scope, hint: type)) } ?? parameter.standard.map { try evaluate($0, in: inner, hint: type) } ?? ScriptValue.none, type)
            }
            running.append(ObjectIdentifier(function))
            defer { running.removeLast() }
            _ = try value(of: function.body, in: inner, hint: "")
            return inner.me ?? .object(object)
        }
        var rest = arguments[...]
        for property in stored {
            let type = resolve(property.type, in: name)
            if rest.first?.label == property.name, let value = rest.popFirst() { object[property.name] = copy(try evaluate(value.value, in: scope, hint: type)) }
            else { object[property.name] = try property.value.map { try evaluate($0, in: own, hint: type) } ?? .none }
        }
        guard rest.isEmpty else { throw ScriptError("a \(name) that doesn't fit") }
        return .object(object)
    }

    /// Something from PackageDescription, such as `.target(name: "A")`.
    private func describe(_ kind: String, _ arguments: [ScriptArgument], type: String, in scope: ScriptScope) throws -> ScriptValue {
        let isPackage = kind == "Package"
        var fields: [(String?, ScriptValue)] = []
        for argument in arguments {
            var hint = argument.label.flatMap { Self.fieldTypes[$0] } ?? ""
            if isPackage, argument.label == "dependencies" { hint = "[Package.Dependency]" }
            if argument.label == "targets" { hint = isPackage ? "[Target]" : "[String]" }
            do { fields.append((argument.label, try evaluate(argument.value, in: scope, hint: hint))) } catch let error as ScriptError {
                problems.append("\(error)")
                fields.append((argument.label, .unknown("\(error)")))
            }
        }
        var type = Self.element(type).isEmpty ? type : Self.element(type)
        if type.isEmpty { type = isPackage ? "Package" : ["target", "testTarget", "executableTarget", "binaryTarget", "systemLibrary", "macro"].contains(kind) ? "Target" : "" }
        let object = ScriptObject(type: type, kind: kind, fields: fields, isCopied: false)
        if isPackage { packages.append(object) }
        return .object(object)
    }

    /// Functions and types that come with Swift.
    private func standard(_ name: String, _ arguments: [ScriptArgument], in scope: ScriptScope, hint: String) throws -> ScriptValue {
        switch name {
        case "Package": return try describe(name, arguments, type: "Package", in: scope)
        case "getenv", "setenv", "setbuf", "setvbuf": return .none
        case "print", "debugPrint", "assert", "precondition", "assertionFailure", "fflush", "fputs": return .none
        case "fatalError", "preconditionFailure", "exit": throw Thrown()
        default: break
        }
        let values = try arguments.map { try evaluate($0.value, in: scope, hint: name == "Set" || name == "Array" ? hint : "") }
        switch name {
        case "String":
            if arguments.first?.label == "contentsOf" || arguments.first?.label == "contentsOfFile" { return try contents(values[0]) }
            if case .none? = values.first { return .none }
            return .text(values.first.map(describe) ?? "")
        case "Int":
            switch values.first {
            case .text(let s)?: return Int(s).map { .number($0) } ?? .none
            case .decimal(let d)? where abs(d) < 1e15: return .number(Int(d))
            default: return values.first ?? .none
            }
        case "Bool": return values.first?.string.map { ["true": .bool(true), "false": .bool(false)][$0] ?? .none } ?? values.first ?? .none
        case "Set", "Array", "OrderedSet": return try values.first.map { name == "Array" ? try listed($0) : .list(Self.unique(try listed($0).items ?? [])) } ?? .list([])
        case "Dictionary": return .table((values.first?.items ?? []).compactMap { if case .tuple(let p) = $0, p.count == 2 { return (p[0].1, p[1].1) } else { return nil } })
        case "URL", "NSString", "Substring", "FilePath": return values.first ?? .none
        case "Version": return .text(values.count >= 3 ? values.prefix(3).map(describe).joined(separator: ".") : values.first.map(describe) ?? "")
        case "zip" where values.count == 2:
            guard let a = values[0].items, let b = values[1].items else { break }
            return .list(zip(a, b).map { .tuple([(nil, $0), (nil, $1)]) })
        case "min", "max":
            return try values.dropFirst().reduce(values.first ?? .none) { a, b in
                guard let order = order(a, b) else { throw ScriptError(name) }
                return (order == .orderedDescending) == (name == "min") ? b : a
            }
        default: break
        }
        if name.first?.isUppercase == true { return .object(ScriptObject(type: name, kind: name, fields: zip(arguments, values).map { ($0.label, $1) }, isCopied: false)) }
        throw ScriptError("“\(name)”, which isn't known")
    }

    private func listed(_ value: ScriptValue) throws -> ScriptValue {
        if value.isNone { return .none }
        guard let items = value.items else { throw ScriptError("a list of something unknown") }
        return .list(items)
    }

    private static func unique(_ items: [ScriptValue]) -> [ScriptValue] {
        items.reduce(into: []) { found, item in if !found.contains(where: { ScriptValue.same($0, item) }) { found.append(item) } }
    }

    /// A file of the package itself.
    private func contents(_ path: ScriptValue) throws -> ScriptValue {
        guard let file = inside(path), let text = try? String(contentsOf: file, encoding: .utf8), text.count < 200_000 else { throw Thrown() }
        return .text(text)
    }

    /// Code may only look at files in the package's own folder.
    private func inside(_ path: ScriptValue) -> URL? {
        guard let folder = folder?.standardizedFileURL.resolvingSymlinksInPath(), let path = path.string else { return nil }
        let file = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)).standardizedFileURL.resolvingSymlinksInPath()
        return file.path == folder.path || file.path.hasPrefix(folder.path + "/") ? file : nil
    }

    // MARK: Methods

    private func method(_ name: String, of value: ScriptValue, at place: ScriptExpression, _ arguments: [ScriptArgument], in scope: ScriptScope) throws -> ScriptValue {
        if case .none = value { return .none }
        if case .unknown(let why) = value { throw ScriptError(why) }
        if let (found, owner) = members(typeName(of: value), { $0.functions.first { $0.name == name && fits($0, arguments) && !running.contains(ObjectIdentifier($0)) } }) {
            let inner = ScriptScope(parent: global, me: value, owner: owner)
            // A function that changes a list or a text gives the new one back through "self".
            if case .object = value { return try call(found, arguments, in: scope, me: value, owner: owner) }
            guard let given = match(found, arguments) else { return .none }
            for (parameter, values) in zip(found.parameters, given) {
                let type = resolve(parameter.type, in: owner)
                if parameter.isVariadic { inner.values[parameter.name] = (.list(try values.map { try evaluate($0.value, in: scope, hint: type) }), "[\(type)]") } else {
                    inner.values[parameter.name] = (try (values.first?.value).map { try evaluate($0, in: scope, hint: type) } ?? parameter.standard.map { try evaluate($0, in: inner, hint: type) } ?? ScriptValue.none, type)
                }
            }
            running.append(ObjectIdentifier(found))
            defer { running.removeLast() }
            let result = try self.value(of: found.body, in: inner, hint: resolve(found.result, in: owner))
            if let me = inner.me, !ScriptValue.same(me, value) { try assign(me, to: place, in: scope) }
            return result
        }
        if case .object(let object) = value, case .function(let closure)? = object[name] { return try call(closure, arguments, in: scope) }
        if case .builtin("FileManager") = value {
            guard let path = try arguments.first.map({ try evaluate($0.value, in: scope) }) else { return .none }
            switch name {
            case "fileExists": return .bool(inside(path).map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
            case "contentsOfDirectory":
                guard let file = inside(path), let names = try? FileManager.default.contentsOfDirectory(atPath: file.path) else { throw Thrown() }
                return .list(names.sorted().map { .text(arguments[0].label == "at" ? file.path + "/" + $0 : $0) })
            default: throw ScriptError("FileManager's \(name)")
            }
        }

        let listHint = type(of: place, in: scope), changes: Set<String> = ["append", "insert", "remove", "removeAll", "removeFirst", "removeLast", "formUnion", "sort", "reverse", "merge"]
        let itemHint = Self.element(listHint)
        func argument(_ i: Int = 0, hint: String = "") throws -> ScriptValue { i < arguments.count ? try evaluate(arguments[i].value, in: scope, hint: hint) : .none }
        func with(_ i: Int = 0) throws -> ([ScriptValue]) throws -> ScriptValue {
            let index = i < arguments.count ? i : arguments.count - 1
            guard index >= 0 else { throw ScriptError("\(name) without a function") }
            switch try evaluate(arguments[index].value, in: scope) {
            case .function(let closure):
                if closure.function.name.isEmpty { return { try self.call(closure, $0) } }
                return { given in
                    let inner = ScriptScope(parent: scope)
                    for (n, value) in given.enumerated() { inner.values["$\(n)"] = (value, "") }
                    return try self.call(closure, given.indices.map { ScriptArgument(label: closure.function.parameters.indices.contains($0) ? closure.function.parameters[$0].label : nil, value: .name("$\($0)")) }, in: inner)
                }
            case .builtin(let mark): return { try self.combine(mark, $0[0], $0[1]) }
            default: throw ScriptError("\(name) with something other than a function")
            }
        }
        func isTrue(_ value: ScriptValue) throws -> Bool { if case .bool(let b) = value { return b }; throw ScriptError("a condition that isn't clear") }
        func change(_ items: [ScriptValue]) throws { try assign(.list(items), to: place, in: scope) }

        if case .list(var items) = value, changes.contains(name) {
            switch name {
            case "append", "formUnion":
                if name == "formUnion" || arguments.first?.label == "contentsOf" {
                    let more = try argument(hint: listHint)
                    if case .unknown = more { items.append(more) } else { items += try listed(more).items ?? [] }
                } else { items.append(copy(try argument(hint: itemHint))) }
                guard items.count < 50_000 else { throw ScriptError("a list that is too long") }
            case "insert":
                if case .number(let i) = try argument(1) {
                    guard i >= 0, i <= items.count else { throw Thrown() }
                    if arguments[0].label == "contentsOf" { items.insert(contentsOf: try listed(argument(hint: listHint)).items ?? [], at: i) } else { items.insert(try argument(hint: itemHint), at: i) }
                } else {
                    let new = try argument(hint: itemHint)
                    if !items.contains(where: { ScriptValue.same($0, new) }) { items.append(new) }
                }
            case "remove":
                if arguments.first?.label == "at", case .number(let i) = try argument() {
                    guard items.indices.contains(i) else { throw Thrown() }
                    let old = items.remove(at: i)
                    try change(items)
                    return old
                }
                let old = try argument(hint: itemHint)
                items.removeAll { ScriptValue.same($0, old) }
            case "removeAll":
                if arguments.isEmpty || arguments[0].label == "keepingCapacity" { items = [] } else {
                    let test = try with()
                    items = try items.filter { !(try isTrue(test([$0]))) }
                }
            case "removeFirst", "removeLast":
                guard !items.isEmpty else { throw Thrown() }
                let old = name == "removeFirst" ? items.removeFirst() : items.removeLast()
                try change(items)
                return old
            case "reverse": items.reverse()
            default: items = try sorted(items, by: arguments.isEmpty ? nil : with())
            }
            try change(items)
            return .none
        }

        if case .table(var pairs) = value {
            switch name {
            case "mapValues": let f = try with(); return .table(try pairs.map { ($0.0, try f([$0.1])) })
            case "removeValue":
                let key = try argument()
                pairs.removeAll { ScriptValue.same($0.0, key) }
                try assign(.table(pairs), to: place, in: scope)
                return .none
            case "merging", "merge":
                guard case .table(let other) = try argument() else { throw ScriptError(name) }
                for (key, new) in other { if let i = pairs.firstIndex(where: { ScriptValue.same($0.0, key) }) { pairs[i].1 = try with(1)([pairs[i].1, new]) } else { pairs.append((key, new)) } }
                if name == "merging" { return .table(pairs) }
                try assign(.table(pairs), to: place, in: scope)
                return .none
            case "filter": let f = try with(); return .table(try pairs.filter { try isTrue(f([.tuple([("key", $0.0), ("value", $0.1)])])) })
            default: break
            }
        }

        if let text = value.string {
            var other: String?
            if let first = arguments.first { if case .closure = first.value {} else { other = try argument().string } }
            switch (name, other) {
            case ("hasPrefix", let s?): return .bool(text.hasPrefix(s))
            case ("hasSuffix", let s?): return .bool(text.hasSuffix(s))
            case ("contains", let s?): return .bool(text.contains(s))
            case ("lowercased", _): return .text(text.lowercased())
            case ("uppercased", _): return .text(text.uppercased())
            case ("append", let s?): try assign(.text(text + s), to: place, in: scope); return .none
            case ("appending", let s?): return .text(text + s)
            case ("appendingPathComponent", let s?): return .text((text as NSString).appendingPathComponent(s))
            case ("deletingLastPathComponent", _): return .text((text as NSString).deletingLastPathComponent)
            case ("components", let s?): return .list(text.components(separatedBy: s).map { .text($0) })
            case ("replacingOccurrences", let s?): return .text(text.replacingOccurrences(of: s, with: try argument(1).string ?? ""))
            case ("trimmingCharacters", _): return .text(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case ("split", _):
                guard let mark = try argument().string, !mark.isEmpty else { throw ScriptError("an unusual split") }
                return .list(text.components(separatedBy: mark).filter { !$0.isEmpty }.map { .text($0) })
            case ("dropFirst", _), ("dropLast", _), ("prefix", _), ("suffix", _):
                var count = 1
                if case .number(let n) = try argument() { count = max(0, n) }
                return .text(String(name == "dropFirst" ? text.dropFirst(count) : name == "dropLast" ? text.dropLast(count) : name == "prefix" ? text.prefix(count) : text.suffix(count)))
            default: break
            }
        }

        guard let items = value.items else {
            // On a single value that could have been missing, "map" just calls the function.
            if name == "map" || name == "flatMap" { return try with()([value]) }
            throw ScriptError("“\(name)”, which isn't supported")
        }
        switch name {
        case "map": let f = try with(); return .list(try items.map { try f([$0]) })
        case "compactMap": let f = try with(); return .list(try items.map { try f([$0]) }.filter { !$0.isNone })
        case "flatMap":
            let f = try with()
            return .list(try items.flatMap { item -> [ScriptValue] in
                let part = try f([item])
                if part.isNone { return [] }
                if case .unknown = part { return [part] }
                return part.string != nil ? [part] : part.items ?? [part]
            })
        case "filter": let f = try with(); return .list(try items.filter { try isTrue(f([$0])) })
        case "forEach": let f = try with(); for item in items { _ = try f([item]) }; return .none
        case "contains", "allSatisfy", "first", "last", "firstIndex":
            var test: (ScriptValue) throws -> Bool
            let isPlain = name == "contains" && arguments.first?.label == nil && { if case .closure? = arguments.first?.value { return false } else { return true } }()
            if isPlain || arguments.first?.label == "of" {
                let wanted = try argument(hint: itemHint)
                test = { ScriptValue.same($0, wanted) }
            } else { let f = try with(); test = { try isTrue(f([$0])) } }
            switch name {
            case "contains": return .bool(try items.contains(where: test))
            case "allSatisfy": return .bool(try items.allSatisfy(test))
            case "first": return try items.first(where: test) ?? .none
            case "last": return try items.last(where: test) ?? .none
            default: return try items.firstIndex(where: test).map { .number($0) } ?? .none
            }
        case "reduce":
            var result = try argument(hint: listHint)
            let f = try with(1)
            if arguments.first?.label == "into" {
                guard case .function(let closure) = try argument(1) else { throw ScriptError(name) }
                for item in items { _ = try call(closure, [result, item]) { result = $0 } }
            } else { for item in items { result = try f([result, item]) } }
            return result
        case "sorted": return .list(try sorted(items, by: arguments.isEmpty ? nil : with()))
        case "joined":
            if items.allSatisfy({ $0.string != nil }) { return .text(items.compactMap(\.string).joined(separator: try argument().string ?? "")) }
            return .list(items.flatMap { $0.items ?? [$0] })
        case "reversed": return .list(items.reversed())
        case "enumerated": return .list(items.enumerated().map { .tuple([("offset", .number($0)), ("element", $1)]) })
        case "union": return .list(Self.unique(items + (try argument(hint: listHint).items ?? [])))
        case "subtracting", "intersection":
            let others = try argument(hint: listHint).items ?? []
            return .list(items.filter { item in others.contains { ScriptValue.same($0, item) } == (name == "intersection") })
        case "isSubset", "isSuperset", "isDisjoint":
            let others = try argument().items ?? []
            func has(_ list: [ScriptValue], _ item: ScriptValue) -> Bool { list.contains { ScriptValue.same($0, item) } }
            return .bool(name == "isSubset" ? items.allSatisfy { has(others, $0) } : name == "isSuperset" ? others.allSatisfy { has(items, $0) } : !items.contains { has(others, $0) })
        case "dropFirst", "dropLast", "prefix", "suffix":
            var count = 1
            if case .number(let n) = try argument() { count = max(0, n) }
            return .list(Array(name == "dropFirst" ? items.dropFirst(count) : name == "dropLast" ? items.dropLast(count) : name == "prefix" ? items.prefix(count) : items.suffix(count)))
        default: throw ScriptError("“\(name)”, which isn't supported")
        }
    }

    private func sorted(_ items: [ScriptValue], by isBefore: (([ScriptValue]) throws -> ScriptValue)?) throws -> [ScriptValue] {
        try items.sorted { a, b in
            if let isBefore { if case .bool(let answer) = try isBefore([a, b]) { return answer }; throw ScriptError("an unusual order") }
            guard let order = order(a, b) else { throw ScriptError("an unusual order") }
            return order == .orderedAscending
        }
    }
}
