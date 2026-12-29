import ActivityKit
import Core
import SwiftUI
import WidgetKit

@main
struct WidgetAppApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var phase
    @State private var count = 0
    @State private var checks: [(name: String, passed: Bool)] = []
    @State private var note: String?
    @State private var problem: String?

    var body: some View {
        List {
            Section("Counter") {
                Text("\(count)").font(.system(size: 60, weight: .bold)).frame(maxWidth: .infinity)
                Button("Add one", systemImage: "plus") {
                    Store.count += 1
                    WidgetCenter.shared.reloadAllTimelines()
                    refresh()
                }
                Button("Start a Live Activity", systemImage: "timer", action: startActivity)
                ShareLink("Share a note", item: "A note from the share sheet")
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                ForEach(checks, id: \.name) { check in
                    Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(check.passed ? .green : .secondary)
                }
            }
            if let note { Section("Shared note") { Text(note) } }
        }
        .onChange(of: phase, initial: true) { if phase == .active { refresh() } }
        .refreshable { refresh() }
    }

    private func refresh() {
        count = Store.count
        note = Store.note
        try? Store.write(greeting: "Hello from the app")
        let folder = Bundle.main.builtInPlugInsURL
        let parts = (try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []
        checks = [
            ("All three extensions are in the app", parts.filter { $0.hasSuffix(".appex") }.count == 3),
            ("Shared folder", Store.greeting == "Hello from the app"),
            ("Counter widget ran", Store.lastRun(of: "Counter") != nil),
            ("Counter widget read the shared folder", Store.lastRun(of: "Counter with greeting") != nil),
            ("Button in the widget", Store.lastRun(of: "Button") != nil),
            ("Choice widget ran", Store.lastRun(of: "Choice") != nil),
            ("Live Activity started", Store.lastRun(of: "Activity") != nil),
            ("Share extension saved a note", Store.note != nil),
        ]
    }

    private func startActivity() {
        do {
            let state = TimerActivity.ContentState(end: .now + 120)
            _ = try Activity.request(attributes: TimerActivity(title: "Tea"), content: ActivityContent(state: state, staleDate: state.end))
            problem = nil
            Store.ran("Activity")
            refresh()
        } catch { problem = "\(error)" }
    }
}
