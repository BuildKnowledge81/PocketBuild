import Foundation
import ImporterBase

/// Converts `.xcstrings` translations into the `.strings` and `.stringsdict` files that iPhones read.
public enum StringCatalog {
    private struct Catalog: Decodable { let sourceLanguage: String; let strings: [String: Entry] }
    private struct Entry: Decodable { let shouldTranslate: Bool?; let localizations: [String: Localization]? }
    private struct Unit: Decodable { let state: String?; let value: String }
    private struct Localization: Decodable {
        let stringUnit: Unit?, variations: Variations?, substitutions: [String: Substitution]?
    }
    private struct Substitution: Decodable { let argNum: Int?, formatSpecifier: String?, variations: Variations? }
    private struct Variations: Decodable { let plural: [String: Localization]?, device: [String: Localization]? }

    /// - Parameter table: the catalog's file name without its extension, such as "Localizable".
    public static func convert(_ data: Data, table: String) throws -> [(path: String, data: Data)] {
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else {
            throw ImportError("\(table).xcstrings can't be read")
        }
        // The source language is always listed, or iOS might pick another language for people who use it.
        var plain: [String: [String: String]] = [catalog.sourceLanguage: [:]]
        var plurals: [String: [String: Any]] = [:]
        for (key, entry) in catalog.strings {
            for (language, localization) in entry.localizations ?? [:] {
                if plain[language] == nil { plain[language] = [:] }
                let text = forPhone(localization)
                if let forms = text.variations?.plural {
                    plurals[language, default: [:]][key] = ["NSStringLocalizedFormatKey": "%#@value@",
                                                           "value": rule(forms, specifier: nil, key: key)] as [String: Any]
                } else if let unit = text.stringUnit, unit.state != "new" {
                    guard let substitutions = text.substitutions, !substitutions.isEmpty else {
                        plain[language, default: [:]][key] = unit.value
                        continue
                    }
                    var format = unit.value, dict: [String: Any] = [:]
                    for (name, substitution) in substitutions {
                        if let number = substitution.argNum {
                            format = format.replacingOccurrences(of: "%#@\(name)@", with: "%\(number)$#@\(name)@")
                        }
                        dict[name] = rule(substitution.variations?.plural ?? [:], specifier: substitution.formatSpecifier, key: key)
                    }
                    dict["NSStringLocalizedFormatKey"] = format
                    plurals[language, default: [:]][key] = dict
                }
            }
        }
        var files: [(path: String, data: Data)] = []
        for (language, strings) in plain.sorted(by: { $0.key < $1.key }) {
            files.append(("\(language).lproj/\(table).strings", try encode(strings)))
            if let dict = plurals[language] { files.append(("\(language).lproj/\(table).stringsdict", try encode(dict))) }
        }
        return files
    }

    private static func encode(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    /// Text can differ by device. This picks what's for the app's device.
    private static func forPhone(_ text: Localization) -> Localization {
        guard let devices = text.variations?.device, let choice = devices[Platform.current == .iPhone ? "iphone" : "appletv"] ?? devices["other"] else { return text }
        return choice
    }

    private static func rule(_ forms: [String: Localization], specifier: String?, key: String) -> [String: Any] {
        let texts = forms.compactMapValues { forPhone($0).stringUnit?.value }
        let type = specifier ?? firstNumberSpecifier(in: texts["other"] ?? "") ?? firstNumberSpecifier(in: key) ?? "lld"
        var rule: [String: Any] = texts.mapValues { $0.replacingOccurrences(of: "%arg", with: "%\(type)") }
        rule["NSStringFormatSpecTypeKey"] = "NSStringPluralRuleType"
        rule["NSStringFormatValueTypeKey"] = type
        return rule
    }

    /// Finds the `lld` in text such as "%lld items" or "%1$lld items".
    static func firstNumberSpecifier(in text: String) -> String? {
        var rest = Substring(text)
        while let percent = rest.firstIndex(of: "%") {
            rest = rest[rest.index(after: percent)...]
            if rest.first == "%" { rest = rest.dropFirst(); continue }
            var tail = rest
            let digits = tail.prefix { $0.isNumber }
            if !digits.isEmpty, tail.dropFirst(digits.count).first == "$" { tail = tail.dropFirst(digits.count + 1) }
            let length = tail.prefix { "lhqzt".contains($0) }
            if let kind = tail.dropFirst(length.count).first, "diuxXo".contains(kind) { return length + String(kind) }
        }
        return nil
    }
}
