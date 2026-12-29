import TipKit

/// Only counts what happened in the last week.
struct RecentTip: Tip {
    static let opened = Event(id: "opened")

    var title: Text { Text("Opened this week") }
    var rules: [Rule] {
        #Rule(Self.opened) { $0.donations.donatedWithin(.week).count >= 1 }
    }
}
