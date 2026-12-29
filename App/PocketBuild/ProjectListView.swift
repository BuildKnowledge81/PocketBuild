import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var picking: DocumentPicker.Kind?
    @State private var problem: String?
    @State private var showsPrivatePackages = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.projects) { project in
                    NavigationLink(value: project) { Label(project.name, systemImage: "hammer") }
                }
                .onDelete { offsets in
                    attempt { for project in offsets.map({ library.projects[$0] }) { try library.delete(project) } }
                }
                if !library.waitingZips.isEmpty {
                    Section("Ready to import") {
                        ForEach(library.waitingZips, id: \.self) { zip in
                            Button { add(zip) } label: { Label(zip.lastPathComponent, systemImage: "doc.zipper") }
                                .disabled(library.isImporting)
                        }
                    }
                }
                if let version = library.sdkVersion {
                    Section("Apple's SDK") {
                        LabeledContent("iPhone SDK", value: version)
                            .swipeActions { Button("Delete", role: .destructive) { attempt { try library.deleteSDK() } } }
                    }
                }
            }
            .overlay {
                if library.isImporting {
                    ProgressView("Importing…")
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
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationDestination(for: SavedProject.self) { ProjectView(project: $0) }
            .toolbar {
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
            .sheet(item: $picking) { kind in
                DocumentPicker(kind: kind) { add($0) }.ignoresSafeArea()
            }
            .sheet(isPresented: $showsPrivatePackages) { PrivatePackagesView() }
            // A zip shared to PocketBuild from another app.
            .onOpenURL { add($0) }
            .onChange(of: scenePhase) { _, phase in if phase == .active { library.reload() } }
            .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
        }
    }

    private func addExample(_ name: String) { add(Bundle.main.bundleURL.appendingPathComponent(name)) }

    private func add(_ url: URL) {
        Task {
            do { try await library.add(url) } catch { problem = "\(error)" }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "\(error)" }
    }
}
