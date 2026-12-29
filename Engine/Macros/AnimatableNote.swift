// @Animatable leaves a note in the code it writes, for another macro of the same library to read back.
// The original writes it as JSON, with a part of the syntax library that isn't available here, so this is a simpler form.
enum JSON {
    /// Every text as hexadecimal numbers, with dots between them, so that nothing in it can end the quotes around it.
    static func encode(_ note: AnimatableContext) throws -> [UInt8] {
        let texts = [note.animatableDataName, note.fileName] + note.varDecls.flatMap { [$0["name"] ?? "", $0["line"] ?? ""] }
        return Array(texts.map { $0.utf8.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }.joined(separator: ".").utf8)
    }

    static func decode(_ type: AnimatableContext.Type, from note: UnsafeBufferPointer<UInt8>) throws -> AnimatableContext {
        let texts = note.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false).map { text -> String in
            let digits = Array(text)
            return String(decoding: stride(from: 0, to: digits.count - 1, by: 2).compactMap {
                UInt8(String(decoding: digits[$0...$0 + 1], as: UTF8.self), radix: 16)
            }, as: UTF8.self)
        }
        guard texts.count >= 2, texts.count % 2 == 0 else { throw MacroProblem(description: "'@Animatable' left a note that can't be read") }
        return AnimatableContext(animatableDataName: texts[0], fileName: texts[1], varDecls: stride(from: 2, to: texts.count, by: 2).map {
            ["name": texts[$0], "line": texts[$0 + 1]]
        })
    }
}
