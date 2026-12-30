import ProjectImporter
import SwiftUI

/// Which page is open, so that one can lead to another.
@MainActor
final class Navigator: ObservableObject {
    enum Page { case projects, ipas, settings }
    @Published var page = Page.projects { didSet { isSelecting = false } }
    /// Whether the open page is for choosing several things at once. That ends when someone goes to another page.
    @Published var isSelecting = false
    /// The project that's open, if there is one.
    @Published var path: [SavedProject] = []

    func open(_ project: SavedProject) { (path, page) = ([project], .projects) }
}

/// The three pages, with a menu at the bottom.
struct RootView: View {
    @StateObject private var navigator = Navigator()

    var body: some View {
        TabView(selection: $navigator.page) {
            ProjectListView().tabItem { Label("Projects", systemImage: "hammer") }.tag(Navigator.Page.projects)
            IPAListView().tabItem { Label("IPAs", systemImage: "shippingbox") }.tag(Navigator.Page.ipas)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(Navigator.Page.settings)
        }
        .environmentObject(navigator)
    }
}

/// The title of a page with its logo, and buttons on the same line.
struct PageHeader<Buttons: View>: View {
    let title: String, icon: String
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.largeTitle.bold()).lineLimit(1)
            Image(systemName: icon).font(.title2.bold()).foregroundStyle(.tint)
            Spacer()
            buttons()
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 60)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// Buttons in one glass capsule, like in the Files app.
struct HeaderButtons<Content: View>: View {
    /// Words need less room than icons.
    var isText = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let row = HStack(spacing: isText ? 16 : 20) { content() }.font(isText ? .subheadline : .title3).lineLimit(1).tint(.primary)
            .padding(.horizontal, isText ? 14 : 16).frame(height: isText ? 34 : 44)
        if #available(iOS 26.0, *) {
            row.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            row.background(.regularMaterial, in: Capsule())
        }
    }
}

struct SearchField: View {
    let title: String
    @Binding var text: String
    let onClose: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(title, text: $text).focused($isFocused).autocorrectionDisabled()
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(.quaternary, in: Capsule())
            Button("Cancel") { text = ""; onClose() }
        }
        .padding(.horizontal, 20).padding(.bottom, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .onAppear { isFocused = true }
    }
}

/// The app's own icon, or PocketBuild's hammer if it has none.
struct AppIcon: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        if let image {
            // The ones for Apple TV are wide.
            let isWide = image.size.width > image.size.height * 1.2
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: size * (isWide ? 0.06 : 0.225)))
                .frame(width: size, height: size)
        } else {
            Image(systemName: "hammer").font(.system(size: size * 0.45)).foregroundStyle(.tint)
                .frame(width: size, height: size)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: size * 0.225))
        }
    }
}

/// The one thing that most people want to do on a page.
struct BigButtonLabel: View {
    let title: String, icon: String

    // A label would line up with the ones in other rows instead of being in the middle.
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(title)
        }
        .bold().frame(maxWidth: .infinity).padding(.vertical, 4)
    }
}

extension View {
    /// For the large blue button, which isn't in a box like other rows.
    func bigButton() -> some View {
        buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}

/// An app in a list.
struct AppRow: View {
    let image: UIImage?
    let title: String, text: String
    /// What it's for, if that isn't clear from the rest.
    var platform: Platform?

    var body: some View {
        HStack(spacing: 14) {
            AppIcon(image: image, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1)
                    if let platform {
                        Image(systemName: platform == .appleTV ? "appletv" : "iphone").font(.caption).foregroundStyle(.secondary).accessibilityLabel(platform.name)
                    }
                }
                Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        // Lines go all the way, not only under the text.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// Stops something that takes a while.
struct CancelSection: View {
    let title: String
    let isCancelling: Bool
    let onCancel: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive) { onCancel() } label: { BigButtonLabel(title: isCancelling ? "Stopping…" : title, icon: "xmark") }
                .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule).tint(.red).disabled(isCancelling)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        } footer: { if isCancelling { Text("It finishes the part it's working on first.") } }
    }
}

/// A link that leaves the app.
struct ExternalLink: View {
    let title: String, address: URL

    var body: some View {
        Link(destination: address) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }
        }
    }
}

/// Something with an icon and a name, at the top of a page.
struct AppHero: View {
    let image: UIImage?
    let title: String, text: String
    /// How far something is, from 0 to 1.
    var fraction: Double?

    var body: some View {
        VStack(spacing: 6) {
            AppIcon(image: image, size: 92).padding(.bottom, 6)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(text).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let fraction { ProgressView(value: fraction).tint(.blue).padding(.top, 10).padding(.horizontal, 16) }
        }
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}

/// One part of something that takes a while.
struct StepRow: View {
    enum State { case waiting, working, done, failed }
    let title: String
    var text = ""
    let state: State

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(state == .waiting ? Color.secondary : Color.primary)
                if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        } icon: {
            switch state {
            case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
            case .working: ProgressView()
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
    }
}

extension Date {
    /// Such as "Today, 9:32".
    var short: String {
        let time = formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(self) { return "Today, " + time }
        if Calendar.current.isDateInYesterday(self) { return "Yesterday, " + time }
        return formatted(date: .abbreviated, time: .omitted)
    }
}

extension Double {
    /// Such as "1 min 27 s".
    var duration: String {
        let seconds = Int(rounded())
        return seconds < 60 ? "\(max(1, seconds)) s" : "\(seconds / 60) min \(seconds % 60) s"
    }
}

extension SavedProject {
    /// Its name as the person who made it writes it.
    @MainActor var title: String { ProjectIcons.shared.titles[name] ?? name }
}

/// The icons and names of the projects. Finding those means reading the project, so each is kept.
@MainActor
final class ProjectIcons: ObservableObject {
    static let shared = ProjectIcons()
    @Published private(set) var images: [String: UIImage] = [:]
    @Published private(set) var titles = UserDefaults.standard.dictionary(forKey: "Project titles") as? [String: String] ?? [:]
    private var known: Set<String> = []
    private var isLooking = false

    private nonisolated static var folder: URL { URL.cachesDirectory.appendingPathComponent("Icons") }
    private nonisolated static func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".png") }

    func look(for projects: [SavedProject]) async {
        guard !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        for project in projects where !known.contains(project.name) {
            // A build needs all the memory it can get.
            guard !BuildModel.isBusy else { return }
            if titles[project.name] == nil, let found = await Task.detached(priority: .utility, operation: { ProjectImporter.findProjects(in: project.folder).first }).value {
                setTitle(from: found, for: project.name)
            }
            let file = Self.file(project.name)
            let data = await Task.detached(priority: .utility) { () -> Data? in
                // An empty file means that there's none.
                if let data = try? Data(contentsOf: file) { return data }
                try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                // Written first, so that a project that can't be read is only tried once.
                try? Data().write(to: file)
                guard let project = ProjectImporter.findProjects(in: project.folder).first.map({ ($0, project.folder) }),
                      let plan = try? ProjectImporter.plans(for: project.0, importedFolder: project.1).first else { return nil }
                return plan.icon(importedFolder: project.1)
            }.value
            set(data, for: project.name)
        }
    }

    /// GitHub names are often in small letters, so this uses the Xcode project's name if it's the same apart from that.
    func setTitle(from file: URL, for name: String) {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let own = file.deletingPathExtension().lastPathComponent, title = plain(own) == plain(name) ? own : name
        guard titles[name] != title else { return }
        titles[name] = title
        UserDefaults.standard.set(titles, forKey: "Project titles")
    }

    func set(_ data: Data?, for name: String) {
        known.insert(name)
        images[name] = data.flatMap { UIImage(data: $0) }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? (data ?? Data()).write(to: Self.file(name))
    }

    func forget(_ name: String) {
        known.remove(name)
        images[name] = nil
        titles[name] = nil
        UserDefaults.standard.set(titles, forKey: "Project titles")
        try? FileManager.default.removeItem(at: Self.file(name))
    }
}
