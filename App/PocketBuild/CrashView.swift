import ProjectBuilder
import SwiftUI

/// Explains why an app closed by itself, from the report that iOS saved about it.
struct CrashView: View {
    /// A report that was shared to PocketBuild.
    var file: URL?
    @State private var report: CrashReport?
    @State private var problem: String?
    @State private var isPicking = false
    @State private var showsSteps = false

    var body: some View {
        List {
            if let report { explanation(report) }
            if let problem { Section { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) } }
            Section {
                Button { isPicking = true } label: { BigButtonLabel(title: report == nil ? "Choose a Report" : "Choose Another Report", icon: "doc.text.magnifyingglass") }.bigButton()
            }
            Section {
                Button("Paste a Report") {
                    if let text = UIPasteboard.general.string { read(Data(text.utf8)) } else { problem = "There's no text to paste. Copy the whole report first." }
                }
            } footer: { Text("Reports stay on this iPhone.") }
            if report == nil { instructions }
        }
        .navigationTitle("Why Did It Close?")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isPicking) {
            DocumentPicker(kind: .zip) { urls in if let url = urls.first { open(url) } }.ignoresSafeArea()
        }
        .task { if let file, report == nil { open(file) } }
    }

    @ViewBuilder private func explanation(_ report: CrashReport) -> some View {
        Section {
            Text(report.title).font(.title3.bold())
            Text(report.text)
        } header: { Text([report.app, report.version.withV, report.system].filter { !$0.isEmpty }.joined(separator: " · ")) } footer: { Text(report.date) }
        Section("What to do") { Text(report.advice) }
        if !report.message.isEmpty { Section("What the report says") { Text(report.message).font(.callout.monospaced()).textSelection(.enabled) } }
        if let place = report.place { Section("The last thing the app did") { Text(place).font(.callout.monospaced()).textSelection(.enabled) } }
        Section {
            if !report.frames.isEmpty {
                DisclosureGroup("All steps, the last one first") {
                    ForEach(Array(report.frames.enumerated()), id: \.offset) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.element.name ?? "Unknown").font(.caption.monospaced())
                            Text(item.element.image).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            ShareLink(item: report.summary) { Label("Share Explanation", systemImage: "square.and.arrow.up") }
        }
    }

    private var instructions: some View {
        Group {
            Section("On iPhone") {
                Text("1. Open the Settings app, then Privacy & Security → Analytics & Improvements → Analytics Data.")
                Text("2. Find the newest one that starts with the app's name. If iOS ran out of memory, it starts with JetsamEvent.")
                Text("3. Tap it, then the share button, and choose PocketBuild. If PocketBuild isn't there, save it to Files and choose it here.")
            }
            Section("On Apple TV") {
                Text("Apple TV can't share its reports by itself. In Xcode on a Mac, open Window → Devices and Simulators, choose the Apple TV and open its logs. Export the report and send it to this iPhone.")
            }
            Section("If there's no report") {
                Text("Turn on Share iPhone Analytics on the same page of the Settings app, and make the app close again. If it closes right away and still leaves no report, the signature is usually the reason, so sign it again.")
            }
        }
    }

    private func open(_ url: URL) {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        do { read(try Data(contentsOf: url)) } catch { problem = error.localizedDescription }
    }

    private func read(_ data: Data) {
        (report, problem) = (nil, nil)
        do {
            let found = try CrashReport(data)
            report = found
            Task { await addNames(to: found) }
        } catch { problem = "\(error)" }
    }

    /// The report often has no names for the app's own functions, but PocketBuild's IPA does.
    private func addNames(to found: CrashReport) async {
        await IPALibrary.shared.load()
        // The signing service can change the app's ID, but the name usually stays.
        let ipas = IPALibrary.shared.ipas.map { (file: $0.file, isLikely: $0.app.name == found.app || $0.project == found.app || $0.app.bundleID == found.bundleID) }
        let files = ipas.filter(\.isLikely).map(\.file) + ipas.filter { !$0.isLikely }.map(\.file)
        let named = await Task.detached(priority: .userInitiated) { () -> CrashReport? in
            var found = found
            return files.contains { found.addNames(from: $0) } ? found : nil
        }.value
        // Another one may be open by now.
        if let named, report?.date == found.date, report?.app == found.app { report = named }
    }
}

/// A report that was shared to PocketBuild from another app.
struct SharedReport: Identifiable {
    let file: URL
    var id: String { file.path }

    static func isOne(_ file: URL) -> Bool { ["ips", "crash", "synced"].contains(file.pathExtension.lowercased()) }
}
