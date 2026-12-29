import Core
import SwiftUI
import UIKit
import WidgetKit

@main
struct WidgetReportApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var phase
    @State private var report = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView { Text(report).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                .navigationTitle("Widget Report")
                .safeAreaInset(edge: .bottom) {
                    Button(copied ? "Copied" : "Copy report", systemImage: "doc.on.doc") { UIPasteboard.general.string = report; copied = true }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding()
                }
        }
        .onChange(of: phase, initial: true) { if phase == .active { Task { await refresh() } } }
    }

    private func refresh() async {
        copied = false
        Diary.note("app opened")
        var lines = ["iOS \(UIDevice.current.systemVersion)"]
        let added: [WidgetInfo] = await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                if case .failure(let error) = result { Diary.note("list of widgets: \(error)") }
                done.resume(returning: (try? result.get()) ?? [])
            }
        }
        lines.append("Added widgets: " + added.map(\.kind).joined(separator: ", "))
        lines.append(Diary.text)
        let folder = Bundle.main.builtInPlugInsURL
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).sorted() {
            let id = folder.flatMap { Bundle(url: $0.appendingPathComponent(name))?.bundleIdentifier } ?? "no identifier"
            let file = folder?.appendingPathComponent(name + "/Metadata.appintents/extract.actionsdata")
            lines.append("\(name) \(id)\n" + (file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "no description of its settings"))
        }
        report = lines.joined(separator: "\n\n")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
