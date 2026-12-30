import os
import ProjectImporter
import SwiftUI

/// Shown the first time PocketBuild opens: what it does, and what it needs.
struct WelcomeView: View {
    private enum Step: Int, CaseIterable { case hello, sdk, signing, example }

    @EnvironmentObject private var library: ProjectLibrary
    @State private var step = Step.hello
    @State private var isPicking = false
    @State private var problem: String?
    /// Which SDK the instructions are for.
    @State private var platform = Platform.iPhone
    /// Whether to add an example project on the way out.
    let onFinish: (_ addsExample: Bool) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: picture)
                        .font(.system(size: 56)).foregroundStyle(.tint)
                        .frame(maxWidth: .infinity).padding(.top, 12)
                    Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    content
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            // Each step starts at the top, and the ones that fit on the screen don't move.
            .id(step)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { buttons }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step != .hello { Button("Back", systemImage: "chevron.left") { move(-1) }.disabled(library.isImporting) }
                }
                ToolbarItem(placement: .principal) {
                    Text("\(step.rawValue + 1) of \(Step.allCases.count)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .sheet(isPresented: $isPicking) {
                DocumentPicker(kind: .zip) { urls in
                    guard let zip = urls.first else { return }
                    problem = nil
                    Task { problem = await library.addSDK(zip) }
                }
                .ignoresSafeArea()
            }
        }
        .interactiveDismissDisabled()
    }

    private var picture: String {
        switch step {
        case .hello: "hammer.fill"
        case .sdk: "shippingbox.fill"
        case .signing: "signature"
        case .example: "sparkles"
        }
    }

    private var title: String {
        switch step {
        case .hello: "Welcome to PocketBuild"
        case .sdk: "Add Apple's SDKs"
        case .signing: "Installing your apps"
        case .example: "You're ready"
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .hello:
            Text("PocketBuild turns Xcode projects into iPhone and Apple TV apps, right on your iPhone. You don't need a Mac to build.")
            row("folder", "Import", "Add an Xcode project from a zip, a folder or a GitHub link. Private projects work too.")
            row("hammer", "Build", "The compiler runs on this iPhone. Your code isn't sent anywhere.")
            row("square.and.arrow.up", "Share", "You get an IPA file, ready to sign and install.")
        case .sdk:
            Text("An SDK is Apple's description of everything an app can use. There's one for iPhone and one for Apple TV. You add each of them once, and you only need the ones you build for.")
            ForEach(Platform.allCases, id: \.self) { platform in
                if let version = library.sdkVersions[platform] {
                    Label("\(platform.name) SDK \(version) is ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green).bold()
                } else {
                    Label("\(platform.name) SDK isn't added yet", systemImage: "circle").foregroundStyle(.secondary)
                }
            }
            if library.isImporting {
                HStack { ProgressView(); Text("Adding the SDK. This can take a minute…") }
            } else if library.sdkVersions.count < Platform.allCases.count {
                Button { isPicking = true } label: { Label("Choose an SDK Zip", systemImage: "doc.zipper").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).controlSize(.large)
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            if library.sdkVersions.count < Platform.allCases.count {
                Picker("For", selection: $platform) { ForEach(Platform.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                SDKInstructions(platform: platform).id(platform)
            }
        case .signing:
            Text("iOS only installs apps that are signed. PocketBuild makes unsigned IPAs, so you need a signing app or service, or your own certificate from Apple.")
            row("1.circle", "Build", "PocketBuild makes the IPA.")
            row("2.circle", "Share", "Tap Share IPA and send it to your signing app.")
            row("3.circle", "Install", "Sign it there and install it on your iPhone or Apple TV.")
            row("memorychip", "Building large projects", "PocketBuild can use \(memory) of memory now. If a large project makes it close, sign PocketBuild again with Increased Memory Limit turned on.")
        case .example:
            Text("Try the small example first. It shows that everything works, and it builds in seconds.")
            if library.sdkVersions.isEmpty {
                Label("There's no SDK yet. The example works without it, but most other projects need it. You can add it later in Settings.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            row("questionmark.circle", "Need help?", "The FAQ in Settings has answers to common questions.")
        }
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button {
                if step == .example { onFinish(true) } else { move(1) }
            } label: { Text(step == .example ? "Add the Example" : "Continue").bold().frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(library.isImporting)
            Button(step == .example ? "Start Without It" : "Skip Setup") { onFinish(false) }.disabled(library.isImporting)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
    }

    private var memory: String { String(format: "%.1f GB", Double(os_proc_available_memory()) / 1_073_741_824) }

    private func move(_ change: Int) { withAnimation { step = Step(rawValue: step.rawValue + change) ?? step } }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.title2).foregroundStyle(.tint).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

/// How to get the SDK. Apple's license doesn't let PocketBuild come with it.
struct SDKInstructions: View {
    var platform = Platform.iPhone
    private var command: String {
        let file = platform.sdkFile
        return "cd \"$(xcode-select -p)/Platforms/\(file.replacingOccurrences(of: ".sdk", with: ".platform"))/Developer/SDKs\" && zip -qry ~/Desktop/\(file).zip \(file)"
    }
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How to get it").font(.headline)
            Text("The SDK is part of Xcode, so you need a Mac for a few minutes, once. A borrowed one is fine.")
            Text("1. Install Xcode on the Mac and open it once.\(platform == .appleTV ? " In its settings, under Components, get tvOS if it is missing." : "")\n2. Open Terminal and run this:")
            Text(command).font(.caption.monospaced()).textSelection(.enabled)
                .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Button(isCopied ? "Copied" : "Copy Command", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = command
                isCopied = true
            }
            Text("3. Send \(platform.sdkFile).zip from the Desktop to this iPhone, for example with AirDrop.\n4. Save it in Files, and add it to PocketBuild. Keep it zipped.")
            Text("Keep a copy of the zip outside PocketBuild's own folder. Deleting PocketBuild deletes everything in there.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
