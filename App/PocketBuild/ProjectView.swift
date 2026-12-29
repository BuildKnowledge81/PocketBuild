import ProjectBuilder
import ProjectImporter
import SwiftUI

struct ProjectView: View {
    @StateObject private var model: BuildModel

    init(project: SavedProject) { _model = StateObject(wrappedValue: BuildModel(project: project)) }

    var body: some View {
        List {
            if let problem = model.problem {
                Section { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) }
            }
            if model.plans.count > 1 {
                Picker("App", selection: $model.selected) {
                    ForEach(model.plans.indices, id: \.self) { Text(model.plans[$0].target).tag($0) }
                }
            }
            if let plan = model.plan {
                buildSection(plan)
                Section("App") {
                    LabeledContent("Bundle ID", value: plan.bundleID)
                    LabeledContent("Needs iOS", value: plan.minimumOS)
                    LabeledContent("Swift files", value: "\(plan.swiftFiles.count)")
                    LabeledContent("Resources", value: "\(plan.resources.count)")
                }
                if !plan.issues.isEmpty {
                    Section("Things to know") { ForEach(Array(plan.issues.enumerated()), id: \.offset) { IssueRow(issue: $0.element) } }
                }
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
                .disabled(model.isBuilding || model.plan.map { ProjectBuilder.obstacle(for: $0, sdk: BuildModel.sdk) != nil } ?? true)
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
        .task { await model.load() }
    }

    @ViewBuilder private func buildSection(_ plan: BuildPlan) -> some View {
        let obstacle = ProjectBuilder.obstacle(for: plan, sdk: BuildModel.sdk)
        Section {
            if !plan.downloads.isEmpty {
                Button {
                    Task { await model.download() }
                } label: {
                    HStack {
                        Label(model.isBuilding ? "Downloading…" : "Download packages", systemImage: "arrow.down.circle").bold()
                        if model.isBuilding { Spacer(); ProgressView() }
                    }
                }
                .disabled(model.isBuilding)
                if model.isBuilding && !model.progress.isEmpty {
                    Text(model.progress).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await model.build() }
            } label: {
                HStack {
                    Label(model.isBuilding && plan.downloads.isEmpty ? "Building…" : "Build", systemImage: "hammer.fill").bold()
                    if model.isBuilding && plan.downloads.isEmpty { Spacer(); ProgressView() }
                }
            }
            .disabled(model.isBuilding || obstacle != nil)
            .opacity(obstacle == nil ? 1 : 0.4)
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
