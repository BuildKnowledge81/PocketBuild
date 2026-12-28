import SwiftUI
import UniformTypeIdentifiers

struct ProjectListView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @State private var isPicking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.projects) { project in
                    NavigationLink(value: project) { Label(project.name, systemImage: "hammer") }
                }
                .onDelete { offsets in
                    attempt { for project in offsets.map({ library.projects[$0] }) { try library.delete(project) } }
                }
            }
            .overlay {
                if library.isImporting {
                    ProgressView("Importing…")
                } else if library.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No Projects", systemImage: "shippingbox")
                    } description: {
                        Text("Zip a whole Xcode project folder, save it to Files, then import it here.")
                    } actions: {
                        Button("Import Project") { isPicking = true }.buttonStyle(.borderedProminent)
                        Button("Add Example") { addExample() }
                    }
                }
            }
            .navigationTitle("PocketBuild")
            .navigationDestination(for: SavedProject.self) { ProjectView(project: $0) }
            .toolbar {
                Menu("Add", systemImage: "plus") {
                    Button("Import Project", systemImage: "square.and.arrow.down") { isPicking = true }
                    Button("Add Example", systemImage: "sparkles") { addExample() }
                }
                .disabled(library.isImporting)
            }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.zip, .folder]) { result in
                switch result {
                case .success(let url): add(url)
                case .failure(let error): problem = error.localizedDescription
                }
            }
            .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
        }
    }

    private func addExample() { add(Bundle.main.bundleURL.appendingPathComponent("HelloPhone")) }

    private func add(_ url: URL) {
        Task {
            do { try await library.add(url) } catch { problem = "\(error)" }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "\(error)" }
    }
}
