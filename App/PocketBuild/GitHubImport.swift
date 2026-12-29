import ProjectImporter
import SwiftUI

/// Imports a project from a link to its repository.
struct GitHubImportView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var found: RepositoryBranches?
    @State private var location = ""
    @State private var branch = ""
    @State private var isWorking = false
    @State private var progress = ""
    @State private var problem: String?
    let onFinish: (SavedProject, [String]) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("github.com/name/app", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { find() }
                        .onChange(of: text) { found = nil }
                    if found == nil {
                        Button("Find Project") { find() }.disabled(text.isEmpty || isWorking)
                    }
                } footer: {
                    Text("Paste the link of a GitHub or GitLab project. It needs an Xcode project (.xcodeproj) in it.")
                }
                if let found {
                    Section {
                        Picker("Branch", selection: $branch) {
                            ForEach(found.branches.map(\.name), id: \.self) { Text($0).tag($0) }
                        }
                        Button("Import") { download() }.bold().disabled(isWorking)
                    } footer: {
                        Text("A branch is one version of the project. The main one is usually right.")
                    }
                }
                if isWorking {
                    HStack {
                        Text(progress.isEmpty ? "Looking…" : progress).foregroundStyle(.secondary)
                        Spacer()
                        ProgressView()
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Import from GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isWorking) }
            }
            .interactiveDismissDisabled(isWorking)
        }
    }

    private func find() {
        guard !isWorking else { return }
        guard let link = RepositoryLink(text) else {
            problem = "That isn't a link to a GitHub or GitLab project. It should look like github.com/name/app"
            return
        }
        work {
            let result = try await RepositoryImporter.branches(of: link.location, token: GitHubToken.saved)
            location = link.location
            branch = link.branch(in: result.branches) ?? result.main ?? result.branches[0].name
            found = result
        }
    }

    private func download() {
        guard !isWorking, let commit = found?.branches.first(where: { $0.name == branch })?.commit else { return }
        let source = ProjectSource(location: location, branch: branch, commit: commit)
        work {
            let result = try await library.add(source) { text in Task { @MainActor in progress = text } }
            dismiss()
            onFinish(result.project, result.notes)
        }
    }

    private func work(_ job: @escaping @MainActor () async throws -> Void) {
        problem = nil
        progress = ""
        isWorking = true
        Task { @MainActor in
            do { try await job() } catch { problem = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription }
            isWorking = false
        }
    }
}

/// Where a project came from, and whether there's a newer version.
struct SourceSection: View {
    @ObservedObject var model: BuildModel
    @State private var edited: [String] = []
    @State private var asksToReplace = false

    var body: some View {
        if let source = model.source {
            Section("GitHub") {
                LabeledContent("Project", value: source.name)
                LabeledContent("Branch", value: source.branch)
                LabeledContent("Current version", value: model.currentVersion ?? "")
                if let newest = model.newest { LabeledContent("GitHub version", value: newest) }
                switch model.update {
                case .unknown:
                    Button("Check for Update") { Task { await model.checkForUpdate() } }.disabled(model.isBuilding)
                case .checking:
                    HStack { Text("Checking…").foregroundStyle(.secondary); Spacer(); ProgressView() }
                case .current:
                    Button { Task { await model.checkForUpdate() } } label: { Label("Up to date", systemImage: "checkmark.circle") }
                case .available(let commit):
                    Button {
                        edited = RepositoryImporter.editedFiles(in: model.project.folder)
                        if edited.isEmpty { Task { await model.install(commit) } } else { asksToReplace = true }
                    } label: { Label("Update", systemImage: "arrow.down.circle.fill").bold() }
                        .disabled(model.isBuilding)
                        .alert("Replace your changes?", isPresented: $asksToReplace) {
                            Button("Update", role: .destructive) {
                                if case .available(let commit) = model.update { Task { await model.install(commit) } }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("You edited \(edited.prefix(3).joined(separator: ", "))\(edited.count > 3 ? " and \(edited.count - 3) more" : "") on this iPhone. Updating replaces that with the version from GitHub.")
                        }
                case .installing:
                    HStack { Text(model.progress.isEmpty ? "Updating…" : model.progress).foregroundStyle(.secondary); Spacer(); ProgressView() }
                }
                if let problem = model.updateProblem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
        }
    }
}
