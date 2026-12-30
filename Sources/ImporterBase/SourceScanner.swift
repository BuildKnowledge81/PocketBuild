import Foundation

/// Finds the frameworks and macros that a Swift file uses, ignoring comments and text in quotes.
package enum SourceScanner {
    /// Macros that need a compiler plugin. Matched by name, so a project's own type with the same name can be a false alarm.
    static let macros: Set<String> = [
        "#Preview", "#Predicate", "#Expression", "#Playground", "#bundle",
        "@Observable", "@Model", "@Query", "@Entry", "@Animatable", "@Previewable",
        "@Attribute", "@Relationship", "@Generable", "@Guide", "@ModelActor", "#Rule",
    ]

    /// Macros that PocketBuild doesn't have a library for. `Engine/Macros/build.sh` makes the others.
    package static let missingMacros: Set<String> = ["#Playground"]

    package static func scan(_ source: String) -> (imports: Set<String>, macros: Set<String>, permissions: Set<Int>) {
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
        return (imports, found, permissions(in: code))
    }

    /// What iOS only lets an app use when its settings explain why, and how code uses it.
    /// Any one of the keys will do. Most of these close the app if there's none, and the others never work.
    package struct Permission: Equatable {
        package let name: String, keys: [String], use: String
        /// - Parameters:
        ///   - types: ones that need it as soon as they're made.
        ///   - words: functions and properties that need it.
        init(_ name: String, _ keys: String..., types: String = "", words: String = "") {
            (self.name, self.keys) = (name, keys)
            let made = types.isEmpty ? nil : #"\b(?:\#(types))(?:\s*\(|\s+(?:alloc|new)\b)"#
            use = [made, words.isEmpty ? nil : words].compactMap { $0 }.joined(separator: "|")
        }
    }
    package static let permissions = [
        Permission("the microphone", "NSMicrophoneUsageDescription", types: "AVAudioRecorder", words: #"\.inputNode\b|\brequestRecordPermission\b|\.requestAccess\s*\(\s*for:\s*\.audio\b"#),
        Permission("the camera", "NSCameraUsageDescription", types: "DataScannerViewController|VNDocumentCameraViewController|ARWorldTrackingConfiguration|ARFaceTrackingConfiguration",
                   words: #"\.requestAccess\s*\(\s*for:\s*\.video\b|\bsourceType\s*=\s*(?:\.camera\b|UIImagePickerControllerSourceTypeCamera\b)"#),
        Permission("speech recognition", "NSSpeechRecognitionUsageDescription", words: #"\bSFSpeechRecognizer[.\s]+requestAuthorization\b"#),
        Permission("contacts", "NSContactsUsageDescription", types: "CNContactStore"),
        Permission("the photo library", "NSPhotoLibraryUsageDescription", words: #"\bPHPhotoLibrary[.\s]+requestAuthorization\b(?!\s*\(\s*for:\s*\.addOnly)"#),
        Permission("saving photos", "NSPhotoLibraryAddUsageDescription", "NSPhotoLibraryUsageDescription", words: #"\bUIImageWriteToSavedPhotosAlbum\b|\bUISaveVideoAtPathToSavedPhotosAlbum\b|\brequestAuthorization\s*\(\s*for:\s*\.addOnly\b"#),
        Permission("Bluetooth", "NSBluetoothAlwaysUsageDescription", types: "CBCentralManager|CBPeripheralManager"),
        Permission("the location", "NSLocationWhenInUseUsageDescription", words: #"\brequestWhenInUseAuthorization\b"#),
        Permission("the location at any time", "NSLocationAlwaysAndWhenInUseUsageDescription", words: #"\brequestAlwaysAuthorization\b"#),
        Permission("the calendar", "NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription", words: #"\brequestFullAccessToEvents|\brequestAccess\s*\(\s*to:\s*\.event\b"#),
        Permission("adding to the calendar", "NSCalendarsWriteOnlyAccessUsageDescription", "NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription", words: #"\brequestWriteOnlyAccessToEvents"#),
        Permission("reminders", "NSRemindersFullAccessUsageDescription", "NSRemindersUsageDescription", words: #"\brequestFullAccessToReminders|\brequestAccess\s*\(\s*to:\s*\.reminder\b"#),
        Permission("motion and fitness", "NSMotionUsageDescription", types: "CMPedometer|CMMotionActivityManager|CMHeadphoneMotionManager|CMAltimeter"),
        Permission("health data", "NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription", words: #"\brequestAuthorization(?:\s*\(\s*toShare|ToShareTypes)\b"#),
        Permission("home devices", "NSHomeKitUsageDescription", types: "HMHomeManager"),
        Permission("the music library", "NSAppleMusicUsageDescription", words: #"\bMPMediaLibrary[.\s]+requestAuthorization\b|\bMusicAuthorization\.request\b"#),
        Permission("Face ID", "NSFaceIDUsageDescription", words: #"\.evaluatePolicy\b|\sevaluatePolicy:"#),
        Permission("tracking", "NSUserTrackingUsageDescription", words: #"\brequestTrackingAuthorization"#),
        Permission("NFC", "NFCReaderUsageDescription", types: "NFCNDEFReaderSession|NFCTagReaderSession"),
        Permission("Siri", "NSSiriUsageDescription", words: #"\brequestSiriAuthorization\b"#),
        Permission("the Focus status", "NSFocusStatusUsageDescription", words: #"\bINFocusStatusCenter\.default\.requestAuthorization\b"#),
        Permission("nearby devices", "NSNearbyInteractionUsageDescription", types: "NISession"),
        Permission("alarms", "NSAlarmKitUsageDescription", words: #"\bAlarmManager\.shared\.requestAuthorization\b"#),
        Permission("finding devices on the network", "NSBonjourServices", types: "NWBrowser|MCNearbyServiceBrowser|MCNearbyServiceAdvertiser|MCAdvertiserAssistant"),
        // Not something to explain, but iOS closes the app just the same.
        Permission("the location in the background", "UIBackgroundModes", words: #"\ballowsBackgroundLocationUpdates\s*=\s*(?:true|YES)\b"#),
        Permission("tasks in the background", "BGTaskSchedulerPermittedIdentifiers", words: #"\bBGTaskScheduler\.shared\.register\b|\bregisterForTaskWithIdentifier\b|\.backgroundTask\s*\(\s*\.appRefresh\b"#),
    ]
    private static let permissionPatterns = permissions.map { try? NSRegularExpression(pattern: $0.use) }

    /// Which of the permissions code asks for, by their place in the list.
    package static func usedPermissions(_ source: String) -> Set<Int> { permissions(in: strip(source)) }

    private static func permissions(in code: String) -> Set<Int> {
        let all = NSRange(code.startIndex..., in: code)
        return Set(permissionPatterns.indices.filter { permissionPatterns[$0]?.firstMatch(in: code, range: all) != nil })
    }

    /// Removes `#Preview { ... }`, which only Xcode uses and which needs a macro. Line numbers stay the same.
    package static func removingPreviews(_ source: String) -> String {
        var bytes = Array(source.utf8)
        let code = Array(strip(source).utf8), word = Array("#Preview".utf8)
        let newline = UInt8(ascii: "\n"), space = UInt8(ascii: " ")
        func isBlank(_ c: UInt8) -> Bool { c == space || c == newline || c == 9 || c == 13 }
        func isWord(_ c: UInt8) -> Bool { c == 95 || (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) }
        /// Returns the index just after the bracket that closes the one at `start`.
        func close(_ start: Int, _ open: UInt8, _ end: UInt8) -> Int? {
            var level = 0
            for i in start..<code.count {
                if code[i] == open { level += 1 }
                if code[i] == end { level -= 1; if level == 0 { return i + 1 } }
            }
            return nil
        }
        var i = 0
        while i + word.count < code.count {
            guard code[i] == word[0], Array(code[i..<(i + word.count)]) == word, !isWord(code[i + word.count]) else { i += 1; continue }
            var end = i + word.count
            func skipBlanks() { while end < code.count, isBlank(code[end]) { end += 1 } }
            skipBlanks()
            if end < code.count, code[end] == UInt8(ascii: "(") {
                guard let after = close(end, UInt8(ascii: "("), UInt8(ascii: ")")) else { break }
                end = after
                skipBlanks()
            }
            guard end < code.count, code[end] == UInt8(ascii: "{"), var after = close(end, UInt8(ascii: "{"), UInt8(ascii: "}")) else { i += 1; continue }
            // A widget's preview goes on with "timeline: { ... }".
            while true {
                end = after
                skipBlanks()
                let label = end
                while end < code.count, isWord(code[end]) { end += 1 }
                guard end > label, end < code.count, code[end] == UInt8(ascii: ":") else { break }
                end += 1
                skipBlanks()
                guard end < code.count, code[end] == UInt8(ascii: "{"), let next = close(end, UInt8(ascii: "{"), UInt8(ascii: "}")) else { break }
                after = next
            }
            // An @available line just before it would otherwise apply to whatever comes next.
            var start = i
            while let line = attributeLine(before: start, in: code) { start = line }
            for j in start..<after where bytes[j] != newline { bytes[j] = space }
            i = after
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Blanks out the older kind of previews. Apps are built for release, where the examples that these show often don't exist.
    /// Ones that other code may use stay.
    package static func removingPreviewProviders(_ source: String) -> String {
        var bytes = Array(source.utf8)
        let code = Array(strip(source).utf8), text = String(decoding: code, as: UTF8.self)
        guard text.utf8.count == bytes.count else { return source }
        let newline = UInt8(ascii: "\n"), space = UInt8(ascii: " ")
        for match in text.matches(of: #/(?m)^[ \t]*(?:(?:public|internal|private|fileprivate)[ \t]+)?struct\s+(\w+)\s*:\s*(?:SwiftUI\.)?PreviewProvider\s*\{/#) {
            var start = text.utf8.distance(from: text.startIndex, to: match.range.lowerBound)
            var end = text.utf8.distance(from: text.startIndex, to: match.range.upperBound), level = 1
            while end < code.count, level > 0 {
                if code[end] == UInt8(ascii: "{") { level += 1 } else if code[end] == UInt8(ascii: "}") { level -= 1 }
                end += 1
            }
            let body = String(decoding: code[start..<end], as: UTF8.self)
            guard level == 0, body.matches(of: #/\bstatic\b/#).count == 1,
                  text.matches(of: #/\w+/#).filter({ $0.output == match.output.1 }).count == 1 else { continue }
            while let line = attributeLine(before: start, in: code) { start = line }
            for i in start..<end where bytes[i] != newline { bytes[i] = space }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Where the line before `position` starts, if there's nothing on it but an attribute such as `@available`.
    private static func attributeLine(before position: Int, in code: [UInt8]) -> Int? {
        let blanks: Set<UInt8> = [32, 9, 13, 10]
        var end = position
        while end > 0, blanks.contains(code[end - 1]) { end -= 1 }
        var start = end
        while start > 0, code[start - 1] != UInt8(ascii: "\n") { start -= 1 }
        let line = String(decoding: code[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("@available(") && line.hasSuffix(")") || line.wholeMatch(of: #/@\w+/#) != nil ? start : nil
    }

    /// Blanks out comments and string literals, keeping everything else at the same position.
    /// Code inside `\( )` is dropped too, which is fine for this purpose.
    package static func strip(_ source: String) -> String {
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

        func blank(_ range: Range<Int>) { for j in range { out.append(s[j] == newline ? newline : 32) } }

        var i = 0
        while i < s.count {
            let start = i
            if s[i] == slash, at(i + 1) == slash {
                while i < s.count, s[i] != newline { i += 1 }
                blank(start..<i)
            } else if s[i] == slash, at(i + 1) == star {
                var level = 1
                i += 2
                while i < s.count, level > 0 {
                    if s[i] == slash, at(i + 1) == star { level += 1; i += 2 }
                    else if s[i] == star, at(i + 1) == slash { level -= 1; i += 2 }
                    else { i += 1 }
                }
                i = min(i, s.count)
                blank(start..<i)
            } else if s[i] == quote {
                i = min(endOfString(i, hashes: 0), s.count)
                blank(start..<i)
            } else if s[i] == hash {
                var n = 0
                while at(i + n) == hash { n += 1 }
                if at(i + n) == quote { i = min(endOfString(i + n, hashes: n), s.count); blank(start..<i) }
                else { out += s[i..<(i + n)]; i += n }
            } else { out.append(s[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
