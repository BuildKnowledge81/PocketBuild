import ProjectImporter
import SwiftUI

/// Which projects have a newer version on GitHub.
@MainActor
final class ProjectUpdates: ObservableObject {
    static let shared = ProjectUpdates()
    /// The newest version of each project that isn't up to date.
    @Published private(set) var available: [String: String] = [:]
    @Published private(set) var isChecking = false
    private var lastCheck = Date.distantPast

    func forgetAll() { (available, lastCheck) = ([:], .distantPast) }
    func set(_ commit: String?, for project: String) { if available[project] != commit { available[project] = commit } }

    /// Asks for each project that came from GitHub. Being offline isn't a problem.
    /// - Parameter isForced: also asks if that was just done.
    func check(_ projects: [SavedProject], isForced: Bool = false) async {
        guard !isChecking, isForced || Date().timeIntervalSince(lastCheck) > 15 * 60 else { return }
        isChecking = true
        defer { isChecking = false }
        var isOnline = false
        for start in stride(from: 0, to: projects.count, by: 4) {
            await withTaskGroup(of: (String, String?)?.self) { group in
                for project in projects[start..<min(start + 4, projects.count)] {
                    group.addTask {
                        guard let source = ProjectSource.read(from: project.folder),
                              let found = try? await RepositoryImporter.branches(of: source.location, token: ProjectKey.saved(for: project.name)),
                              let newest = found.branches.first(where: { $0.name == source.branch })?.commit else { return nil }
                        // It may have been updated in the meantime.
                        return (project.name, newest == ProjectSource.read(from: project.folder)?.commit ? nil : newest)
                    }
                }
                for await result in group { if let result { isOnline = true; set(result.1, for: result.0) } }
            }
        }
        if isOnline { lastCheck = Date() }
    }
}

/// What was changed on GitHub since the version that's here.
struct ChangesView: View {
    @ObservedObject var model: BuildModel
    let commit: String
    @State private var changes: [RepositoryChange]?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Text(problem).foregroundStyle(.red) }
            if let changes {
                ForEach(changes.indices, id: \.self) { number in
                    let change = changes[number]
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.title)
                        Text([change.author, change.date?.short ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if changes == nil, problem == nil { ProgressView() }
            if changes?.isEmpty == true { ContentUnavailableView("No Descriptions", systemImage: "doc.text", description: Text("The author didn't describe these changes.")) }
        }
        .navigationTitle("What Changed")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard changes == nil, let source = model.source else { return }
            do { changes = try await RepositoryImporter.changes(from: source, to: commit, token: ProjectKey.saved(for: model.project.name)) } catch {
                problem = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription
            }
        }
    }
}

/// What's new in some versions of PocketBuild.
struct ReleaseSections: View {
    let releases: [Release]

    var body: some View {
        ForEach(releases) { release in
            Section {
                ForEach(release.changes, id: \.self) { Text($0) }
            } header: { Text([release.version.withV, release.date, release.isNewer(than: SelfUpdate.current) ? "NEW" : ""].filter { !$0.isEmpty }.joined(separator: " · ")) }
        }
    }
}

/// What's new in every version of PocketBuild.
struct WhatsNewView: View {
    @ObservedObject private var update = SelfUpdate.shared

    var body: some View {
        List { ReleaseSections(releases: update.releases) }
            .overlay {
                if update.releases.isEmpty {
                    if update.state == .checking { ProgressView() } else { ContentUnavailableView("Not Available", systemImage: "wifi.slash", description: Text("The list is on GitHub. Connect to the internet and open this page again.")) }
                }
            }
            .navigationTitle("What's New")
            .navigationBarTitleDisplayMode(.inline)
            .task { if update.releases.isEmpty { await update.check(isQuiet: true) } }
    }
}
