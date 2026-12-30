import SwiftUI

/// Why Apple's code closed the app last time, if it did.
enum ClosingReason {
    static let file = URL.cachesDirectory.appendingPathComponent("Closed.txt")

    static func startSaving() {
        NSSetUncaughtExceptionHandler { exception in
            try? Data((exception.reason ?? exception.name.rawValue).utf8).write(to: ClosingReason.file)
        }
    }
}

@main
struct PocketBuildApp: App {
    @StateObject private var library = ProjectLibrary()

    init() {
        ClosingReason.startSaving()
        BackgroundBuild.register()
        UpdateNotices.register()
        BuildModel.prepareMacroTools()
    }

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(library)
                .task { await SelfUpdate.deleteInstalled(projects: Set(library.projects.map(\.name))) }
        }
    }
}
