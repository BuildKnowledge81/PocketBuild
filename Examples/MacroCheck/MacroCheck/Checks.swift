import Observation
import SwiftUI

struct Greeting { var text = "Hello" }

extension EnvironmentValues {
    @Entry var greeting = Greeting()
    @Entry var isCompact = false
    @Entry var nickname: String?
}

@Observable final class Score {
    var points = 0
    var name = "Player"
    @ObservationIgnored var hidden = 0
}

/// Each line is a check and whether it passed.
func runChecks() -> [(name: String, passed: Bool)] {
    var values = EnvironmentValues()
    let starts = values.greeting.text == "Hello" && !values.isCompact && values.nickname == nil
    values.isCompact = true
    values.nickname = "BK"

    final class Flag: @unchecked Sendable { var changes = 0 }
    let score = Score(), flag = Flag()
    withObservationTracking { _ = score.points } onChange: { flag.changes += 1 }
    score.hidden = 1
    let ignored = flag.changes == 0
    score.points = 1
    return [
        ("@Entry starting values", starts),
        ("@Entry changes", values.isCompact && values.nickname == "BK"),
        ("@ObservationIgnored", ignored),
        ("@Observable", flag.changes == 1),
    ]
}
