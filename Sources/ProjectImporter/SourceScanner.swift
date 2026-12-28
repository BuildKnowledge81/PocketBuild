import Foundation

/// Finds the frameworks and macros that a Swift file uses, ignoring comments and text in quotes.
enum SourceScanner {
    /// Macros that need a compiler plugin. Matched by name, so a project's own type with the same name can be a false alarm.
    static let macros: Set<String> = [
        "#Preview", "#Predicate", "#Expression", "#Playground", "#bundle",
        "@Observable", "@Model", "@Query", "@Entry", "@Animatable", "@Previewable",
        "@Attribute", "@Relationship", "@Generable", "@Guide", "@ModelActor",
    ]

    static func scan(_ source: String) -> (imports: Set<String>, macros: Set<String>) {
        let code = strip(source)
        var imports: Set<String> = [], found: Set<String> = []
        for line in code.split(whereSeparator: { $0.isNewline || $0 == ";" }) {
            var words = line.split { $0 == " " || $0 == "\t" }
            while let first = words.first,
                  first.hasPrefix("@") || ["public", "internal", "private", "fileprivate", "package"].contains(first),
                  words.contains("import") { words.removeFirst() }
            if words.count > 1, words[0] == "import" {
                let kinds: Set<Substring> = ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias", "actor"]
                let name = words.count > 2 && kinds.contains(words[1]) ? words[2] : words[1]
                if let module = name.split(separator: ".").first { imports.insert(String(module)) }
            }
        }
        let chars = Array(code.unicodeScalars)
        var i = 0
        while i < chars.count {
            guard chars[i] == "@" || chars[i] == "#" else { i += 1; continue }
            var j = i + 1
            while j < chars.count, CharacterSet.alphanumerics.contains(chars[j]) || chars[j] == "_" { j += 1 }
            var word = String.UnicodeScalarView()
            word.append(contentsOf: chars[i..<j])
            if macros.contains(String(word)) { found.insert(String(word)) }
            i = j
        }
        return (imports, found)
    }

    /// Blanks out comments and string literals. Code inside `\( )` is dropped too, which is fine for this purpose.
    static func strip(_ source: String) -> String {
        let s = Array(source.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(s.count)
        let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
        let hash = UInt8(ascii: "#"), back = UInt8(ascii: "\\"), newline = UInt8(ascii: "\n")
        func at(_ i: Int) -> UInt8 { i < s.count ? s[i] : 0 }
        func isRun(_ c: UInt8, _ n: Int, at i: Int) -> Bool { (0..<n).allSatisfy { at(i + $0) == c } }

        /// Returns the index just after a string whose opening quote is at `start`.
        func endOfString(_ start: Int, hashes: Int) -> Int {
            let width = isRun(quote, 3, at: start) ? 3 : 1
            var i = start + width
            while i < s.count {
                if s[i] == back, isRun(hash, hashes, at: i + 1) {
                    i += 1 + hashes
                    if at(i) == UInt8(ascii: "(") {
                        var level = 0
                        while i < s.count {
                            if s[i] == quote { i = endOfString(i, hashes: 0); continue }
                            if s[i] == UInt8(ascii: "(") { level += 1 }
                            if s[i] == UInt8(ascii: ")") { level -= 1 }
                            i += 1
                            if level == 0 { break }
                        }
                    } else { i += 1 }
                } else if isRun(quote, width, at: i), isRun(hash, hashes, at: i + width) {
                    return i + width + hashes
                } else if width == 1, s[i] == newline {
                    return i
                } else { i += 1 }
            }
            return s.count
        }

        var i = 0
        while i < s.count {
            if s[i] == slash, at(i + 1) == slash {
                while i < s.count, s[i] != newline { i += 1 }
            } else if s[i] == slash, at(i + 1) == star {
                var level = 1
                i += 2
                while i < s.count, level > 0 {
                    if s[i] == slash, at(i + 1) == star { level += 1; i += 2 }
                    else if s[i] == star, at(i + 1) == slash { level -= 1; i += 2 }
                    else { if s[i] == newline { out.append(newline) }; i += 1 }
                }
                out.append(32)
            } else if s[i] == quote {
                i = endOfString(i, hashes: 0)
                out.append(32)
            } else if s[i] == hash {
                var n = 0
                while at(i + n) == hash { n += 1 }
                if at(i + n) == quote { i = endOfString(i + n, hashes: n); out.append(32) }
                else { out += s[i..<(i + n)]; i += n }
            } else { out.append(s[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
