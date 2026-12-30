import AVFoundation
import Foundation
import Observation
import Shared
import SwiftUI
import UIKit

@Observable final class Score {
    var points = 0
}

struct Movie: Codable, Equatable {
    var title: String
    var minutes: Int
}

/// Things that go wrong when an app is built for the wrong device, or when something is missing from it.
enum Checks {
    @MainActor static let all: [(name: String, passed: Bool)] = [
        ("Runs as an Apple TV app", UIDevice.current.userInterfaceIdiom == .tv),
        ("Package settings for Apple TV", isForTV),
        ("Checking the tvOS version", { if #available(tvOS 17, *) { true } else { false } }()),
        ("Images", UIImage(named: "Poster") != nil),
        ("Colors", isColor("Brand", [1, 0.5, 0])),
        ("The app's own color for buttons", isColor(nil, [0.6, 0.2, 0.8])),
        ("Text in another language", spanish() == "Hola"),
        ("Saving and reading", saving()),
        ("Observation", observation()),
        ("Video", AVPlayerItem.instancesRespond(to: #selector(getter: AVPlayerItem.status))),
        ("Info.plist", Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int] == [3]),
    ]

    /// - Parameter name: nil for the one that tvOS finds by itself.
    private static func isColor(_ name: String?, _ expected: [CGFloat]) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(name.map { Color($0) } ?? .accentColor).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return zip([red, green, blue], expected).allSatisfy { abs($0 - $1) < 0.02 }
    }

    private static func spanish() -> String? {
        Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:))?.localizedString(forKey: "Hello", value: nil, table: nil)
    }

    private static func saving() -> Bool {
        let movie = Movie(title: "Test", minutes: 90)
        UserDefaults.standard.set(try? JSONEncoder().encode(movie), forKey: "movie")
        return UserDefaults.standard.data(forKey: "movie").flatMap { try? JSONDecoder().decode(Movie.self, from: $0) } == movie
    }

    private static func observation() -> Bool {
        final class Flag: @unchecked Sendable { var isSet = false }
        let score = Score(), changed = Flag()
        withObservationTracking { _ = score.points } onChange: { changed.isSet = true }
        score.points += 1
        return changed.isSet
    }
}
