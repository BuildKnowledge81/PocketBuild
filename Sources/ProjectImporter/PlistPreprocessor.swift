import Foundation

/// Some projects have an Info.plist with parts for only some of their apps, between lines such as `#ifdef PRO` and `#endif`.
/// Xcode works those out first if the project asks for it, and so does this.
struct PlistPreprocessor {
    private var values: [String: String] = [:]
    private let folders: [URL]

    /// Returns the file's text as it should be read, or nil if the project doesn't ask for this.
    static func text(of file: URL, data: Data, settings: [String: String]) throws -> Data? {
        guard settings["INFOPLIST_PREPROCESS"] == "YES", !data.starts(with: Data("bplist".utf8)), let text = String(data: data, encoding: .utf8) else { return nil }
        let root = settings["SRCROOT"].map { URL(fileURLWithPath: $0) } ?? file.deletingLastPathComponent()
        var reader = PlistPreprocessor(folders: [file.deletingLastPathComponent(), root])
        let flags = words(settings["INFOPLIST_OTHER_PREPROCESSOR_FLAGS"] ?? "")
        for word in words(settings["INFOPLIST_PREPROCESSOR_DEFINITIONS"] ?? "") + flags.filter({ $0.hasPrefix("-D") }).map({ String($0.dropFirst(2)) }) where !word.isEmpty {
            let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            reader.values[parts[0]] = parts.count > 1 ? parts[1] : "1"
        }
        if let header = settings["INFOPLIST_PREFIX_HEADER"], !header.isEmpty {
            guard let found = reader.find(header) else { throw ImportError("\(file.lastPathComponent) needs \(header), which isn't here") }
            _ = try reader.read(found)
        }
        return Data(try reader.process(text).utf8)
    }

    private init(folders: [URL]) { self.folders = folders }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { $0.replacingOccurrences(of: "\\\"", with: "").replacingOccurrences(of: "\"", with: "") }
    }

    private func find(_ path: String) -> URL? {
        (path.hasPrefix("/") ? [URL(fileURLWithPath: path)] : folders.map { $0.appendingPathComponent(path) }).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Reads a header. Only what it defines matters.
    private mutating func read(_ file: URL, depth: Int = 0) throws -> String {
        guard depth < 20, let text = try? String(contentsOf: file, encoding: .utf8) else { throw ImportError("\(file.lastPathComponent) can't be read") }
        let clean = text.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)(^|\s)//.*$"#, with: "", options: .regularExpression)
        return try process(clean, depth: depth)
    }

    private mutating func process(_ text: String, depth: Int = 0) throws -> String {
        // For each #if around a line: whether this part of it counts, and whether one of its parts already did.
        var parts: [(isOn: Bool, isDone: Bool, isOutsideOn: Bool)] = [], result: [String] = [], waiting = ""
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !waiting.isEmpty || trimmed.hasPrefix("#") else {
                if parts.last?.isOn ?? true { result.append(replaced(String(raw))) }
                continue
            }
            if trimmed.hasSuffix("\\") { waiting += trimmed.dropLast() + " "; continue }
            let line = (waiting + trimmed).dropFirst().trimmingCharacters(in: .whitespaces)
            waiting = ""
            let name = String(line.prefix { $0.isLetter }), rest = line.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
            let word = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }), isOn = parts.last?.isOn ?? true
            switch name {
            case "if", "ifdef", "ifndef":
                let counts = isOn && (name == "if" ? isTrue(rest) : (values[word] != nil) == (name == "ifdef"))
                parts.append((counts, counts, isOn))
            case "elif", "else":
                guard let last = parts.popLast() else { throw ImportError("There's an #\(name) without an #if") }
                let counts = last.isOutsideOn && !last.isDone && (name == "else" || isTrue(rest))
                parts.append((counts, last.isDone || counts, last.isOutsideOn))
            case "endif":
                guard parts.popLast() != nil else { throw ImportError("There's an #endif without an #if") }
            case "define" where isOn:
                let value = rest.dropFirst(word.count)
                // Ones with parameters aren't used in these files.
                if !value.hasPrefix("(") { values[word] = value.trimmingCharacters(in: .whitespaces) }
            case "undef" where isOn: values[word] = nil
            case "include" where isOn, "import" where isOn:
                let path = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\"<> "))
                guard let file = find(path) else { throw ImportError("\(path) isn't here") }
                result.append(try read(file, depth: depth + 1))
            default: break
            }
        }
        guard parts.isEmpty else { throw ImportError("There's an #if without an #endif") }
        return result.joined(separator: "\n")
    }

    /// Puts in what names stand for, such as a version number.
    private func replaced(_ text: String, without used: Set<String> = []) -> String {
        guard !values.isEmpty, used.count < 20 else { return text }
        var result = "", word = "", isQuoted = false
        func finish() {
            if let value = values[word], !used.contains(word), !isQuoted { result += replaced(value, without: used.union([word])) } else { result += word }
            word = ""
        }
        for c in text {
            if c.isASCII, c.isLetter || c == "_" || c.isNumber { word.append(c); continue }
            finish()
            if c == "\"" { isQuoted.toggle() }
            result.append(c)
        }
        finish()
        return result
    }

    // MARK: Conditions

    private func isTrue(_ text: String) -> Bool {
        var tokens: [String] = []
        for match in text.matches(of: #/[A-Za-z_]\w*|\d+|&&|\|\||[=!<>]=|[!<>()+\-]/#) { tokens.append(String(match.output)) }
        // The names inside of defined() aren't replaced.
        var ready: [String] = [], index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token == "defined" {
                let hasBracket = tokens.indices.contains(index + 1) && tokens[index + 1] == "(", place = index + (hasBracket ? 2 : 1)
                ready.append(tokens.indices.contains(place) && values[tokens[place]] != nil ? "1" : "0")
                index = place + (hasBracket ? 2 : 1)
                continue
            }
            if let first = token.first, first.isLetter || first == "_" { ready.append(String(Int(replaced(token).trimmingCharacters(in: CharacterSet(charactersIn: "() "))) ?? 0)) } else { ready.append(token) }
            index += 1
        }
        var rest = ready[...]
        return Self.value(&rest) != 0
    }

    private static let levels: [[String]] = [["||"], ["&&"], ["==", "!="], ["<", ">", "<=", ">="], ["+", "-"]]

    private static func value(_ tokens: inout ArraySlice<String>, level: Int = 0, depth: Int = 0) -> Int {
        guard depth < 50 else { tokens = []; return 0 }
        guard level < levels.count else {
            switch tokens.popFirst() {
            case "!": return value(&tokens, level: level, depth: depth + 1) == 0 ? 1 : 0
            case "-": return 0 &- value(&tokens, level: level, depth: depth + 1)
            case "(":
                let inside = value(&tokens, depth: depth + 1)
                if tokens.first == ")" { tokens.removeFirst() }
                return inside
            case let token?: return Int(token) ?? 0
            case nil: return 0
            }
        }
        var left = value(&tokens, level: level + 1, depth: depth)
        while let sign = tokens.first, levels[level].contains(sign) {
            tokens.removeFirst()
            let right = value(&tokens, level: level + 1, depth: depth)
            switch sign {
            case "||": left = left != 0 || right != 0 ? 1 : 0
            case "&&": left = left != 0 && right != 0 ? 1 : 0
            case "==": left = left == right ? 1 : 0
            case "!=": left = left != right ? 1 : 0
            case "<": left = left < right ? 1 : 0
            case ">": left = left > right ? 1 : 0
            case "<=": left = left <= right ? 1 : 0
            case ">=": left = left >= right ? 1 : 0
            case "+": left = left &+ right
            default: left = left &- right
            }
        }
        return left
    }
}
