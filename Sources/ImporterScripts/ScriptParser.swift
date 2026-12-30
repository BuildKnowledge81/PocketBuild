import Foundation
import ImporterBase

// A small version of Swift, enough for the code in Package.swift files. Xcode compiles and runs those,
// which iOS doesn't allow, so PocketBuild carries out the code itself, step by step.

/// Something in the code that isn't supported.
struct ScriptError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// What `#if` and similar checks see. Package.swift runs on the computer that builds, which PocketBuild pretends is a Mac.
package struct ScriptHost {
    var system = "macOS"
    var modules: Set<String> = ["Darwin", "Foundation", "PackageDescription", "CryptoKit", "AppKit", "Combine", "ObjectiveC", "os", "Dispatch", "CompilerPluginSupport"]
    var swift = "6.4"

    package init() {}
}

struct ScriptToken {
    enum Kind: Equatable { case word, number, text, symbol, end }
    enum Piece { case plain(String), code([ScriptToken]) }
    var kind: Kind
    var value: String
    var pieces: [Piece] = []
    /// Whether there's a new line, or any space, before and after it.
    var startsLine = false
    var spaceBefore = false
    var spaceAfter = false
}

struct ScriptLexer {
    private let c: [Character]
    private var i = 0
    private static let operators = Set("=!&|<>-+*/%^~?.")

    private init(_ source: [Character]) { c = source }

    static func tokens(_ source: String, host: ScriptHost) throws -> [ScriptToken] {
        var lexer = ScriptLexer(Array(source))
        let all = try lexer.run()
        return try selected(all, host: host)
    }

    private func at(_ n: Int = 0) -> Character? { i + n < c.count ? c[i + n] : nil }
    private func isWord(_ ch: Character?) -> Bool { ch.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }

    private mutating func run() throws -> [ScriptToken] {
        var out: [ScriptToken] = [], line = true, space = true
        func finishSpace() { if !out.isEmpty { out[out.count - 1].spaceAfter = true } }
        while i < c.count {
            let ch = c[i]
            if ch.isWhitespace {
                if ch.isNewline { line = true }
                space = true; finishSpace(); i += 1; continue
            }
            if ch == "/", at(1) == "/" {
                while i < c.count, !c[i].isNewline { i += 1 }
                continue
            }
            if ch == "/", at(1) == "*" {
                var level = 1
                i += 2
                while i < c.count, level > 0 {
                    if c[i] == "/", at(1) == "*" { level += 1; i += 2 } else if c[i] == "*", at(1) == "/" { level -= 1; i += 2 } else { i += 1 }
                }
                space = true; finishSpace(); continue
            }
            var token: ScriptToken
            if ch == "#", at(1) == "/" { // A regular expression, which isn't supported, but may not be reached.
                while i < c.count, !(c[i] == "/" && at(1) == "#") || c[i - 1] == "#" { i += 1 }
                i += 2
                token = ScriptToken(kind: .word, value: "#regex")
            } else if ch == "\"" || ch == "#" && (at(1) == "\"" || at(1) == "#") {
                token = try text()
            } else if ch == "`" {
                i += 1
                let start = i
                while i < c.count, c[i] != "`" { i += 1 }
                token = ScriptToken(kind: .word, value: String(c[start..<i]))
                i += 1
            } else if ch.isNumber {
                let start = i
                while isWord(at()) || at() == "." && at(1)?.isNumber == true { i += 1 }
                token = ScriptToken(kind: .number, value: String(c[start..<i].filter { $0 != "_" }))
            } else if isWord(ch) || ["#", "@", "$"].contains(ch) {
                let start = i
                i += 1
                while isWord(at()) { i += 1 }
                token = ScriptToken(kind: .word, value: String(c[start..<i]))
            } else if Self.operators.contains(ch) {
                let start = i
                i += 1
                // "." only joins other dots, and "?" and "!" after a value stay on their own.
                if ch == "." { while at() == "." || at() == "<" && c[i - 1] == "." && i - start > 1 { i += 1 } }
                else if ch == "?" { if at() == "?" { i += 1 } }
                else if ch == "!", at() != "=" || !space {}
                else { while let n = at(), Self.operators.contains(n), n != ".", n != "?", !(n == "!" && c[i - 1] != "!") { i += 1 } }
                token = ScriptToken(kind: .symbol, value: String(c[start..<i]))
            } else {
                token = ScriptToken(kind: .symbol, value: String(ch))
                i += 1
            }
            (token.startsLine, token.spaceBefore) = (line, space)
            (line, space) = (false, false)
            out.append(token)
        }
        return out
    }

    private mutating func text() throws -> ScriptToken {
        var hashes = 0
        while at() == "#" { hashes += 1; i += 1 }
        guard at() == "\"" else { throw ScriptError("an unusual #") }
        let isLong = at(1) == "\"" && at(2) == "\""
        i += isLong ? 3 : 1
        var pieces: [ScriptToken.Piece] = [], plain = ""
        func isHashes(_ from: Int) -> Bool { (0..<hashes).allSatisfy { from + $0 < c.count && c[from + $0] == "#" } }
        while true {
            guard i < c.count, isLong || !c[i].isNewline else { throw ScriptError("a text without an end") }
            if c[i] == "\"", !isLong || at(1) == "\"" && at(2) == "\"", isHashes(i + (isLong ? 3 : 1)) {
                i += (isLong ? 3 : 1) + hashes
                break
            }
            if c[i] == "\\", isHashes(i + 1) {
                i += 1 + hashes
                guard let next = at() else { continue }
                if next == "(" {
                    i += 1
                    let start = i
                    var level = 1, inText = false
                    while i < c.count, level > 0 {
                        if c[i] == "\\", inText { i += 1 } else if c[i] == "\"" { inText.toggle() }
                        else if !inText, c[i] == "(" { level += 1 } else if !inText, c[i] == ")" { level -= 1 }
                        i += 1
                    }
                    var inner = ScriptLexer(Array(c[start..<max(start, min(i, c.count) - 1)]))
                    if !plain.isEmpty { pieces.append(.plain(plain)); plain = "" }
                    pieces.append(.code(try inner.run()))
                    continue
                }
                switch next {
                case "n": plain.append("\n")
                case "t": plain.append("\t")
                case "0": plain.append("\0")
                case "u":
                    let digits = c[i...].prefix(12).drop { $0 != "{" }.dropFirst().prefix { $0 != "}" }
                    if let code = UInt32(String(digits), radix: 16).flatMap(Unicode.Scalar.init) { plain.append(Character(code)); i += digits.count + 2 }
                case _ where next.isNewline: break
                default: plain.append(next)
                }
                i += 1
                continue
            }
            plain.append(c[i])
            i += 1
        }
        if !plain.isEmpty || pieces.isEmpty { pieces.append(.plain(plain)) }
        if isLong { pieces = Self.unindented(pieces) }
        var token = ScriptToken(kind: .text, value: "")
        token.pieces = pieces
        return token
    }

    /// Removes the first and last line break of a text over several lines, and the space that its last line starts with.
    private static func unindented(_ pieces: [ScriptToken.Piece]) -> [ScriptToken.Piece] {
        guard case .plain(let last)? = pieces.last else { return pieces }
        let indent = last.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        var out = pieces.map { piece -> ScriptToken.Piece in
            guard case .plain(let text) = piece else { return piece }
            return .plain(text.replacingOccurrences(of: "\n" + indent, with: "\n"))
        }
        if case .plain(let text) = out[0], text.hasPrefix("\n") { out[0] = .plain(String(text.dropFirst())) }
        if case .plain(let text)? = out.last, text.hasSuffix("\n") { out[out.count - 1] = .plain(String(text.dropLast())) }
        return out
    }

    // MARK: #if

    /// Leaves out the code that `#if` turns off.
    private static func selected(_ all: [ScriptToken], host: ScriptHost) throws -> [ScriptToken] {
        var out: [ScriptToken] = [], i = 0
        // For each #if around this code: whether it's on, and whether one of its parts was already used.
        var levels: [(isOn: Bool, wasOn: Bool)] = []
        func condition() throws -> Bool {
            var line: [ScriptToken] = []
            while i < all.count, !all[i].startsLine { line.append(all[i]); i += 1 }
            var reader = ConditionReader(tokens: line, host: host)
            return try reader.either()
        }
        while i < all.count {
            let token = all[i]
            guard token.kind == .word, ["#if", "#elseif", "#else", "#endif", "#error", "#warning"].contains(token.value) else {
                if levels.allSatisfy(\.isOn) { out.append(token) }
                i += 1
                continue
            }
            i += 1
            switch token.value {
            case "#if": let on = try condition(); levels.append((on, on))
            case "#elseif":
                let on = try condition()
                guard let last = levels.popLast() else { throw ScriptError("an #elseif without #if") }
                levels.append((on && !last.wasOn, on || last.wasOn))
            case "#else":
                guard let last = levels.popLast() else { throw ScriptError("an #else without #if") }
                levels.append((!last.wasOn, true))
            case "#endif": _ = levels.popLast()
            default: while i < all.count, !all[i].startsLine { i += 1 }
            }
        }
        return out
    }

    private struct ConditionReader {
        let tokens: [ScriptToken], host: ScriptHost
        var i = 0
        init(tokens: [ScriptToken], host: ScriptHost) { self.tokens = tokens; self.host = host }

        private mutating func take(_ s: String) -> Bool {
            guard i < tokens.count, tokens[i].value == s else { return false }
            i += 1
            return true
        }
        mutating func either() throws -> Bool {
            var value = try both()
            while take("||") { let next = try both(); value = value || next }
            return value
        }
        private mutating func both() throws -> Bool {
            var value = try single()
            while take("&&") { let next = try single(); value = value && next }
            return value
        }
        private mutating func single() throws -> Bool {
            if take("!") { return try !single() }
            if take("(") { let value = try either(); _ = take(")"); return value }
            guard i < tokens.count else { throw ScriptError("an unfinished #if") }
            let name = tokens[i].value
            i += 1
            guard take("(") else { return name == "true" }
            var inside = ""
            while i < tokens.count, tokens[i].value != ")" { inside += tokens[i].value; i += 1 }
            i += 1
            switch name {
            case "os": return inside == host.system || inside == "OSX" && host.system == "macOS"
            case "canImport": return host.modules.contains(inside)
            case "arch": return inside == "arm64"
            case "swift", "compiler", "_compiler_version":
                let wanted = inside.drop { "<>=".contains($0) }, comparison = inside.prefix(inside.count - wanted.count)
                let order = host.swift.compare(wanted, options: .numeric)
                return comparison == "<" ? order == .orderedAscending : order != .orderedAscending
            default: return false
            }
        }
    }
}

// MARK: - The structure of the code

struct ScriptArgument { var label: String?; var value: ScriptExpression }
struct ScriptParameter { var label: String?; var name: String; var type: String; var standard: ScriptExpression?; var isVariadic = false; var isInOut = false }

final class ScriptFunction {
    let name: String, parameters: [ScriptParameter], result: String, body: [ScriptStatement]
    /// Whether a closure without named parameters uses `$1`.
    var usesSecond = false
    init(name: String, parameters: [ScriptParameter], result: String, body: [ScriptStatement]) {
        (self.name, self.parameters, self.result, self.body) = (name, parameters, result, body)
    }
}

indirect enum ScriptExpression {
    case text([(plain: String, code: ScriptExpression?)]), number(String), bool(Bool), none
    case name(String), implicit(String), member(ScriptExpression, String), optional(ScriptExpression)
    case call(ScriptExpression, [ScriptArgument]), item(ScriptExpression, [ScriptArgument])
    case list([ScriptExpression]), table([(ScriptExpression, ScriptExpression)]), tuple([ScriptArgument])
    case prefix(String, ScriptExpression), binary(String, ScriptExpression, ScriptExpression), choice(ScriptExpression, ScriptExpression, ScriptExpression)
    case closure(ScriptFunction), block(ScriptStatement), path([String]), cast(ScriptExpression, String), typed(String)
}

struct ScriptCase { var patterns: [ScriptPattern]; var condition: ScriptExpression?; var body: [ScriptStatement] }

indirect enum ScriptPattern {
    case any, bind(String), value(ScriptExpression), member(String, [ScriptPattern]), tuple([ScriptPattern]), present(ScriptPattern)
}

enum ScriptCondition { case test(ScriptExpression), bind(ScriptPattern, ScriptExpression, type: String) }

struct ScriptProperty { var name: String; var type: String; var value: ScriptExpression?; var getter: [ScriptStatement]? }

final class ScriptType {
    var name: String
    var properties: [ScriptProperty] = [], functions: [ScriptFunction] = []
    var staticProperties: [ScriptProperty] = [], staticFunctions: [ScriptFunction] = []
    var cases: [(name: String, raw: ScriptExpression?)] = []
    var inner: [ScriptType] = [], aliases: [(String, String)] = []
    var isExtension = false, isClass = false
    init(name: String) { self.name = name }
}

indirect enum ScriptStatement {
    case expression(ScriptExpression), variable(ScriptPattern, type: String, ScriptExpression?), computed(ScriptProperty)
    case assign(ScriptExpression, String, ScriptExpression)
    case function(ScriptFunction), type(ScriptType), alias(String, String)
    case conditional([ScriptCondition], [ScriptStatement], [ScriptStatement]), guarded([ScriptCondition], [ScriptStatement])
    case choose(ScriptExpression, [ScriptCase]), loop(ScriptPattern, ScriptExpression, ScriptExpression?, [ScriptStatement])
    case repeating([ScriptCondition], [ScriptStatement]), attempt([ScriptStatement], [ScriptStatement])
    case give(ScriptExpression?), leave, next, fail(ScriptExpression), several([ScriptStatement]), nothing
}

/// What a thread leaves behind.
private final class ScriptResult<T>: @unchecked Sendable { var result: Result<T, Error>? }

package struct ScriptParser {
    private var tokens: [ScriptToken]
    private var i = 0, depth = 0
    /// While reading the condition of an `if`, a `{` starts its body rather than a closure.
    private var noClosures = false
    private var usesSecond = false
    private let end = ScriptToken(kind: .end, value: "", startsLine: true)

    init(_ tokens: [ScriptToken]) { self.tokens = tokens }

    /// Runs code that can call itself many times on a thread with plenty of room for that.
    package static func withRoom<T>(_ work: @escaping () throws -> T) throws -> T {
        let box = ScriptResult<T>()
        let done = DispatchSemaphore(value: 0)
        let platform = Platform.current
        let thread = Thread {
            box.result = Platform.$current.withValue(platform) { Result(catching: work) }
            done.signal()
        }
        thread.stackSize = 128 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
        done.wait()
        return try box.result!.get()
    }

    /// Reads everything. Parts that can't be read are skipped and described.
    static func program(_ tokens: [ScriptToken]) -> (statements: [ScriptStatement], problems: [String]) {
        var parser = ScriptParser(tokens), out: [ScriptStatement] = [], problems: [String] = []
        while parser.token.kind != .end {
            let start = parser.i
            do { out.append(try parser.statement()) } catch {
                problems.append("\(error)")
                // Continue at the next line that starts something at the top level.
                var level = 0
                parser.i = start
                repeat {
                    if ["(", "[", "{"].contains(parser.token.value), parser.token.kind == .symbol { level += 1 }
                    if [")", "]", "}"].contains(parser.token.value), parser.token.kind == .symbol { level -= 1 }
                    parser.i += 1
                } while parser.token.kind != .end && !(level <= 0 && parser.token.startsLine)
            }
        }
        return (out, problems)
    }

    private var token: ScriptToken { i < tokens.count ? tokens[i] : end }
    private func ahead(_ n: Int) -> ScriptToken { i + n < tokens.count ? tokens[i + n] : end }
    private func `is`(_ s: String) -> Bool { token.kind != .text && token.value == s }
    private mutating func take(_ s: String) -> Bool { if `is`(s) { i += 1; return true }; return false }
    private mutating func expect(_ s: String) throws { guard take(s) else { throw ScriptError("“\(token.value)” instead of “\(s)”") } }
    private mutating func word() throws -> String {
        guard token.kind == .word else { throw ScriptError("“\(token.value)” instead of a name") }
        defer { i += 1 }
        return token.value
    }

    private mutating func nested<T>(_ work: (inout ScriptParser) throws -> T) throws -> T {
        depth += 1
        defer { depth -= 1 }
        guard depth < 150 else { throw ScriptError("code that is nested too deeply") }
        return try work(&self)
    }

    // MARK: Statements

    private mutating func body() throws -> [ScriptStatement] {
        try expect("{")
        return try rest()
    }

    /// The statements after a `{`.
    private mutating func rest() throws -> [ScriptStatement] {
        let outer = noClosures
        noClosures = false
        defer { noClosures = outer }
        var out: [ScriptStatement] = []
        while !take("}") {
            guard token.kind != .end else { throw ScriptError("a missing }") }
            out.append(try nested { try $0.statement() })
        }
        return out
    }

    private static let modifiers: Set<String> = ["public", "private", "fileprivate", "internal", "open", "final", "static", "mutating", "nonmutating", "lazy",
                                                 "nonisolated", "indirect", "override", "convenience", "package", "unowned", "weak", "borrowing", "consuming"]

    private mutating func modifiersAndAttributes() -> Set<String> {
        var found: Set<String> = []
        while token.kind == .word {
            if token.value.hasPrefix("@") {
                i += 1
                if `is`("("), !token.spaceBefore { skipGroup() }
            } else if Self.modifiers.contains(token.value), ahead(1).kind == .word || ahead(1).value == "(" && ["private", "unowned", "nonisolated"].contains(token.value) {
                found.insert(token.value)
                i += 1
                if `is`("(") { skipGroup() }
            } else { break }
        }
        return found
    }

    private mutating func skipGroup() {
        var level = 0
        repeat {
            if token.kind == .symbol { if ["(", "[", "{"].contains(token.value) { level += 1 } else if [")", "]", "}"].contains(token.value) { level -= 1 } }
            i += 1
        } while level > 0 && token.kind != .end
    }

    private mutating func statement() throws -> ScriptStatement {
        if take(";") { return .nothing }
        let start = i
        _ = modifiersAndAttributes()
        if token.kind == .word {
            switch token.value {
            case "import":
                i += 1
                while !token.startsLine, token.kind != .end { i += 1 }
                return .nothing
            case "let", "var":
                i += 1
                var list: [ScriptStatement] = []
                let first = i
                if let property = try property() {
                    if property.getter != nil { return .computed(property) }
                    list = [.variable(.bind(property.name), type: property.type, property.value)]
                } else {
                    i = first
                    list = [try binding()]
                }
                while take(",") { list.append(try binding()) }
                return list.count == 1 ? list[0] : .several(list)
            case "func":
                i += 1
                return .function(try function())
            case "struct", "enum", "class", "extension", "actor", "protocol": return .type(try type())
            case "typealias":
                i += 1
                let name = try word()
                try expect("=")
                return .alias(name, try typeName())
            case "if": return try conditional()
            case "guard":
                i += 1
                let conditions = try conditions()
                try expect("else")
                return .guarded(conditions, try body())
            case "switch": return try choose()
            case "for":
                i += 1
                _ = take("case")
                let pattern = try pattern(binding: true)
                try expect("in")
                let items = try condition(), filter = take("where") ? try condition() : nil
                return .loop(pattern, items, filter, try body())
            case "while":
                i += 1
                let conditions = try conditions()
                return .repeating(conditions, try body())
            case "do":
                i += 1
                let main = try body()
                var other: [ScriptStatement] = []
                while take("catch") {
                    while !`is`("{"), token.kind != .end { i += 1 }
                    other = try body()
                }
                return .attempt(main, other)
            case "defer": throw ScriptError("defer")
            case "return":
                i += 1
                if `is`("}") || token.startsLine && token.kind != .text && !`is`(".") && !`is`("[") || token.kind == .end { return .give(nil) }
                return .give(try expression())
            case "break": i += 1; if token.kind == .word, !token.startsLine { i += 1 }; return .leave
            case "continue": i += 1; if token.kind == .word, !token.startsLine { i += 1 }; return .next
            case "throw": i += 1; return .fail(try expression())
            default: break
            }
        }
        i = start
        let left = try expression()
        for mark in ["=", "+=", "-=", "*="] where take(mark) { return .assign(left, mark, try expression()) }
        return .expression(left)
    }

    private mutating func binding() throws -> ScriptStatement {
        let pattern = try pattern(binding: true), type = take(":") ? try typeName() : ""
        return .variable(pattern, type: type, take("=") ? try expression() : nil)
    }

    /// A property, which can have code that calculates it. Returns nil for a pattern such as `(a, b)`.
    private mutating func property() throws -> ScriptProperty? {
        guard token.kind == .word else { return nil }
        let name = try word()
        guard `is`(":") || `is`("=") || `is`("{") || token.startsLine || `is`("}") || `is`(";") else { return nil }
        var property = ScriptProperty(name: name, type: take(":") ? try typeName() : "")
        if take("=") {
            property.value = try expression()
            if `is`("{"), !token.startsLine { skipGroup() } // didSet
        } else if `is`("{") {
            if ahead(1).value == "get" {
                i += 2
                property.getter = `is`("{") ? try body() : []
                while !take("}"), token.kind != .end { if `is`("{") { skipGroup() } else { i += 1 } }
            } else if ["didSet", "willSet"].contains(ahead(1).value) { skipGroup() } else { property.getter = try body() }
        }
        return property
    }

    private mutating func function(name fixed: String? = nil) throws -> ScriptFunction {
        var name = fixed ?? ""
        if fixed == nil { name = token.value; i += 1 }
        if `is`("<") { while !take(">"), token.kind != .end { i += 1 } }
        if fixed != nil { _ = take("?") }
        try expect("(")
        var parameters: [ScriptParameter] = []
        while !take(")") {
            _ = modifiersAndAttributes()
            let label = try word(), inner = token.kind == .word ? try word() : label
            try expect(":")
            let isInOut = `is`("inout")
            var parameter = ScriptParameter(label: label == "_" ? nil : label, name: inner, type: try typeName(), standard: nil)
            parameter.isInOut = isInOut
            parameter.isVariadic = take("...")
            if take("=") { parameter.standard = try expression() }
            parameters.append(parameter)
            if !take(",") { try expect(")"); break }
        }
        while ["async", "throws", "rethrows"].contains(token.value) { i += 1 }
        let result = take("->") ? try typeName() : ""
        if take("where") { while !`is`("{"), token.kind != .end { i += 1 } }
        return ScriptFunction(name: name, parameters: parameters, result: result, body: `is`("{") ? try body() : [])
    }

    private mutating func type() throws -> ScriptType {
        let kind = try word(), type = ScriptType(name: try typeName())
        type.isExtension = kind == "extension"
        type.isClass = kind == "class" || kind == "actor"
        while !`is`("{"), token.kind != .end { i += 1 } // Protocols and conditions.
        try expect("{")
        while !take("}") {
            guard token.kind != .end else { throw ScriptError("a missing }") }
            if take(";") { continue }
            let modifiers = modifiersAndAttributes(), isStatic = modifiers.contains("static") || `is`("class") && ["func", "var"].contains(ahead(1).value)
            if isStatic, `is`("class") { i += 1 }
            switch token.value {
            case "let", "var":
                i += 1
                repeat {
                    guard let property = try property() else { throw ScriptError("an unusual property") }
                    if isStatic { type.staticProperties.append(property) } else { type.properties.append(property) }
                } while take(",")
            case "func":
                i += 1
                let function = try function()
                if isStatic { type.staticFunctions.append(function) } else { type.functions.append(function) }
            case "init":
                i += 1
                type.functions.append(try function(name: "init"))
            case "case":
                i += 1
                repeat {
                    let name = try word()
                    if `is`("(") { skipGroup() }
                    type.cases.append((name, take("=") ? try expression() : nil))
                } while take(",")
            case "typealias":
                i += 1
                let name = try word()
                try expect("=")
                type.aliases.append((name, try typeName()))
            case "struct", "enum", "class", "extension", "protocol": type.inner.append(try self.type())
            case "subscript", "associatedtype", "deinit": throw ScriptError("\(token.value) in \(type.name)")
            default: throw ScriptError("“\(token.value)” in \(type.name)")
            }
        }
        return type
    }

    /// Types are kept as text, without spaces.
    private mutating func typeName() throws -> String { try nested { try $0.typeText() } }

    private mutating func typeText() throws -> String {
        while ["inout", "some", "any", "borrowing", "consuming", "sending"].contains(token.value) || token.value.hasPrefix("@") { i += 1 }
        var out = ""
        if take("[") {
            out = "[" + (try typeName())
            if take(":") { out += ":" + (try typeName()) }
            try expect("]")
            out += "]"
        } else if take("(") {
            var parts: [String] = []
            while !take(")") {
                if token.kind == .word, ahead(1).value == ":" { i += 2 } else if ahead(2).value == ":" , token.kind == .word { i += 3 }
                parts.append(try typeName())
                _ = take(",")
                guard token.kind != .end else { throw ScriptError("an unfinished type") }
            }
            out = parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ",") + ")"
        } else {
            out = try word()
            while true {
                if `is`("<") {
                    i += 1
                    var inner: [String] = []
                    repeat { inner.append(try typeName()) } while take(",")
                    // ">>" and ">?" are read as one symbol.
                    guard token.value.hasPrefix(">") else { throw ScriptError("an unfinished type") }
                    if token.value.count > 1 {
                        var second = token
                        second.value.removeFirst()
                        (tokens[i].value, tokens[i].spaceAfter, second.spaceBefore) = (">", false, false)
                        tokens.insert(second, at: i + 1)
                    }
                    i += 1
                    out += "<" + inner.joined(separator: ",") + ">"
                } else if `is`("."), ahead(1).kind == .word { i += 1; out += "." + (try word()) } else { break }
            }
        }
        while `is`("?") || `is`("!") || `is`("??") { i += 1 }
        while ["async", "throws"].contains(token.value) { i += 1 }
        if take("->") { _ = try typeName(); return "()" }
        while `is`("&") { i += 1; _ = try typeName() }
        return out
    }

    private mutating func condition() throws -> ScriptExpression {
        let outer = noClosures
        noClosures = true
        defer { noClosures = outer }
        return try expression()
    }

    private mutating func conditions() throws -> [ScriptCondition] {
        var out: [ScriptCondition] = []
        repeat {
            if `is`("let") || `is`("var") {
                i += 1
                let name = try word(), type = take(":") ? try typeName() : ""
                out.append(.bind(.present(.bind(name)), take("=") ? try condition() : .name(name), type: type))
            } else if take("case") {
                let pattern = try pattern(binding: false)
                try expect("=")
                out.append(.bind(pattern, try condition(), type: ""))
            } else if `is`("#available") || `is`("#unavailable") {
                let value = `is`("#available")
                i += 1
                skipGroup()
                out.append(.test(.bool(value)))
            } else { out.append(.test(try condition())) }
        } while take(",")
        return out
    }

    private mutating func conditional() throws -> ScriptStatement {
        try expect("if")
        let conditions = try conditions(), main = try body()
        guard take("else") else { return .conditional(conditions, main, []) }
        return .conditional(conditions, main, `is`("if") ? [try nested { try $0.conditional() }] : try body())
    }

    private mutating func choose() throws -> ScriptStatement {
        try expect("switch")
        let subject = try condition()
        try expect("{")
        let outer = noClosures
        noClosures = false
        defer { noClosures = outer }
        var cases: [ScriptCase] = []
        while !take("}") {
            _ = modifiersAndAttributes()
            var item = ScriptCase(patterns: [], condition: nil, body: [])
            if take("default") { item.patterns = [.any] } else {
                try expect("case")
                repeat { item.patterns.append(try pattern(binding: false)) } while take(",")
                if take("where") { item.condition = try expression() }
            }
            try expect(":")
            while !`is`("case"), !`is`("default"), !`is`("}"), !`is`("@unknown") {
                guard token.kind != .end else { throw ScriptError("an unfinished switch") }
                item.body.append(try nested { try $0.statement() })
            }
            cases.append(item)
        }
        return .choose(subject, cases)
    }

    /// - Parameter binding: whether a plain name is a new variable, rather than something to compare with.
    private mutating func pattern(binding: Bool) throws -> ScriptPattern {
        if take("_") { return .any }
        if `is`("let") || `is`("var") { i += 1; return try pattern(binding: true) }
        if `is`("(") {
            i += 1
            var parts: [ScriptPattern] = []
            while !take(")") {
                if token.kind == .word, ahead(1).value == ":" { i += 2 }
                parts.append(try nested { try $0.pattern(binding: binding) })
                if !take(",") { try expect(")"); break }
            }
            return parts.count == 1 ? parts[0] : .tuple(parts)
        }
        if `is`("."), ahead(1).kind == .word {
            i += 1
            let name = try word()
            var parts: [ScriptPattern] = []
            if `is`("("), !token.spaceBefore, case .tuple(let all) = try grouped(binding: binding) { parts = all }
            _ = take("?")
            return .member(name, parts)
        }
        if binding, token.kind == .word {
            let name = try word()
            return take("?") ? .present(.bind(name)) : .bind(name)
        }
        return .value(try condition())
    }

    private mutating func grouped(binding: Bool) throws -> ScriptPattern {
        let inner = try pattern(binding: binding)
        if case .tuple = inner { return inner }
        return .tuple([inner])
    }

    // MARK: Expressions

    private static let strength = ["||": 1, "&&": 2, "==": 3, "!=": 3, "<": 3, ">": 3, "<=": 3, ">=": 3, "===": 3, "!==": 3, "??": 4,
                                   "..<": 5, "...": 5, "+": 6, "-": 6, "*": 7, "/": 7, "%": 7]

    private mutating func expression() throws -> ScriptExpression {
        try nested { parser in
            let value = try parser.binary(1)
            guard parser.is("?"), parser.token.spaceBefore else { return value }
            parser.i += 1
            let yes = try parser.expression()
            try parser.expect(":")
            return .choice(value, yes, try parser.expression())
        }
    }

    private mutating func binary(_ least: Int) throws -> ScriptExpression {
        var left = try prefixed()
        while true {
            if token.kind == .word, token.value == "as" || token.value == "is", !token.startsLine {
                let isTest = token.value == "is"
                i += 1
                if `is`("?") || `is`("!") { i += 1 }
                let type = try typeName()
                if isTest { throw ScriptError("a check with “is \(type)”") }
                left = .cast(left, type)
                continue
            }
            guard token.kind == .symbol, let power = Self.strength[token.value], power >= least,
                  !token.startsLine || token.spaceAfter else { return left }
            let name = token.value
            i += 1
            let right = try nested { try $0.binary(name == "??" ? power : power + 1) }
            left = .binary(name, left, right)
        }
    }

    private mutating func prefixed() throws -> ScriptExpression {
        for mark in ["!", "-", "&"] where take(mark) { return .prefix(mark, try nested { try $0.prefixed() }) }
        if token.kind == .word, ["try", "await"].contains(token.value) {
            i += 1
            if `is`("?") || `is`("!"), !token.spaceBefore {
                let isOptional = `is`("?")
                i += 1
                let value = try expression()
                return isOptional ? .prefix("try?", value) : value
            }
            return try nested { try $0.prefixed() }
        }
        return try suffixed(try primary())
    }

    private mutating func arguments(until close: String) throws -> [ScriptArgument] {
        let outer = noClosures
        noClosures = false
        defer { noClosures = outer }
        var out: [ScriptArgument] = []
        while !take(close) {
            var label: String?
            if token.kind == .word, ahead(1).value == ":", ahead(1).kind == .symbol { label = token.value; i += 2 }
            // An operator can be passed as a function, as in reduce([], +).
            if token.kind == .symbol, ["+", "<", ">", "==", "&&", "||"].contains(token.value), [",", close].contains(ahead(1).value) {
                out.append(ScriptArgument(label: label, value: .name(token.value)))
                i += 1
            } else { out.append(ScriptArgument(label: label, value: try expression())) }
            if !take(",") { try expect(close); break }
        }
        return out
    }

    private mutating func suffixed(_ start: ScriptExpression) throws -> ScriptExpression {
        var value = start
        while true {
            if `is`("."), !token.spaceAfter, ahead(1).kind == .word || ahead(1).kind == .number {
                i += 1
                value = .member(value, token.value)
                i += 1
            } else if `is`("("), !token.startsLine, !token.spaceBefore {
                i += 1
                value = .call(value, try arguments(until: ")"))
            } else if `is`("["), !token.startsLine, !token.spaceBefore {
                i += 1
                value = .item(value, try arguments(until: "]"))
            } else if `is`("{"), !token.startsLine, !noClosures {
                var given: [ScriptArgument] = []
                var function = value
                if case .call(let f, let a) = value { (function, given) = (f, a) }
                switch function {
                case .name, .member, .implicit: break
                default: return value
                }
                given.append(ScriptArgument(label: nil, value: try closure()))
                while token.kind == .word, ahead(1).value == ":", ahead(2).value == "{" {
                    let label = token.value
                    i += 2
                    given.append(ScriptArgument(label: label, value: try closure()))
                }
                value = .call(function, given)
            } else if `is`("!"), !token.spaceBefore { i += 1
            } else if `is`("?"), !token.spaceBefore { i += 1; value = .optional(value)
            } else { return value }
        }
    }

    private mutating func closure() throws -> ScriptExpression {
        // Parameters look like "a, b in", "(a: Int) -> String in" or "[x] a in".
        var parameters: [ScriptParameter] = [], result = ""
        let start = i
        i += 1
        if `is`("[") { skipGroup() }
        let list = i, grouped = take("(")
        while token.kind == .word, token.value != "in" {
            let first = try word(), name = token.kind == .word && token.value != "in" && grouped ? try word() : first
            let isInOut = `is`(":") && ahead(1).value == "inout"
            var parameter = ScriptParameter(label: nil, name: name, type: grouped && take(":") ? (try? typeName()) ?? "" : "", standard: nil)
            parameter.isInOut = isInOut
            parameters.append(parameter)
            if !take(",") { break }
        }
        if grouped { _ = take(")") }
        if take("->") { result = (try? typeName()) ?? "" }
        if !take("in") {
            parameters = []
            i = list == start + 1 ? start + 1 : list
        }
        let outer = usesSecond
        usesSecond = false
        defer { usesSecond = outer }
        let function = ScriptFunction(name: "", parameters: parameters, result: result, body: try rest())
        function.usesSecond = usesSecond
        return .closure(function)
    }

    private mutating func primary() throws -> ScriptExpression {
        let t = token
        switch t.kind {
        case .text:
            i += 1
            return .text(try t.pieces.map { piece in
                switch piece {
                case .plain(let text): return (text, nil)
                case .code(let tokens):
                    var inner = ScriptParser(tokens)
                    return ("", try inner.expression())
                }
            })
        case .number: i += 1; return .number(t.value)
        case .end: throw ScriptError("an unfinished line")
        case .word:
            switch t.value {
            case "true", "false": i += 1; return .bool(t.value == "true")
            case "nil": i += 1; return .none
            case "if": return .block(try conditional())
            case "switch": return .block(try choose())
            default: break
            }
            i += 1
            if t.value == "$1" { usesSecond = true }
            if `is`("<"), t.value.first?.isUppercase == true, !token.spaceBefore {
                let place = i
                i -= 1
                if let name = try? typeName(), `is`("(") || `is`(".") { return .typed(name) }
                i = place
            }
            return .name(t.value)
        case .symbol:
            switch t.value {
            case ".":
                i += 1
                return .implicit(try word())
            case "{": return try closure()
            case "\\":
                i += 1
                if token.kind == .word { i += 1 } // The type.
                var path: [String] = []
                while take(".") { path.append(try word()) }
                return .path(path)
            case "(":
                i += 1
                let parts = try arguments(until: ")")
                return parts.count == 1 && parts[0].label == nil ? parts[0].value : .tuple(parts)
            case "[":
                i += 1
                let outer = noClosures
                noClosures = false
                defer { noClosures = outer }
                if `is`(":"), ahead(1).value == "]" { i += 2; return .table([]) }
                // "[Target]()" is an empty list, while "[target]" has something in it.
                let place = i
                if token.kind == .word, let name = try? typeName(), take("]"), `is`("("), ahead(1).value == ")", !token.spaceBefore { return .typed("[\(name)]") }
                i = place
                var items: [ScriptExpression] = [], pairs: [(ScriptExpression, ScriptExpression)] = []
                while !take("]") {
                    let item = try expression()
                    if take(":") { pairs.append((item, try expression())) } else { items.append(item) }
                    if !take(",") { try expect("]"); break }
                }
                return pairs.isEmpty ? .list(items) : .table(pairs)
            default: throw ScriptError("an unexpected “\(t.value)”")
            }
        }
    }
}
