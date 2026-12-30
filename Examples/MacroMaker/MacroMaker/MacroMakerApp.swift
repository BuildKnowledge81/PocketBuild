import SwiftUI

@main
struct MacroMakerApp: App {
    private let checks: [(name: String, passed: Bool)] = [
        ("MemberwiseInit", Checks.memberwiseInit()),
        ("CodableKit", Checks.codableKit()),
        ("Equatable", Checks.equatable()),
        ("Spyable", Checks.spyable()),
    ]

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
            }
        }
    }
}
