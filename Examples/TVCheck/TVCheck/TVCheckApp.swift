import AVKit
import SwiftUI

@main
struct TVCheckApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ChecksView().tabItem { Label("Checks", systemImage: "checklist") }
                PostersView().tabItem { Label("Posters", systemImage: "square.grid.2x2") }
                RemoteView().tabItem { Label("Remote", systemImage: "appletvremote.gen4") }
                VideoView().tabItem { Label("Video", systemImage: "play.rectangle") }
            }
        }
    }
}

struct ChecksView: View {
    private let checks = Checks.all

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Passed \(checks.filter(\.passed).count) of \(checks.count)").font(.title).bold()
            ForEach(checks, id: \.name) { check in
                Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(check.passed ? .green : .red)
            }
        }
    }
}

/// The one that's chosen should grow and tilt with the remote.
struct PostersView: View {
    @State private var chosen = "None"

    var body: some View {
        VStack(spacing: 40) {
            Text("Chosen: \(chosen)").font(.headline)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 50) {
                    ForEach(1..<13, id: \.self) { number in
                        Button { chosen = "Poster \(number)" } label: {
                            Image("Poster").resizable().frame(width: 300, height: 450).hueRotation(.degrees(Double(number) * 30))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(60)
            }
        }
    }
}

struct RemoteView: View {
    @State private var last = "Swipe, or press Play/Pause"
    @FocusState private var isFocused: Bool

    var body: some View {
        Text(last)
            .font(.title2)
            .padding(60)
            .background(isFocused ? Color("Brand") : .gray, in: RoundedRectangle(cornerRadius: 30))
            .focusable()
            .focused($isFocused)
            .onMoveCommand { direction in
                switch direction {
                case .left: last = "Left"
                case .right: last = "Right"
                case .up: last = "Up"
                case .down: last = "Down"
                @unknown default: last = "Something else"
                }
            }
            .onPlayPauseCommand { last = "Play/Pause" }
    }
}

struct VideoView: View {
    // One of Apple's public test streams.
    @State private var player = AVPlayer(url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!)

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .onAppear { player.play() }
            .onDisappear { player.pause() }
    }
}
