import ProjectImporter
import SwiftUI

/// Which page is open, so that one can lead to another.
@MainActor
final class Navigator: ObservableObject {
    enum Page { case projects, queue, ipas, settings }
    @Published var page = Page.projects { didSet { isSelecting = false } }
    /// Whether the open page is for choosing several things at once. That ends when someone goes to another page.
    @Published var isSelecting = false
    /// The project that's open, if there is one.
    @Published var path: [SavedProject] = []

    func open(_ project: SavedProject) { (path, page) = ([project], .projects) }
}

/// The pages, with a menu at the bottom. The queue is only there when something is in it.
struct RootView: View {
    @StateObject private var navigator = Navigator()
    @ObservedObject private var queue = BuildQueue.shared

    var body: some View {
        TabView(selection: $navigator.page) {
            ProjectListView().tabItem { Label("Projects", systemImage: "hammer") }.tag(Navigator.Page.projects)
            // It stays while someone is looking at it, so that removing the last app doesn't take them somewhere else.
            if !queue.list.apps.isEmpty || navigator.page == .queue {
                QueueView().tabItem { Label("Queue", systemImage: "list.number") }.tag(Navigator.Page.queue).badge(queue.list.open)
            }
            IPAListView().tabItem { Label("IPAs", systemImage: "shippingbox") }.tag(Navigator.Page.ipas)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(Navigator.Page.settings)
        }
        .environmentObject(navigator)
        .scrollDismissesKeyboard(.immediately)
        .background { KeyboardCloser() }
    }
}

/// Closes the keyboard when someone taps anywhere outside of a text field, also in sheets.
private struct KeyboardCloser: UIViewRepresentable {
    final class Watcher: UIView, UIGestureRecognizerDelegate {
        private var tap: UITapGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let tap { tap.view?.removeGestureRecognizer(tap) }
            guard let window else { return }
            let new = UITapGestureRecognizer(target: self, action: #selector(close))
            // What was tapped still gets the tap.
            new.cancelsTouchesInView = false
            new.delegate = self
            window.addGestureRecognizer(new)
            tap = new
        }

        @objc private func close() { tap?.view?.endEditing(true) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextInput { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Watcher, context: Context) {}
}

/// One of the main pages: a header that stays in place, with a list below it. As a part of the list's edge, the header made
/// the list jump when it was pulled down.
struct Page<Header: View, Content: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            header()
            // Pages that fit on the screen don't move.
            content().scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// The name of a list, with a way to choose everything in it.
struct ListTitle: View {
    let title: String, isSelecting: Bool, hasAll: Bool
    let onSelectAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            if isSelecting {
                Button { onSelectAll() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: hasAll ? "checkmark.circle.fill" : "circle").font(.title3)
                        Text("Select All")
                    }
                }
                .font(.subheadline).buttonStyle(.borderless)
            }
        }
        .padding(.bottom, isSelecting ? 6 : 0)
    }
}

extension View {
    /// Lists also mark a row that was only opened, and keep it marked.
    func forgetsSelection<ID: Hashable>(_ selected: Binding<Set<ID>>, unless isSelecting: Bool) -> some View {
        onChange(of: selected.wrappedValue) { _, new in if !isSelecting, !new.isEmpty { selected.wrappedValue = [] } }
            .onChange(of: isSelecting) { _, new in if !new { selected.wrappedValue = [] } }
    }
}

/// A bar that's round at both ends.
struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { place in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.blue).frame(width: max(place.size.height, place.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .animation(.linear(duration: 0.3), value: fraction)
        .accessibilityLabel("\(Int(fraction * 100))%")
    }
}

/// The title of a page with its logo, and buttons on the same line.
struct PageHeader<Buttons: View>: View {
    let title: String, icon: String
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.largeTitle.bold()).lineLimit(1)
            Image(systemName: icon).font(.title2.bold()).foregroundStyle(.tint)
            Spacer(minLength: 5)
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
            Button("Cancel") {
                // First, so that the keyboard doesn't wait until the field is gone.
                isFocused = false
                text = ""
                onClose()
            }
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
    /// For pages about one app. There's less space between the parts, so that a build fits on the screen, and then the page doesn't move.
    func appPage() -> some View {
        listSectionSpacing(14).contentMargins(.top, 4, for: .scrollContent).scrollBounceBehavior(.basedOnSize)
    }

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
    var showsIcon = true

    var body: some View {
        HStack(spacing: 14) {
            if showsIcon { AppIcon(image: image, size: 44) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if let platform { PlatformLogo(platform: platform) }
                    Text(title).lineLimit(1)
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
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.secondary)
                Spacer()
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
            // The steps need more of the screen than the icon.
            AppIcon(image: image, size: fraction == nil ? 92 : 76).padding(.bottom, 6)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(text).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.center)
            // iOS cuts off the corners at the bottom, so the bar has to stay away from them.
            if let fraction { ProgressBar(fraction: fraction).padding(.top, 10).padding(.horizontal, 16).padding(.bottom, 14) }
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

extension String {
    /// A version with a v in front, such as "v1.2". Without a version it stays empty.
    var withV: String { isEmpty || lowercased().hasPrefix("v") ? self : "v" + self }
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

    /// The ones that were found before are there right away. Reading them later would show the list without icons for a moment.
    private init() {
        for file in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "png" {
            guard let data = try? Data(contentsOf: file) else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            known.insert(name)
            images[name] = UIImage(data: data)
        }
    }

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

    func forgetAll() { (known, images, titles) = ([], [:], [:]) }

    func forget(_ name: String) {
        known.remove(name)
        images[name] = nil
        titles[name] = nil
        UserDefaults.standard.set(titles, forKey: "Project titles")
        try? FileManager.default.removeItem(at: Self.file(name))
    }
}
