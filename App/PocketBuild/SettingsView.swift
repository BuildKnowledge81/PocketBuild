import ProjectBuilder
import ProjectImporter
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var update = SelfUpdate.shared
    @AppStorage("welcomed") private var isWelcomed = false
    @State private var isPicking = false
    @State private var toDelete: Platform?
    @State private var problem: String?
    /// Adding them up takes a moment, so the ones from last time are there first.
    @State private var sizes = (UserDefaults.standard.dictionary(forKey: sizeKey) as? [String: Int] ?? [:]).reduce(into: [Part: Int]()) { sizes, item in Part(rawValue: item.key).map { sizes[$0] = item.value } }
    private static let sizeKey = "Storage sizes"
    @State private var showsUpdate = false
    @State private var speed = BuildModel.speed
    @State private var asksToStartFresh = false
    @State private var isDeleting = false

    private enum Part: String, CaseIterable { case projects = "Project files", ipas = "IPAs", sdks = "SDKs", compiled = "Saved build files", macros = "Macros" }

    var body: some View {
        NavigationStack {
            Page { PageHeader(title: "Settings", icon: "gearshape") {} } content: { List {
                Section("Apple's SDK") {
                    ForEach(Platform.allCases, id: \.self) { platform in
                        LabeledContent("\(platform.name) SDK", value: library.sdkVersions[platform].map { "\(platform.system) \($0)" } ?? "Not added")
                            .swipeActions { if library.sdkVersions[platform] != nil { Button("Delete", role: .destructive) { toDelete = platform }.disabled(library.isImporting) } }
                    }
                    Button("Add or Replace SDKs") { isPicking = true }.disabled(library.isImporting)
                    if library.isImporting, !isDeleting { HStack { Text("Importing \(library.importProgress)…".replacingOccurrences(of: " …", with: "…")).foregroundStyle(.secondary); Spacer(); ProgressView() } }
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
                Section {
                    Picker("Build Speed", selection: Binding(get: { speed }, set: { (speed, BuildModel.speed) = ($0, $0) })) {
                        ForEach(BuildSpeed.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } header: { Text("Building") } footer: { Text(speedText + " The first build after a change compiles everything again.") }
                Section("Storage") {
                    ForEach(Part.allCases, id: \.self) { part in
                        storageRow(part)
                    }
                }
                Section("Help") {
                    NavigationLink("FAQ") { HelpView() }
                    Button("Show the Welcome Guide") {
                        navigator.path = []
                        navigator.page = .projects
                        isWelcomed = false
                    }
                }
                Section("About") {
                    HStack {
                        HStack(spacing: 5) {
                            Text("Version")
                            if update.state == .current || update.state == .available { Text("·").foregroundStyle(.secondary) }
                            if update.state == .current { Text("Up to date").font(.caption).foregroundStyle(.secondary) }
                            if update.state == .available { Text("\(update.newest.withV) (NEW)").font(.caption.bold()).foregroundStyle(.tint) }
                        }
                        Spacer()
                        updateButton
                        Text(SelfUpdate.current.withV).foregroundStyle(.secondary)
                    }
                    if let problem = update.problem, !update.isWorking { Text(problem).font(.callout).foregroundStyle(.red) }
                    NavigationLink("What's New") { WhatsNewView() }
                    ExternalLink(title: "PocketBuild on GitHub", address: SelfUpdate.page)
                }
                Section {
                    Button(isDeleting ? "Deleting…" : "Start Fresh", role: .destructive) {
                        if library.canStartFresh { asksToStartFresh = true } else { problem = "Something is still being built or downloaded. Wait until it's finished, and try again." }
                    }
                    .disabled(isDeleting)
                } footer: { Text("Deletes everything and shows the welcome guide, like the first time you opened PocketBuild.") }
            } }
            .navigationTitle("Settings")
            .alert("Delete everything?", isPresented: $asksToStartFresh) {
                Button("Delete Everything", role: .destructive) { startFresh() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This deletes your projects, IPAs, SDKs, keys and settings, and everything in PocketBuild's folder in the Files app. It can't be undone. Keep your SDK zips somewhere else first, because you need them again.") }
            .sheet(isPresented: $isPicking) {
                DocumentPicker(kind: .zip) { urls in
                    problem = nil
                    Task { problem = await library.addSDKs(urls) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showsUpdate) { UpdateView() }
            .alert("Delete the SDK?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
                Button("Delete", role: .destructive) { do { if let toDelete { try library.deleteSDK(for: toDelete) } } catch { problem = error.localizedDescription } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Most projects can't be built without it. You can add it again from its zip.") }
            .onAppear {
                Task { await measure() }
                if update.state == .unknown { Task { await update.check(isQuiet: true) } }
            }
        }
    }

    private func startFresh() {
        isDeleting = true
        Task {
            await library.startFresh()
            (isDeleting, speed, problem, sizes) = (false, BuildModel.speed, nil, [:])
            navigator.path = []
            navigator.page = .projects
            isWelcomed = false
        }
    }

    private var speedText: String {
        switch speed {
        case .automatic: "Right for most projects."
        case .steady: "Does one thing at a time, which needs less memory. For large projects that make PocketBuild close."
        case .fast: "Uses more of the chip and more memory. It may be a little faster."
        }
    }

    /// Some of them lead to a page with more about them.
    @ViewBuilder private func storageRow(_ part: Part) -> some View {
        let row = LabeledContent(part.rawValue, value: sizes[part]?.fileSize ?? "…")
        switch part {
        case .projects: NavigationLink { ProjectStorageView() } label: { row }
        case .sdks: NavigationLink { SDKStorageView() } label: { row }
        case .compiled: NavigationLink { CompiledStorageView() } label: { row }
        case .macros: NavigationLink { MacroStorageView() } label: { row }
        case .ipas: NavigationLink { IPAStorageView() } label: { row }
        }
    }

    /// Looks for a newer version, and turns into the way to get it.
    @ViewBuilder private var updateButton: some View {
        if update.isWorking || update.stage == .ready {
            Button(update.isWorking ? "Updating…" : "Update Ready") { showsUpdate = true }.buttonStyle(.borderedProminent).controlSize(.small).buttonBorderShape(.capsule)
        } else {
            switch update.state {
            case .checking: ProgressView()
            case .available: Button("Update") { showsUpdate = true }.buttonStyle(.borderedProminent).controlSize(.small).buttonBorderShape(.capsule)
            case .unknown, .current:
                Button { Task { await update.check() } } label: {
                    Label(update.state == .current ? "Up to date" : "Check for updates", systemImage: "arrow.clockwise.circle").labelStyle(.iconOnly).font(.title3)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func measure() async {
        sizes[.projects] = await BuildModel.size(of: [ProjectLibrary.root, SelfUpdate.place])
        sizes[.ipas] = await BuildModel.size(of: [BuildHistory.root])
        let prepared = await BuildModel.preparedSize()
        sizes[.sdks] = prepared + (await BuildModel.size(of: Platform.allCases.map { ProjectLibrary.sdkFolder(for: $0) }))
        sizes[.compiled] = await BuildModel.compiledSize()
        sizes[.macros] = await BuildModel.macroSize()
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: sizes.map { ($0.key.rawValue, $0.value) }), forKey: Self.sizeKey)
    }
}

/// Answers to common questions.
struct HelpView: View {
    private struct Answer: Identifiable {
        let question: String
        var text = ""
        /// Shows how to get this SDK.
        var sdk: Platform?
        var id: String { question }
    }

    private static let topics: [(name: String, answers: [Answer])] = [
        ("Getting started", [
            Answer(question: "What can PocketBuild build?", text: "iPhone and Apple TV apps from Xcode projects, written in Swift, Objective-C, C or C++. Widgets and other extensions, Swift packages and CocoaPods work too."),
            Answer(question: "What can't it build?", text: "Apple Watch apps, App Clips, Mac apps, and apps made with React Native, Expo or Flutter."),
            Answer(question: "How do I build an Apple TV app?", text: "Add the Apple TV SDK in Settings, which is a separate one. Then import the project as usual. If a project is for both, switch to Apple TV on its page. It makes an IPA too. Installing that on an Apple TV needs a signing service that supports it."),
            Answer(question: "How do I get the iPhone SDK?", sdk: .iPhone),
            Answer(question: "How do I get the Apple TV SDK?", sdk: .appleTV),
            Answer(question: "How do I import a project?", text: "Tap + and choose a zip, a folder or a GitHub link. The project needs its .xcodeproj file. Loose Swift files aren't enough."),
            Answer(question: "How do I start over?", text: "Tap Start Fresh at the bottom of Settings. It deletes your projects, IPAs, SDKs, keys and settings, and shows the welcome guide. Keep your SDK zips somewhere else first."),
            Answer(question: "Does it need the internet?", text: "Only to import from GitHub, check for updates and download packages. After that, building works offline."),
            Answer(question: "Is my code sent anywhere?", text: "No. The compiler runs on this iPhone."),
        ]),
        ("Building", [
            Answer(question: "Why is the Build button gray?", text: "The reason is in small text under it, and in Before You Build. Usually the SDK or some packages are missing. If there's a Download packages button, tap that first."),
            Answer(question: "What if a library isn't in the project?", text: "Some projects use a library that a script makes on a computer, so it's in neither the project nor its packages. If the app can do without it, turn on Build without it on the project page. The parts that need it won't work. Otherwise, How to Get It on the same page shows where to find the file, and adds it when you have it."),
            Answer(question: "What are the tools for macros?", text: "Macros are small programs in some packages that write code while your app is being built. PocketBuild comes with the most common ones and makes the others itself. For that it needs some tools, which it downloads once for all projects. A finished macro is also shared, so the next project that has it doesn't wait again. None of this makes your apps larger."),
            Answer(question: "Why did the build stop with an error?", text: "The project page shows the first error, with its file and line number. Tap Show Log for the rest, or Share Log to send it, for example to ask an AI about it. You can fix the file under Files, and then build again."),
            Answer(question: "Why does PocketBuild close during a build?", text: "It probably ran out of memory. Close other apps and try again. Setting Build Speed to Steady in Settings can help too. For large projects, sign PocketBuild with Increased Memory Limit turned on, if your signing service offers it."),
            Answer(question: "How long does a build take?", text: "Small apps take seconds and large ones a few minutes. The next time, only the parts that changed are compiled again."),
            Answer(question: "Can I leave PocketBuild during a build?", text: "Yes, on iOS 26 or later. The project page says so once iOS allows it, and iOS shows the progress on the Lock Screen. Swiping PocketBuild away in the app switcher stops the build. If iOS needs the memory or the iPhone gets hot, it can also stop or pause it. The parts that were done are used again next time."),
            Answer(question: "How do I build several apps?", text: "Hold Build on a project's page and add it to the queue, for iPhone, Apple TV or both. Queue then appears at the bottom of the screen. Add more in the same way, or with Add under Queue. Then tap Start. Build on a project's page starts the queue too, with that app first."),
            Answer(question: "Why doesn't my change show up?", text: "Open the project, tap the ••• button at the top and choose Clean Build. It compiles everything in that project again."),
            Answer(question: "What does the note about Metal shaders mean?", text: "Shaders are small programs for the graphics chip. Xcode translates them while building. PocketBuild puts them in the app, and iOS translates them when the app starts. That works for most of them."),
        ]),
        ("GitHub", [
            Answer(question: "How do I update a project?", text: "Projects from GitHub with a newer version have Update next to their name. Open one and tap Update under the Build button. That gets the new version and builds it. What Changed shows what's different. Projects from a zip can't be updated this way."),
            Answer(question: "How do I import a private project?", text: "Paste its link. When GitHub can't find it, PocketBuild asks for a key and shows how to make one. Each project keeps its own key, which you can change on the project page under GitHub → Key."),
            Answer(question: "How do I import someone else's private project?", text: "Ask them for a key that can only read that project. They can cancel it at any time. Or ask for a zip of the project, which needs no key."),
            Answer(question: "Why can't my project be found?", text: "Check the link. If the project is private, its key may have expired. Replace it on the project page under GitHub → Key."),
            Answer(question: "Why is there no Xcode project in it?", text: "Some projects make their .xcodeproj with a tool such as XcodeGen or Tuist. PocketBuild can't run those. Ask the author for a copy with the .xcodeproj file, or make one on a Mac."),
            Answer(question: "What happens to files I edited?", text: "Updating replaces them with the version from GitHub. PocketBuild asks you first."),
        ]),
        ("Installing", [
            Answer(question: "Why can't I just install the IPA?", text: "iOS only installs signed apps. Send the IPA to a signing app or service first."),
            Answer(question: "Where are my IPAs?", text: "Under IPAs, at the bottom of the screen. PocketBuild keeps the last 3 of each project. To keep one longer, share it to the Files app. The logs are in each project's Build History. The newest IPA is also in the Files app, under On My iPhone → PocketBuild. Deleting PocketBuild deletes them all, so copy the ones you want to keep."),
            Answer(question: "Why does the app close when I open it?", text: "Sign it again and check that the signing service supports what it uses. If that doesn't help, use Clean Build."),
            Answer(question: "Why don't notifications, iCloud or sharing between apps work?", text: "Those depend on the certificate the app is signed with. Many signing services don't include them."),
            Answer(question: "Can I put an app in the App Store?", text: "Not with an IPA from PocketBuild. Apple only accepts apps built with Xcode."),
        ]),
        ("SDK and updates", [
            Answer(question: "How do I update PocketBuild?", text: "When there's a new version, Update PocketBuild shows up at the top of Projects. It's also in Settings, next to Version. PocketBuild downloads it and builds it on this iPhone, which takes a minute or two. Then share it to your signing app and install it over this one. Your projects stay."),
            Answer(question: "Does my SDK have to match my iOS version?", text: "No. An older SDK is fine. You only need a newer one to use Apple's newest features."),
            Answer(question: "Why does nothing build after I changed the SDK?", text: "The new SDK may need a newer PocketBuild. Go back to your old SDK in Settings until there's an update."),
        ]),
    ]

    @State private var search = ""

    var body: some View {
        List {
            ForEach(Self.topics, id: \.name) { topic in
                let answers = topic.answers.filter { search.isEmpty || ($0.question + " " + $0.text).localizedCaseInsensitiveContains(search) }
                if !answers.isEmpty {
                    Section(topic.name) {
                        ForEach(answers) { answer in
                            DisclosureGroup(answer.question) {
                                if let platform = answer.sdk { SDKInstructions(platform: platform) } else { Text(answer.text).foregroundStyle(.secondary).textSelection(.enabled) }
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("FAQ")
        .navigationBarTitleDisplayMode(.inline)
    }
}
