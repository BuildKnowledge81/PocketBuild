import Foundation
import ProjectImporter

/// Someone's own copy of Apple's iPhone SDK, which stays on their phone. PocketBuild doesn't come with it.
public struct PhoneSDK {
    public let folder: URL
    public let version: String

    /// Nil if the folder isn't a usable SDK.
    public init?(folder: URL) {
        guard let version = Self.version(of: folder),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("usr/lib/swift/Swift.swiftmodule").path) else { return nil }
        self.folder = folder
        self.version = version
    }

    /// The version of Swift that this SDK was made with.
    static func swift(in folder: URL) -> SwiftVersion? {
        let module = folder.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: module.path)) ?? []).sorted() where name.hasPrefix("arm64") && name.hasSuffix(".swiftinterface") {
            guard let file = try? FileHandle(forReadingFrom: module.appendingPathComponent(name)) else { continue }
            defer { try? file.close() }
            if let start = try? file.read(upToCount: 1000), let version = SwiftVersion(interface: String(decoding: start, as: UTF8.self)) { return version }
        }
        return nil
    }

    static func version(of folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("SDKSettings.plist")),
              let settings = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let version = settings["Version"] as? String,
              !version.isEmpty, version.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return version
    }

    /// Where the SDK is inside a zip, such as "iPhoneOS.sdk/", or nil if the zip is something else.
    public static func location(inZip data: Data) throws -> String? {
        var found: [String] = []
        try ZipArchive.extract(data, to: URL(fileURLWithPath: "/"), include: { name in
            if name == "SDKSettings.plist" || name.hasSuffix(".sdk/SDKSettings.plist") { found.append(String(name.dropLast("SDKSettings.plist".count))) }
            return false
        })
        return found.min { $0.count < $1.count }
    }

    /// Unpacks an SDK, replacing any earlier one only once the new one is known to be good.
    public static func install(zip data: Data, location: String, to folder: URL) throws -> PhoneSDK {
        let files = FileManager.default
        let parent = folder.deletingLastPathComponent(), temporary = parent.appendingPathComponent("Unpacking")
        try? files.removeItem(at: temporary)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        // Manuals only take up space.
        try ZipArchive.extract(data, to: temporary, maxTotalSize: 4 << 30, keepingLinks: true, include: { name in
            name.hasPrefix(location) && !name.hasPrefix(location + "usr/share/")
        })
        let unpacked = location.split(separator: "/").reduce(temporary) { $0.appendingPathComponent(String($1)) }
        guard let platform = (try? Data(contentsOf: unpacked.appendingPathComponent("SDKSettings.plist"))).flatMap({
            (try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any]
        }), (platform["CanonicalName"] as? String)?.hasPrefix("iphoneos") ?? true else {
            throw ImportError("That's an SDK for something other than an iPhone. Look for the one named iPhoneOS.sdk.")
        }
        guard PhoneSDK(folder: unpacked) != nil else { throw ImportError("That SDK is missing some parts. Zip the whole iPhoneOS.sdk folder, then try again.") }
        try? files.removeItem(at: folder)
        try files.moveItem(at: unpacked, to: folder)
        guard let sdk = PhoneSDK(folder: folder) else { throw ImportError("The SDK couldn't be saved") }
        return sdk
    }
}
