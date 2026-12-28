import SwiftUI

@main
struct MacroCheckApp: App {
    @State private var score = Score()

    var body: some Scene {
        WindowGroup {
            CheckView(score: score).environment(\.greeting, Greeting(text: "Macros work!"))
        }
    }
}

struct CheckView: View {
    @Bindable var score: Score
    @Environment(\.greeting) private var greeting
    private let checks = runChecks()

    var body: some View {
        List {
            Section("Checks") {
                ForEach(checks, id: \.name) { check in
                    Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.passed ? .green : .red)
                }
                Text(greeting.text)
            }
            Section("Try these") {
                Button("Tapped \(score.points) times") { score.points += 1 }
                TextField("Name", text: $score.name)
                Text("Hi, \(score.name)")
            }
        }
    }
}
