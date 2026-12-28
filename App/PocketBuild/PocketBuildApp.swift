import SwiftUI

@main
struct PocketBuildApp: App {
    @StateObject private var library = ProjectLibrary()

    var body: some Scene {
        WindowGroup {
            ProjectListView().environmentObject(library)
        }
    }
}
