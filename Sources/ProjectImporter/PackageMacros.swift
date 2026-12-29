import Foundation

/// Macros of well-known packages that come with PocketBuild. Macros run while an app is being compiled, and iOS only runs
/// code that was signed together with the app it's in, so a package's own macros can't be compiled and used on the phone.
/// Engine/Macros/build.sh makes them.
struct PackageMacros {
    /// The package they were made from, and its version.
    let package: String, version: String
    /// Changes when the code of the macros does.
    let code: UInt32

    static let ready: [String: PackageMacros] = [
        "CasePathsMacros": .init(package: "swift-case-paths", version: "1.11.1", code: 0x293e_7256),
        "ComposableArchitectureMacros": .init(package: "swift-composable-architecture", version: "1.27.1", code: 0x0072_f606),
        "DebugSnapshotsMacros": .init(package: "swift-debug-snapshots", version: "0.5.4", code: 0x9615_e55d),
        "DependenciesMacrosPlugin": .init(package: "swift-dependencies", version: "1.17.2", code: 0x171b_839c),
        "PerceptionMacros": .init(package: "swift-perception", version: "2.0.12", code: 0x03f7_6e85),
        "StructuredQueriesMacros": .init(package: "swift-structured-queries", version: "0.39.2", code: 0x1df7_3640),
        "StructuredQueriesSQLiteMacros": .init(package: "swift-structured-queries", version: "0.39.2", code: 0x3a6f_66f0),
        "SwiftNavigationMacros": .init(package: "swift-navigation", version: "2.11.2", code: 0xba35_bb56),
    ]

    static func version(for package: String) -> PackageVersion? { ready.values.first { $0.package == package }.flatMap { PackageVersion($0.version) } }

    /// Whether a package is from before 1.0 and too different from the version that the macros are for. Before 1.0, anything may change.
    static func isTooOld(_ package: String, _ version: String) -> Bool {
        guard let own = Self.version(for: package), let version = PackageVersion(version) else { return false }
        return own.numbers[0] == 0 && version.numbers[0] == 0 && version < own && version.numbers[1] != own.numbers[1]
    }

    /// Whether these are exactly the macros that this code would make.
    func match(_ files: [URL]) -> Bool {
        let all = files.sorted { $0.path < $1.path }.reduce(into: Data()) { $0 += (try? Data(contentsOf: $1)) ?? Data() }
        return ZipArchive.crc32(all) == code
    }
}
