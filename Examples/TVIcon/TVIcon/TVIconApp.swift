import SwiftUI

/// The icon has three layers, which move a little when it's selected on the Home Screen. In the top row of the Home Screen,
/// the Top Shelf picture shows above it. The picture in the app has the same layers,
/// and there's an ordinary one as well.
@main
struct TVIconApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 60) {
                Text("This picture has three layers").font(.title2)
                Button { } label: { Image("Card") }.buttonStyle(.card)
                HStack(spacing: 30) {
                    Image("Plain").resizable().frame(width: 120, height: 120)
                    Text("Passed \(["Card", "Plain"].filter { UIImage(named: $0) != nil }.count) of 2").font(.title3)
                }
            }
        }
    }
}
