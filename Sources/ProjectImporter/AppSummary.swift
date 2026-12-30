import Foundation

/// What a list shows about a finished app.
public struct AppSummary: Codable, Equatable, Sendable {
    public var name: String
    public var version: String
    public var bundleID: String
    public var platform: Platform
    public var minimumOS: String

    public init(name: String, version: String, bundleID: String, platform: Platform, minimumOS: String) {
        (self.name, self.version, self.bundleID, self.platform, self.minimumOS) = (name, version, bundleID, platform, minimumOS)
    }

    static let iconFile = "AppIcon60x60@3x.png"

    /// Reads an IPA that PocketBuild made.
    /// - Returns: the icon too, except for Apple TV apps, where it's inside a compiled catalog.
    public static func read(ipa: URL) throws -> (app: AppSummary, icon: Data?) {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: place) }
        func isWanted(_ path: String) -> Bool {
            let parts = path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && ["Info.plist", iconFile].contains(String(parts[2]))
        }
        try ZipArchive.extract(Data(contentsOf: ipa, options: .mappedIfSafe), to: place, include: isWanted)
        let payload = place.appendingPathComponent("Payload")
        guard let app = try FileManager.default.contentsOfDirectory(atPath: payload.path).first.map({ payload.appendingPathComponent($0) }),
              let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any] else {
            throw ImportError("There's no app in the IPA")
        }
        func text(_ keys: String...) -> String { keys.lazy.compactMap { info[$0] as? String }.first { !$0.isEmpty } ?? "" }
        return (AppSummary(name: text("CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"), version: text("CFBundleShortVersionString", "CFBundleVersion"),
                           bundleID: text("CFBundleIdentifier"), platform: text("DTPlatformName") == Platform.appleTV.sdkName ? .appleTV : .iPhone, minimumOS: text("MinimumOSVersion")),
                try? Data(contentsOf: app.appendingPathComponent(iconFile)))
    }
}

extension BuildPlan {
    /// A small picture of the app's icon, if it has one that can be shown.
    public func icon(importedFolder: URL) -> Data? {
        guard let name = settings["ASSETCATALOG_COMPILER_APPICON_NAME"], !name.isEmpty else { return nil }
        let pictures = IPAPackager.pictures
        let catalogs = resources.filter { $0.hasSuffix(".xcassets") }.map(importedFolder.file)
        if platform == .appleTV { return AssetCatalog.layeredIcon(name, in: catalogs, with: pictures)?.resized(to: 400, 240).data }
        // Xcode uses the one made with Icon Composer if there are both.
        if let file = resources.first(where: { ($0 as NSString).lastPathComponent == name + ".icon" }), let drawing = try? IconDrawing(importedFolder.file(file)) {
            if let drawn = pictures.icon(drawing, 180) { return drawn }
        }
        return AssetCatalog.icon(name, in: catalogs)?.resized(to: 180, 180).data
    }
}
