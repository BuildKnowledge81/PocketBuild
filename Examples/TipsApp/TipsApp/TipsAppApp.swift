import SwiftUI
import TipKit

@main
struct TipsAppApp: App {
    init() {
        // Every opening of the app starts from nothing, so that the checks are the same each time.
        try? Tips.resetDatastore()
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    var body: some Scene {
        WindowGroup { TipsView() }
    }
}

struct Check: Identifiable {
    let name: String
    var passed: Bool?
    var id: String { name }
}

struct TipsView: View {
    @State private var checks: [Check] = []
    @State private var isOn = false
    private let tip = SwitchTip()
    private let taps = TapTip()

    var body: some View {
        List {
            Section("Passed \(checks.filter { $0.passed == true }.count) of 7") {
                ForEach(checks) { check in
                    Label(check.name, systemImage: check.passed == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.passed == true ? .green : .red)
                }
                if checks.count < 7 { ProgressView() }
            }
            Section("Try these") {
                TipView(tip)
                Toggle("Show the tip above", isOn: $isOn)
                    .onChange(of: isOn) { SwitchTip.isOn = isOn }
            }
        }
        .task { await run() }
    }

    private func add(_ name: String, _ passed: Bool) { checks.append(Check(name: name, passed: passed)) }

    /// TipKit looks at its rules a moment after something changes.
    private func shows(_ tip: some Tip) async -> Bool {
        for _ in 0..<30 {
            if tip.shouldDisplay { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func run() async {
        guard checks.isEmpty else { return }
        add("Parameters start with their own value", !SwitchTip.isOn && LevelTip.level == 1 && LevelTip.name == nil)
        LevelTip.level = 5
        add("Parameters keep a new value", LevelTip.level == 5)
        try? await Task.sleep(for: .milliseconds(500))
        add("A tip waits for all its rules", !LevelTip().shouldDisplay)
        LevelTip.name = "Pocket"
        add("A tip appears when its rules are met", await shows(LevelTip()))
        for _ in 0..<3 { await TapTip.tapped.donate() }
        add("Rules can count events", await shows(taps))
        await RecentTip.opened.donate()
        add("Rules can count events in a week", await shows(RecentTip()))
        ForgetfulTip.visits += 1
        add("Parameters can be temporary", await shows(ForgetfulTip()))
    }
}
