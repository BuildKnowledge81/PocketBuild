import SwiftUI

@main
struct ModelAppApp: App {
    var body: some Scene {
        WindowGroup { ModelsView() }
    }
}

struct ModelsView: View {
    @State private var checks: [Check] = []
    @State private var rooms = 3
    @State private var color = Color.orange

    var body: some View {
        List {
            Section("Passed \(checks.filter(\.passed).count) of \(Checks.count)") {
                ForEach(checks) { check in
                    Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.passed ? .green : .red)
                    if let problem = check.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                }
                if checks.isEmpty { ProgressView() }
            }
            Section("Try these") {
                Stepper("\(rooms) rooms: \(price)", value: $rooms, in: 1...20)
                ColorPicker("This is mostly \(Checks.mainColor(of: UIColor(color)) ?? "?")", selection: $color, supportsOpacity: false)
            }
        }
        .task { checks = await Checks.run() }
    }

    /// Every room costs 100, and every square meter 2.
    private var price: String { Checks.price(rooms: rooms, size: 80).map { "\(Int($0.rounded()))" } ?? "?" }
}
