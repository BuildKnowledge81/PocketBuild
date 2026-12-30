import ProjectBuilder
import ProjectImporter
import SwiftUI

/// Something that takes up space.
private struct StorageRow: View {
    let title: String
    var text = ""
    let size: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(size.fileSize).foregroundStyle(.secondary)
        }
    }
}

extension Int {
    /// Such as "12 MB".
    var fileSize: String { self == 0 ? "None" : ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
}

/// What each project takes up.
struct ProjectStorageView: View {
    @EnvironmentObject private var library: ProjectLibrary
    private struct Item: Identifiable {
        let id: String, title: String
        let code: Int, packages: Int
    }
    @State private var items: [Item]?

    var body: some View {
        List {
            if let items, !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        StorageRow(title: item.title, text: item.packages == 0 ? "" : "Code \(item.code.fileSize) · Packages \(item.packages.fileSize)", size: item.code + item.packages)
                    }
                } footer: { Text("Packages are downloaded code that a project uses. To free this space, delete the project under Projects.") }
            }
        }
        .overlay {
            if let items { if items.isEmpty { ContentUnavailableView("No Projects", systemImage: "hammer", description: nil) } } else { ProgressView() }
        }
        .navigationTitle("Project Files")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        var found: [Item] = []
        for (folder, id, title) in library.projects.map({ ($0.folder, $0.id, $0.title) }) + [(SelfUpdate.place, "/update", "PocketBuild's own update")] {
            let all = await BuildModel.size(of: [folder]), packages = await BuildModel.size(of: [folder.appendingPathComponent(PackageDownloader.folderName)])
            if all > 0 { found.append(Item(id: id, title: title, code: all - packages, packages: packages)) }
        }
        items = found.sorted { $0.code + $0.packages > $1.code + $1.packages }
    }
}

/// The finished apps of each project.
struct IPAStorageView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @ObservedObject private var ipas = IPALibrary.shared
    @ObservedObject private var icons = ProjectIcons.shared
    @State private var total = 0
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Text(problem).foregroundStyle(.red) }
            ForEach(projects, id: \.name) { project in
                Section {
                    ForEach(project.ipas) { ipa in
                        StorageRow(title: [ipa.app.version.withV, ipa.app.platform.name].filter { !$0.isEmpty }.joined(separator: " · "), text: ipa.record.date.short, size: ipa.record.size)
                            .swipeActions { Button("Delete", role: .destructive) { delete(ipa) } }
                    }
                } header: { Text("\(icons.titles[project.name] ?? project.name) · \(project.size.fileSize)") }
            }
            if rest > 0 {
                Section { StorageRow(title: "Build logs and icons", size: rest) } footer: { Text("PocketBuild keeps the last \(BuildHistory.ipaLimit) IPAs of each project. Swipe to delete one.") }
            }
        }
        .overlay { if ipas.ipas.isEmpty, rest == 0 { ContentUnavailableView("No IPAs Yet", systemImage: "shippingbox", description: nil) } }
        .navigationTitle("IPAs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// The largest first.
    private var projects: [(name: String, ipas: [SavedIPA], size: Int)] {
        Dictionary(grouping: ipas.ipas, by: \.project).map { (name: $0.key, ipas: $0.value, size: $0.value.reduce(0) { $0 + $1.record.size }) }
            .sorted { ($0.size, $1.name) > ($1.size, $0.name) }
    }

    private var rest: Int { max(0, total - ipas.ipas.reduce(0) { $0 + $1.record.size }) }

    private func delete(_ ipa: SavedIPA) {
        do { try ipas.delete([ipa], projects: Set(library.projects.map(\.name))) } catch { problem = error.localizedDescription }
        Task { await load() }
    }

    private func load() async {
        await ipas.load()
        total = await BuildModel.size(of: [BuildHistory.root])
    }
}

/// Apple's SDKs, and what the compiler made of them.
struct SDKStorageView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @State private var sizes: [Platform: Int] = [:]
    @State private var prepared: [(name: String, size: Int)]?
    @State private var asksToClear = false

    var body: some View {
        List {
            Section {
                ForEach(Platform.allCases, id: \.self) { platform in
                    StorageRow(title: "\(platform.name) SDK", text: library.sdkVersions[platform].map { "\(platform.system) \($0)" } ?? "Not added", size: sizes[platform] ?? 0)
                }
            } header: { Text("Apple's SDKs") } footer: { Text("To delete or replace one, go back to Settings.") }
            if let prepared, !prepared.isEmpty {
                Section {
                    ForEach(prepared, id: \.name) { StorageRow(title: $0.name, size: $0.size) }
                } header: { Text("Saved SDK files") } footer: { Text("The compiler makes these from the SDKs, for each oldest version that your apps support. They save up to a minute per build.") }
                Section { Button("Clear Saved SDK Files", role: .destructive) { asksToClear = true }.disabled(BuildModel.isBusy) }
            }
        }
        .navigationTitle("SDKs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Clear the saved SDK files?", isPresented: $asksToClear) {
            Button("Clear", role: .destructive) {
                BuildModel.clearPrepared()
                Task { await load() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your SDKs stay. PocketBuild makes these files again when it needs them, so the next new build takes longer once.") }
    }

    private func load() async {
        for platform in Platform.allCases { sizes[platform] = await BuildModel.size(of: [ProjectLibrary.sdkFolder(for: platform)]) }
        prepared = await BuildModel.preparedParts()
    }
}

/// What was compiled earlier, by project.
struct CompiledStorageView: View {
    @State private var parts: [BuildCache.Part]?
    @State private var asksToClear = false
    @ObservedObject private var icons = ProjectIcons.shared

    var body: some View {
        List {
            if let parts, !parts.isEmpty {
                ForEach(projects, id: \.self) { project in
                    let own = parts.filter { $0.project == project }
                    Section {
                        ForEach(own) { part in
                            StorageRow(title: part.name.isEmpty ? "Other files" : part.name, text: part.platform, size: part.size)
                                .swipeActions {
                                    Button("Delete", role: .destructive) {
                                        BuildModel.deleteCompiled(part)
                                        Task { await load() }
                                    }
                                    .disabled(BuildModel.isBusy)
                                }
                        }
                    } header: { Text("\(project.isEmpty ? "From earlier versions" : icons.titles[project] ?? project) · \(own.reduce(0) { $0 + $1.size }.fileSize)") }
                }
                Section { Button("Clear Saved Build Files", role: .destructive) { asksToClear = true }.disabled(BuildModel.isBusy) } footer: {
                    Text("Builds are quick because these are used again. PocketBuild keeps up to \((BuildCache.standardLimit).fileSize) and removes the ones that weren't used for the longest time.")
                }
            }
        }
        .overlay {
            if let parts { if parts.isEmpty { ContentUnavailableView("No Saved Build Files", systemImage: "square.stack.3d.up", description: Text("They show up here after a build.")) } } else { ProgressView() }
        }
        .navigationTitle("Saved Build Files")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Clear the saved build files?", isPresented: $asksToClear) {
            Button("Clear", role: .destructive) {
                BuildModel.clearCompiled()
                Task { await load() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your projects, SDKs and IPAs stay. PocketBuild makes these files again when it needs them, so the next build of each project takes longer once.") }
    }

    /// The largest first, and the ones without a name last.
    private var projects: [String] {
        let sizes = Dictionary(grouping: parts ?? [], by: \.project).mapValues { $0.reduce(0) { $0 + $1.size } }
        return sizes.keys.sorted { $0.isEmpty == $1.isEmpty ? (sizes[$0] ?? 0, $1) > (sizes[$1] ?? 0, $0) : $1.isEmpty }
    }

    private func load() async { parts = await BuildModel.compiledParts() }
}

/// What PocketBuild needs for macros, and the ones it made.
struct MacroStorageView: View {
    @State private var tools = 0
    @State private var made: [(name: String, size: Int)] = []
    @State private var asksToDelete = false

    /// Apple's and Swift's own macros are libraries in PocketBuild, such as libSwiftUIMacros.
    private static let included = ((try? FileManager.default.contentsOfDirectory(atPath: Bundle.main.bundleURL.appendingPathComponent("Frameworks").path)) ?? [])
        .filter { $0.hasPrefix("lib") && $0.hasSuffix("Macros.dylib") && !$0.hasSuffix("SyntaxMacros.dylib") }.map { String($0.dropFirst(3).dropLast(12)) }
        .map { $0 == "Swift" ? "Swift standard library" : $0 }.sorted()

    var body: some View {
        List {
            Section {
                StorageRow(title: "Macro tools", text: tools == 0 ? "Not downloaded" : "Downloaded once, for all projects", size: tools)
                if tools > 0 { Button("Delete Macro Tools", role: .destructive) { asksToDelete = true }.disabled(BuildModel.isBusy) }
            } header: { Text("Tools") } footer: { Text("Macros are small programs that write code during a build. PocketBuild needs these tools to make the ones that packages bring along.") }
            if !made.isEmpty {
                Section {
                    ForEach(made, id: \.name) { StorageRow(title: $0.name, size: $0.size) }
                    Button("Clear Made Macros", role: .destructive) {
                        BuildModel.clearMacros()
                        Task { await load() }
                    }
                    .disabled(BuildModel.isBusy)
                } header: { Text("Made for your projects") } footer: { Text("PocketBuild makes them again when a project needs them.") }
            }
            Section {
                ForEach(Self.included, id: \.self) { Text($0) }
            } header: { Text("Included in PocketBuild") } footer: { Text("These are part of the app, so they don't take up extra space.") }
        }
        .navigationTitle("Macros")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Delete the macro tools?", isPresented: $asksToDelete) {
            Button("Delete", role: .destructive) {
                BuildModel.deleteMacroTools()
                Task { await load() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Projects that need them ask you to download them again.") }
    }

    private func load() async {
        tools = await BuildModel.size(of: MacroKit.place.map { [$0] } ?? [])
        made = await BuildModel.madeMacros()
    }
}
