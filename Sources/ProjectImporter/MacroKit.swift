import Foundation

/// A package's own macro, which PocketBuild makes before it compiles the code that uses it.
public struct PackageMacro: Codable, Equatable {
    public var name: String
    /// Everything it's made of, in the order it needs compiling. The macro itself is the last.
    public var modules: [PackageModule]
}

/// What macros are made with: Swift's library for WebAssembly, and the swift-syntax package. iOS only runs code that was signed
/// with the app, but PocketBuild can carry out WebAssembly itself. It's downloaded once, and every project uses the same copy.
/// Engine/MacroKit/build.sh makes it.
public enum MacroKit {
    /// Where to keep it. Without this, only the macros that come with PocketBuild work. It's set once, when the app starts.
    nonisolated(unsafe) public static var folder: URL?

    /// Changes when a new PocketBuild needs a new one.
    static let version = "1"
    static let checksum = "f33ab0f3a7eb1487141dd1bc3ad68631e774550d9046d23ffe8a80e6706de324"

    public static var place: URL? { folder?.appendingPathComponent("Kit \(version)") }
    public static var isInstalled: Bool { place.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("version.txt").path) } ?? false }

    static let download = PackageDownload(location: "https://raw.githubusercontent.com/BuildKnowledge81/PocketBuild/macro-kit/macro-kit-\(version).zip",
                                          checksum: checksum, isMacroKit: true)

    /// The parts of swift-syntax that are in it.
    static let products: Set<String> = [
        "SwiftBasicFormat", "SwiftCompilerPlugin", "SwiftDiagnostics", "SwiftIDEUtils", "SwiftIfConfig", "SwiftLexicalLookup", "SwiftOperators", "SwiftParser",
        "SwiftParserDiagnostics", "SwiftRefactor", "SwiftSyntax", "SwiftSyntaxBuilder", "SwiftSyntaxMacroExpansion", "SwiftSyntaxMacros",
        "SwiftSyntax509", "SwiftSyntax510", "SwiftSyntax600", "SwiftSyntax601", "SwiftSyntax602", "SwiftSyntax603", "SwiftSyntax604",
        "SwiftCompilerPluginMessageHandling",
    ]

    /// Removes the ones that older versions of PocketBuild used.
    static func removeOldKits() {
        guard let folder, let place else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("Kit ") && name != place.lastPathComponent {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
