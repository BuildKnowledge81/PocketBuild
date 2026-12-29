// What the macros of some packages use from Foundation. Macro libraries go without it, so they stay small and start quickly.

struct TextCharacters {
    let contains: (Character) -> Bool
    static let whitespacesAndNewlines = TextCharacters { $0.isWhitespace }
    static let whitespaces = TextCharacters { $0.isWhitespace && !$0.isNewline }
}

extension StringProtocol {
    func trimmingCharacters(in characters: TextCharacters) -> String {
        var text = self[...]
        while let first = text.first, characters.contains(first) { text = text.dropFirst() }
        while let last = text.last, characters.contains(last) { text = text.dropLast() }
        return String(text)
    }

    func appending(_ other: String) -> String { String(self) + other }

    var capitalized: String {
        var result = "", inWord = false
        for character in self {
            result += inWord ? character.lowercased() : character.uppercased()
            inWord = character.isLetter || character.isNumber || character == "'"
        }
        return result
    }
}
