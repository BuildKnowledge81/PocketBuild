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
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var icons = ProjectIcons.shared
    @State private var search = ""
    @State private var isSearching = false
    @AppStorage("welcomed") private var isWelcomed = false
    @ObservedObject private var ipas = IPALibrary.shared
    @State private var selected: Set<String> = []
    @State private var asksToDelete = false
    @State private var deleting: [SavedProject] = []
    @ObservedObject private var updates = ProjectUpdates.shared
    @ObservedObject private var ownUpdate = SelfUpdate.shared
    @ObservedObject private var notices = UpdateNotices.shared
    @State private var showsUpdate = false

    var body: some View {
        NavigationStack(path: $navigator.path) {
            Page { header } content: {
                list
                    .overlay { status }
                    .forgetsSelection($selected, unless: navigator.isSelecting)
            }
                .environment(\.editMode, .constant(navigator.isSelecting ? EditMode.active : EditMode.inactive))
                .safeAreaInset(edge: .bottom) {
                    if navigator.isSelecting {
                        Button(role: .destructive) { ask(toDelete: library.projects.filter { selected.contains($0.id) }) } label: {
                            Text(selected.isEmpty ? "Delete" : "Delete \(selection)").bold().frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(.red).disabled(selected.isEmpty)
                        .padding(.horizontal, 20).padding(.bottom, 8)
                    }
                }
                .navigationTitle("Projects")
                .navigationDestination(for: SavedProject.self) { ProjectView(project: $0) }
                .alert("Delete \(deleting.count == 1 ? deleting[0].title : "\(deleting.count) projects")?", isPresented: $asksToDelete) {
                    if hasBuilds {
                        Button("Delete Everything", role: .destructive) { deleteChosen(keepingBuilds: false) }
                        Button("Keep IPAs") { deleteChosen(keepingBuilds: true) }
                    } else {
                        Button("Delete", role: .destructive) { deleteChosen(keepingBuilds: false) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("This removes the code, downloaded packages and key from PocketBuild." + (hasBuilds ? " Its finished apps can stay under IPAs." : "")) }
                .sheet(item: $picking) { kind in
                    DocumentPicker(kind: kind) { urls in add(urls) }.ignoresSafeArea()
                }
                .sheet(isPresented: $showsGitHub, onDismiss: {
                    // One alert at a time, and not while the sheet is still closing.
                    if !notes.isEmpty { (problem, notes) = (notes.joined(separator: "\n\n"), []) }
                }) {
                    GitHubImportView { project, missing in
                        navigator.path = [project]
                        notes = missing
                    }
                }
                .fullScreenCover(isPresented: Binding(get: { !isWelcomed }, set: { isWelcomed = !$0 })) {
                    WelcomeView { addsExample in
                        isWelcomed = true
                        if addsExample { addExample("HelloSwift", opens: true) }
                    }
                }
                .task(id: library.projects) { await icons.look(for: library.projects) }
                .onAppear { Task { await ipas.load() } }
                .task { await ProjectKey.moveShared(to: library.projects) }
                // A zip shared to PocketBuild from another app.
                .onOpenURL { url in
                    navigator.page = .projects
                    add([url])
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { notices.leave() }
                    guard phase == .active else { return }
                    library.reload()
                    Task { await updates.check(library.projects) }
                    Task { await ownUpdate.checkSometimes() }
                }
                .task { await ownUpdate.checkSometimes() }
                .task(id: notices.tapped) {
                    guard let name = notices.tapped else { return }
                    notices.tapped = nil
                    navigator.page = .projects
                    navigator.path = library.projects.filter { $0.name == name }
                }
                .sheet(isPresented: $showsUpdate) { UpdateView() }
                .task(id: library.projects) { await updates.check(library.projects) }
                .alert("PocketBuild", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK") {}
                } message: { Text(problem ?? "") }
        }
    }

    private var list: some View {
        List(selection: $selected) {
            if !navigator.isSelecting { updateSection }
            if !shown.isEmpty {
                Section {
                    ForEach(shown) { project in
                        NavigationLink(value: project) {
                            HStack {
                                AppRow(image: icons.images[project.name], title: project.title, text: lastBuild(of: project))
                                Spacer()
                                if updates.available[project.name] != nil { Text("Update").font(.caption.bold()).foregroundStyle(.tint) }
                            }
                        }
                            // With onDelete, selecting would show red delete buttons before the check marks.
                            .swipeActions {
                                if !navigator.isSelecting { Button("Delete") { ask(toDelete: [project]) }.tint(.red) }
                            }
                    }
                } header: {
                    ListTitle(title: "Your Projects", isSelecting: navigator.isSelecting, hasAll: hasAll) { selected = hasAll ? [] : Set(shown.map(\.id)) }
                }
            }
            if !library.waitingZips.isEmpty && !navigator.isSelecting {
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
        }
    }

    /// Only for PocketBuild itself. Projects have Update next to their name.
    @ViewBuilder private var updateSection: some View {
        if ownUpdate.isWorking || ownUpdate.stage == .ready || ownUpdate.state == .available {
            Section {
                Button { showsUpdate = true } label: {
                    HStack {
                        Label(ownUpdate.isWorking ? "Updating PocketBuild…" : ownUpdate.stage == .ready ? "PocketBuild Update Ready" : "Update PocketBuild",
                              systemImage: ownUpdate.stage == .ready ? "checkmark.circle.fill" : "arrow.down.circle.fill").bold()
                        if ownUpdate.isWorking { Spacer(); ProgressView() }
                    }
                }
            } footer: {
                Text(ownUpdate.isWorking ? "Tap to see how far it is." : ownUpdate.stage == .ready ? "Tap to share it to your signing app." : "Version \(ownUpdate.newest) is available. You have \(SelfUpdate.current).")
            }
        }
    }

    private func lastBuild(of project: SavedProject) -> String {
        guard let record = ipas.latest[project.name] else { return "Not built yet" }
        return [record.worked ? record.version.withV : "Failed", record.date.short].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var shown: [SavedProject] { library.projects.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) } }

    private var hasAll: Bool { shown.allSatisfy { selected.contains($0.id) } }

    private var header: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Projects", icon: "hammer") {
                HeaderButtons(isText: navigator.isSelecting) {
                    if navigator.isSelecting {
                        Button("Done") { setSelecting(false) }.bold()
                    } else {
                        if !library.projects.isEmpty {
                            Button("Select", systemImage: "checkmark.circle") { setSelecting(true) }.labelStyle(.iconOnly).disabled(library.isImporting)
                            Button("Search", systemImage: "magnifyingglass") { withAnimation { isSearching = true } }.labelStyle(.iconOnly)
                        }
                        Menu {
                            Button("Import from GitHub", systemImage: "arrow.down.circle") { showsGitHub = true }
                            Button("Import Zip", systemImage: "doc.zipper") { picking = .zip }
                            Button("Import Folder", systemImage: "folder") { picking = .folder }
                            Button("Add C Example", systemImage: "sparkles") { addExample("HelloPhone") }
                            Button("Add Swift Example", systemImage: "swift") { addExample("HelloSwift") }
                            if !library.projects.isEmpty {
                                Button(updates.isChecking ? "Checking for Updates…" : "Check for Updates", systemImage: "arrow.clockwise") { Task { await updates.check(library.projects, isForced: true) } }.disabled(updates.isChecking)
                            }
                        } label: { Label("Add", systemImage: "plus").labelStyle(.iconOnly) }
                            .disabled(library.isImporting)
                    }
                }
            }
            if isSearching { SearchField(title: "Search projects", text: $search) { withAnimation { isSearching = false } } }
        }
    }

    @ViewBuilder private var status: some View {
        if library.isImporting {
            ProgressView(library.importProgress.isEmpty ? "Importing…" : "Importing \(library.importProgress)…")
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        } else if library.projects.isEmpty && library.waitingZips.isEmpty {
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
        } else if shown.isEmpty, !search.isEmpty {
            ContentUnavailableView("Nothing Found", systemImage: "magnifyingglass", description: nil)
        }
    }

    private func addExample(_ name: String, opens: Bool = false) {
        let before = Set(library.projects)
        Task {
            let problems = await library.add([Bundle.main.bundleURL.appendingPathComponent(name)])
            if !problems.isEmpty { problem = problems.joined(separator: "\n\n") }
            else if opens, let new = library.projects.first(where: { !before.contains($0) }) { navigator.open(new) }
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
            navigator.isSelecting = value
        }
    }

    private var hasBuilds: Bool { deleting.contains { !BuildHistory(project: $0.name).records.isEmpty } }

    private func ask(toDelete projects: [SavedProject]) {
        deleting = projects
        asksToDelete = true
    }

    private func deleteChosen(keepingBuilds: Bool) {
        attempt { try library.delete(deleting, keepingBuilds: keepingBuilds) }
        if navigator.isSelecting { setSelecting(false) }
    }

    /// Such as "1 project" or "3 projects".
    private var selection: String { selected.count == 1 ? "1 project" : "\(selected.count) projects" }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "\(error)" }
    }
}
