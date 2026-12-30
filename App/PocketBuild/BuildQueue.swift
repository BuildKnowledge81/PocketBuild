import ProjectBuilder
import ProjectImporter
import SwiftUI

/// Builds apps one after another. Every project is built through this, so that two builds never run at the same time.
@MainActor
final class BuildQueue: ObservableObject {
    static let shared = BuildQueue()
    private static let key = "Queue"

    @Published private(set) var list = BuildList(saved: UserDefaults.standard.data(forKey: key)) {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.key) }
    }
    @Published private(set) var isRunning = false
    /// Whether someone asked to stop. That can take a moment.
    @Published private(set) var isStopping = false
    /// The project that's being built.
    @Published private(set) var model: BuildModel?

    func add(_ plan: BuildPlan, of project: SavedProject, isNext: Bool = false) { list.add(project.name, plan.target, plan.platform, isNext: isNext) }
    func state(of plan: BuildPlan?, in project: SavedProject) -> QueuedApp.State? { plan.flatMap { list.state(of: project.name, $0.target, $0.platform) } }

    func remove(_ ids: Set<UUID>) { list.remove(ids) }
    func remove(projects: Set<String>) { list.remove(projects: projects) }
    func move(from places: IndexSet, to place: Int) { list.moveWaiting(from: places, to: place) }
    func retry(_ app: QueuedApp) { list.retry(app.id) }
    func removeFinished() { list.removeFinished() }
    func removeAll() { if !isRunning { list = BuildList() } }

    func start() {
        guard !isRunning, !list.waiting.isEmpty else { return }
        (isRunning, isStopping) = (true, false)
        list.removeFinished()
        Task { await run() }
    }

    /// Gets the newer version of a project from GitHub, and then builds the app that was chosen.
    func update(_ model: BuildModel, to commit: String) async {
        let app = model.plan
        await model.install(commit)
        // It may have been cancelled, or have failed. The project's page says why.
        guard model.update == .current, !model.isBuilding, let app, model.select(app.target, app.platform), let plan = model.plan else { return }
        // The queue downloads missing packages first, and those can be what's in the way.
        guard !plan.downloads.isEmpty || model.obstacle == nil else { return }
        add(plan, of: model.project, isNext: true)
        start()
    }

    /// The one that's being built goes back to the ones that are waiting.
    func stop() {
        guard isRunning else { return }
        isStopping = true
        model?.cancel()
    }

    private func run() async {
        // An update of PocketBuild doesn't go through the queue.
        while BuildModel.isBusy || SelfUpdate.shared.isWorking, !isStopping { try? await Task.sleep(for: .milliseconds(300)) }
        BackgroundBuild.shared.startQueue()
        while !isStopping, let app = list.begin() {
            BackgroundBuild.shared.setPlace(list.finished.count, of: list.apps.count)
            await build(app)
            model = nil
        }
        let finished = list.finished, wasCancelled = isStopping || finished.isEmpty
        BackgroundBuild.shared.finishQueue(!wasCancelled && !finished.contains { $0.state == .failed }, isCancelled: wasCancelled)
        (isRunning, isStopping) = (false, false)
    }

    private func build(_ app: QueuedApp) async {
        let folder = ProjectLibrary.root.appendingPathComponent(app.project)
        func fail(_ reason: String) { list.finish(app.id, record: nil, problem: reason) }
        guard FileManager.default.fileExists(atPath: folder.path) else { return fail("The project was deleted") }
        // The project's page has the same one while it's open, so it shows how the build is going.
        let model = BuildModel.model(for: SavedProject(folder: folder.standardizedFileURL))
        self.model = model
        // It may be getting an update or its packages.
        while model.isBuilding, !isStopping { try? await Task.sleep(for: .milliseconds(300)) }
        BackgroundBuild.shared.start("Building \(model.project.title)")
        if !model.hasRead { await model.load() }
        guard !isStopping else { return list.putBack(app.id) }
        guard model.select(app.target, app.platform) else { return fail(model.problem ?? "\(app.target) isn't in the project anymore") }
        if model.plan?.downloads.isEmpty == false {
            BackgroundBuild.shared.update(0, step: "Downloading packages")
            await model.download()
            if isStopping { return list.putBack(app.id) }
            if model.phase == .failed { return fail(model.failure?.message ?? "The packages couldn't be downloaded") }
            guard model.select(app.target, app.platform) else { return fail("\(app.target) isn't in the project anymore") }
            // Someone cancelled the download on the project's page.
            if model.plan?.downloads.isEmpty == false { return list.cancelled(app.id) }
        }
        if let obstacle = model.obstacle { return fail(obstacle) }
        await model.build()
        switch model.phase {
        case .finished: list.finish(app.id, record: model.lastBuild?.id, problem: nil)
        case .failed: list.finish(app.id, record: model.lastBuild?.id, problem: model.failure?.message ?? "The build failed")
        default: if isStopping { list.putBack(app.id) } else { list.cancelled(app.id) }
        }
    }
}

/// The apps that are being built, wait for that, or are finished.
struct QueueView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var queue = BuildQueue.shared
    @ObservedObject private var icons = ProjectIcons.shared
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            Page { header } content: { apps.overlay { empty } }
                .navigationTitle("Queue")
                .sheet(isPresented: $isAdding) { QueueProjectsView() }
        }
    }

    private var header: some View {
        PageHeader(title: "Queue", icon: "list.number") {
            HeaderButtons(isText: true) {
                Button("Add") { isAdding = true }
                if queue.isRunning {
                    Button(queue.isStopping ? "Stopping…" : "Stop") { queue.stop() }.bold().disabled(queue.isStopping)
                } else {
                    Button("Start") { queue.start() }.bold().disabled(queue.list.waiting.isEmpty)
                }
            }
        }
    }

    private var apps: some View {
        List {
            if let app = queue.list.working {
                Section {
                    Button { open(app) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            if let model = queue.model { WorkingRow(model: model, image: icons.images[app.project], title: title(of: app), platform: app.platform) } else { row(app, "Starting") }
                        }
                    }
                    .tint(.primary)
                } header: { Text("Building now") } footer: { BackgroundNote() }
            }
            if !queue.list.waiting.isEmpty {
                Section {
                    ForEach(queue.list.waiting) { app in
                        Button { open(app) } label: { row(app, "Waiting") }.tint(.primary)
                            .swipeActions { Button("Remove", role: .destructive) { queue.remove([app.id]) } }
                    }
                    .onMove { queue.move(from: $0, to: $1) }
                } header: { Text(queue.isRunning ? "Up next" : "Waiting") } footer: { Text("Swipe to remove an app, or hold and drag it to change the order.") }
            }
            if !queue.list.finished.isEmpty {
                Section("Finished") {
                    ForEach(queue.list.finished) { app in
                        finished(app).swipeActions {
                            Button("Remove", role: .destructive) { queue.remove([app.id]) }
                            if app.state == .failed { Button("Try Again") { queue.retry(app) }.tint(.blue) }
                        }
                    }
                    Button("Clear Finished") { queue.removeFinished() }
                }
            }
        }
    }

    /// Leads to the IPA, or to the log of what went wrong.
    @ViewBuilder private func finished(_ app: QueuedApp) -> some View {
        let label = HStack {
            row(app, app.state == .done ? "Ready to share" : app.note)
            Spacer()
            Image(systemName: app.state == .done ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(app.state == .done ? Color.green : Color.red)
        }
        if let id = app.record, let record = BuildHistory(project: app.project).records.first(where: { $0.id == id }) {
            NavigationLink { BuildDetailView(name: app.project, record: record) } label: { label }
        } else { Button { open(app) } label: { label }.tint(.primary) }
    }

    private func row(_ app: QueuedApp, _ text: String) -> some View { AppRow(image: icons.images[app.project], title: title(of: app), text: text, platform: app.platform) }

    /// A project can have several apps.
    private func title(of app: QueuedApp) -> String {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let name = icons.titles[app.project] ?? app.project
        return plain(app.target).hasPrefix(plain(name)) ? app.target : "\(name) (\(app.target))"
    }

    private func open(_ app: QueuedApp) {
        if let project = library.projects.first(where: { $0.name == app.project }) { navigator.open(project) }
    }

    @ViewBuilder private var empty: some View {
        if queue.list.apps.isEmpty {
            ContentUnavailableView {
                Label("Nothing in the Queue", systemImage: "list.number")
            } description: {
                Text("Add apps here to build them one after another. You can also hold Build on a project's page.")
            } actions: {
                Button("Add Apps") { isAdding = true }.buttonStyle(.borderedProminent)
            }
        }
    }
}

/// How the app that's being built is doing.
private struct WorkingRow: View {
    @ObservedObject var model: BuildModel
    let image: UIImage?
    let title: String, platform: Platform

    var body: some View {
        AppRow(image: image, title: title, text: text, platform: platform)
        ProgressBar(fraction: model.phase == .building ? model.fraction ?? 0 : 0)
    }

    private var text: String {
        switch model.phase {
        case .downloading: model.progress.isEmpty ? "Downloading packages" : model.progress
        case .building: [model.steps.text, model.timeLeft ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        default: "Starting"
        }
    }
}

/// Chooses apps for the queue, from all projects.
private struct QueueProjectsView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @ObservedObject private var icons = ProjectIcons.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(library.projects, id: \.id) { project in
                NavigationLink { QueueAppsView(project: project) } label: { AppRow(image: icons.images[project.name], title: project.title, text: "Choose what to build") }
            }
            .overlay { if library.projects.isEmpty { ContentUnavailableView("No Projects", systemImage: "shippingbox", description: Text("Import a project first.")) } }
            .navigationTitle("Add to Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// The apps of one project.
private struct QueueAppsView: View {
    @StateObject private var model: BuildModel
    @ObservedObject private var queue = BuildQueue.shared
    @State private var isLoaded = false

    init(project: SavedProject) { _model = StateObject(wrappedValue: BuildModel.model(for: project)) }

    var body: some View {
        List {
            if let problem = model.problem { Text(problem).foregroundStyle(.red) }
            ForEach(model.plans.indices, id: \.self) { number in
                let plan = model.plans[number], state = queue.state(of: plan, in: model.project), obstacle = model.obstacle(for: plan)
                Button {
                    if state == .waiting { queue.remove(Set(queue.list.waiting.filter { $0.project == model.project.name && $0.target == plan.target && $0.platform == plan.platform }.map(\.id))) }
                    else { queue.add(plan, of: model.project) }
                } label: {
                    HStack {
                        AppRow(image: nil, title: plan.target, text: obstacle ?? (state == .working ? "Building now" : state == .waiting ? "In the queue" : "Tap to add"), platform: plan.platform, showsIcon: false)
                        Spacer()
                        Image(systemName: state == nil ? "plus.circle" : "checkmark.circle.fill").font(.title3).foregroundStyle(.tint)
                    }
                }
                .tint(.primary).disabled(state == .working || (obstacle != nil && state == nil))
            }
        }
        .overlay { if !isLoaded, model.plans.isEmpty { ProgressView() } }
        .navigationTitle(model.project.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model.plans.isEmpty, !model.isBuilding { await model.load() }
            isLoaded = true
        }
    }
}
