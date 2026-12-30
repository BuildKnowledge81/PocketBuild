import Foundation
import ProjectImporter

/// A build that was made before.
public struct BuildRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let date: Date
    public let seconds: Double
    public let worked: Bool
    /// Such as "1.2 (0e80163)".
    public let version: String
    /// The name of the IPA. Nothing if the build failed, or if the IPA was removed to save space.
    public fileprivate(set) var ipa: String?
    public fileprivate(set) var size: Int
    /// Pinned builds are only removed by hand.
    public fileprivate(set) var isPinned = false
}

/// Keeps the logs and IPAs of a project's builds. Each build has a folder of its own.
public struct BuildHistory: Sendable {
    public static let ipaLimit = 3, logLimit = 30
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Newest first.
    public var records: [BuildRecord] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("build.json")), let record = try? JSONDecoder().decode(BuildRecord.self, from: data),
                  record.id.uuidString == folder.lastPathComponent else { return nil }
            return record
        }.sorted { $0.date > $1.date }
    }

    /// - Parameters:
    ///   - ipa: the finished app. It's copied, which takes no extra space on an iPhone until the original changes.
    ///   - icon: a picture of the app's icon, for ones that can't be read from the IPA.
    @discardableResult
    public func add(date: Date, seconds: Double, version: String, log: String, ipa: URL?, icon: Data? = nil) throws -> BuildRecord {
        let files = FileManager.default, id = UUID()
        var record = BuildRecord(id: id, date: date, seconds: seconds, worked: ipa != nil, version: version, ipa: nil, size: 0)
        let place = place(of: record)
        try files.createDirectory(at: place, withIntermediateDirectories: true)
        do {
            try Data(log.utf8).write(to: place.appendingPathComponent("log.txt"))
            if let ipa {
                let number = version.prefix { $0 != " " && $0 != "(" && $0 != "/" }
                let name = ipa.deletingPathExtension().lastPathComponent + (number.isEmpty ? "" : " \(number)") + ".ipa"
                try files.copyItem(at: ipa, to: place.appendingPathComponent(name))
                record.ipa = name
                try? icon?.write(to: place.appendingPathComponent(Self.iconFile))
                record.size = ((try files.attributesOfItem(atPath: ipa.path))[.size] as? NSNumber)?.intValue ?? 0
            }
            try save(record)
        } catch {
            try? files.removeItem(at: place)
            throw error
        }
        trim()
        return record
    }

    public func ipa(of record: BuildRecord) -> URL? {
        guard let file = record.ipa.map({ place(of: record).appendingPathComponent($0) }), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    private static let iconFile = "icon.png", appFile = "app.json"

    /// What the IPA says about itself. It's kept, so that a list doesn't have to open every IPA each time.
    public func app(of record: BuildRecord) -> (app: AppSummary, icon: Data?)? {
        let details = place(of: record).appendingPathComponent(Self.appFile), picture = place(of: record).appendingPathComponent(Self.iconFile)
        let icon = try? Data(contentsOf: picture)
        if let data = try? Data(contentsOf: details), let app = try? JSONDecoder().decode(AppSummary.self, from: data) { return (app, icon) }
        guard let ipa = ipa(of: record), let found = try? AppSummary.read(ipa: ipa) else { return nil }
        if icon == nil { try? found.icon?.write(to: picture) }
        try? JSONEncoder().encode(found.app).write(to: details)
        return (found.app, icon ?? found.icon)
    }

    /// Removes only the IPA. The log stays.
    public func deleteIPA(of record: BuildRecord) throws {
        if let file = ipa(of: record) { try FileManager.default.removeItem(at: file) }
        var record = record
        (record.ipa, record.size, record.isPinned) = (nil, 0, false)
        try save(record)
        trim()
    }

    public func logFile(of record: BuildRecord) -> URL { place(of: record).appendingPathComponent("log.txt") }

    public func log(of record: BuildRecord) -> String {
        (try? String(contentsOf: logFile(of: record), encoding: .utf8)) ?? ""
    }

    public func delete(_ record: BuildRecord) throws { try FileManager.default.removeItem(at: place(of: record)) }

    public func pin(_ record: BuildRecord, _ isPinned: Bool) throws {
        var record = record
        record.isPinned = isPinned
        try save(record)
        trim()
    }

    public var size: Int { records.map(\.size).reduce(0, +) }

    private func place(of record: BuildRecord) -> URL { folder.appendingPathComponent(record.id.uuidString) }

    private func save(_ record: BuildRecord) throws { try JSONEncoder().encode(record).write(to: place(of: record).appendingPathComponent("build.json"), options: .atomic) }

    /// Removes the oldest IPAs, which are large, and much later the logs.
    private func trim() {
        let old = records.filter { !$0.isPinned }
        for record in old.dropFirst(Self.logLimit) { try? delete(record) }
        for var record in old.prefix(Self.logLimit).filter({ $0.ipa != nil }).dropFirst(Self.ipaLimit) {
            if let file = ipa(of: record) { try? FileManager.default.removeItem(at: file) }
            (record.ipa, record.size) = (nil, 0)
            try? save(record)
        }
    }
}
