import Core
import Look
import SwiftUI

@main
struct FrameworkAppApp: App {
    private let checks: [(name: String, passed: Bool)] = [
        ("Swift in a framework", Calculator.answer() == 42),
        ("Objective-C in a framework", Greeter().greet("App") == "Hi, App"),
        ("Swift using its Objective-C", Core.greeting() == "Hi, Core"),
        ("Objective-C using its Swift", Greeter().answer() == 42),
        ("A framework using another", CheckRow.usesCore),
        ("File in a framework", Core.note()?.hasPrefix("Hello from a framework") == true),
    ]

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { CheckRow($0.name, passed: $0.passed) }
                }
            }
        }
    }
}
