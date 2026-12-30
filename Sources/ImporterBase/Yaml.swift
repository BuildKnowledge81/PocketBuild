import Foundation

/// A value in a YAML file, such as XcodeGen's `project.yml`.
package indirect enum YamlValue: Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([YamlValue])
    case map(YamlMap)

    package var string: String? { if case .string(let s) = self { return s }; return nil }
    package var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    package var array: [YamlValue]? { if case .array(let a) = self { return a }; return nil }
    package var map: YamlMap? { if case .map(let m) = self { return m }; return nil }
    /// What a single value looks like as text. Numbers lose their zeros at the end, as they do in XcodeGen.
    package var text: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return "\(i)"
        case .double(let d): return "\(d)"
        case .bool(let b): return b ? "YES" : "NO"
        default: return nil
        }
    }
    /// The texts in a list, or a lone one as a list of one.
    package var texts: [String] { array?.compactMap(\.text) ?? text.map { [$0] } ?? [] }
    package subscript(key: String) -> YamlValue? { map?[key] }
}

/// Keys and values in the order they were written.
package struct YamlMap: Equatable {
    package private(set) var keys: [String] = []
    private var values: [String: YamlValue] = [:]

    package init() {}

    package subscript(key: String) -> YamlValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil { keys.removeAll { $0 == key } }
        }
    }

    package var pairs: [(key: String, value: YamlValue)] { keys.map { ($0, values[$0]!) } }
}

/// Reads the part of YAML that people use in settings files: blocks, lists in brackets, quotes, long texts, and anchors.
package struct YamlParser {
    private let bytes: [UInt8]
    private var pos = 0
    private var depth = 0
    private var anchors: [String: (value: YamlValue, size: Int)] = [:]
    /// How many values there are, also counting repeated ones. A small file could otherwise become endless.
    private var size = 0

    package static func parse(_ text: String) throws -> YamlValue {
        var parser = YamlParser(bytes: Array(text.replacingOccurrences(of: "\r\n", with: "\n").utf8))
        return try parser.document()
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { pos = 3 }
    }

    private func error(_ message: String) -> ImportError {
        ImportError("line \(bytes[..<min(pos, bytes.count)].filter { $0 == 10 }.count + 1): \(message)")
    }

    // MARK: Moving around

    private var isAtEnd: Bool { pos >= bytes.count }
    private func byte(_ offset: Int = 0) -> UInt8? { pos + offset < bytes.count ? bytes[pos + offset] : nil }
    private func isBreak(_ b: UInt8?) -> Bool { b == nil || b == 10 }
    /// Whether what's at this place is a space, or the end of the line.
    private func isBlank(_ b: UInt8?) -> Bool { b == nil || b == 10 || b == 32 || b == 9 }

    private var column: Int {
        var start = pos
        while start > 0, bytes[start - 1] != 10 { start -= 1 }
        return pos - start
    }

    private mutating func skipSpaces() { while let b = byte(), b == 32 || b == 9 { pos += 1 } }

    /// Skips spaces, and a comment when it's not part of a text.
    private mutating func skipToLineEnd() {
        let start = pos
        skipSpaces()
        if byte() == 35, pos > start || start == 0 || isBlank(bytes[start - 1]) { while !isBreak(byte()) { pos += 1 } }
    }

    private mutating func skipBlankLines() {
        while true {
            skipToLineEnd()
            guard byte() == 10 else { return }
            pos += 1
        }
    }

    /// Whether another document starts here.
    private var isAtMarker: Bool {
        guard column == 0, let b = byte(), b == 45 || b == 46 else { return false }
        return byte(1) == b && byte(2) == b && isBlank(byte(3))
    }

    private var isAtItem: Bool { byte() == 45 && isBlank(byte(1)) }

    private mutating func document() throws -> YamlValue {
        skipBlankLines()
        while byte() == 37 { while !isBreak(byte()) { pos += 1 }; skipBlankLines() }
        if isAtMarker { pos += 3; skipBlankLines() }
        guard !isAtEnd, !isAtMarker else { return .map(YamlMap()) }
        let value = try block(parent: -1)
        skipBlankLines()
        guard isAtEnd || isAtMarker else { throw error("unexpected text") }
        return value
    }

    // MARK: Blocks

    private mutating func counted(_ value: YamlValue, _ more: Int = 1) throws -> YamlValue {
        size += more
        guard size < 300_000 else { throw error("there's too much in this file") }
        return value
    }

    /// A value that starts here, and belongs to something that starts at the given column.
    private mutating func block(parent: Int) throws -> YamlValue {
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw error("it's too deep") }
        let start = column
        if isAtItem { return try list(at: start) }
        if byte() == 63, isBlank(byte(1)) { throw error("this kind of key isn't supported") }
        if try isAtKey() { return try map(at: start) }
        return try inline(parent: parent)
    }

    private mutating func list(at start: Int) throws -> YamlValue {
        var items: [YamlValue] = []
        while !isAtEnd, column == start, isAtItem, !isAtMarker {
            pos += 1
            skipToLineEnd()
            if isBreak(byte()) { items.append(try below(start)) } else {
                guard column > start else { throw error("unexpected text") }
                items.append(try block(parent: start))
            }
            skipBlankLines()
        }
        return try counted(.array(items))
    }

    private mutating func map(at start: Int) throws -> YamlValue {
        var result = YamlMap(), merged: [YamlMap] = []
        while !isAtEnd, column == start, !isAtMarker, !isAtItem {
            guard try isAtKey() else { throw error("this isn't a name with a value") }
            let isQuoted = byte() == 34 || byte() == 39, name = try key()
            skipSpaces()
            pos += 1
            skipToLineEnd()
            let value = isBreak(byte()) ? try below(start, isInMap: true) : try inline(parent: start)
            if name == "<<", !isQuoted { merged += value.array?.compactMap(\.map) ?? value.map.map { [$0] } ?? [] } else { result[name] = value }
            skipBlankLines()
        }
        guard isAtEnd || isAtMarker || column <= start else { throw error("unexpected spaces at the start") }
        for other in merged { for (name, value) in other.pairs where result[name] == nil { result[name] = value } }
        return try counted(.map(result))
    }

    /// What the next lines say, if they belong to something at the given column.
    private mutating func below(_ start: Int, isInMap: Bool = false) throws -> YamlValue {
        skipBlankLines()
        guard !isAtEnd, !isAtMarker, column > start || isInMap && column == start && isAtItem else { return try counted(.string("")) }
        return try block(parent: start)
    }

    /// Whether this line starts with a name and a colon.
    private mutating func isAtKey() throws -> Bool {
        let start = pos
        defer { pos = start }
        guard let b = byte(), b != 91, b != 123, b != 124, b != 62, b != 38, b != 42, b != 33 else { return false }
        if b == 34 || b == 39 {
            _ = try quoted()
            guard !bytes[start..<pos].contains(10) else { return false }
            skipSpaces()
            return byte() == 58 && isBlank(byte(1))
        }
        while !isBreak(byte()) {
            if byte() == 58, isBlank(byte(1)) { return true }
            if byte() == 35, isBlank(bytes[pos - (pos > 0 ? 1 : 0)]) { return false }
            pos += 1
        }
        return false
    }

    private mutating func key() throws -> String {
        if byte() == 34 || byte() == 39 { return try quoted() }
        let start = pos
        while !isBreak(byte()), !(byte() == 58 && isBlank(byte(1))) { pos += 1 }
        return Self.text(bytes[start..<pos]).trimmingCharacters(in: .whitespaces)
    }

    /// A value that isn't a block, or one with a name for later use.
    private mutating func inline(parent: Int) throws -> YamlValue {
        switch byte() {
        case 38: // &name
            let name = word(), before = size
            skipToLineEnd()
            let value = isBreak(byte()) ? try below(parent, isInMap: true) : try isAtKey() && parent < column ? block(parent: parent) : inline(parent: parent)
            anchors[name] = (value, size - before)
            return value
        case 42: // *name
            let name = word()
            guard let known = anchors[name] else { throw error("\"\(name)\" isn't in the file") }
            try endOfLine()
            return try counted(known.value, max(1, known.size))
        case 33: // !kind
            let kind = word()
            skipToLineEnd()
            if isBreak(byte()) { return try below(parent, isInMap: true) }
            let start = pos, value = try inline(parent: parent)
            guard kind == "!str" else { return value }
            return value.string.map { .string($0) } ?? .string(Self.text(bytes[start..<pos]).trimmingCharacters(in: .whitespacesAndNewlines))
        case 124, 62: return try counted(.string(try longText(parent: parent)))
        case 91, 123:
            let value = try flow()
            try endOfLine()
            return value
        case 34, 39:
            let text = try quoted()
            try endOfLine()
            return try counted(.string(text))
        default: return try counted(Self.value(try plain(parent: parent)))
        }
    }

    private mutating func endOfLine() throws {
        skipToLineEnd()
        guard isBreak(byte()) else { throw error("unexpected text after a value") }
    }

    private mutating func word() -> String {
        pos += 1
        let start = pos
        while !isBlank(byte()), let b = byte(), ![44, 91, 93, 123, 125].contains(b) { pos += 1 }
        return Self.text(bytes[start..<pos])
    }

    // MARK: Lists and maps in brackets

    private mutating func flow() throws -> YamlValue {
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw error("it's too deep") }
        let isList = byte() == 91, close: UInt8 = isList ? 93 : 125
        pos += 1
        var items: [YamlValue] = [], map = YamlMap()
        while true {
            skipBlankLines()
            guard !isAtEnd else { throw error("a bracket isn't closed") }
            if byte() == close { pos += 1; break }
            var isText = false
            let start = pos
            var value = try flowValue(&isText)
            // Names stay as they were written, also when they look like a number.
            let written = isText || byte(start - pos) == 42 ? value.text ?? "" : Self.text(bytes[start..<pos]).trimmingCharacters(in: .whitespaces)
            skipBlankLines()
            if byte() == 58, isText || isBlank(byte(1)) {
                pos += 1
                skipBlankLines()
                let name = written, isEmpty = byte() == 44 || byte() == close
                var ignored = false
                value = isEmpty ? .string("") : try flowValue(&ignored)
                if isList {
                    var one = YamlMap()
                    one[name] = value
                    items.append(.map(one))
                } else { map[name] = value }
                skipBlankLines()
            } else if isList { items.append(value) } else { map[written] = .string("") }
            if byte() == 44 { pos += 1 } else if byte() != close { throw error("a comma or bracket is missing") }
        }
        return try counted(isList ? .array(items) : .map(map))
    }

    private mutating func flowValue(_ isQuoted: inout Bool) throws -> YamlValue {
        switch byte() {
        case 91, 123: return try flow()
        case 34, 39:
            isQuoted = true
            return try counted(.string(try quoted()))
        case 42:
            let name = word()
            guard let known = anchors[name] else { throw error("\"\(name)\" isn't in the file") }
            return try counted(known.value, max(1, known.size))
        case 38:
            let name = word(), before = size
            skipBlankLines()
            let value = try flowValue(&isQuoted)
            anchors[name] = (value, size - before)
            return value
        default:
            let start = pos
            while let b = byte(), b != 10, ![44, 91, 93, 123, 125].contains(b) {
                if b == 58, isBlank(byte(1)) || [44, 91, 93, 123, 125].contains(byte(1)!) { break }
                if b == 35, pos > start, isBlank(bytes[pos - 1]) { break }
                pos += 1
            }
            guard pos > start else { throw error("a value is missing") }
            return try counted(Self.value(Self.text(bytes[start..<pos]).trimmingCharacters(in: .whitespaces)))
        }
    }

    // MARK: Texts

    private static func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }

    /// A text without quotes. It can go on in the next lines, if those start further to the right.
    private mutating func plain(parent: Int) throws -> String {
        var result = ""
        while true {
            let start = pos
            while !isBreak(byte()) {
                if byte() == 35, pos > start, isBlank(bytes[pos - 1]) { break }
                if byte() == 58, isBlank(byte(1)) { throw error("there's a second colon in this line, so the text needs quotes") }
                pos += 1
            }
            result += Self.text(bytes[start..<pos]).trimmingCharacters(in: .whitespaces)
            guard byte() == 10 else { break } // A comment ends it.
            var next = pos, lines = 0
            while next < bytes.count, bytes[next] == 10 || bytes[next] == 32 || bytes[next] == 9 {
                if bytes[next] == 10 { lines += 1 }
                next += 1
            }
            let here = pos
            pos = next
            guard next < bytes.count, column > parent, byte() != 35, !isAtMarker else { pos = here; break }
            result += lines == 1 ? " " : String(repeating: "\n", count: lines - 1)
        }
        return result
    }

    private mutating func quoted() throws -> String {
        let quote = byte()!
        pos += 1
        var result: [UInt8] = []
        while let b = byte() {
            pos += 1
            if b == quote {
                guard quote == 39, byte() == 39 else { return Self.text(result[...]) }
                pos += 1
                result.append(39)
            } else if b == 92, quote == 34 {
                guard let e = byte() else { break }
                pos += 1
                let simple: [UInt8: UInt8] = [110: 10, 116: 9, 114: 13, 48: 0, 97: 7, 98: 8, 101: 27, 102: 12, 118: 11]
                if e == 10 { while byte() == 32 || byte() == 9 { pos += 1 } } else if let s = simple[e] { result.append(s) } else if let count = [120: 2, 117: 4, 85: 8][e] {
                    guard pos + count <= bytes.count, let number = UInt32(Self.text(bytes[pos..<pos + count]), radix: 16), let scalar = Unicode.Scalar(number) else { throw error("a \\ is followed by something unknown") }
                    pos += count
                    result += Array(String(Character(scalar)).utf8)
                } else { result.append(e) }
            } else if b == 10 {
                while let last = result.last, last == 32 || last == 9 { result.removeLast() }
                var lines = 1
                while let c = byte(), c == 10 || c == 32 || c == 9 { if c == 10 { lines += 1 }; pos += 1 }
                result += lines == 1 ? [32] : Array(repeating: 10, count: lines - 1)
            } else { result.append(b) }
        }
        throw error("a quote isn't closed")
    }

    /// A text of several lines, after a | or >.
    private mutating func longText(parent: Int) throws -> String {
        let isFolded = byte() == 62
        pos += 1
        var indent: Int?, keep: UInt8?
        while let b = byte(), !isBlank(b) {
            if b == 43 || b == 45 { keep = b } else if b > 48, b < 58 { indent = max(parent, 0) + Int(b - 48) } else { throw error("unexpected text") }
            pos += 1
        }
        try endOfLine()
        pos += 1
        var lines: [String] = []
        while pos < bytes.count {
            var end = pos
            while end < bytes.count, bytes[end] != 10 { end += 1 }
            let line = bytes[pos..<end], spaces = line.prefix { $0 == 32 }.count
            if spaces == line.count { lines.append(indent.map { String(repeating: " ", count: max(0, spaces - $0)) } ?? "") } else {
                if indent == nil { indent = spaces }
                guard spaces >= indent!, spaces > parent else { break }
                lines.append(Self.text(line.dropFirst(indent!)))
            }
            pos = min(end + 1, bytes.count)
        }
        var empty = 0
        while lines.last == "" { lines.removeLast(); empty += 1 }
        // The end of the last line belongs to the text, so the next one can be read as a new line.
        if pos > 0, pos < bytes.count || bytes.last == 10 { pos -= 1 }
        var text = ""
        if isFolded {
            var before: String?, breaks = 0
            for line in lines {
                guard !line.isEmpty else { breaks += 1; continue }
                let isIndented = [before ?? "", line].contains { $0.hasPrefix(" ") || $0.hasPrefix("\t") }
                if before == nil { text += String(repeating: "\n", count: breaks) } else { text += breaks == 0 && !isIndented ? " " : String(repeating: "\n", count: breaks + (isIndented ? 1 : 0)) }
                text += line
                (before, breaks) = (line, 0)
            }
        } else { text = lines.joined(separator: "\n") }
        if keep == 45 || lines.isEmpty && keep != 43 { return text }
        return text + String(repeating: "\n", count: keep == 43 ? empty + (lines.isEmpty ? 0 : 1) : 1)
    }

    /// Decides what a text without quotes is.
    private static func value(_ text: String) -> YamlValue {
        switch text {
        case "yes", "Yes", "YES", "true", "True", "TRUE", "on", "On", "ON": return .bool(true)
        case "no", "No", "NO", "false", "False", "FALSE", "off", "Off", "OFF": return .bool(false)
        default: break
        }
        guard let first = text.utf8.first, first == 43 || first == 45 || first == 46 || first > 47 && first < 58 else { return .string(text) }
        let digits = text.replacingOccurrences(of: "_", with: ""), isNegative = digits.hasPrefix("-")
        let number = digits.hasPrefix("-") || digits.hasPrefix("+") ? String(digits.dropFirst()) : digits
        guard let start = number.utf8.first, start == 46 || start > 47 && start < 58 else { return .string(text) }
        func whole(_ part: Substring, _ radix: Int) -> YamlValue? { part.first?.isHexDigit == true ? Int(part, radix: radix).map { .int(isNegative ? -$0 : $0) } : nil }
        if number.hasPrefix("0x"), let found = whole(number.dropFirst(2), 16) { return found }
        if number.hasPrefix("0b"), let found = whole(number.dropFirst(2), 2) { return found }
        if number.hasPrefix("0o"), let found = whole(number.dropFirst(2), 8) { return found }
        if number.utf8.allSatisfy({ $0 > 47 && $0 < 58 }) {
            if number.count > 1, number.hasPrefix("0"), let found = whole(number.dropFirst(), 8) { return found }
            if let found = whole(number[...], 10) { return found }
        }
        guard number != ".", number.utf8.allSatisfy({ $0 > 47 && $0 < 58 || [46, 69, 101, 43, 45].contains($0) }), let found = Double(number.hasPrefix(".") ? "0" + number : number.hasSuffix(".") ? number + "0" : number) else { return .string(text) }
        return .double(isNegative ? -found : found)
    }
}
