import ProjectBuilder
import ProjectImporter
import SwiftUI

/// Gets a newer PocketBuild from GitHub and builds it. It has a copy of the code of its own, apart from the projects.
@MainActor
final class SelfUpdate: ObservableObject {
    static let shared = SelfUpdate()

    enum State: Equatable { case unknown, checking, current, available }
    enum Stage: Equatable { case waiting, downloading, building, ready, failed }

    @Published private(set) var state = State.unknown
    @Published private(set) var stage = Stage.waiting
    @Published private(set) var newest = ""
    @Published private(set) var progress = ""
    @Published private(set) var problem: String?
    /// What's new in each version, the newest first. The last answer is kept for when there's no internet.
    @Published private(set) var releases = Release.read(UserDefaults.standard.string(forKey: changelogKey) ?? "")
    private static let changelogKey = "Changelog"
    /// The versions after this one.
    var newReleases: [Release] { releases.filter { $0.isNewer(than: Self.current) } }
    @Published private(set) var model: BuildModel?
    private var commit = ""
    private var lastCheck = Date.distantPast
    private var isChecking = false
    private var download: Task<Void, Error>?
    private var isCancelled = false

    static let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    static let page = URL(string: location)!
    private static let location = "https://github.com/BuildKnowledge81/PocketBuild", branch = "main"
    nonisolated static var place: URL { URL.applicationSupportDirectory.appendingPathComponent("Update") }
    private static var folder: URL { place.appendingPathComponent("PocketBuild") }
    var isWorking: Bool { stage == .downloading || stage == .building }

    /// - Parameter isQuiet: for when nobody asked, so that being offline isn't a problem.
    func check(isQuiet: Bool = false) async {
        guard !isChecking, !isWorking else { return }
        isChecking = true
        defer { isChecking = false }
        let before = state
        // An update that was already found stays on the screen, and so does the reason if it stopped.
        if !isQuiet || before != .available { (state, problem) = (.checking, nil) }
        do {
            let found = try await RepositoryImporter.branches(of: Self.location, token: nil)
            guard let commit = found.branches.first(where: { $0.name == Self.branch })?.commit else { throw ImportError("PocketBuild's page has no branch named \(Self.branch)") }
            let source = ProjectSource(location: Self.location, branch: Self.branch, commit: commit)
            guard let version = await RepositoryImporter.appVersion(of: source, project: "App/PocketBuild.xcodeproj", target: "PocketBuild", token: nil) else {
                throw ImportError("GitHub didn't say which version is the newest. Try again later")
            }
            // It may have been started in the meantime.
            guard !isWorking else { return }
            lastCheck = Date()
            if commit != self.commit { (stage, problem) = (.waiting, nil) }
            (self.commit, newest) = (commit, version)
            state = version.compare(Self.current, options: .numeric) == .orderedDescending ? .available : .current
            if releases.first?.version != version, let data = await RepositoryImporter.file("CHANGELOG.md", of: source, token: nil) {
                let text = String(decoding: data, as: UTF8.self)
                releases = Release.read(text)
                UserDefaults.standard.set(text, forKey: Self.changelogKey)
            }
        } catch {
            guard !isWorking else { return }
            state = isQuiet ? before : .unknown
            if !isQuiet { problem = Self.describe(error) }
        }
    }

    /// Checks when PocketBuild is opened, but not again and again. One that's ready to install isn't replaced.
    func checkSometimes() async {
        guard stage != .ready, Date().timeIntervalSince(lastCheck) > 15 * 60 else { return }
        await check(isQuiet: true)
    }

    func start() async {
        guard state == .available, !isWorking else { return }
        guard !BuildModel.isBusy, !BuildQueue.shared.isRunning else { (stage, problem) = (.failed, "Another project is being built. Wait until it's finished, and try again."); return }
        (stage, problem, progress, model, isCancelled) = (.downloading, nil, "", nil, false)
        do {
            let folder = Self.folder, source = ProjectSource(location: Self.location, branch: Self.branch, commit: commit)
            let work = Task.detached(priority: .userInitiated) { [weak self] in
                let files = FileManager.default
                try files.createDirectory(at: Self.place, withIntermediateDirectories: true)
                // It can be downloaded again.
                var place = Self.place, values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? place.setResourceValues(values)
                guard ProjectSource.read(from: folder)?.commit != source.commit else { return }
                let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? files.removeItem(at: temporary) }
                let new = temporary.appendingPathComponent("Project")
                _ = try await RepositoryImporter.download(source, to: new, token: nil) { text in Task { @MainActor in self?.progress = text } }
                try Task.checkCancellation()
                if files.fileExists(atPath: folder.path) { try RepositoryImporter.replace(folder, with: new) } else { try files.moveItem(at: new, to: folder) }
            }
            download = work
            try await work.value
            let model = BuildModel.model(for: SavedProject(folder: folder))
            (self.model, stage) = (model, .building)
            await model.build()
            stage = model.ipa != nil ? .ready : isCancelled ? .waiting : .failed
        } catch where isCancelled {
            stage = .waiting
        } catch {
            (stage, problem) = (.failed, Self.describe(error))
        }
    }

    /// For when its files are gone.
    func forget() { if !isWorking { (stage, model, problem, progress) = (.waiting, nil, nil, "") } }

    func cancel() {
        isCancelled = true
        download?.cancel()
        model?.cancel()
    }

    /// Deletes the IPAs of PocketBuild itself, the first time that a new version runs. By then it's installed, so they only take up space.
    /// - Parameter projects: the names of the projects that still exist.
    static func deleteInstalled(projects: Set<String>) async {
        let key = "cleanedUpAfter", library = IPALibrary.shared
        guard UserDefaults.standard.string(forKey: key) != current else { return }
        await library.load()
        // A newer one may still be waiting to be installed.
        let old = library.ipas.filter { $0.app.bundleID == "com.pocketbuild.app" && $0.app.version.compare(current, options: .numeric) != .orderedDescending }
        do {
            try library.delete(old, projects: projects)
            UserDefaults.standard.set(current, forKey: key)
        } catch {} // It's tried again the next time.
    }

    private static func describe(_ error: Error) -> String { (error as? ImportError).map { "\($0)" } ?? error.localizedDescription }
}

/// Shows how an update of PocketBuild is going.
struct UpdateView: View {
    @ObservedObject private var update = SelfUpdate.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let model = update.model { UpdateSteps(update: update, model: model) } else {
                    List {
                        Section { AppHero(image: UpdateSteps.icon, title: UpdateSteps.title(update), text: update.stage == .failed ? "The update stopped" : "Downloading") }
                        if let problem = update.problem { Section { Text(problem).foregroundStyle(.red) } }
                        Section {
                            StepRow(title: "Get the new version", text: update.progress, state: update.stage == .failed ? .failed : .working)
                            StepRow(title: "Build it on this iPhone", state: .waiting)
                            StepRow(title: "Share it to your signing app", state: .waiting)
                        }
                        if update.stage == .downloading { CancelSection(title: "Cancel Update", isCancelling: false) { update.cancel() } }
                        if update.stage == .failed {
                            Section { Button { Task { await update.start() } } label: { BigButtonLabel(title: "Try Again", icon: "arrow.clockwise") }.bigButton() }
                        }
                        ReleaseSections(releases: update.newReleases)
                    }
                }
            }
            .navigationTitle("Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(update.isWorking ? "Hide" : "Done") { dismiss() } }
        }
        .task { if update.stage == .waiting { await update.start() } }
        // Only after cancelling, because it starts by itself.
        .onChange(of: update.stage) { _, stage in if stage == .waiting { dismiss() } }
    }
}

private struct UpdateSteps: View {
    @ObservedObject var update: SelfUpdate
    @ObservedObject var model: BuildModel
    @State private var showsLog = false

    static let icon = Bundle.main.path(forResource: "AppIcon60x60@3x", ofType: "png").flatMap { UIImage(contentsOfFile: $0) }
    static func title(_ update: SelfUpdate) -> String { "\(SelfUpdate.current) → \(update.newest)" }

    var body: some View {
        List {
            Section {
                AppHero(image: Self.icon, title: Self.title(update), text: text, fraction: update.stage == .failed ? nil : model.fraction ?? 0)
            }
            if update.stage == .failed { FailureSection(model: model) }
            Section {
                StepRow(title: "Get the new version", text: "From GitHub", state: .done)
                StepRow(title: "Build it on this iPhone", text: update.stage == .ready ? "Took \(model.seconds.duration)" : model.steps.text,
                        state: update.stage == .ready ? .done : update.stage == .failed ? .failed : .working)
                StepRow(title: update.stage == .ready ? "Ready to share it to your signing app" : "Share it to your signing app",
                        text: update.stage == .ready ? "Then install it over this one" : "", state: update.stage == .ready ? .done : .waiting)
            } footer: { if update.stage == .building { BackgroundNote() } }
            if update.stage == .building { CancelSection(title: "Cancel Update", isCancelling: model.isCancelling) { update.cancel() } }
            if let ipa = model.ipa, update.stage == .ready {
                Section {
                    ShareLink(item: ipa) { BigButtonLabel(title: "Share Update", icon: "square.and.arrow.up") }.bigButton()
                } footer: { Text("Your projects, SDKs and IPAs stay when you install it over this version. Don't delete PocketBuild first. The new version deletes this IPA when you open it.") }
            }
            if update.stage == .failed {
                Section { Button { Task { await update.start() } } label: { BigButtonLabel(title: "Try Again", icon: "arrow.clockwise") }.bigButton() }
            }
            ReleaseSections(releases: update.newReleases)
            LogSection(model: model, showsLog: $showsLog)
        }
        .appPage()
    }

    private var text: String {
        switch update.stage {
        case .ready: "Ready to install"
        case .failed: "The update stopped"
        default: model.timeLeft ?? "Building"
        }
    }
}
