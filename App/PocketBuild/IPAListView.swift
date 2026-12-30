import ProjectBuilder
import ProjectImporter
import SwiftUI

/// A finished app that's still here.
struct SavedIPA: Identifiable {
    let project: String
    var record: BuildRecord
    let app: AppSummary
    let icon: UIImage?
    let file: URL
    var id: UUID { record.id }

    var size: String { ByteCountFormatter.string(fromByteCount: Int64(record.size), countStyle: .file) }
}

/// The IPAs of all projects, including deleted ones.
@MainActor
final class IPALibrary: ObservableObject {
    static let shared = IPALibrary()
    @Published private(set) var ipas: [SavedIPA] = []
    @Published private(set) var isLoaded = false

    func load() async {
        let found = await Task.detached(priority: .userInitiated) {
            BuildHistory.names.flatMap { name in
                let history = BuildHistory(project: name)
                return history.records.compactMap { record -> (String, BuildRecord, AppSummary, Data?, URL)? in
                    guard let file = history.ipa(of: record) else { return nil }
                    let details = history.app(of: record)
                    let app = details?.app ?? AppSummary(name: file.deletingPathExtension().lastPathComponent, version: record.version, bundleID: "", platform: .iPhone, minimumOS: "")
                    return (name, record, app, details?.icon, file)
                }
            }.sorted { $0.1.date > $1.1.date }
        }.value
        ipas = found.map { SavedIPA(project: $0.0, record: $0.1, app: $0.2, icon: $0.3.flatMap { UIImage(data: $0) }, file: $0.4) }
        isLoaded = true
    }

    func pin(_ ipa: SavedIPA, _ isPinned: Bool) throws {
        defer { Task { await load() } }
        try BuildHistory(project: ipa.project).pin(ipa.record, isPinned)
    }

    /// - Parameter projects: the names of the projects that still exist. Their logs stay in Build History.
    func delete(_ chosen: [SavedIPA], projects: Set<String>) throws {
        defer { Task { await load() } }
        for ipa in chosen {
            let history = BuildHistory(project: ipa.project)
            Self.deleteCopy(of: ipa)
            if projects.contains(ipa.project) { try history.deleteIPA(of: ipa.record) } else { try history.delete(ipa.record) }
        }
        let ids = Set(chosen.map(\.id))
        ipas.removeAll { ids.contains($0.id) }
    }

    /// The newest IPA of each app is also in PocketBuild's folder in the Files app. Without this, deleting wouldn't free any space.
    private static func deleteCopy(of ipa: SavedIPA) {
        let files = FileManager.default, name = ipa.file.deletingPathExtension().lastPathComponent
        for file in (try? files.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "ipa" {
            let size = ((try? files.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue, base = file.deletingPathExtension().lastPathComponent
            if size == ipa.record.size, name == base || name.hasPrefix(base + " "), files.contentsEqual(atPath: file.path, andPath: ipa.file.path) { try? files.removeItem(at: file) }
        }
    }
}

struct IPAListView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @ObservedObject private var ipas = IPALibrary.shared
    @State private var platform: Platform?
    @State private var search = ""
    @State private var isSearching = false
    @State private var isSelecting = false
    @State private var selected: Set<UUID> = []
    @State private var deleting: [SavedIPA] = []
    @State private var asksToDelete = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List(selection: $selected) {
                if let problem { Text(problem).foregroundStyle(.red) }
                ForEach(groups, id: \.title) { group in
                    Section(group.title) { ForEach(group.ipas) { row($0) } }
                }
            }
            .environment(\.editMode, .constant(isSelecting ? EditMode.active : EditMode.inactive))
            .overlay { empty }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    Button(role: .destructive) { ask(toDelete: shown.filter { selected.contains($0.id) }) } label: {
                        Text(selected.isEmpty ? "Delete" : "Delete \(count(selected.count))").bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(.red).disabled(selected.isEmpty)
                    .padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .navigationTitle("IPAs")
            .toolbar(.hidden, for: .navigationBar)
            .alert("Delete \(count(deleting.count))?", isPresented: $asksToDelete) {
                Button("Delete", role: .destructive) {
                    problem = nil
                    do { try ipas.delete(deleting, projects: Set(library.projects.map(\.name))) } catch { problem = error.localizedDescription }
                    setSelecting(false)
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("You can make it again by building the project. Its log stays in Build History, if the project is still here.") }
            .onAppear { Task { await ipas.load() } }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            PageHeader(title: "IPAs", icon: "shippingbox") {
                if isSelecting {
                    HeaderButtons {
                        Button(selected.count == shown.count ? "None" : "All") { selected = selected.count == shown.count ? [] : Set(shown.map(\.id)) }
                        Button("Done") { setSelecting(false) }.bold()
                    }
                } else if !ipas.ipas.isEmpty {
                    HeaderButtons {
                        Button("Select", systemImage: "checkmark.circle") { setSelecting(true) }.labelStyle(.iconOnly)
                        Button("Search", systemImage: "magnifyingglass") { withAnimation { isSearching = true } }.labelStyle(.iconOnly)
                    }
                }
            }
            if isSearching { SearchField(title: "Search IPAs", text: $search) { withAnimation { isSearching = false } } }
            if !ipas.ipas.isEmpty {
                Picker("For", selection: $platform) {
                    Text("All").tag(Platform?.none)
                    ForEach(Platform.allCases, id: \.self) { Text($0.name).tag(Platform?.some($0)) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20).padding(.bottom, 8)
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if ipas.isLoaded, shown.isEmpty {
            if ipas.ipas.isEmpty {
                ContentUnavailableView("No IPAs Yet", systemImage: "shippingbox", description: Text("When a build finishes, its IPA shows up here."))
            } else {
                ContentUnavailableView("Nothing Found", systemImage: "magnifyingglass", description: nil)
            }
        }
    }

    @ViewBuilder private func row(_ ipa: SavedIPA) -> some View {
        if isSelecting { IPARow(ipa: ipa) } else {
            NavigationLink { IPADetailView(ipa: ipa) } label: {
                HStack {
                    IPARow(ipa: ipa)
                    Spacer()
                    // Without a style of its own, tapping anywhere in the row would share.
                    ShareLink(item: ipa.file) { Label("Share IPA", systemImage: "square.and.arrow.up").labelStyle(.iconOnly) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle)
                }
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .swipeActions { Button("Delete") { ask(toDelete: [ipa]) }.tint(.red) }
        }
    }

    private var shown: [SavedIPA] {
        ipas.ipas.filter { ipa in
            (platform == nil || ipa.app.platform == platform)
                && (search.isEmpty || [ipa.app.name, ipa.project, ipa.app.version].contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    private var groups: [(title: String, ipas: [SavedIPA])] {
        let today = shown.filter { Calendar.current.isDateInToday($0.record.date) }, yesterday = shown.filter { Calendar.current.isDateInYesterday($0.record.date) }
        let earlier = shown.filter { ipa in !(today + yesterday).contains { $0.id == ipa.id } }
        return [("Today", today), ("Yesterday", yesterday), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }

    private func count(_ number: Int) -> String { number == 1 ? "1 IPA" : "\(number) IPAs" }

    private func ask(toDelete chosen: [SavedIPA]) { (deleting, asksToDelete) = (chosen, true) }

    private func setSelecting(_ value: Bool) {
        withAnimation { (selected, isSelecting) = ([], value) }
    }
}

private struct IPARow: View {
    let ipa: SavedIPA

    var body: some View {
        HStack(spacing: 14) {
            AppIcon(image: ipa.icon, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(ipa.app.name).lineLimit(1)
                    if ipa.record.isPinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
                }
                Text([ipa.app.version, ipa.app.platform.name, ipa.record.date.short, ipa.size].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Everything about one IPA.
struct IPADetailView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.dismiss) private var dismiss
    @State private var ipa: SavedIPA
    @State private var asksToDelete = false
    @State private var problem: String?

    init(ipa: SavedIPA) { _ipa = State(initialValue: ipa) }

    var body: some View {
        List {
            Section { AppHero(image: ipa.icon, title: ipa.app.name, text: [ipa.app.version, ipa.app.platform.name].filter { !$0.isEmpty }.joined(separator: " · ")) }
            Section { ShareLink(item: ipa.file) { BigButtonLabel(title: "Share IPA", icon: "square.and.arrow.up") }.bigButton() }
            if let problem { Text(problem).foregroundStyle(.red) }
            Section {
                LabeledContent("Built", value: ipa.record.date.formatted(date: .abbreviated, time: .shortened))
                if ipa.record.seconds > 0 { LabeledContent("Build time", value: ipa.record.seconds.duration) }
                LabeledContent("Size", value: ipa.size)
                if !ipa.app.bundleID.isEmpty { LabeledContent("App ID", value: ipa.app.bundleID) }
                if !ipa.app.minimumOS.isEmpty { LabeledContent("Needs", value: "\(ipa.app.platform.system) \(ipa.app.minimumOS) or later") }
            }
            Section {
                if let project = library.projects.first(where: { $0.name == ipa.project }) {
                    Button { navigator.open(project) } label: { LabeledContent("Open Project", value: project.name) }
                }
                NavigationLink("Build Log") { LogView(name: ipa.project, record: ipa.record) }
                Button(ipa.record.isPinned ? "Unpin" : "Pin") {
                    do {
                        try IPALibrary.shared.pin(ipa, !ipa.record.isPinned)
                        if let new = BuildHistory(project: ipa.project).records.first(where: { $0.id == ipa.id }) { ipa.record = new }
                    } catch { problem = error.localizedDescription }
                }
                Button("Delete IPA", role: .destructive) { asksToDelete = true }
            } footer: { Text("PocketBuild keeps the last \(BuildHistory.ipaLimit) IPAs of each project. Pinned ones stay until you delete them.") }
        }
        .navigationTitle(ipa.app.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete this IPA?", isPresented: $asksToDelete) {
            Button("Delete", role: .destructive) {
                do {
                    try IPALibrary.shared.delete([ipa], projects: Set(library.projects.map(\.name)))
                    dismiss()
                } catch { problem = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You can make it again by building the project.") }
    }
}

struct LogView: View {
    let name: String
    let record: BuildRecord
    @State private var log = ""

    var body: some View {
        List { Text(log).font(.caption.monospaced()).textSelection(.enabled) }
            .navigationTitle("Build Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ShareLink(item: BuildHistory(project: name).logFile(of: record)) { Label("Share Log", systemImage: "square.and.arrow.up") } }
            .onAppear { log = BuildHistory(project: name).log(of: record) }
    }
}
