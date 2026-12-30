import SwiftUI
import UIKit

@main
struct ImageApp: App {
    private let checks = Checks.all
    @State private var message = ""

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
                Section("Look at these") {
                    row("PDF: green in the top right corner. Red in light mode, blue in dark mode") { Image("Flag") }
                    row("SVG: an orange drop") { Image("Drop").foregroundStyle(.orange) }
                    row("Symbol: a pink pocket") { Image("pocket").foregroundStyle(.pink) }
                    row("The same drop, found by its Swift name, in green") { Image(.drop).foregroundStyle(.green) }
                }
                Section("App icon. These are purple in light mode and pink in dark mode") {
                    Button("Change to the night icon") { change("Night") }
                    Button("Change back") { change(nil) }
                    if !message.isEmpty { Text(message) }
                }
            }
        }
    }

    private func row(_ text: String, @ViewBuilder picture: () -> some View) -> some View {
        HStack(spacing: 16) {
            picture().frame(width: 48)
            Text(text).font(.subheadline)
        }
    }

    private func change(_ name: String?) {
        UIApplication.shared.setAlternateIconName(name) { error in message = error?.localizedDescription ?? "Changed" }
    }
}
