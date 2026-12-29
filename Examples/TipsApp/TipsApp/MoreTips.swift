import TipKit

/// Starts over every time the app opens.
struct ForgetfulTip: Tip {
    @Parameter(.transient) static var visits: Int = 0

    var title: Text { Text("This tip forgets") }
    var rules: [Rule] {
        #Rule(Self.$visits) { $0 > 0 }
    }
}
