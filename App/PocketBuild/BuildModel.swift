import Foundation
import ProjectBuilder
import ProjectImporter
import SwiftUI

@MainActor
final class BuildModel: ObservableObject {
    @Published private(set) var plans: [BuildPlan] = []
    @Published private(set) var selected = 0
    @Published private(set) var problem: String?
    @Published private(set) var log = ""
    @Published private(set) var isBuilding = false
    /// How far the current download is.
    @Published private(set) var progress = ""
    @Published private(set) var ipa: URL?
    /// How far the build is, from 0 to 1. Nothing if there wasn't one, or if it failed.
    @Published private(set) var fraction: Double?
    @Published private(set) var steps = BuildSteps()

    enum Phase { case idle, downloading, building, finished, failed }
    /// What the project page is about now.
    @Published private(set) var phase = Phase.idle
    /// How long the last build took, or this one until now.
    @Published private(set) var seconds = 0.0
    /// Why the last build or download stopped.
    @Published private(set) var failure: BuildProblem?
    @Published private(set) var timeLeft: String?

    /// Whether that was a build. Downloading packages has no steps and isn't in Build History.
    @Published private(set) var didBuild = false

    /// Whether someone asked to stop it. That can take a moment.
    @Published private(set) var isCancelling = false
    private var stop: (() -> Void)?

    @Published private(set) var icon: UIImage?

    /// All Xcode projects in the folder, with the one that's built first.
    @Published private(set) var projectFiles: [URL] = []

    enum Update: Equatable { case unknown, checking, current, available(String), installing }
    /// Where the project came from, if that was GitHub.
    @Published private(set) var source: ProjectSource?
    @Published private(set) var update = Update.unknown
    /// Whether it asked GitHub at least once.
    @Published private var hasChecked = false
    /// Also before the first question is sent, so that the page doesn't change twice.
    var isChecking: Bool { update == .checking || (update == .unknown && !hasChecked) }
    /// The newest version on GitHub, once it's known.
    @Published private var newestOther: String?
    /// The same code always has the same version as here, also after choosing another one of its apps.
    var newest: String? { update == .current ? currentVersion : newestOther }
    @Published private(set) var updateProblem: String?

    let project: SavedProject
    var plan: BuildPlan? { plans.indices.contains(selected) ? plans[selected] : nil }

    /// The person's own SDK if they've imported one, or the small one that comes with PocketBuild.
    static func sdk(for platform: Platform) -> URL {
        ProjectLibrary.importedSDK(for: platform)?.folder ?? Bundle.main.bundleURL.appendingPathComponent(platform == .iPhone ? "MiniSDK" : "None")
    }

    /// Loaded once, because the compiler can't be unloaded.
    private nonisolated static let engine = Result {
        try BuildEngine(library: Bundle.main.bundleURL.appendingPathComponent("Frameworks/BuildEngine.framework/BuildEngine"))
    }

    /// Finished macros of packages, for all projects.
    private nonisolated static var macroFolder: URL { URL.cachesDirectory.appendingPathComponent("Macros") }

    /// A copy of PocketBuild without the linker for macros can't make any, so then it doesn't offer to download the tools either.
    nonisolated static func prepareMacroTools() {
        guard FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Frameworks/libSwiftMacroLinker.dylib").path) else { return }
        var folder = URL.applicationSupportDirectory.appendingPathComponent("Macros")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // They can be downloaded again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        MacroKit.folder = folder
    }

    private nonisolated static var cacheFolder: URL { URL.cachesDirectory.appendingPathComponent("Built") }

    /// How much space something takes.
    nonisolated static func size(of folders: [URL]) async -> Int {
        await Task.detached(priority: .utility) {
            var total = 0
            for folder in folders {
                let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
                while let file = found?.nextObject() as? URL { total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
            }
            return total
        }.value
    }

    /// The compiler and its files, which stay the same in most updates of PocketBuild.
    private nonisolated static let toolchain = Toolchain(app: Bundle.main.bundleURL, folder: URL.applicationSupportDirectory.appendingPathComponent("Compiler"))

    /// What was compiled before. It's only used again with the same compiler and SDK.
    private static func cache(for platform: Platform, with toolchain: Toolchain) -> BuildCache {
        let sdk = sdk(for: platform)
        var parts = [toolchain.id]
        for file in [sdk.appendingPathComponent("SDKSettings.plist"), sdk] {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            parts.append("\(values?.fileSize ?? 0) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return BuildCache(folder: cacheFolder, tools: parts.joined(separator: "\n"))
    }

    /// What the compiler made of the SDKs.
    private nonisolated static var moduleFolder: URL { URL.cachesDirectory.appendingPathComponent("Modules") }

    static func compiledSize() async -> Int { await size(of: [cacheFolder]) }
    static func macroSize() async -> Int { await size(of: [macroFolder] + (MacroKit.place.map { [$0] } ?? [])) }
    static func preparedSize() async -> Int { await size(of: [moduleFolder]) }
    static func preparedParts() async -> [(name: String, size: Int)] { await Task.detached(priority: .userInitiated) { ModuleFolders.list(in: moduleFolder) }.value }
    static func compiledParts() async -> [BuildCache.Part] { await Task.detached(priority: .userInitiated) { BuildCache.parts(in: cacheFolder) }.value }

    // Nothing may disappear during a build.
    static func deleteCompiled(_ part: BuildCache.Part) { if !isBusy { part.delete() } }
    static func clearPrepared() { if !isBusy { try? FileManager.default.removeItem(at: moduleFolder) } }
    static func clearCompiled() {
        guard !isBusy else { return }
        try? FileManager.default.removeItem(at: cacheFolder)
    }

    /// The macros that PocketBuild made for packages, such as "ComposableArchitectureMacros".
    static func madeMacros() async -> [(name: String, size: Int)] {
        await Task.detached(priority: .userInitiated) {
            var sizes: [String: Int] = [:]
            let found = FileManager.default.enumerator(at: macroFolder, includingPropertiesForKeys: [.fileSizeKey])
            while let file = found?.nextObject() as? URL {
                guard file.lastPathComponent.hasPrefix("lib") else { continue }
                sizes[String(file.deletingPathExtension().lastPathComponent.dropFirst(3)), default: 0] += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
            return sizes.map { (name: $0.key, size: $0.value) }.sorted { $0.name < $1.name }
        }.value
    }
    static func clearMacros() { if !isBusy { try? FileManager.default.removeItem(at: macroFolder) } }
    /// The keys of every project, and everything that PocketBuild keeps, except for its own compiler, which it's using.
    nonisolated static func deleteEverything() {
        let files = FileManager.default, compiler = "Compiler"
        for folder in [URL.documentsDirectory, .applicationSupportDirectory, .cachesDirectory, files.temporaryDirectory] {
            for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                // iOS keeps a few things of its own there.
                let name = file.lastPathComponent
                if name == compiler && folder == .applicationSupportDirectory || name.hasPrefix("com.apple.") || name == Bundle.main.bundleIdentifier { continue }
                try? files.removeItem(at: file)
            }
        }
        ProjectKey.deleteAll()
        prepareMacroTools()
    }
    static func deleteMacroTools() { if !isBusy, let place = MacroKit.place { try? FileManager.default.removeItem(at: place) } }

    /// Whether the next build compiles everything in the project again. What the compiler made of the SDKs stays, and so do other projects.
    var isNextClean = false

    /// The log of a build that's still running. If it's there when the app opens, iOS closed the app during that build.
    private let unfinishedLog: URL

    /// The one that's building. Someone can leave its page and come back, and only one build fits in memory.
    private static var building: BuildModel?
    static var isBusy: Bool { building != nil }

    private final class Weak { weak var model: BuildModel? }
    /// The ones in use. A project's page and the queue share the same one.
    private static var inUse: [String: Weak] = [:]

    /// What the projects had in them the last time, so that a page isn't empty while it reads the project again.
    private static var lastRead: [String: (plans: [BuildPlan], files: [URL])] = [:]
    /// Whether that's what the project has now.
    private(set) var hasRead = false
    static func forget(_ project: SavedProject) {
        (lastRead[project.folder.path], inUse[project.folder.path]) = (nil, nil)
        // A project that's imported later can have the same name.
        UserDefaults.standard.removeObject(forKey: leavingOutKey(project))
    }
    /// Whether this one is being built, updated or getting its packages.
    static func isWorking(on project: SavedProject) -> Bool { inUse[project.folder.path]?.model?.isBuilding == true }
    static func forgetAll() { (lastRead, inUse) = ([:], [:]) }
    /// Whether any project is being built, updated or getting its packages.
    static var isAnyBusy: Bool { isBusy || inUse.values.contains { $0.model?.isBuilding == true } }

    static func model(for project: SavedProject) -> BuildModel {
        let key = project.folder.path
        if let model = inUse[key]?.model { return model }
        inUse = inUse.filter { $0.value.model != nil }
        let model = BuildModel(project: project), box = Weak()
        box.model = model
        inUse[key] = box
        return model
    }

    /// The newest saved build.
    @Published private(set) var lastBuild: BuildRecord?
    @Published private(set) var hasKey = false

    /// Looks again at what other pages can change.
    func refresh() {
        lastBuild = BuildHistory(project: project.name).records.first
        hasKey = ProjectKey.saved(for: project.name) != nil
    }

    init(project: SavedProject) {
        self.project = project
        source = ProjectSource.read(from: project.folder)
        if let last = Self.lastRead[project.folder.path] { (plans, projectFiles) = (last.plans, last.files) }
        unfinishedLog = URL.cachesDirectory.appendingPathComponent("Unfinished \(project.name).txt")
        // PocketBuild's own update can have the same name as a project, and then that log is still being written.
        if Self.building?.unfinishedLog != unfinishedLog, let text = try? String(contentsOf: unfinishedLog, encoding: .utf8) {
            log = text + "\nPocketBuild closed before this build finished.\n"
            if let reason = try? String(contentsOf: ClosingReason.file, encoding: .utf8) { log += "The reason was: \(reason)\n" }
            let date = (try? FileManager.default.attributesOfItem(atPath: unfinishedLog.path))?[.creationDate] as? Date
            // How long it ran isn't known.
            _ = try? BuildHistory(project: project.name).add(date: date ?? Date(), seconds: 0, version: "", log: log, ipa: nil)
            try? FileManager.default.removeItem(at: unfinishedLog)
            for line in text.split(separator: "\n") { steps.add(String(line)) }
            (phase, failure, didBuild) = (.failed, BuildProblem(log: log), true)
        }
    }

    /// Stops a build or a download.
    func cancel() {
        guard isBuilding, let stop else { return }
        isCancelling = true
        stop()
    }

    /// Chooses one of the apps in the project.
    func select(_ number: Int) {
        guard !isBuilding, number != selected else { return }
        selected = number
        clear()
        loadIcon()
    }

    /// - Returns: whether the project has that app.
    func select(_ target: String, _ platform: Platform) -> Bool {
        guard let number = plans.firstIndex(where: { $0.target == target && $0.platform == platform }) else { return false }
        select(number)
        return true
    }

    /// Whether it's one app for iPhone and Apple TV.
    var hasBothPlatforms: Bool { plans.count == 2 && plans[0].platform != plans[1].platform }

    /// Goes back to how it was before a build.
    private func clear() {
        (phase, log, ipa, fraction, failure) = (.idle, "", nil, nil, nil)
        (steps, seconds, didBuild) = (BuildSteps(), 0, false)
    }

    private func loadIcon() {
        guard let plan else { return }
        let folder = project.folder, isListed = selected == 0 && folder.deletingLastPathComponent().lastPathComponent == ProjectLibrary.root.lastPathComponent
        Task {
            let data = await Task.detached(priority: .userInitiated) { plan.icon(importedFolder: folder) }.value
            icon = data.flatMap { UIImage(data: $0) }
            if isListed { ProjectIcons.shared.set(data, for: project.name) }
        }
    }

    func load() async {
        let folder = project.folder
        let result = await Task.detached(priority: .userInitiated) {
            let files = ProjectImporter.findProjects(in: folder)
            return (files, ProjectSource.read(from: folder), Result {
                guard let file = files.first else { throw ImportError("The Xcode project is missing") }
                return try ProjectImporter.plans(for: file, importedFolder: folder)
            })
        }.value
        (projectFiles, source) = (result.0, result.1)
        if let file = result.0.first { ProjectIcons.shared.setTitle(from: file, for: project.name) }
        switch result.2 {
        case .success(let found): (plans, problem) = (found, nil)
        case .failure(let error): (plans, problem) = ([], "\(error)")
        }
        hasRead = true
        Self.lastRead[folder.path] = (plans, projectFiles)
        if !plans.indices.contains(selected) { selected = 0 }
        loadIcon()
    }

    /// Such as "1.2 (0e80163)", or only the code if the project doesn't say its version.
    private static func describe(_ number: String?, commit: String) -> String { (number.map { $0 + " " } ?? "") + "(\(commit.prefix(7)))" }

    var currentVersion: String? { source.map { Self.describe(plan?.settings["MARKETING_VERSION"], commit: $0.commit) } }

    /// Libraries the project needs but doesn't have.
    var missingLibraries: [String] { plan.map(missingLibraries) ?? [] }
    private func missingLibraries(for plan: BuildPlan) -> [String] { ProjectBuilder.missingLibraries(for: plan, sdk: Self.sdk(for: plan.platform), added: AddedLibraries.folder(in: project.folder, for: plan.platform)) }
    /// Ones that the project can't be built without, because it lists them as its own files.
    var requiredLibraries: [String] { plan.map { plan in Array(Set(([plan] + plan.frameworks + plan.extensions).flatMap(\.missingLibraries))).sorted() } ?? [] }
    var addedLibraries: [(name: String, size: Int)] { plan.map { AddedLibraries.all(in: project.folder, for: $0.platform) } ?? [] }

    /// - Returns: what went wrong, if anything did.
    func addLibrary(_ file: URL, as name: String) async -> String? {
        guard let platform = plan?.platform, !isBuilding else { return "Wait until the build is finished." }
        let folder = project.folder
        do {
            try await Task.detached(priority: .userInitiated) {
                let isAllowed = file.startAccessingSecurityScopedResource()
                defer { if isAllowed { file.stopAccessingSecurityScopedResource() } }
                try AddedLibraries.add(file, as: name, to: folder, for: platform)
            }.value
        } catch { return ((error as? ImportError).map { "\($0)" } ?? error.localizedDescription) + ". Nothing was added." }
        await load()
        return nil
    }

    func removeLibrary(_ name: String) async -> String? {
        guard let platform = plan?.platform, !isBuilding else { return "Wait until the build is finished." }
        do { try AddedLibraries.remove(name, from: project.folder, for: platform) } catch { return error.localizedDescription }
        await load()
        return nil
    }

    private static func leavingOutKey(_ project: SavedProject) -> String { "Left out of " + project.name }
    /// Whether to build without those.
    var isLeavingOut: Bool {
        get { UserDefaults.standard.bool(forKey: Self.leavingOutKey(project)) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Self.leavingOutKey(project)) }
    }

    var obstacle: String? { plan.flatMap(obstacle) }
    func obstacle(for plan: BuildPlan) -> String? {
        ProjectBuilder.obstacle(for: plan, sdk: Self.sdk(for: plan.platform), leavingOut: isLeavingOut ? Set(missingLibraries(for: plan)) : [],
                                added: AddedLibraries.folder(in: project.folder, for: plan.platform))
    }

    /// Builds another one of the projects in the folder.
    func choose(_ file: URL) async {
        guard !isBuilding, file != projectFiles.first else { return }
        do { try ProjectImporter.choose(file, in: project.folder) } catch { problem = error.localizedDescription }
        selected = 0
        clear()
        await load()
    }

    /// Asks GitHub for the newest version.
    /// - Parameter isQuiet: for when nobody asked, so that being offline isn't a problem.
    func checkForUpdate(isQuiet: Bool = false) async {
        guard let source, update != .checking, update != .installing else { return }
        (update, updateProblem) = (.checking, nil)
        defer { hasChecked = true }
        do {
            let found = try await RepositoryImporter.branches(of: source.location, token: ProjectKey.saved(for: project.name))
            guard let branch = found.branches.first(where: { $0.name == source.branch }) else { throw ImportError("The branch \(source.branch) doesn't exist anymore. Import the project again to choose another one.") }
            var new = source
            new.commit = branch.commit
            var number: String?
            // The project may still be loading.
            for _ in 0..<100 where new.commit != source.commit && plans.isEmpty && problem == nil { try await Task.sleep(for: .milliseconds(100)) }
            if new.commit != source.commit, let plan, let file = projectFiles.first {
                number = await RepositoryImporter.appVersion(of: new, project: ProjectImporter.relativePath(of: file, in: project.folder), target: plan.target, token: ProjectKey.saved(for: project.name))
            }
            newestOther = Self.describe(number, commit: new.commit)
            // Someone may have started an update in the meantime.
            guard update == .checking else { return }
            update = new.commit == source.commit ? .current : .available(new.commit)
            ProjectUpdates.shared.set(new.commit == source.commit ? nil : new.commit, for: project.name)
        } catch {
            guard update == .checking else { return }
            update = .unknown
            if !isQuiet { updateProblem = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription }
        }
    }

    /// Replaces the project with a newer version. The old one stays if anything goes wrong.
    func install(_ commit: String) async {
        guard var new = source, !isBuilding else { return }
        new.commit = commit
        (isBuilding, update, updateProblem, progress) = (true, .installing, nil, "")
        let folder = project.folder, token = ProjectKey.saved(for: project.name), source = new
        do {
            let work = Task.detached(priority: .userInitiated) { [weak self] in
                let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: place) }
                let new = place.appendingPathComponent("Project")
                let notes = try await RepositoryImporter.download(source, to: new, token: token) { text in Task { @MainActor in self?.progress = text } }
                guard !ProjectImporter.findProjects(in: new).isEmpty else { throw ImportError("The new version has no Xcode project in it, so the old one was kept") }
                try Task.checkCancellation()
                try RepositoryImporter.replace(folder, with: new)
                return notes
            }
            stop = work.cancel
            let notes = try await work.value
            // The page keeps showing the update until the new version is read, and isn't empty in between.
            progress = "Reading the project"
            await load()
            update = .current
            ProjectUpdates.shared.set(nil, for: project.name)
            clear()
            if !notes.isEmpty { updateProblem = notes.joined(separator: "\n") }
        } catch {
            update = .available(commit)
            if !isCancelling { updateProblem = (error as? ImportError).map { "\($0)" } ?? error.localizedDescription }
        }
        (isBuilding, progress, isCancelling, stop) = (false, "", false, nil)
    }

    /// Gets the packages this project needs. After that, it builds offline.
    func download() async {
        guard !isBuilding else { return }
        isBuilding = true
        defer { (isBuilding, isCancelling, stop) = (false, false, nil) }
        clear()
        (phase, progress) = (.downloading, "")
        let folder = project.folder, number = selected, token = ProjectKey.saved(for: project.name)
        do {
            let work = Task.detached(priority: .userInitiated) { [weak self] in
                try await PackageDownloader.run(importedFolder: folder, token: token, log: { text in Task { @MainActor in self?.log += text } },
                                                progress: { text in Task { @MainActor in self?.progress = text } }) {
                    guard let file = ProjectImporter.findProjects(in: folder).first else { throw ImportError("The Xcode project is missing") }
                    let plans = try ProjectImporter.plans(for: file, importedFolder: folder)
                    return plans.indices.contains(number) ? plans[number].downloads : []
                }
            }
            stop = work.cancel
            try await work.value
            await Task.yield()
            log += "Finished downloading\n"
            progress = "Reading the project"
            await load()
            phase = .idle
        } catch {
            await Task.yield()
            if isCancelling { clear() } else {
                log += "\((error as? ImportError).map { "\($0)" } ?? error.localizedDescription)\n"
                (phase, failure) = (.failed, BuildProblem(log: log))
            }
            await load()
        }
    }

    func build() async {
        guard !isBuilding else { return }
        if let other = Self.building {
            clear()
            log = "\(other.project.title) is still being built. Wait until it's finished.\n"
            (phase, failure) = (.failed, BuildProblem(log: log))
            return
        }
        isBuilding = true
        Self.building = self
        let isClean = isNextClean
        isNextClean = false
        BackgroundBuild.shared.start("Building \(project.title)")
        clear()
        (phase, fraction, didBuild) = (.building, 0, true)
        var savedIcon: Data?
        let start = Date()
        let tracker = BuildProgress()
        stop = tracker.cancel
        let updates = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                fraction = tracker.fraction
                seconds = Date().timeIntervalSince(start)
                let left = tracker.secondsLeft.map(BuildSteps.timeLeft)
                if timeLeft != left { timeLeft = left }
                BackgroundBuild.shared.update(tracker.fraction, step: steps.text)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        try? Data().write(to: unfinishedLog)
        try? FileManager.default.removeItem(at: ClosingReason.file)
        defer {
            updates.cancel()
            timeLeft = nil
            (fraction, seconds) = (ipa == nil ? nil : 1, Date().timeIntervalSince(start))
            (phase, failure) = ipa == nil ? (.failed, BuildProblem(log: log)) : (.finished, nil)
            let wasCancelled = isCancelling && ipa == nil
            (isBuilding, isCancelling, stop) = (false, false, nil)
            Self.building = nil
            BackgroundBuild.shared.finish(ipa != nil, isCancelled: wasCancelled)
            // What was compiled is used again next time, but there's nothing to look back at.
            if wasCancelled { clear() } else { do {
                try BuildHistory.save(project: project.name, date: start, version: currentVersion ?? plan?.settings["MARKETING_VERSION"] ?? "", log: log, ipa: ipa, icon: savedIcon)
            } catch { log += "This build couldn't be saved in Build History: \(error.localizedDescription)\n" } }
            refresh()
            try? FileManager.default.removeItem(at: unfinishedLog)
            Task { await IPALibrary.shared.load() }
        }
        await load() // Files may have been edited since the last build.
        guard let plan else { log = (problem ?? "The project can't be read") + "\n"; return }
        do {
            log = "Loading the compiler\n"
            // It's large, so loading it here would freeze the screen.
            let engine = try await Task.detached(priority: .userInitiated) { try Self.engine.get() }.value
            let sdk = Self.sdk(for: plan.platform)
            let (toolchain, modules) = await Task.detached(priority: .userInitiated) {
                let toolchain = Self.toolchain
                return (toolchain, ModuleFolders.prepare(in: Self.moduleFolder, for: plan, sdk: sdk, compiler: toolchain.id))
            }.value
            var builder = ProjectBuilder(engine: engine, sdk: sdk,
                                         swiftResources: toolchain.resources,
                                         moduleCache: modules)
            var cache = Self.cache(for: plan.platform, with: toolchain)
            if isClean {
                log += "Clean build, so nothing is used again\n"
                cache.isClean = true
                let name = project.name
                await Task.detached(priority: .userInitiated) { BuildCache.delete(project: name, in: Self.cacheFolder) }.value
            }
            builder.cache = cache
            builder.macroFolder = Self.macroFolder
            // Results are only reused with the same number.
            builder.cores = ProjectBuilder.cores(memory: ProcessInfo.processInfo.physicalMemory)
            builder.progress = tracker
            if isLeavingOut { builder.leftOutLibraries = Set(missingLibraries) }
            builder.ownCompiler = OwnCompiler(app: Bundle.main.bundleURL)
            builder.swiftLibraries = Bundle.main.bundleURL.appendingPathComponent("Frameworks")
            let folder = project.folder
            // It can't be read from the IPA.
            if plan.platform == .appleTV { savedIcon = await Task.detached { plan.icon(importedFolder: folder) }.value }
            // An app can be for both, with the same name.
            let isShared = plans.contains { $0.target == plan.target && $0.platform != plan.platform }
            let name = plan.target.replacingOccurrences(of: "/", with: "-") + (isShared && plan.platform != .iPhone ? " (\(plan.platform.name))" : "")
            let output = URL.documentsDirectory.appendingPathComponent("\(name).ipa")
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("build")
            // Appending is safe from several threads at once.
            let saved = open(unfinishedLog.path, O_WRONLY | O_APPEND)
            defer { if saved >= 0 { close(saved) } }
            try await ProjectBuilder.runWithLargeStack { [weak self, builder] in
                try builder.build(plan, importedFolder: folder, scratch: scratch, output: output) { text in
                    // Saved straight away, because iOS gives no warning before closing an app.
                    _ = Array(text.utf8).withUnsafeBytes { write(saved, $0.baseAddress, $0.count) }
                    Task { @MainActor in
                        self?.log += text
                        self?.steps.add(text)
                    }
                }
            }
            // Let the last messages arrive before the log is saved.
            await Task.yield()
            ipa = output
        } catch {
            // Let any compiler messages arrive first.
            await Task.yield()
            log += "\(error)\n"
        }
    }
}
