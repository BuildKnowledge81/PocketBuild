import ProjectBuilder
import ProjectImporter
import SwiftUI

struct ProjectView: View {
    @StateObject private var model: BuildModel
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var navigator: Navigator
    @State private var showsLog = false
    @State private var showsKey = false
    @State private var asksToDelete = false
    @State private var deleteProblem: String?
    @ObservedObject private var queue = BuildQueue.shared

    init(project: SavedProject) { _model = StateObject(wrappedValue: BuildModel.model(for: project)) }

    var body: some View {
        ScrollViewReader { place in
            page
                .appPage()
                // What's shown after this is different, so someone starts at the top of it again, unless they're reading the log.
                .onChange(of: model.phase) { if !showsLog { withAnimation { place.scrollTo("top", anchor: .top) } } }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu }
        .sheet(isPresented: $showsKey) {
            NavigationStack {
                ProjectKeyView(project: model.project.name) { model.refresh() }
                    .toolbar { Button("Done") { showsKey = false } }
            }
        }
        .alert("Delete \(model.project.title)?", isPresented: $asksToDelete) {
            if model.lastBuild != nil {
                Button("Delete Everything", role: .destructive) { delete(keepingBuilds: false) }
                Button("Keep IPAs") { delete(keepingBuilds: true) }
            } else {
                Button("Delete", role: .destructive) { delete(keepingBuilds: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the code, downloaded packages and key from PocketBuild." + (model.lastBuild == nil ? "" : " Its finished apps can stay under IPAs.")) }
        .onAppear { model.refresh() }
        .task {
            // Someone can come back to a build that's still running.
            guard !model.isBuilding else { return }
            await model.load()
        }
        // At the same time, so that it doesn't have to wait until the project is read.
        .task { if model.update == .unknown { await model.checkForUpdate(isQuiet: true) } }
    }

    private var page: some View {
        List {
            Section { AppHero(image: model.icon, title: model.project.title, text: summary, fraction: model.phase == .building || model.phase == .finished ? model.fraction : nil).id("top") }
            if let problem = deleteProblem ?? model.problem {
                Section { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) }
            }
            if model.plan == nil, model.problem == nil, !model.isBuilding {
                Section { HStack { Text("Reading the project…").foregroundStyle(.secondary); Spacer(); ProgressView() } }
            }
            if model.phase == .failed { FailureSection(model: model) }
            if !model.isBuilding { choices }
            if let plan = model.plan {
                if model.phase == .finished { shareButton } else if !model.isBuilding { buildButton(plan) }
                if model.phase != .idle { StepsSection(model: model, plan: plan) }
            }
            if model.phase == .building || model.phase == .downloading {
                CancelSection(title: model.phase == .building ? "Cancel Build" : "Cancel Download", isCancelling: model.isCancelling) { model.cancel() }
            }
            LogSection(model: model, showsLog: $showsLog)
            if model.phase == .finished {
                Section { Button("Build Again") { build() }.disabled(model.isBuilding || model.obstacle != nil || queue.state(of: model.plan, in: model.project) != nil) }
            }
            if model.update == .installing { Section { UpdateRow(model: model) } footer: { Text("The new version is built after this.") } }
            if model.phase != .building, model.phase != .downloading { details }
            if model.phase == .finished, let keys = model.plan?.issues.first(where: { $0.title == Issue.emptyKeys }) { Section("If Something Doesn't Work") { IssueRow(issue: keys) } }
            if let plan = model.plan, !model.isBuilding, model.phase != .finished, !plan.issues.isEmpty {
                Section("Before You Build") { ForEach(Array(plan.issues.enumerated()), id: \.offset) { IssueRow(issue: $0.element) } }
            }
        }
    }

    private var summary: String {
        switch model.phase {
        case .downloading: return model.progress.isEmpty ? "Downloading packages" : model.progress
        case .building: return model.timeLeft ?? "Building"
        case .finished: return "Ready to install"
        case .failed: return "It stopped before it was finished"
        case .idle:
            let version = model.plan?.settings["MARKETING_VERSION"] ?? ""
            let app = [version.contains("$") ? "" : version.withV, model.plan?.platform.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return [app, model.lastBuild.map { "Last build: " + $0.date.short } ?? "Not built yet"].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func build() {
        guard let plan = model.plan else { return }
        showsLog = false
        // This one comes first, and then everything else that's waiting.
        queue.add(plan, of: model.project, isNext: true)
        queue.start()
    }

    /// What holding the Build button offers.
    @ViewBuilder private var queueMenu: some View {
        let plans = model.plans.filter { model.obstacle(for: $0) == nil && queue.state(of: $0, in: model.project) == nil }
        let choices = model.hasBothPlatforms ? plans : plans.filter { $0.target == model.plan?.target && $0.platform == model.plan?.platform }
        if choices.isEmpty { Text("Already in the queue") }
        ForEach(choices.indices, id: \.self) { number in
            Button("Add \(model.hasBothPlatforms ? "\(choices[number].platform.name) App " : "")to Queue", systemImage: "text.badge.plus") { queue.add(choices[number], of: model.project) }
        }
        if choices.count > 1 { Button("Add Both to Queue", systemImage: "plus.square.on.square") { for plan in choices { queue.add(plan, of: model.project) } } }
    }

    /// The large button. Tapping it builds, and holding it shows a menu.
    private func mainButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Menu { queueMenu } label: { BigButtonLabel(title: title, icon: icon) } primaryAction: { action() }
            .menuStyle(.button).bigButton()
    }

    /// Which Xcode project and which of its apps to build, if there are several.
    @ViewBuilder private var choices: some View {
        if model.projectFiles.count > 1, let current = model.projectFiles.first {
            Picker("Project", selection: Binding(get: { current }, set: { file in Task { await model.choose(file) } })) {
                ForEach(model.projectFiles.sorted { $0.path < $1.path }, id: \.self) { Text(ProjectImporter.relativePath(of: $0, in: model.project.folder)).tag($0) }
            }
        }
        if model.plans.count > 1 {
            let app = Binding(get: { model.selected }, set: { model.select($0) })
            let areBoth = model.plans.count == 2 && model.plans[0].platform != model.plans[1].platform
            if areBoth {
                Section {
                    Picker("App", selection: app) { ForEach(model.plans.indices, id: \.self) { Text(model.plans[$0].platform.name).tag($0) } }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            } else {
                Picker("App", selection: app) {
                    ForEach(model.plans.indices, id: \.self) { Text(model.plans[$0].target + (Set(model.plans.map(\.platform)).count > 1 ? " (\(model.plans[$0].platform.name))" : "")).tag($0) }
                }
            }
        }
    }

    @ViewBuilder private var shareButton: some View {
        if let ipa = model.ipa {
            Section {
                ShareLink(item: ipa) { BigButtonLabel(title: "Share IPA", icon: "square.and.arrow.up") }.bigButton()
                updateText
            }
        }
    }

    /// Under the large button, when there's a newer version on GitHub.
    @ViewBuilder private var updateText: some View {
        if model.source != nil, case .available = model.update {
            UpdateRow(model: model).frame(maxWidth: .infinity).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private func buildButton(_ plan: BuildPlan) -> some View {
        let obstacle = model.obstacle
        LibrarySection(model: model)
        let state = queue.state(of: plan, in: model.project), others = queue.list.waiting.count - (state == .waiting ? 1 : 0)
        Section {
            if state == .working || (state == .waiting && queue.isRunning) {
                Button {} label: { BigButtonLabel(title: state == .working ? "Starting…" : "In the Queue", icon: "list.number") }.bigButton().disabled(true)
            } else if plan.downloads.isEmpty {
                mainButton(model.phase == .failed ? "Build Again" : "Build", icon: "hammer.fill") { build() }.disabled(obstacle != nil)
            } else {
                mainButton("Download Packages", icon: "arrow.down.circle") { Task { await model.download() } }
            }
            updateText
        } footer: {
            if let obstacle, plan.downloads.isEmpty { Text("Can't build yet. \(obstacle)") }
            else if state == nil || !queue.isRunning {
                Text(queue.isRunning ? "Something else is being built. This app comes next if you tap Build."
                    : others > 0 ? "Build starts with this app, and then builds the \(others == 1 ? "other one" : "other \(others)") in the queue."
                    : state == .waiting ? "This app is in the queue." : "Hold the button to add it to the queue instead.")
            }
        }
        if !queue.list.waiting.isEmpty {
            Section { Button { navigator.page = .queue } label: { Label("Go to Queue (\(queue.list.open))", systemImage: "list.number") } }
        }
    }

    /// The way to everything else about the project.
    private var details: some View {
        Section {
            if model.source != nil {
                if case .available(let commit) = model.update {
                    NavigationLink("What Changed") { ChangesView(model: model, commit: commit) }
                }
                if let problem = model.updateProblem { Text(problem).font(.callout).foregroundStyle(.red) }
                NavigationLink { GitHubView(model: model) } label: { LabeledContent("GitHub", value: model.isChecking ? "Checking for update…" : model.update == .current ? "Up to date" : "") }
            }
            NavigationLink { BuildHistoryView(name: model.project.name) } label: { LabeledContent("Build History", value: model.lastBuild.map { $0.version.isEmpty ? $0.date.short : $0.version.withV } ?? "None") }
            NavigationLink { FolderView(folder: model.project.folder) } label: { Text("Files") }
            if let plan = model.plan { NavigationLink { AppDetailsView(plan: plan) } label: { Text("App Details") } }
        }
    }

    private var menu: some View {
        Menu {
            Button("Clean Build", systemImage: "arrow.counterclockwise") {
                model.isNextClean = true
                build()
            }
            .disabled(model.isBuilding || BuildModel.isBusy || queue.isRunning || model.plan == nil || model.obstacle != nil)
            if let last = model.lastBuild, !model.isBuilding {
                ShareLink(item: BuildHistory(project: model.project.name).logFile(of: last)) { Label("Share Last Log", systemImage: "square.and.arrow.up") }
            }
            Button("GitHub Key", systemImage: "key") { showsKey = true }.disabled(model.isBuilding)
            Button("Delete Project", systemImage: "trash", role: .destructive) { asksToDelete = true }.disabled(model.isBuilding)
        } label: { Label("More", systemImage: "ellipsis") }
    }

    private func delete(keepingBuilds: Bool) {
        do {
            try library.delete([model.project], keepingBuilds: keepingBuilds)
            navigator.path = []
        } catch { deleteProblem = error.localizedDescription }
    }
}

private struct AppDetailsView: View {
    let plan: BuildPlan

    var body: some View {
        List {
            LabeledContent("App", value: plan.target)
            LabeledContent("Bundle ID", value: plan.bundleID)
            LabeledContent("For", value: plan.platform.name)
            LabeledContent("Needs \(plan.platform.system)", value: plan.minimumOS.isEmpty ? "Same as the SDK" : plan.minimumOS)
            LabeledContent("Swift files", value: "\(plan.swiftFiles.count)")
            LabeledContent("Packages", value: "\(plan.packageModules.count)")
            LabeledContent("Pictures and other files", value: "\(plan.resources.count)")
        }
        .navigationTitle("App Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a build has done, and what it still has to do.
private struct StepsSection: View {
    @ObservedObject var model: BuildModel
    let plan: BuildPlan

    var body: some View {
        if model.didBuild {
            Section {
                StepRow(title: "Read the project", text: count(plan.swiftFiles.count + plan.clangFiles.count, "file"), state: state(.read))
                if !plan.packageModules.isEmpty { StepRow(title: "Compile the packages", text: text(.packages, count(plan.packageModules.count, "package")), state: state(.packages)) }
                StepRow(title: "Compile the app", text: text(.app), state: state(.app))
                StepRow(title: "Make the IPA", text: model.phase == .finished ? model.lastBuild.map { ByteCountFormatter.string(fromByteCount: Int64($0.size), countStyle: .file) } ?? "" : "", state: state(.ipa))
            } footer: {
                if model.phase == .building { BackgroundNote() } else if model.phase == .finished { Text("Took \(model.seconds.duration)") }
            }
        }
    }

    private func count(_ number: Int, _ name: String) -> String { "\(number) \(name)\(number == 1 ? "" : "s")" }

    private func state(_ step: BuildSteps.Step) -> StepRow.State {
        if model.phase == .finished || step.rawValue < model.steps.current.rawValue { return .done }
        if step.rawValue > model.steps.current.rawValue { return .waiting }
        return model.phase == .failed ? .failed : .working
    }

    /// What it's doing now, or how much it did.
    private func text(_ step: BuildSteps.Step, _ all: String = "") -> String {
        switch state(step) {
        case .working: model.steps.text
        case .done: all
        default: ""
        }
    }
}

/// The first error of a build, so that nobody has to look for it in the log.
struct FailureSection: View {
    @ObservedObject var model: BuildModel

    var body: some View {
        if let failure = model.failure {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    if let place = failure.place { Text(place).font(.subheadline.bold()).foregroundStyle(.red) }
                    Text(failure.message).font(.callout).textSelection(.enabled)
                }
            }
        }
    }
}

/// The log, for as long as someone wants to see it.
struct LogSection: View {
    @ObservedObject var model: BuildModel
    @Binding var showsLog: Bool

    var body: some View {
        if !model.log.isEmpty {
            Section {
                Button { showsLog.toggle() } label: { Label(showsLog ? "Hide Log" : "Show Log", systemImage: showsLog ? "chevron.up" : "chevron.down") }
                if showsLog { Text(model.log).font(.caption.monospaced()).textSelection(.enabled) }
                if model.phase == .failed, model.didBuild, let last = model.lastBuild {
                    ShareLink(item: BuildHistory(project: model.project.name).logFile(of: last)) { Label("Share Log", systemImage: "square.and.arrow.up") }
                }
            }
        }
    }
}

private struct IssueRow: View {
    let issue: Issue

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(issue.title)
                Text(issue.detail).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            switch issue.level {
            case .blocked: Image(systemName: "xmark.octagon").foregroundStyle(.red)
            case .risky: Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            case .note: Image(systemName: "info.circle").foregroundStyle(.blue)
            }
        }
    }
}
