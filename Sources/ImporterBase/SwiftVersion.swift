import Foundation

/// Which version of Swift an SDK was made with.
public struct SwiftVersion: Equatable {
    let major: Int, minor: Int

    public init(major: Int, minor: Int) { (self.major, self.minor) = (major, minor) }

    /// - Parameter interface: the start of the description of Swift's own library.
    public init?(interface: String) {
        guard let match = interface.firstMatch(of: #/swift-compiler-version:.*?Swift version (\d+)\.(\d+)/#),
              let major = Int(match.1), let minor = Int(match.2) else { return nil }
        self.init(major: major, minor: minor)
    }

    /// Code asks for the compiler's version to find out what the SDK has, because Xcode always comes with both.
    /// PocketBuild's compiler can be newer than the SDK, so code that wants something newer than the SDK is told no.
    /// Every line keeps its length, so messages from the compiler still point to the right place.
    package func limiting(_ source: String) -> String {
        guard source.contains("compiler(") || source.contains("swift(") else { return source }
        return source.replacing(#/\b((?:compiler|swift)\s*\(\s*(?:>=|<)\s*)(\d+)((?:\.\d+)*)/#) { match in
            let version = (Int(match.2) ?? 0, match.3.split(separator: ".").first.flatMap { Int($0) } ?? 0)
            guard version > (major, minor) else { return String(match.0) }
            return match.1 + String((match.2 + match.3).map { $0 == "." ? "." : "9" })
        }
    }
}
