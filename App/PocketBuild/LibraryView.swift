import ProjectBuilder
import ProjectImporter
import SwiftUI

/// Libraries that a project needs but doesn't have, and the ones that were added for that.
struct LibrarySection: View {
    @ObservedObject var model: BuildModel

    var body: some View {
        let optional = model.missingLibraries, missing = (model.requiredLibraries + optional).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, added = model.addedLibraries
        if !missing.isEmpty || !added.isEmpty {
            Section {
                ForEach(added, id: \.name) { library in
                    NavigationLink { LibraryView(model: model, name: library.name) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("lib\(library.name).a is added")
                                Text(library.size.fileSize).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                }
                ForEach(missing, id: \.self) { name in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("lib\(name).a is missing").bold().foregroundStyle(.orange)
                        Text("The app needs this library, but it isn't in the project.").font(.caption).foregroundStyle(.secondary)
                    }
                    NavigationLink("How to Get It") { LibraryView(model: model, name: name) }
                }
                // Ones that the project lists as its own files can't be left out.
                if !optional.isEmpty, model.requiredLibraries.isEmpty {
                    Toggle(isOn: Binding(get: { model.isLeavingOut }, set: { model.isLeavingOut = $0 })) {
                        VStack(alignment: .leading) {
                            Text("Build without \(optional.count == 1 ? "it" : "them")")
                            Text("The parts of the app that need \(optional.count == 1 ? "it" : "them") won't work.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

/// How to get one library, and the way to add it.
struct LibraryView: View {
    @ObservedObject var model: BuildModel
    let name: String
    @State private var scripts: [String] = []
    @State private var isPicking = false
    @State private var isWorking = false
    @State private var isCopied = false
    @State private var problem: String?

    private var file: String { "lib\(name).a" }
    private var platform: Platform { model.plan?.platform ?? .iPhone }

    var body: some View {
        let added = model.addedLibraries.first { $0.name == name }
        List {
            if let added {
                Section {
                    Label("\(file) is added", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    LabeledContent("For", value: platform.name)
                    LabeledContent("Size", value: added.size.fileSize)
                    Button("Replace") { isPicking = true }.disabled(isWorking || model.isBuilding)
                    Button("Remove", role: .destructive) { Task { problem = await model.removeLibrary(name) } }.disabled(isWorking || model.isBuilding)
                } footer: { Text("It stays when you update the project.") }
            } else {
                steps
                Section {
                    Button { isPicking = true } label: { BigButtonLabel(title: isWorking ? "Checking…" : "Add \(file)", icon: "plus") }.bigButton().disabled(isWorking || model.isBuilding)
                } footer: { Text("Choose the .a file, or a zip with it inside. PocketBuild checks that it's for \(platform.name).") }
            }
            if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
        }
        .navigationTitle(added == nil ? "How to Get It" : file)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isPicking) {
            DocumentPicker(kind: .zip) { urls in
                guard let url = urls.first else { return }
                (isWorking, problem) = (true, nil)
                Task {
                    problem = await model.addLibrary(url, as: name)
                    isWorking = false
                }
            }
            .ignoresSafeArea()
        }
        .task {
            let folder = model.project.folder, name = name
            scripts = await Task.detached(priority: .userInitiated) { AddedLibraries.scripts(for: name, in: folder) }.value
        }
    }

    @ViewBuilder private var steps: some View {
        Section {
            step(1, "Look for a download", "Some authors share the finished file. It may also be in a file with instructions, such as README.")
            if let page = model.source?.releasesPage { ExternalLink(title: "Open the Releases Page", address: page) }
        }
        Section {
            step(2, "Ask the author", "PocketBuild writes the message for you.")
            Button(isCopied ? "Copied" : "Copy Message") {
                UIPasteboard.general.string = message
                isCopied = true
            }
            if let page = model.source?.issuesPage { ExternalLink(title: "Open the Issues Page", address: page) }
        }
        Section {
            step(3, "Make it on a Mac", scripts.isEmpty ? "Read the project's own instructions. They usually say how to make its libraries." : "\(scripts.count == 1 ? "This file" : "These files") in the project may make it:")
            ForEach(scripts, id: \.self) { script in
                NavigationLink { FileView(file: model.project.folder.appendingPathComponent(script)) } label: { Text(script).font(.callout.monospaced()) }
            }
            DisclosureGroup("Show the steps") {
                Text("1. Download the project on a Mac with Xcode.")
                Text(scripts.first.map { "2. Read the project's instructions, and look at \($0) before you run it. It can do anything on that Mac." } ?? "2. Follow the project's instructions for building its libraries.")
                Text("3. Look for \(file). If there are several, take the one for \(platform.name), which often has \(platform.sdkName) or arm64 in its folder's name.")
                Text("4. Send it to this iPhone, for example with AirDrop or iCloud Drive, and add it here.")
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bold()
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: "\(number).circle.fill").foregroundStyle(.tint) }
    }

    private var message: String {
        "Hi! I'd like to build \(model.plan?.target ?? model.project.title) for \(platform.name) without a Mac. The project uses \(file), which isn't in the repository. "
            + "Could you share the finished file for \(platform.name) (arm64), for example under Releases? Thank you!"
    }
}
