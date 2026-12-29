import SwiftUI

@main
struct LanguagesAppApp: App {
    var body: some Scene {
        WindowGroup { LanguagesView() }
    }
}

struct LanguagesView: View {
    @State private var count = 1000
    private let checks = [
        ("Assembly adds up numbers", sum(to: 1000) == 500_500 && sum(to: 7) == 28 && sum(to: 0) == 0),
        ("Assembly has text", String(cString: old_text()) == "Made with \"assembly\"; 100%"),
        ("C++20 works", modern_evens(11) == 5),
        ("C17 works", old_standard() == 2017),
        ("Objective-C without automatic counting", Counted.weakReferencesWork() && Counted.livingObjects() == 0),
    ]

    var body: some View {
        List {
            Section("Passed \(checks.filter(\.1).count) of \(checks.count)") {
                ForEach(checks, id: \.0) { name, passed in
                    Label(name, systemImage: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(passed ? .green : .red)
                }
            }
            Section("Try this") {
                Stepper("1 to \(count) is \(sum(to: count))", value: $count, in: 0...100_000, step: 100)
            }
        }
    }
}

private func sum(to last: Int) -> UInt64 {
    let numbers = (0..<last).map { UInt32($0 + 1) }
    return numbers.withUnsafeBufferPointer { fast_sum($0.baseAddress, UInt64($0.count)) }
}
