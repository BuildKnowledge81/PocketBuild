import SwiftUI

/// The icon has three layers, which move a little when it's selected on the Home Screen. In the top row of the Home Screen,
/// the Top Shelf picture shows above it. The picture in the app has the same layers.
@main
struct TVIconApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 60) {
                Text("This picture has three layers").font(.title2)
                Button { } label: { Image("Card") }.buttonStyle(.card)
                Text(UIImage(named: "Card") == nil ? "The picture is missing" : "The picture was found")
            }
        }
    }
}
