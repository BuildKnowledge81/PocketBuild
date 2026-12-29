import ProjectBuilder
import SwiftUI

extension BuildHistory {
    private static var root: URL { URL.applicationSupportDirectory.appendingPathComponent("Builds") }

    init(project name: String) { self.init(folder: Self.root.appendingPathComponent(name)) }

    /// The projects that have saved builds. Some of them may be deleted.
    static var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { !$0.hasPrefix(".") && !BuildHistory(project: $0).records.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func save(project name: String, date: Date, version: String, log: String, ipa: URL?) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // They can be made again, and they'd fill up someone's iCloud.
        var folder = root, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try BuildHistory(project: name).add(date: date, seconds: Date().timeIntervalSince(date), version: version, log: log, ipa: ipa)
    }
}

/// One line about a build.
struct BuildRow: View {
    let record: BuildRecord

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(record.version.isEmpty ? (record.worked ? "Finished" : "Failed") : record.version)
                    if record.isPinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
                }
                Text(details).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            if record.worked { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } else { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
        }
    }

    private var details: String {
        var parts = [record.date.formatted(date: .abbreviated, time: .shortened)]
        let seconds = Int(record.seconds.rounded())
        if record.seconds > 0 { parts.append(seconds < 60 ? "\(max(1, seconds)) s" : "\(seconds / 60) min \(seconds % 60) s") }
        if record.ipa != nil { parts.append(ByteCountFormatter.string(fromByteCount: Int64(record.size), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}

/// All saved builds of a project, by day.
struct BuildHistoryView: View {
    let name: String
    @State private var records: [BuildRecord] = []
    @State private var problem: String?
    private var history: BuildHistory { BuildHistory(project: name) }

    var body: some View {
        List {
            if let problem { Text(problem).foregroundStyle(.red) }
            ForEach(days, id: \.self) { day in
                Section(title(of: day)) {
                    ForEach(records.filter { Calendar.current.startOfDay(for: $0.date) == day }) { record in
                        NavigationLink { BuildDetailView(name: name, record: record) } label: { BuildRow(record: record) }
                            .swipeActions {
                                Button("Delete", role: .destructive) { change { try history.delete(record) } }
                                Button(record.isPinned ? "Unpin" : "Pin") { change { try history.pin(record, !record.isPinned) } }
                            }
                    }
                }
            }
            Section {} footer: {
                Text("The last \(BuildHistory.ipaLimit) IPAs and \(BuildHistory.logLimit) logs are kept. Pinned builds stay until you delete them. Swipe to pin or delete.")
            }
        }
        .overlay { if records.isEmpty { ContentUnavailableView("No Builds Yet", systemImage: "clock", description: Text("Builds show up here when they finish.")) } }
        .navigationTitle("Build History")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { records = history.records }
    }

    private var days: [Date] {
        var result: [Date] = []
        for day in records.map({ Calendar.current.startOfDay(for: $0.date) }) where result.last != day { result.append(day) }
        return result
    }

    private func title(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .long, time: .omitted)
    }

    private func change(_ work: () throws -> Void) {
        problem = nil
        do { try work() } catch { problem = error.localizedDescription }
        records = history.records
    }
}

struct BuildDetailView: View {
    let name: String
    let record: BuildRecord
    @State private var log = ""

    var body: some View {
        List {
            Section {
                BuildRow(record: record)
                if let ipa = BuildHistory(project: name).ipa(of: record) {
                    ShareLink(item: ipa) { Label("Share IPA", systemImage: "square.and.arrow.up") }
                } else if record.worked {
                    Text("The IPA was removed to save space. The log is still here.").foregroundStyle(.secondary)
                }
            }
            Section("Log") { Text(log).font(.caption.monospaced()).textSelection(.enabled) }
        }
        .navigationTitle("Build")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { log = BuildHistory(project: name).log(of: record) }
    }
}

/// Every project with saved builds, including deleted ones.
struct SavedBuildsView: View {
    @State private var names: [String] = []

    var body: some View {
        List {
            ForEach(names, id: \.self) { name in
                NavigationLink { BuildHistoryView(name: name) } label: {
                    LabeledContent(name, value: ByteCountFormatter.string(fromByteCount: Int64(BuildHistory(project: name).size), countStyle: .file))
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        try? FileManager.default.removeItem(at: BuildHistory(project: name).folder)
                        names = BuildHistory.names
                    }
                }
            }
        }
        .overlay { if names.isEmpty { ContentUnavailableView("No Saved Builds", systemImage: "clock", description: nil) } }
        .navigationTitle("Saved Builds")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { names = BuildHistory.names }
    }
}
