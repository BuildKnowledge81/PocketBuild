import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var picking: DocumentPicker.Kind?
    @State private var problem: String?
    @State private var showsPrivatePackages = false
    @State private var isSelecting = false
    @State private var selected: Set<String> = []
    @State private var asksToDelete = false

    var body: some View {
        NavigationStack {
            List(selection: $selected) {
                ForEach(library.projects) { project in
                    NavigationLink(value: project) { Label(project.name, systemImage: "hammer") }
                        // Selecting has its own delete button.
                        .deleteDisabled(isSelecting)
                }
                .onDelete { offsets in
                    attempt { try library.delete(offsets.map { library.projects[$0] }) }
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
                if let version = library.sdkVersion, !isSelecting {
                    Section("Apple's SDK") {
                        LabeledContent("iPhone SDK", value: version)
                            .swipeActions { Button("Delete", role: .destructive) { attempt { try library.deleteSDK() } } }
                    }
                }
            }
            .environment(\.editMode, .constant(isSelecting ? EditMode.active : EditMode.inactive))
            .overlay {
                if library.isImporting {
                    ProgressView(library.importProgress.isEmpty ? "Importing…" : "Importing \(library.importProgress)…")
                        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                } else if library.projects.isEmpty && library.waitingZips.isEmpty && library.sdkVersion == nil {
                    ContentUnavailableView {
                        Label("No Projects", systemImage: "shippingbox")
                    } description: {
                        Text("Zip a whole Xcode project folder, then import it here. You can also move the zip to On My iPhone → PocketBuild in the Files app.")
                    } actions: {
                        Button("Import Zip") { picking = .zip }.buttonStyle(.borderedProminent)
                        Button("Import Folder") { picking = .folder }
                        Button("Add C Example") { addExample("HelloPhone") }
                        Button("Add Swift Example") { addExample("HelloSwift") }
                    }
                }
            }
            .navigationTitle("PocketBuild")
            .safeAreaInset(edge: .bottom) {
                if !isSelecting {
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationDestination(for: SavedProject.self) { ProjectView(project: $0) }
            .toolbar {
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selected.count == library.projects.count ? "Select None" : "Select All") {
                            selected = selected.count == library.projects.count ? [] : Set(library.projects.map(\.id))
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button(selected.isEmpty ? "Delete" : "Delete \(selection)", role: .destructive) { asksToDelete = true }
                            .disabled(selected.isEmpty)
                    }
                } else if !library.projects.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Select") { setSelecting(true) }.disabled(library.isImporting)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        Button("Done") { setSelecting(false) }.bold()
                    } else {
                        Menu("Add", systemImage: "plus") {
                            Button("Import Zip", systemImage: "doc.zipper") { picking = .zip }
                            Button("Import Folder", systemImage: "folder") { picking = .folder }
                            Button("Add C Example", systemImage: "sparkles") { addExample("HelloPhone") }
                            Button("Add Swift Example", systemImage: "swift") { addExample("HelloSwift") }
                            Divider()
                            Button("Private Packages", systemImage: "key") { showsPrivatePackages = true }
                        }
                        .disabled(library.isImporting)
                    }
                }
            }
            .alert("Delete \(selection)?", isPresented: $asksToDelete) {
                Button("Delete", role: .destructive) { deleteSelected() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This removes them from PocketBuild, with the packages they downloaded. IPAs you've built stay.") }
            .sheet(item: $picking) { kind in
                DocumentPicker(kind: kind) { urls in add(urls) }.ignoresSafeArea()
            }
            .sheet(isPresented: $showsPrivatePackages) { PrivatePackagesView() }
            // A zip shared to PocketBuild from another app.
            .onOpenURL { url in add([url]) }
            .onChange(of: scenePhase) { _, phase in if phase == .active { library.reload() } }
            .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
        }
    }

    private func addExample(_ name: String) { add([Bundle.main.bundleURL.appendingPathComponent(name)]) }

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

    private func deleteSelected() {
        let chosen = library.projects.filter { selected.contains($0.id) }
        attempt { try library.delete(chosen) }
        setSelecting(false)
    }

    /// Such as "1 project" or "3 projects".
    private var selection: String { selected.count == 1 ? "1 project" : "\(selected.count) projects" }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "\(error)" }
    }
}
