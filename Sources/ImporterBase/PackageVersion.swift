import Foundation

/// Which version of a package a project wants.
public enum PackageRequirement: Codable, Equatable {
    case branch(String)
    case revision(String)
    /// Any version from the first up to, but not including, the second.
    case range(from: String, to: String)
    case exact(String)
    /// A version by its exact name on the site it comes from.
    case tag(String)
    case any

    package static func upToNextMajor(_ version: String) -> PackageRequirement { next(version, keeping: 1) }
    package static func upToNextMinor(_ version: String) -> PackageRequirement { next(version, keeping: 2) }

    private static func next(_ version: String, keeping count: Int) -> PackageRequirement {
        guard let v = PackageVersion(version) else { return .any }
        return .range(from: version, to: count == 1 ? "\(v.numbers[0] + 1).0.0" : "\(v.numbers[0]).\(v.numbers[1] + 1).0")
    }

    package func allows(_ version: PackageVersion) -> Bool {
        switch self {
        case .branch, .revision, .tag: return false
        case .exact(let text): return PackageVersion(text) == version
        case .any: return version.suffix.isEmpty
        case .range(let from, let to):
            guard let low = PackageVersion(from), let high = PackageVersion(to) else { return false }
            // Test versions, such as 2.0.0-beta.1, only count when asked for.
            if !version.suffix.isEmpty, low.suffix.isEmpty || version.numbers != low.numbers { return false }
            return version >= low && version < high
        }
    }
}

/// A version such as 1.2.3 or v2.0.0-beta.1.
package struct PackageVersion: Comparable {
    package let numbers: [Int]
    package let suffix: String

    package init?(_ text: String) {
        var text = Substring(text)
        if text.hasPrefix("v") { text = text.dropFirst() }
        text = text.prefix { $0 != "+" }
        let main = text.prefix { $0 != "-" }
        let parts = main.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0.map { (0..<1_000_000_000).contains($0) } ?? false }) else { return nil }
        numbers = parts.compactMap { $0 } + [Int](repeating: 0, count: 3 - parts.count)
        suffix = String(text.dropFirst(main.count + 1))
    }

    package static func < (a: PackageVersion, b: PackageVersion) -> Bool {
        if a.numbers != b.numbers { return a.numbers.lexicographicallyPrecedes(b.numbers) }
        if a.suffix.isEmpty || b.suffix.isEmpty { return !a.suffix.isEmpty && b.suffix.isEmpty }
        return a.suffix.compare(b.suffix, options: .numeric) == .orderedAscending
    }
}
