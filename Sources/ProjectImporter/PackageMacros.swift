import Foundation

/// Macros of well-known packages that come with PocketBuild. Macros run while an app is being compiled, and iOS only runs
/// code that was signed together with the app it's in, so a package's own macros can't be compiled and used on the phone.
/// Engine/Macros/build.sh makes them.
struct PackageMacros {
    /// The version of the package they were made from.
    let version: String
    /// Changes when the code of the macros does.
    let code: UInt32

    static let ready: [String: PackageMacros] = [
        "CasePathsMacros": .init(version: "1.11.1", code: 0x293e_7256),
        "ComposableArchitectureMacros": .init(version: "1.27.1", code: 0x0072_f606),
        "DebugSnapshotsMacros": .init(version: "0.5.4", code: 0x9615_e55d),
        "DependenciesMacrosPlugin": .init(version: "1.17.2", code: 0x171b_839c),
        "PerceptionMacros": .init(version: "2.0.12", code: 0x03f7_6e85),
        "StructuredQueriesMacros": .init(version: "0.39.2", code: 0x1df7_3640),
        "StructuredQueriesSQLiteMacros": .init(version: "0.39.2", code: 0x3a6f_66f0),
        "SwiftNavigationMacros": .init(version: "2.11.2", code: 0xba35_bb56),
    ]

    /// Whether these are exactly the macros that this code would make.
    func match(_ files: [URL]) -> Bool {
        let all = files.sorted { $0.path < $1.path }.reduce(into: Data()) { $0 += (try? Data(contentsOf: $1)) ?? Data() }
        return ZipArchive.crc32(all) == code
    }
}
