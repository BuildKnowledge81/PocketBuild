import Foundation

/// What an app is for.
public enum Platform: String, Codable, CaseIterable, Sendable {
    case iPhone, appleTV

    /// The one that a project is being read or built for.
    @TaskLocal public static var current = Platform.iPhone

    public var name: String { self == .iPhone ? "iPhone" : "Apple TV" }
    /// What its system is called, for example in code and packages.
    public var system: String { self == .iPhone ? "iOS" : "tvOS" }
    /// What Apple's tools call it.
    public var sdkName: String { self == .iPhone ? "iphoneos" : "appletvos" }
    public var sdkFile: String { self == .iPhone ? "iPhoneOS.sdk" : "AppleTVOS.sdk" }
    /// The setting with the oldest version that an app is for.
    package var deploymentSetting: String { self == .iPhone ? "IPHONEOS_DEPLOYMENT_TARGET" : "TVOS_DEPLOYMENT_TARGET" }
    /// What pods, prebuilt libraries and the linker call it.
    public var shortName: String { system.lowercased() }
    /// The number that programs have for it.
    package var number: Int { self == .iPhone ? 2 : 3 }
    /// What it's called in asset catalogs and in texts that depend on the device.
    package var idiom: String { self == .iPhone ? "iphone" : "tv" }

    public func triple(_ version: String) -> String { "arm64-apple-\(shortName)\(version)" }
}
