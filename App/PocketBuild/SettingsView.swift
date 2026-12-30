import ProjectImporter
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var isPicking = false
    @State private var toDelete: Platform?
    @State private var problem: String?
    @State private var savedSize: Int?
    @State private var hasMacroTools = MacroKit.isInstalled
    let onShowWelcome: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Platform.allCases, id: \.self) { platform in
                        LabeledContent("\(platform.name) SDK", value: library.sdkVersions[platform] ?? "Not added")
                            .swipeActions { if library.sdkVersions[platform] != nil { Button("Delete", role: .destructive) { toDelete = platform }.disabled(library.isImporting) } }
                    }
                    Button("Add or Replace an SDK") { isPicking = true }.disabled(library.isImporting)
                    if library.isImporting { HStack { Text("Importing…").foregroundStyle(.secondary); Spacer(); ProgressView() } }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    ForEach(Platform.allCases, id: \.self) { platform in
                        NavigationLink("How to Get the \(platform.name) SDK") {
                            ScrollView { SDKInstructions(platform: platform).padding() }.navigationTitle("Apple's SDK").navigationBarTitleDisplayMode(.inline)
                        }
                    }
                } header: { Text("Apple's SDK") } footer: { Text("The Apple TV SDK is only needed for Apple TV apps. Swipe left on an SDK to delete it.") }
                Section {
                    LabeledContent("Compiled parts", value: savedSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")
                    Button("Clear") {
                        BuildModel.forgetEarlierBuilds()
                        savedSize = 0
                    }
                    .disabled(savedSize == nil || savedSize == 0)
                    if hasMacroTools {
                        Button("Delete Tools for Macros", role: .destructive) {
                            if let place = MacroKit.place { try? FileManager.default.removeItem(at: place) }
                            hasMacroTools = MacroKit.isInstalled
                        }
                    }
                    NavigationLink { SavedBuildsView() } label: { Label("Saved Builds", systemImage: "clock") }
                } header: { Text("Storage") } footer: {
                    Text("Compiled parts make the next builds faster, and the oldest are removed automatically. After clearing them, each project takes longer once." + (hasMacroTools ? " The tools for macros are shared by all projects. If you delete them, projects that need them download them again." : ""))
                }
                Section("Help") {
                    NavigationLink { HelpView() } label: { Label("Questions and Problems", systemImage: "questionmark.circle") }
                    Button { onShowWelcome(); dismiss() } label: { Label("Show the Welcome Guide", systemImage: "hand.wave") }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    Link("PocketBuild on GitHub", destination: URL(string: "https://github.com/BuildKnowledge81/PocketBuild")!)
                } header: { Text("About") }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $isPicking) {
                DocumentPicker(kind: .zip) { urls in
                    guard let zip = urls.first else { return }
                    problem = nil
                    Task { problem = await library.addSDK(zip) }
                }
                .ignoresSafeArea()
            }
            .alert("Delete the SDK?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
                Button("Delete", role: .destructive) { do { if let toDelete { try library.deleteSDK(for: toDelete) } } catch { problem = error.localizedDescription } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Most projects can't be built without it. You can add it again from its zip.") }
            .task { savedSize = await BuildModel.savedSize() }
        }
    }
}

/// Answers to common questions.
struct HelpView: View {
    private struct Answer: Identifiable {
        let question: String, text: String
        var id: String { question }
    }

    private static let topics: [(name: String, answers: [Answer])] = [
        ("Getting started", [
            Answer(question: "What can PocketBuild build?", text: "iPhone and Apple TV apps from Xcode projects, written in Swift, Objective-C, C or C++. Widgets and other extensions, Swift packages and CocoaPods work too."),
            Answer(question: "What can't it build?", text: "Apple Watch apps, App Clips, Mac apps, and apps made with React Native, Expo or Flutter."),
            Answer(question: "How do I build an Apple TV app?", text: "Add the Apple TV SDK in Settings, which is a separate one. Then import the project as usual. If a project is for both, choose under App on its page. It makes an IPA too. Installing that on an Apple TV needs a signing service that supports it."),
            Answer(question: "How do I import a project?", text: "Tap + and choose a zip, a folder or a GitHub link. The project needs its .xcodeproj file. Loose Swift files aren't enough."),
            Answer(question: "Does it need the internet?", text: "Only to import from GitHub, check for updates and download packages. After that, building works offline."),
            Answer(question: "Is my code sent anywhere?", text: "No. The compiler runs on this iPhone."),
        ]),
        ("Building", [
            Answer(question: "The Build button is gray", text: "The reason is in small text under it, and in Things to know. Usually the SDK or some packages are missing. If there's a Download packages button, tap that first."),
            Answer(question: "A library isn't in the project", text: "Some projects use a library that a script makes on a computer, so it's in neither the project nor its packages. If the app can do without it, turn on Build without it on the project page. The parts that need it won't work. Otherwise, add the finished .a file to the project where its settings expect it."),
            Answer(question: "What are the tools for macros?", text: "Macros are small programs in some packages that write code while your app is being built. PocketBuild comes with the most common ones and makes the others itself. For that it needs some tools, which it downloads once for all projects. A finished macro is also shared, so the next project that has it doesn't wait again. None of this makes your apps larger."),
            Answer(question: "The build stopped with an error", text: "Look for the first line with the word error. It has the file and the line number. Hold the log to select and copy it, for example to ask an AI about it. You can fix the file under Files, and then build again."),
            Answer(question: "PocketBuild closes during a build", text: "It probably ran out of memory. Close other apps and try again. For large projects, sign PocketBuild with Increased Memory Limit turned on, if your signing service offers it."),
            Answer(question: "How long does a build take?", text: "Small apps take seconds and large ones a few minutes. The next time, only the parts that changed are compiled again."),
            Answer(question: "Can I leave PocketBuild during a build?", text: "Yes, on iOS 26 or later. The project page says so once iOS allows it, and iOS shows the progress on the Lock Screen. Swiping PocketBuild away in the app switcher stops the build. If iOS needs the memory or the iPhone gets hot, it can also stop or pause it. The parts that were done are used again next time."),
            Answer(question: "My change doesn't show up", text: "Open the project, tap the ••• button at the top and choose Build Everything Again."),
            Answer(question: "What does the note about Metal shaders mean?", text: "Shaders are small programs for the graphics chip. Xcode translates them while building. PocketBuild puts them in the app, and iOS translates them when the app starts. That works for most of them."),
        ]),
        ("GitHub", [
            Answer(question: "How do I update a project?", text: "Open a project that you imported from GitHub. If there's a newer version, tap Update and build again. Projects from a zip can't be updated this way."),
            Answer(question: "How do I import a private project?", text: "Paste its link. When GitHub can't find it, PocketBuild asks for a key and shows how to make one. Each project keeps its own key, which you can change on the project page under GitHub → Key."),
            Answer(question: "How do I import someone else's private project?", text: "Ask them for a key that can only read that project. They can cancel it at any time. Or ask for a zip of the project, which needs no key."),
            Answer(question: "My project can't be found", text: "Check the link. If the project is private, its key may have expired. Replace it on the project page under GitHub → Key."),
            Answer(question: "There's no Xcode project in it", text: "Some projects make their .xcodeproj with a tool such as XcodeGen or Tuist. PocketBuild can't run those. Ask the author for a copy with the .xcodeproj file, or make one on a Mac."),
            Answer(question: "What happens to files I edited?", text: "Updating replaces them with the version from GitHub. PocketBuild asks you first."),
        ]),
        ("Installing", [
            Answer(question: "Why can't I just install the IPA?", text: "iOS only installs signed apps. Send the IPA to a signing app or service first."),
            Answer(question: "Where are my IPAs?", text: "Each project page has the last build and a Build History, with the last 3 IPAs and 30 logs. Pin a build to keep it. The newest IPA is also in the Files app, under On My iPhone → PocketBuild. Deleting PocketBuild deletes them all, so copy the ones you want to keep."),
            Answer(question: "The app closes when I open it", text: "Sign it again and check that the signing service supports what it uses. If that doesn't help, use Build Everything Again."),
            Answer(question: "Notifications, iCloud or sharing between apps don't work", text: "Those depend on the certificate the app is signed with. Many signing services don't include them."),
            Answer(question: "Can I put an app in the App Store?", text: "Not with an IPA from PocketBuild. Apple only accepts apps built with Xcode."),
        ]),
        ("SDK and updates", [
            Answer(question: "Does my SDK have to match my iOS version?", text: "No. An older SDK is fine. You only need a newer one to use Apple's newest features."),
            Answer(question: "Nothing builds after I changed the SDK", text: "The new SDK may need a newer PocketBuild. Go back to your old SDK in Settings until there's an update."),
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
                            DisclosureGroup(answer.question) { Text(answer.text).foregroundStyle(.secondary).textSelection(.enabled) }
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Questions and Problems")
        .navigationBarTitleDisplayMode(.inline)
    }
}
