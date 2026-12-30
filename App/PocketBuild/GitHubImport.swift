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
    /// GitHub says the project isn't there, which is also what it says about private ones.
    @State private var asksForKey = false
    @State private var key = ""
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
                        .onChange(of: text) { (found, asksForKey, key, problem) = (nil, false, "", nil) }
                    if found == nil, !asksForKey {
                        Button("Find Project") { find() }.disabled(text.isEmpty || isWorking)
                    }
                } footer: {
                    Text("Paste the link of a GitHub or GitLab project. It needs an Xcode project (.xcodeproj or project.yml) in it.")
                }
                if asksForKey, found == nil {
                    Section {
                        KeyField(key: $key)
                        Button("Open with Key") { find() }.disabled(key.isEmpty || isWorking)
                    } header: { Text("Is it private?") } footer: {
                        Text("GitHub can't find this project without a key. Check the link, or paste a key if the project is private. The key is saved with this project only.")
                    }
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
                if asksForKey, found == nil { KeyInstructions() }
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
            let key = key.trimmingCharacters(in: .whitespacesAndNewlines), result: RepositoryBranches
            do { result = try await RepositoryImporter.branches(of: link.location, token: key) } catch let error as ImportError where error.isHidden && link.location.hasPrefix("https://github.com/") {
                asksForKey = true
                if !key.isEmpty { problem = "\(error)" }
                return
            }
            location = link.location
            branch = link.branch(in: result.branches) ?? result.main ?? result.branches[0].name
            found = result
        }
    }

    private func download() {
        guard !isWorking, let commit = found?.branches.first(where: { $0.name == branch })?.commit else { return }
        let source = ProjectSource(location: location, branch: branch, commit: commit)
        let key = found?.neededToken == true ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        work {
            let result = try await library.add(source, key: key) { text in Task { @MainActor in progress = text } }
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
struct GitHubView: View {
    @ObservedObject var model: BuildModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let source = model.source {
                Section {
                    LabeledContent("Project", value: source.name)
                    LabeledContent("Branch", value: source.branch)
                    LabeledContent("Current version", value: model.currentVersion ?? "")
                    if let newest = model.newest { LabeledContent("GitHub version", value: newest) }
                }
                Section {
                    switch model.update {
                    case .unknown: Button("Check for Update") { Task { await model.checkForUpdate() } }.disabled(model.isBuilding)
                    case .checking: HStack { Text("Checking…").foregroundStyle(.secondary); Spacer(); ProgressView() }
                    case .current: Button { Task { await model.checkForUpdate() } } label: { Label("Up to date", systemImage: "checkmark.circle") }
                    case .available(let commit):
                        // The project's page shows how it's going.
                        UpdateRow(model: model) { dismiss() }
                        NavigationLink("What Changed") { ChangesView(model: model, commit: commit) }
                    case .installing: UpdateRow(model: model)
                    }
                    if let problem = model.updateProblem { Text(problem).font(.callout).foregroundStyle(.red) }
                }
                Section {
                    NavigationLink { ProjectKeyView(project: model.project.name) { model.refresh() } } label: { LabeledContent("Key", value: model.hasKey ? "Saved" : "None") }
                } footer: { Text("Only needed for private projects and packages.") }
            }
        }
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Replaces the project with the newer version on GitHub, and builds that.
struct UpdateRow: View {
    @ObservedObject var model: BuildModel
    var onStart: () -> Void = {}
    @State private var edited: [String] = []
    @State private var asksToReplace = false

    var body: some View {
        if model.update == .installing {
            HStack {
                Text(model.progress.isEmpty ? "Updating…" : model.progress).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.cancel() }.buttonStyle(.borderless).disabled(model.isCancelling)
            }
        } else if case .available(let commit) = model.update {
            Button {
                edited = RepositoryImporter.editedFiles(in: model.project.folder)
                if edited.isEmpty { start(commit) } else { asksToReplace = true }
            } label: { Label("Update to \(model.newest ?? "the newest version")", systemImage: "arrow.down.circle.fill").bold() }
                .disabled(model.isBuilding)
                .alert("Replace your changes?", isPresented: $asksToReplace) {
                    Button("Update", role: .destructive) { start(commit) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You edited \(edited.prefix(3).joined(separator: ", "))\(edited.count > 3 ? " and \(edited.count - 3) more" : "") on this iPhone. Updating replaces that with the version from GitHub.")
                }
        }
    }

    private func start(_ commit: String) {
        Task { await BuildQueue.shared.update(model, to: commit) }
        onStart()
    }
}
