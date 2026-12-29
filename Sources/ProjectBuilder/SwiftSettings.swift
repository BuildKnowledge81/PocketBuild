import ProjectImporter

/// Settings of an Xcode project that change what Swift code means.
extension ProjectBuilder {
    /// What "Approachable Concurrency" turns on. The first three are always on in Swift 6.
    private static let approachable = ["DisableOutwardActorInference", "GlobalActorIsolatedTypesUsability", "InferSendableFromCaptures",
                                       "InferIsolatedConformances", "NonisolatedNonsendingByDefault"]
    private static let alwaysInSwift6: Set<String> = Set(approachable.prefix(3)).union([
        "ConciseMagicFile", "ForwardTrailingClosures", "StrictConcurrency", "BareSlashRegexLiterals", "DeprecateApplicationMain",
        "ImportObjcForwardDeclarations", "IsolatedDefaultValues", "GlobalConcurrency", "ImplicitOpenExistentials", "RegionBasedIsolation",
        "DynamicActorIsolation", "NonfrozenEnumExhaustivity",
    ])

    static func swiftSettings(_ settings: [String: String], language: String) -> [String] {
        var features: [String] = settings["SWIFT_APPROACHABLE_CONCURRENCY"] == "YES" ? approachable : []
        let prefix = "SWIFT_UPCOMING_FEATURE_"
        for (key, value) in settings.sorted(by: { $0.key < $1.key }) where key.hasPrefix(prefix) {
            let name: String
            switch key.dropFirst(prefix.count) {
            case "DISABLE_OUTWARD_ACTOR_ISOLATION": name = "DisableOutwardActorInference"
            case "IMPORT_OBJC_FORWARD_DECLS": name = "ImportObjcForwardDeclarations"
            case "GLOBAL_ACTOR_ISOLATED_TYPES_USABILITY": name = "GlobalActorIsolatedTypesUsability"
            case let other: name = other.split(separator: "_").map { $0.prefix(1) + $0.dropFirst().lowercased() }.joined()
            }
            // One feature can also be turned off by itself.
            features.removeAll { $0 == name }
            if value == "YES" { features.append(name) }
        }
        let flags = CompileOptions(swiftFlags: words(settings["OTHER_SWIFT_FLAGS"] ?? ""))
        features += flags.upcomingFeatures.filter { !features.contains($0) }
        var result = features.filter { language != "6" || !alwaysInSwift6.contains($0) }.flatMap { ["-enable-upcoming-feature", $0] }
        result += flags.experimentalFeatures.flatMap { ["-enable-experimental-feature", $0] }
        if settings["SWIFT_DEFAULT_ACTOR_ISOLATION"] == "MainActor" || flags.isOnMainActor { result += ["-default-isolation", "MainActor"] }
        if let name = settings["SWIFT_PACKAGE_NAME"], !name.isEmpty { result += ["-package-name", name] }
        if settings["SWIFT_OBJC_INTEROP_MODE"] == "objcxx" { result.append("-cxx-interoperability-mode=default") }
        return result
    }

    /// The oldest iOS that a package's code is compiled for. As in Xcode, that's up to the package and not the app, because
    /// packages can have things that are only for older versions of iOS. Below iOS 15, Swift needs parts that aren't in iOS.
    static func minimumOS(of module: PackageModule, app: String, made: [String: String]) -> String {
        let own = [module.minimumOS ?? "15.0", "15.0"] + module.dependencies.compactMap { made[$0] }
        let least = own.max { isOlder($0, $1) } ?? app
        return isOlder(least, app) ? least : app
    }

    private static func isOlder(_ a: String, _ b: String) -> Bool { a.compare(b, options: .numeric) == .orderedAscending }
}
