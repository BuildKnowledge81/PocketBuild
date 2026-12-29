import Foundation

/// Turns assembly into C that contains it.
///
/// The compiler in PocketBuild only makes programs from C, but C can have assembly in it. Lines with `#include`, `#if` and `#define`
/// stay as they are, so the compiler does what they say. Every other line becomes text, after the compiler fills in the macros.
struct Assembly {
    /// Where files are looked for that this one includes.
    let search: [String]
    /// Where the C files go.
    let output: URL
    /// Files that are done, or being done, and their C versions.
    private var converted: [String: URL] = [:]

    /// Whether everything it includes is a header, so that changes are noticed.
    private(set) var hasOnlyHeaders = true

    init(search: [String], output: URL) { (self.search, self.output) = (search, output) }

    static let start = """
        #define POCKETBUILD_NUMBER #
        #define POCKETBUILD_TEXT(...) #__VA_ARGS__
        #define POCKETBUILD_ASM(...) POCKETBUILD_TEXT(__VA_ARGS__)

        """

    /// - Returns: the C file.
    mutating func convert(_ file: URL, isIncluded: Bool = false) throws -> URL {
        let path = file.standardizedFileURL.path
        if let done = converted[path] { return done }
        let result = output.appendingPathComponent("\(converted.count) \(file.lastPathComponent).\(isIncluded ? "h" : "c")")
        converted[path] = result
        // Every byte is a character here, so nothing gets lost.
        guard let data = FileManager.default.contents(atPath: path), let text = String(data: data, encoding: .isoLatin1) else { throw CocoaError(.fileReadUnknown) }
        if isIncluded && !BuildMemory.headerTypes.contains(file.pathExtension.lowercased()) || text.contains(".incbin") { hasOnlyHeaders = false }
        var code = isIncluded ? "" : Self.start, block: [String] = []
        func finish() {
            if !block.isEmpty { code += "__asm__(\n" + block.map { "POCKETBUILD_ASM(\n\($0)\n) \"\\n\"\n" }.joined() + ");\n" }
            block = []
        }
        for line in Self.lines(of: text) {
            guard line.first == "#" else { block.append(Self.escaped(line)); continue }
            // Anything else is a comment.
            guard let word = Self.directive(line) else { continue }
            finish()
            code += try word == "include" || word == "import" ? include(line, from: file) : word == "define" ? Self.definition(line) : line
            code += "\n"
        }
        finish()
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        guard let made = code.data(using: .isoLatin1, allowLossyConversion: true) else { throw CocoaError(.fileWriteUnknown) }
        try made.write(to: result)
        return result
    }

    private static let directives: Set<String> = [
        "include", "import", "define", "undef", "if", "ifdef", "ifndef", "elif", "elifdef", "elifndef", "else", "endif", "error", "warning", "pragma",
    ]

    private static func directive(_ line: some StringProtocol) -> String? {
        let word = String(line.dropFirst().drop { $0 == " " || $0 == "\t" }.prefix { $0.isLetter || $0 == "_" })
        return line.first == "#" && directives.contains(word) ? word : nil
    }

    /// In C, a `#` in a macro with arguments only goes in front of an argument. In assembly it's also part of numbers, such as `#16`.
    private static func definition(_ line: String) -> String {
        guard let match = line.firstMatch(of: #/^#\s*define\s+[\w$]+\(([^)]*)\)/#) else { return line }
        let names = Set(match.output.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } + ["__VA_ARGS__"])
        var result = String(match.output.0), rest = line[match.range.upperBound...], isQuoted = false
        while let c = rest.popFirst() {
            if c == "\\", isQuoted, let next = rest.popFirst() { result += [c, next]; continue }
            if c == "\"" { isQuoted.toggle() }
            guard c == "#", !isQuoted else { result.append(c); continue }
            if rest.first == "#" { rest.removeFirst(); result += "##"; continue }
            let name = String(rest.drop { $0 == " " }.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            result += names.contains(name) ? "#" : " POCKETBUILD_NUMBER "
        }
        return result
    }

    /// Files from the project may have assembly too. Apple's only have macros in them that matter here.
    private mutating func include(_ line: String, from file: URL) throws -> String {
        guard let open = line.firstIndex(where: { $0 == "\"" || $0 == "<" }),
              let close = line[line.index(after: open)...].firstIndex(of: line[open] == "<" ? ">" : "\"") else { return line }
        let name = String(line[line.index(after: open)..<close])
        let own = line[open] == "\"" ? [file.deletingLastPathComponent().path] : []
        for folder in own + search {
            let found = URL(fileURLWithPath: folder).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: found.path) { return try "#include \"\(convert(found, isIncluded: true).path)\"" }
        }
        return line
    }

    /// Splits the text, without its comments. A macro's arguments can take up several lines, and those become one.
    private static func lines(of text: String) -> [String] {
        var result: [String] = [], line = "", quote: UInt8?, depth = 0, isDirective = false
        let bytes = Array(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
        var i = 0
        func add(_ byte: UInt8) { line.unicodeScalars.append(Unicode.Scalar(byte)) }
        func at(_ index: Int) -> UInt8 { index < bytes.count ? bytes[index] : 0 }
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            if byte == UInt8(ascii: "\r") { continue }
            if byte == UInt8(ascii: "\\"), at(i) == 10 || at(i) == 13 && at(i + 1) == 10 {
                i += at(i) == 10 ? 1 : 2
                line += " "
                continue
            }
            if byte == 10 {
                quote = nil
                // Brackets in the comments of other assemblers may not have an end, but #if and such are never inside a macro's.
                let next = bytes[i...].drop { $0 == 32 || $0 == 9 }.prefix { $0 != 10 }
                if depth > 0 && !isDirective && i < bytes.count && directive(String(decoding: next, as: UTF8.self)) == nil { line += " "; continue }
                (depth, isDirective) = (0, false)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { result.append(trimmed) }
                line = ""
                continue
            }
            if let open = quote {
                add(byte)
                if byte == UInt8(ascii: "\\"), i < bytes.count, at(i) != 10 { add(bytes[i]); i += 1 } else if byte == open { quote = nil }
                continue
            }
            if byte == UInt8(ascii: "/"), at(i) == UInt8(ascii: "*") {
                i += 1
                while i < bytes.count, !(bytes[i] == UInt8(ascii: "*") && at(i + 1) == UInt8(ascii: "/")) { i += 1 }
                i += 2
                line += " "
                continue
            }
            if byte == UInt8(ascii: "/"), at(i) == UInt8(ascii: "/") {
                while i < bytes.count, bytes[i] != 10 { i += 1 }
                continue
            }
            // A character that stands for its number, such as '('.
            if byte == UInt8(ascii: "'"), at(i) != 10, at(i + 1) == byte {
                [byte, bytes[i], byte].forEach(add)
                i += 2
                continue
            }
            // The rest of the line is a comment for Apple's assembler.
            if byte == UInt8(ascii: ";"), depth == 0, !isDirective {
                while i < bytes.count, bytes[i] != 10 { i += 1 }
                continue
            }
            if byte == UInt8(ascii: "#"), line.allSatisfy({ $0 == " " || $0 == "\t" }) { isDirective = true }
            if byte == UInt8(ascii: "\"") { quote = byte }
            if byte == UInt8(ascii: "(") { depth += 1 }
            if byte == UInt8(ascii: ")") { depth = max(0, depth - 1) }
            add(byte)
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? result : result + [trimmed]
    }

    /// Turning code into text only keeps a backslash if it's inside quotes. The others are for the assembler's own macros.
    private static func escaped(_ line: String) -> String {
        var result = "", isQuoted = false, isAfterBackslash = false
        for c in line.unicodeScalars {
            if c == "\"" && !isAfterBackslash { isQuoted.toggle() }
            result.unicodeScalars.append(c)
            if c == "\\" && !isQuoted { result += "\\" }
            isAfterBackslash = c == "\\" && isQuoted && !isAfterBackslash
        }
        return result
    }
}
