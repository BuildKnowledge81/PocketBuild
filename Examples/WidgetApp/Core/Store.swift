import ActivityKit
import Foundation

/// What the app, its widgets and its share extension all use. They're separate programs, so it's kept in a shared folder.
public enum Store {
    public static let group = "group.com.pocketbuild.widgetapp"
    private static var settings: UserDefaults? { UserDefaults(suiteName: group) }

    public static var count: Int {
        get { settings?.integer(forKey: "count") ?? 0 }
        set { settings?.set(newValue, forKey: "count") }
    }

    /// Text that came in through the share sheet.
    public static var note: String? {
        get { settings?.string(forKey: "note") }
        set { settings?.set(newValue, forKey: "note") }
    }

    /// Remembers that a program ran, so the app can show it.
    public static func ran(_ name: String) { settings?.set(Date.now, forKey: "ran " + name) }
    public static func lastRun(of name: String) -> Date? { settings?.object(forKey: "ran " + name) as? Date }

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("greeting.txt")
    }

    public static func write(greeting: String) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        try Data(greeting.utf8).write(to: file)
    }

    public static var greeting: String? { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
}

/// Describes the Live Activity to both the app, which starts it, and the widget, which draws it.
public struct TimerActivity: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var end: Date
        public init(end: Date) { self.end = end }
    }
    public var title: String
    public init(title: String) { self.title = title }
}
