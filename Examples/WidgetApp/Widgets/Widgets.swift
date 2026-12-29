import ActivityKit
import AppIntents
import Core
import SwiftUI
import WidgetKit

@main
struct AllWidgets: WidgetBundle {
    var body: some Widget {
        CounterWidget()
        TimerWidget()
    }
}

struct CounterEntry: TimelineEntry {
    let date: Date
    let count: Int
    let greeting: String?
}

struct CounterProvider: TimelineProvider {
    func placeholder(in context: Context) -> CounterEntry { CounterEntry(date: .now, count: 0, greeting: nil) }
    func getSnapshot(in context: Context, completion: @escaping (CounterEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CounterEntry>) -> Void) {
        Store.ran("Counter")
        if Store.greeting != nil { Store.ran("Counter with greeting") }
        completion(Timeline(entries: [entry()], policy: .never))
    }
    private func entry() -> CounterEntry { CounterEntry(date: .now, count: Store.count, greeting: Store.greeting) }
}

struct AddOne: AppIntent {
    static let title: LocalizedStringResource = "Add one"

    func perform() async throws -> some IntentResult {
        Store.count += 1
        Store.ran("Button")
        return .result()
    }
}

struct CounterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Counter", provider: CounterProvider()) { CounterView(entry: $0) }
            .configurationDisplayName("Counter")
            .description("Shows the app's counter.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct CounterView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CounterEntry

    var body: some View {
        VStack(spacing: 6) {
            Text("\(entry.count)").font(.system(size: family == .accessoryRectangular ? 24 : 44, weight: .bold)).contentTransition(.numericText())
            if family != .accessoryRectangular {
                Button(intent: AddOne()) { Label("Add one", systemImage: "plus") }.tint(.white)
                Text(entry.greeting ?? "No shared folder").font(.caption2)
            }
        }
        .foregroundStyle(.white)
        .containerBackground(LinearGradient(colors: [.indigo, .purple], startPoint: .top, endPoint: .bottom), for: .widget)
    }
}

struct TimerWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivity.self) { context in
            HStack {
                Label(context.attributes.title, systemImage: "cup.and.saucer.fill")
                Spacer()
                remaining(context.state)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label(context.attributes.title, systemImage: "cup.and.saucer.fill") }
                DynamicIslandExpandedRegion(.trailing) { remaining(context.state) }
            } compactLeading: {
                Image(systemName: "cup.and.saucer.fill")
            } compactTrailing: {
                remaining(context.state)
            } minimal: {
                Image(systemName: "cup.and.saucer.fill")
            }
        }
    }

    private func remaining(_ state: TimerActivity.ContentState) -> some View {
        Store.ran("Activity")
        return Text(timerInterval: Date.now...max(state.end, .now), countsDown: true).monospacedDigit().frame(maxWidth: 60)
    }
}

#Preview(as: .systemSmall) {
    CounterWidget()
} timeline: {
    CounterEntry(date: .now, count: 3, greeting: "Hello")
}
