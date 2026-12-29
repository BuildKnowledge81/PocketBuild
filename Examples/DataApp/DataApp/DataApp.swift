import SwiftUI

@main
struct DataAppApp: App {
    private let outcome = Checks.run()

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(outcome.results.filter(\.passed).count) of 21") {
                    ForEach(outcome.results, id: \.name) { result in
                        Label(result.name, systemImage: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(result.passed ? .green : .red)
                    }
                }
                if let error = outcome.error { Section("Stopped") { Text(error).textSelection(.enabled) } }
            }
        }
    }
}
