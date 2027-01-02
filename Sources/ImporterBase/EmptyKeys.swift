import Foundation

/// Finds API keys and the like that a project has a place for, but no value. People leave them out on purpose when they share code.
/// Only names are ever shown, because a value could be a real key.
package enum EmptyKeys {
    /// Whether something is called what people call keys, such as `weatherToken` or `SPOTIFY_CLIENT_ID`.
    package static func isKey(_ name: String) -> Bool {
        let plain = name.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !["mock", "test", "sample", "fake", "preview", "example", "placeholder", "dummy", "debug"].contains(where: plain.contains) else { return false }
        return ["token", "apikey", "accesskey", "secret", "secretkey", "clientid", "clientkey", "appkey", "licensekey", "authkey", "sdkkey", "projectkey", "publishablekey", "anonkey"].contains(where: plain.hasSuffix)
    }

    /// Whether this is no value, or a text that someone should replace with their own, such as "YOUR_API_KEY".
    package static func isEmpty(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty || value.hasPrefix("<your") || value.hasPrefix("your_") || value.hasPrefix("your-") || value.hasPrefix("your ") { return true }
        // Anything else with spaces is more likely a text on the screen.
        guard !value.contains(" ") else { return false }
        let plain = value.filter { $0.isLetter || $0.isNumber }
        if ["changeme", "replaceme", "todo", "fixme", "placeholder"].contains(plain) || value.count > 3 && Set(value).count == 1 && "x*.".contains(value.first!) { return true }
        if ["insert", "replace", "enter", "paste", "put", "add", "your"].contains(where: plain.hasPrefix), isKey(plain) || plain.hasSuffix("here") { return true }
        return value.hasPrefix("<") && value.hasSuffix(">") && !value.contains("|") && isKey(plain)
    }

    /// Files such as Secrets.swift, where everything is a key.
    private static func isForKeys(_ file: String) -> Bool {
        let name = (file as NSString).lastPathComponent.split(separator: ".").first?.lowercased().filter(\.isLetter) ?? ""
        return ["secret", "secrets", "apikey", "apikeys", "keys", "credentials", "appsecrets", "appkeys"].contains(name)
    }

    /// The names of constants without a value.
    package static func names(in code: String, file: String) -> [String] {
        let isForKeys = isForKeys(file)
        var found: [String] = []
        func add(_ name: Substring, _ value: Substring) {
            let name = String(name)
            if isKey(name) || isForKeys, isEmpty(String(value)), !found.contains(name) { found.append(name) }
        }
        if file.lowercased().hasSuffix(".swift") {
            guard code.contains("let ") else { return [] }
            for match in code.matches(of: #/(?m)^(?:[^\/"\n]*[ \t{;])?let[ \t]+`?(\w+)`?[ \t]*(?::[ \t]*(?:Swift\.)?String\??[ \t]*)?=[ \t]*"([^"\\\n]*)"[ \t]*(?:$|;|\}|\/\/|\/\*)/#) { add(match.1, match.2) }
        } else {
            for match in code.matches(of: #/(?m)^[^\/"\n]*\bNSString[ \t]*\*[^=\/"\n]*?(\w+)[ \t]*=[ \t]*@"([^"\\\n]*)"[ \t]*;/#) { add(match.1, match.2) }
            for match in code.matches(of: #/(?m)^[ \t]*#[ \t]*define[ \t]+(\w+)[ \t]+@?"([^"\\\n]*)"/#) { add(match.1, match.2) }
        }
        return found
    }

    /// The same for an Info.plist or another settings file.
    /// - Parameter setting: the value of one of Xcode's build settings.
    package static func names(in plist: Any, file: String, setting: (String) -> String) -> [String] {
        let isForKeys = isForKeys(file)
        var found: [String] = []
        func look(at value: Any, _ key: String) {
            if let map = value as? [String: Any] { for (key, value) in map.sorted(by: { $0.key < $1.key }) { look(at: value, key) } }
            if let list = value as? [Any] { for value in list { look(at: value, "") } }
            guard let text = value as? String else { return }
            let settings = text.matches(of: #/\$[({](\w+)/#).map { String($0.1) }
            for name in settings where isKey(name) && isEmpty(setting(name)) && !found.contains(name) { found.append(name) }
            if settings.isEmpty, isKey(key) || isForKeys && !key.isEmpty, isEmpty(text), !found.contains(key) { found.append(key) }
        }
        look(at: plist, "")
        return found
    }
}
