import ProjectBuilder
import ProjectImporter
import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var picking: DocumentPicker.Kind?
    @State private var problem: String?
    @State private var showsGitHub = false
    /// What may be missing from the project that was just imported.
    @State private var notes: [String] = []
    @State private var showsSettings = false
    @State private var wantsWelcome = false
    @State private var path: [SavedProject] = []
    @AppStorage("welcomed") private var isWelcomed = false
    @State private var isSelecting = false
    @State private var selected: Set<String> = []
    @State private var asksToDelete = false
    @State private var deleting: [SavedProject] = []

    var body: some View {
        NavigationStack(path: $path) {
            list
                .environment(\.editMode, .constant(isSelecting ? EditMode.active : EditMode.inactive))
                .overlay { status }
                .navigationTitle("PocketBuild")
                .safeAreaInset(edge: .bottom) {
                    if !isSelecting {
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .navigationDestination(for: SavedProject.self) { ProjectView(project: $0) }
                .toolbar { tools }
                .alert("Delete \(deleting.count == 1 ? deleting[0].name : "\(deleting.count) projects")?", isPresented: $asksToDelete) {
                    if hasBuilds {
                        Button("Delete Everything", role: .destructive) { deleteChosen(keepingBuilds: false) }
                        Button("Keep Saved Builds") { deleteChosen(keepingBuilds: true) }
                    } else {
                        Button("Delete", role: .destructive) { deleteChosen(keepingBuilds: false) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("This removes the code, downloaded packages and key from PocketBuild." + (hasBuilds ? " The builds in its history can stay, under Settings → Saved Builds." : "")) }
                .sheet(item: $picking) { kind in
                    DocumentPicker(kind: kind) { urls in add(urls) }.ignoresSafeArea()
                }
                .sheet(isPresented: $showsGitHub, onDismiss: {
                    // One alert at a time, and not while the sheet is still closing.
                    if !notes.isEmpty { (problem, notes) = (notes.joined(separator: "\n\n"), []) }
                }) {
                    GitHubImportView { project, missing in
                        path = [project]
                        notes = missing
                    }
                }
                .sheet(isPresented: $showsSettings, onDismiss: { if wantsWelcome { (wantsWelcome, isWelcomed) = (false, false) } }) {
                    SettingsView { wantsWelcome = true }
                }
                .fullScreenCover(isPresented: Binding(get: { !isWelcomed }, set: { isWelcomed = !$0 })) {
                    WelcomeView { addsExample in
                        isWelcomed = true
                        if addsExample { addExample("HelloSwift", opens: true) }
                    }
                }
                .task { await ProjectKey.moveShared(to: library.projects) }
                // A zip shared to PocketBuild from another app.
                .onOpenURL { url in add([url]) }
                .onChange(of: scenePhase) { _, phase in if phase == .active { library.reload() } }
                .alert("PocketBuild", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK") {}
                } message: { Text(problem ?? "") }
        }
    }

    private var list: some View {
        List(selection: $selected) {
            ForEach(library.projects) { project in
                NavigationLink(value: project) { Label(project.name, systemImage: "hammer") }
                    // With onDelete, selecting would show red delete buttons before the check marks.
                    .swipeActions {
                        if !isSelecting { Button("Delete") { ask(toDelete: [project]) }.tint(.red) }
                    }
            }
            if !library.waitingZips.isEmpty && !isSelecting {
                Section("Ready to import") {
                    ForEach(library.waitingZips, id: \.self) { zip in
                        Button { add([zip]) } label: { Label(zip.lastPathComponent, systemImage: "doc.zipper") }
                            .disabled(library.isImporting)
                    }
                    if library.waitingZips.count > 1 {
                        Button("Import All \(library.waitingZips.count)") { add(library.waitingZips) }
                            .disabled(library.isImporting)
                    }
                }
            }
            if !library.sdkVersions.isEmpty, !isSelecting {
                Section("Apple's SDK") {
                    ForEach(Platform.allCases.filter { library.sdkVersions[$0] != nil }, id: \.self) { platform in
                        LabeledContent("\(platform.name) SDK", value: library.sdkVersions[platform] ?? "")
                            .swipeActions { Button("Delete", role: .destructive) { attempt { try library.deleteSDK(for: platform) } } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if library.isImporting {
            ProgressView(library.importProgress.isEmpty ? "Importing…" : "Importing \(library.importProgress)…")
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        } else if library.projects.isEmpty && library.waitingZips.isEmpty && library.sdkVersions.isEmpty {
            ContentUnavailableView {
                Label("No Projects", systemImage: "shippingbox")
            } description: {
                Text("Import an Xcode project from GitHub, or zip its whole folder. You can also move the zip to On My iPhone → PocketBuild in the Files app.")
            } actions: {
                Button("Import from GitHub") { showsGitHub = true }.buttonStyle(.borderedProminent)
                Button("Import Zip") { picking = .zip }
                Button("Import Folder") { picking = .folder }
                Button("Add C Example") { addExample("HelloPhone") }
                Button("Add Swift Example") { addExample("HelloSwift") }
            }
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selected.count == library.projects.count ? "Select None" : "Select All") {
                    selected = selected.count == library.projects.count ? [] : Set(library.projects.map(\.id))
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button(selected.isEmpty ? "Delete" : "Delete \(selection)", role: .destructive) { ask(toDelete: library.projects.filter { selected.contains($0.id) }) }
                    .disabled(selected.isEmpty)
            }
        } else if !library.projects.isEmpty {
            ToolbarItem(placement: .topBarLeading) {
                Button("Select") { setSelecting(true) }.disabled(library.isImporting)
            }
        }
        if !isSelecting {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isSelecting {
                Button("Done") { setSelecting(false) }.bold()
            } else {
                Menu("Add", systemImage: "plus") {
                    Button("Import from GitHub", systemImage: "arrow.down.circle") { showsGitHub = true }
                    Button("Import Zip", systemImage: "doc.zipper") { picking = .zip }
                    Button("Import Folder", systemImage: "folder") { picking = .folder }
                    Button("Add C Example", systemImage: "sparkles") { addExample("HelloPhone") }
                    Button("Add Swift Example", systemImage: "swift") { addExample("HelloSwift") }
                }
                .disabled(library.isImporting)
            }
        }
    }

    private func addExample(_ name: String, opens: Bool = false) {
        let before = Set(library.projects)
        Task {
            let problems = await library.add([Bundle.main.bundleURL.appendingPathComponent(name)])
            if !problems.isEmpty { problem = problems.joined(separator: "\n\n") }
            else if opens, let new = library.projects.first(where: { !before.contains($0) }) { path = [new] }
        }
    }

    private func add(_ urls: [URL]) {
        Task {
            let problems = await library.add(urls)
            if !problems.isEmpty { problem = problems.joined(separator: "\n\n") }
        }
    }

    private func setSelecting(_ value: Bool) {
        withAnimation {
            selected = []
            isSelecting = value
        }
    }

    private var hasBuilds: Bool { deleting.contains { !BuildHistory(project: $0.name).records.isEmpty } }

    private func ask(toDelete projects: [SavedProject]) {
        deleting = projects
        asksToDelete = true
    }

    private func deleteChosen(keepingBuilds: Bool) {
        attempt { try library.delete(deleting, keepingBuilds: keepingBuilds) }
        if isSelecting { setSelecting(false) }
    }

    /// Such as "1 project" or "3 projects".
    private var selection: String { selected.count == 1 ? "1 project" : "\(selected.count) projects" }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "\(error)" }
    }
}
