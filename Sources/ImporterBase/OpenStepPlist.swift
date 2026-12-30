import Foundation

public struct ImportError: LocalizedError, CustomStringConvertible, Equatable {
    public let description: String
    /// What pages show. Without this, iOS only says that the operation couldn't be completed.
    public var errorDescription: String? { description }
    /// A repository that isn't there, or that needs a key. GitHub gives the same answer for both.
    public let isHidden: Bool
    public init(_ description: String, isHidden: Bool = false) { (self.description, self.isHidden) = (description, isHidden) }
}

/// A value in the old-style property list format used by `project.pbxproj`.
public indirect enum PlistValue: Equatable {
    case string(String)
    case array([PlistValue])
    case dict([String: PlistValue])

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var array: [PlistValue]? { if case .array(let a) = self { return a }; return nil }
    public var dict: [String: PlistValue]? { if case .dict(let d) = self { return d }; return nil }
    /// Strings in an array, or a lone string as a one-element list.
    public var strings: [String] { array?.compactMap(\.string) ?? string.map { [$0] } ?? [] }
    public subscript(key: String) -> PlistValue? { dict?[key] }
}

public struct OpenStepPlistParser {
    private let bytes: [UInt8]
    private var pos = 0
    private var depth = 0

    public static func parse(_ data: Data) throws -> PlistValue {
        var parser = OpenStepPlistParser(bytes: [UInt8](data))
        let value = try parser.value()
        try parser.skipTrivia()
        guard parser.pos == parser.bytes.count else { throw parser.error("unexpected text after the end") }
        return value
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { pos = 3 }
    }

    private func error(_ message: String) -> ImportError {
        let line = bytes[..<min(pos, bytes.count)].reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        return ImportError("Project file is damaged at line \(line): \(message)")
    }

    private var current: UInt8? { pos < bytes.count ? bytes[pos] : nil }
    private var next: UInt8? { pos + 1 < bytes.count ? bytes[pos + 1] : nil }

    private mutating func skipTrivia() throws {
        while let c = current {
            if c == 32 || (9...13).contains(c) {
                pos += 1
            } else if c == UInt8(ascii: "/"), next == UInt8(ascii: "/") {
                while let c = current, c != 10 { _ = c; pos += 1 }
            } else if c == UInt8(ascii: "/"), next == UInt8(ascii: "*") {
                pos += 2
                while !(current == UInt8(ascii: "*") && next == UInt8(ascii: "/")) {
                    guard current != nil else { throw error("comment never ends") }
                    pos += 1
                }
                pos += 2
            } else { return }
        }
    }

    private mutating func expect(_ c: Unicode.Scalar) throws {
        try skipTrivia()
        guard current == UInt8(ascii: c) else { throw error("expected '\(c)'") }
        pos += 1
    }

    private mutating func value() throws -> PlistValue {
        try skipTrivia()
        depth += 1
        defer { depth -= 1 }
        guard depth < 200 else { throw error("nested too deeply") }
        switch current {
        case UInt8(ascii: "{"):
            pos += 1
            var result: [String: PlistValue] = [:]
            while true {
                try skipTrivia()
                if current == UInt8(ascii: "}") { pos += 1; return .dict(result) }
                let key = try string()
                try expect("=")
                result[key] = try value()
                try expect(";")
            }
        case UInt8(ascii: "("):
            pos += 1
            var result: [PlistValue] = []
            while true {
                try skipTrivia()
                if current == UInt8(ascii: ")") { pos += 1; return .array(result) }
                result.append(try value())
                try skipTrivia()
                if current == UInt8(ascii: ",") { pos += 1 }
                else if current != UInt8(ascii: ")") { throw error("expected ',' or ')'") }
            }
        default:
            return .string(try string())
        }
    }

    private mutating func string() throws -> String {
        guard let quote = current else { throw error("file ends too early") }
        guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else {
            let start = pos
            while let c = current, Self.isBare(c) {
                // A comment may directly follow an unquoted word.
                if c == UInt8(ascii: "/"), next == UInt8(ascii: "*") { break }
                pos += 1
            }
            guard pos > start else { throw error("unexpected character") }
            return String(decoding: bytes[start..<pos], as: UTF8.self)
        }
        pos += 1
        var out: [UInt8] = []
        while let c = current, c != quote {
            pos += 1
            guard c == UInt8(ascii: "\\") else { out.append(c); continue }
            guard let e = current else { break }
            pos += 1
            switch e {
            case UInt8(ascii: "n"): out.append(10)
            case UInt8(ascii: "t"): out.append(9)
            case UInt8(ascii: "r"): out.append(13)
            case UInt8(ascii: "U"):
                let end = min(pos + 4, bytes.count)
                guard let code = UInt32(String(decoding: bytes[pos..<end], as: UTF8.self), radix: 16) else {
                    throw error("bad \\U escape")
                }
                pos = end
                out += Array(String(Character(Unicode.Scalar(code) ?? "\u{FFFD}")).utf8)
            default: out.append(e)
            }
        }
        guard current == quote else { throw error("text never ends") }
        pos += 1
        return String(decoding: out, as: UTF8.self)
    }

    private static func isBare(_ c: UInt8) -> Bool {
        switch c {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"): return true
        default: return "_$/:.-+@~".utf8.contains(c)
        }
    }
}
