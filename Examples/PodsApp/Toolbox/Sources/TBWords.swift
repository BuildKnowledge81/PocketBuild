import Foundation

@objc(TBWords) public class TBWords: NSObject {
    @objc public func hello() -> String { "Hello from Swift" }

    public static func answer() -> Int { TBNumbers().answer() }

    /// Text from the pod's own bundle.
    public static func note() -> String? {
        let place = Bundle(for: TBWords.self).url(forResource: "Toolbox", withExtension: "bundle")
        return place.flatMap(Bundle.init)?.url(forResource: "note", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
