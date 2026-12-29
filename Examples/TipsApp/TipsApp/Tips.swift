import TipKit

/// Appears once a switch is on.
struct SwitchTip: Tip {
    @Parameter static var isOn: Bool = false

    var title: Text { Text("The switch is on") }
    var message: Text? { Text("This tip has a #Rule that looks at a @Parameter.") }
    var rules: [Rule] {
        #Rule(Self.$isOn) { $0 == true }
    }
}

/// Needs two things at once, one of them optional.
struct LevelTip: Tip {
    @Parameter static var level: Int = 1
    @Parameter static var name: String?

    var title: Text { Text("Level 3, with a name") }
    var rules: [Rule] {
        #Rule(Self.$level) { $0 >= 3 && $0 < 10 }
        #Rule(Self.$name) { $0 != nil }
    }
}

/// Counts how often something happened.
struct TapTip: Tip {
    static let tapped = Event(id: "tapped")

    var title: Text { Text("You tapped 3 times") }
    var rules: [Rule] {
        #Rule(Self.tapped) { $0.donations.count >= 3 }
    }
}
