import SwiftUI

@main
struct HelloTVApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var count = 0

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(spacing: 40) {
                Text("Hello, Apple TV").font(.system(size: 90, weight: .bold))
                Text("This app was built on an iPhone.").font(.title2)
                Text("Clicks: \(count)").font(.title3.monospacedDigit())
                HStack(spacing: 40) {
                    Button("Add One") { count += 1 }
                    Button("Start Over") { count = 0 }
                }
            }
            .foregroundStyle(.white)
        }
    }
}
