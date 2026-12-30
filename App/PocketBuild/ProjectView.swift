import ProjectBuilder
import ProjectImporter
import SwiftUI

struct ProjectView: View {
    @StateObject private var model: BuildModel
    @ObservedObject private var background = BackgroundBuild.shared

    init(project: SavedProject) { _model = StateObject(wrappedValue: BuildModel.model(for: project)) }

    var body: some View {
        List {
            if let problem = model.problem {
                Section { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) }
            }
            if model.projectFiles.count > 1, let current = model.projectFiles.first {
                Picker("Project", selection: Binding(get: { current }, set: { file in Task { await model.choose(file) } })) {
                    ForEach(model.projectFiles.sorted { $0.path < $1.path }, id: \.self) { Text(ProjectImporter.relativePath(of: $0, in: model.project.folder)).tag($0) }
                }
                .disabled(model.isBuilding)
            }
            if model.plans.count > 1 {
                Picker("App", selection: $model.selected) {
                    ForEach(model.plans.indices, id: \.self) { Text(model.plans[$0].target + (Set(model.plans.map(\.platform)).count > 1 ? " (\(model.plans[$0].platform.name))" : "")).tag($0) }
                }
            }
            if let plan = model.plan {
                buildSection(plan)
                BuildsSection(model: model)
                SourceSection(model: model)
                if model.source == nil, model.hasKey || !plan.downloads.isEmpty {
                    Section {
                        NavigationLink { ProjectKeyView(project: model.project.name) { model.refresh() } } label: { LabeledContent("Key", value: model.hasKey ? "Saved" : "None") }
                    } footer: { Text("Only needed for private packages.") }
                }
                Section("App") {
                    LabeledContent("Bundle ID", value: plan.bundleID)
                    LabeledContent("For", value: plan.platform.name)
                    LabeledContent("Needs \(plan.platform.system)", value: plan.minimumOS.isEmpty ? "Same as the SDK" : plan.minimumOS)
                    LabeledContent("Swift files", value: "\(plan.swiftFiles.count)")
                    LabeledContent("Resources", value: "\(plan.resources.count)")
                }
                if !plan.issues.isEmpty {
                    Section("Things to know") { ForEach(Array(plan.issues.enumerated()), id: \.offset) { IssueRow(issue: $0.element) } }
                }
            }
            if model.plan == nil {
                BuildsSection(model: model)
                SourceSection(model: model)
            }
            Section {
                NavigationLink { FolderView(folder: model.project.folder) } label: { Label("Files", systemImage: "folder") }
            }
        }
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Build Everything Again", systemImage: "arrow.counterclockwise") {
                    BuildModel.forgetEarlierBuilds()
                    Task { await model.build() }
                }
                .disabled(model.isBuilding || model.plan == nil || model.obstacle != nil)
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
        .onAppear { model.refresh() }
        .task {
            // Someone can come back to a build that's still running.
            guard !model.isBuilding else { return }
            await model.load()
            if model.update == .unknown { await model.checkForUpdate(isQuiet: true) }
        }
    }

    @ViewBuilder private func buildSection(_ plan: BuildPlan) -> some View {
        let obstacle = model.obstacle, missing = model.missingLibraries.map { "lib" + $0 }.joined(separator: ", ")
        let isWorking = model.isBuilding && model.update != .installing
        let isRunning = isWorking && plan.downloads.isEmpty
        Section {
            if !plan.downloads.isEmpty {
                Button {
                    Task { await model.download() }
                } label: {
                    HStack {
                        Label(isWorking ? "Downloading…" : "Download packages", systemImage: "arrow.down.circle").bold()
                        if isWorking { Spacer(); ProgressView() }
                    }
                }
                .disabled(model.isBuilding)
                if isWorking && !model.progress.isEmpty {
                    Text(model.progress).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if !missing.isEmpty {
                Toggle(isOn: Binding(get: { model.isLeavingOut }, set: { model.isLeavingOut = $0 })) {
                    VStack(alignment: .leading) {
                        Text("Build without \(missing)")
                        Text("It isn't in the project. The parts of the app that need it won't work.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isBuilding)
            }
            Button {
                Task { await model.build() }
            } label: {
                HStack {
                    Label(isRunning ? "Building…" : "Build", systemImage: "hammer.fill").bold()
                    if isRunning { Spacer(); ProgressView() }
                }
            }
            .disabled(model.isBuilding || obstacle != nil)
            .opacity(obstacle == nil ? 1 : 0.4)
            if let fraction = model.fraction {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: fraction).tint(.blue)
                    HStack {
                        Text(model.isBuilding ? model.step : "Finished").lineLimit(1)
                        Spacer()
                        Text("\(Int(fraction * 100))%").monospacedDigit()
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    if model.isBuilding {
                        switch background.state {
                        case .waiting: EmptyView()
                        case .allowed: Label("You can leave PocketBuild. The build goes on.", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                        case .refused(let reason): Label("Keep PocketBuild open until it's done. \(reason).", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if let ipa = model.ipa {
                ShareLink(item: ipa) { Label("Share IPA", systemImage: "square.and.arrow.up") }
            }
            if !model.log.isEmpty {
                Text(model.log).font(.caption.monospaced()).textSelection(.enabled)
            }
        } footer: {
            if let obstacle { Text("Can't build yet. \(obstacle)") }
        }
    }
}

/// The newest build, for when someone comes back later, and the way to the older ones.
private struct BuildsSection: View {
    @ObservedObject var model: BuildModel

    var body: some View {
        if let last = model.lastBuild, !model.isBuilding {
            Section("Builds") {
                // Right after a build, its IPA and log are above.
                if model.log.isEmpty {
                    NavigationLink { BuildDetailView(name: model.project.name, record: last) } label: { BuildRow(record: last) }
                    if let ipa = BuildHistory(project: model.project.name).ipa(of: last) {
                        ShareLink(item: ipa) { Label("Share IPA", systemImage: "square.and.arrow.up") }
                    }
                }
                NavigationLink { BuildHistoryView(name: model.project.name) } label: { Label("Build History", systemImage: "clock") }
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
