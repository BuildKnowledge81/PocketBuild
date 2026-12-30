import Foundation
import ImporterBase

/// Reads the simple Ruby in Podfiles and podspecs: names, text, lists and hashes, but no calculations.
/// Values become `String`, `Bool`, `[Any]` or `[String: Any]`.
struct RubyScanner {
    struct Unreadable: Error {}
    private let text: [Character]
    private(set) var position = 0
    /// Names that values can mention, such as `s.version`.
    var variables: [String: Any] = [:]

    init(_ source: String) { text = Array(source.replacingOccurrences(of: "\r\n", with: "\n")) }

    var isAtEnd: Bool { position >= text.count }
    private var next: Character? { position < text.count ? text[position] : nil }
    private func has(_ word: String) -> Bool { text[position...].starts(with: word) }

    /// Skips spaces and comments, and line breaks too when a value can continue on the next line.
    mutating func skipSpace(lines: Bool = false) {
        while let c = next {
            if c == "#" { skipLine() } else if c == "\\", position + 1 < text.count, text[position + 1] == "\n" { position += 2 }
            else if c == "\n" ? lines : c.isWhitespace { position += 1 } else { return }
        }
    }

    /// Moves to the line break. Text and brackets that are still open are skipped as a whole.
    mutating func skipLine() { while let c = next, c != "\n" { position += 1 } }

    mutating func skipStatement() {
        var depth = 0
        while let c = next {
            if c == "\n", depth <= 0 { return }
            if c == "#", position == 0 || text[position - 1].isWhitespace { skipLine(); continue }
            if c == "'" || c == "\"" || c == "`" { skipText(); continue }
            let start = position
            if has("<<-") || has("<<~") { if (try? heredoc()) != nil { continue }; position = start }
            if "([{".contains(c) { depth += 1 } else if ")]}".contains(c) { depth -= 1 }
            position += 1
        }
    }

    /// Moves past quoted text without reading it, or past just the quote when nothing closes it.
    private mutating func skipText() {
        guard let quote = next else { return }
        position += 1
        let start = position
        var depth = 0
        while let c = next {
            position += 1
            if c == "\\", !isAtEnd { position += 1 }
            // What's in #{…} can have quotes of its own.
            else if c == "#", quote != "'", next == "{" { depth += 1; position += 1 }
            else if depth > 0 { if c == "{" { depth += 1 } else if c == "}" { depth -= 1 } }
            else if c == quote { return }
        }
        position = start
    }

    func line(from start: Int) -> String { String(text[start..<position]) }

    mutating func take(_ word: String) -> Bool {
        guard has(word) else { return false }
        if let last = word.last, last.isLetter, position + word.count < text.count {
            let after = text[position + word.count]
            if after.isLetter || after.isNumber || after == "_" { return false }
        }
        position += word.count
        return true
    }

    /// A name with dots, such as `s.ios.source_files`. Colons in `Pod::Spec` count too.
    mutating func name() -> String {
        var result = ""
        while let c = next {
            if c.isLetter || c.isNumber || c == "_" || (c == "." && !result.isEmpty) { result.append(c); position += 1 }
            else if has("::"), !result.isEmpty { result += "::"; position += 2 } else { break }
        }
        if !result.isEmpty, let c = next, c == "!" || c == "?" , !has("!=") { result.append(c); position += 1 }
        return result
    }

    /// The name between bars in `do |s|`, if the statement opens a block.
    mutating func block() -> (opens: Bool, name: String?) {
        skipSpace()
        guard take("do") else { return (false, nil) }
        skipSpace()
        guard take("|") else { return (true, nil) }
        skipSpace()
        let found = name()
        while let c = next, c != "|", c != "\n" { position += 1 }
        _ = take("|")
        return (true, found)
    }

    /// Values separated by commas. Ones with a key, such as `:git => '…'`, are returned separately.
    /// Doesn't move if they can't be read.
    mutating func arguments() throws -> (values: [Any], options: [String: Any]) {
        let start = position
        do { return try readArguments() } catch { position = start; throw error }
    }

    private mutating func readArguments() throws -> (values: [Any], options: [String: Any]) {
        var values: [Any] = [], options: [String: Any] = [:]
        skipSpace()
        let hasBrackets = take("(")
        while true {
            skipSpace(lines: hasBrackets || !(values.isEmpty && options.isEmpty))
            if hasBrackets, take(")") { break }
            if let key = try key() { skipSpace(lines: true); options[key] = try value() } else { values.append(try value()) }
            skipSpace(lines: hasBrackets)
            if take(",") { continue }
            if hasBrackets { skipSpace(lines: true); guard take(")") else { throw Unreadable() } }
            break
        }
        return (values, options)
    }

    /// `:name =>`, `'name' =>` or `name:`. Doesn't move if there's none.
    private mutating func key() throws -> String? {
        let start = position
        var found: String?
        if take(":") { found = next == "\"" || next == "'" ? try string() : name() }
        else if next == "'" || next == "\"" { found = try string(); if take(":") { return found } }
        else { let word = name(); if !word.isEmpty, has(":"), !has("::") { position += 1; return word } }
        skipSpace()
        if let found, take("=>") { return found }
        position = start
        return nil
    }

    mutating func value() throws -> Any {
        skipSpace()
        guard let c = next else { throw Unreadable() }
        var result: Any
        switch c {
        case "'", "\"": result = try string()
        case "[":
            position += 1
            var list: [Any] = []
            while true {
                skipSpace(lines: true)
                if take("]") { break }
                list.append(try value())
                skipSpace(lines: true)
                if !take(","), next != "]" { throw Unreadable() }
            }
            result = list
        case "{":
            position += 1
            var map: [String: Any] = [:]
            while true {
                skipSpace(lines: true)
                if take("}") { break }
                guard let key = try key() else { throw Unreadable() }
                skipSpace(lines: true)
                map[key] = try value()
                skipSpace(lines: true)
                if !take(","), next != "}" { throw Unreadable() }
            }
            result = map
        case "<": result = try heredoc()
        case "%":
            position += 1
            if next == "w" || next == "W" || next == "q" || next == "Q" {
                let isList = next?.lowercased() == "w"
                position += 1
                guard let open = next, let close = ["(": ")", "[": "]", "{": "}", "<": ">", "|": "|"][String(open)] else { throw Unreadable() }
                position += 1
                let start = position
                while let c = next, String(c) != close { position += 1 }
                guard !isAtEnd else { throw Unreadable() }
                let inside = String(text[start..<position])
                position += 1
                result = isList ? inside.split(whereSeparator: \.isWhitespace).map(String.init) : inside
            } else { throw Unreadable() }
        case ":": position += 1; result = next == "\"" ? try string() : name()
        default:
            if c.isNumber {
                let start = position
                while let c = next, c.isNumber || c == "." { position += 1 }
                result = String(text[start..<position])
            } else {
                var word = name()
                if word.hasSuffix(".to_s") { word.removeLast(5) }
                if word == "true" || word == "false" { result = word == "true" } else if word == "nil" { result = "" }
                else if let known = variables[word] { result = known } else { throw Unreadable() }
            }
        }
        if has(".to_s") { position += 5 } else if has(".freeze") { position += 7 }
        // Anything else that's done to a value can't be worked out.
        let end = position
        skipSpace()
        if has("+"), let left = result as? [Any] {
            position += 1
            guard let right = try value() as? [Any] else { throw Unreadable() }
            return left + right
        }
        if has("+"), let left = result as? String {
            position += 1
            guard let right = try value() as? String else { throw Unreadable() }
            return left + right
        }
        position = end
        if has(".") || has("[") && !(result is Bool) { throw Unreadable() }
        return result
    }

    private mutating func string() throws -> String {
        guard let quote = next else { throw Unreadable() }
        position += 1
        var result = ""
        while let c = next {
            position += 1
            if c == quote { return result }
            if c == "\\", let escaped = next {
                position += 1
                if quote == "\"" { result.append(["n": "\n", "t": "\t"][String(escaped)] ?? escaped) }
                else { result += escaped == quote || escaped == "\\" ? String(escaped) : "\\" + String(escaped) }
            } else if c == "#", quote == "\"", next == "{" {
                position += 1
                skipSpace()
                var word = name()
                if word.hasSuffix(".to_s") { word.removeLast(5) }
                skipSpace()
                guard take("}"), let known = variables[word] as? String else { throw Unreadable() }
                result += known
            } else { result.append(c) }
        }
        throw Unreadable()
    }

    /// Longer text: everything up to a line with the same word that it started with.
    private mutating func heredoc() throws -> String {
        guard take("<<-") || take("<<~") || take("<<") else { throw Unreadable() }
        if next == "'" || next == "\"" { position += 1 }
        let word = name()
        guard !word.isEmpty else { throw Unreadable() }
        if next == "'" || next == "\"" { position += 1 }
        // The rest of the first line still belongs to the statement, but nothing useful is ever there.
        skipLine()
        var lines: [String] = []
        while !isAtEnd {
            position += 1
            let start = min(position, text.count)
            skipLine()
            let line = String(text[start..<max(start, position)])
            if line.trimmingCharacters(in: .whitespaces) == word { return lines.joined(separator: "\n") }
            lines.append(line)
        }
        throw Unreadable()
    }
}
