import Foundation

@objc public final class Calculator: NSObject {
    @objc public static func answer() -> Int { 42 }
}

public enum Core {
    /// Swift using the Objective-C half of the same framework.
    public static func greeting() -> String { Greeter().greet("Core") }

    public static func note() -> String? {
        Bundle(for: Calculator.self).url(forResource: "note", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
