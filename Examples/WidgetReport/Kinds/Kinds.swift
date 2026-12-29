import AppIntents
import Core
import SwiftUI
import WidgetKit

@main
struct AllKinds: WidgetBundle {
    init() { Diary.note("started") }
    var body: some Widget {
        NoneWidget()
        WordWidget()
        NumberWidget()
        ColorWidget()
        MaybeWidget()
    }
}

enum Paint: String, AppEnum {
    case red, green
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Color"
    static let caseDisplayRepresentations: [Paint: DisplayRepresentation] = [.red: "Red", .green: "Green"]
}

/// Each widget has one kind of setting, to see which ones iOS can hand over.
protocol Reported { var said: String { get } }

struct NoneSettings: WidgetConfigurationIntent, Reported {
    static let title: LocalizedStringResource = "No settings"
    var said: String { "none" }
}
struct WordSettings: WidgetConfigurationIntent, Reported {
    static let title: LocalizedStringResource = "A word"
    @Parameter(title: "Word", default: "hello") var word: String
    var said: String { word }
}
struct NumberSettings: WidgetConfigurationIntent, Reported {
    static let title: LocalizedStringResource = "A number"
    @Parameter(title: "Number", default: 7) var number: Int
    var said: String { "\(number)" }
}
struct ColorSettings: WidgetConfigurationIntent, Reported {
    static let title: LocalizedStringResource = "A color"
    @Parameter(title: "Color", default: .green) var paint: Paint
    var said: String { paint.rawValue }
}
struct MaybeSettings: WidgetConfigurationIntent, Reported {
    static let title: LocalizedStringResource = "Maybe a color"
    @Parameter(title: "Color") var paint: Paint?
    var said: String { paint?.rawValue ?? "nothing" }
}

struct Entry: TimelineEntry { let date = Date.now; let text: String }

struct Provider<Settings: WidgetConfigurationIntent & Reported>: AppIntentTimelineProvider {
    let name: String
    func placeholder(in context: Context) -> Entry { Diary.note("\(name) placeholder"); return Entry(text: "…") }
    func snapshot(for settings: Settings, in context: Context) async -> Entry {
        Diary.note("\(name) snapshot: \(settings.said)")
        return Entry(text: settings.said)
    }
    func timeline(for settings: Settings, in context: Context) async -> Timeline<Entry> {
        Diary.note("\(name) TIMELINE: \(settings.said)")
        return Timeline(entries: [Entry(text: settings.said)], policy: .never)
    }
}

struct Look: View {
    let name: String, entry: Entry
    var body: some View {
        VStack { Text(name).font(.caption); Text(entry.text).font(.title2.bold()) }
            .containerBackground(.teal, for: .widget)
    }
}

struct NoneWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "None", intent: NoneSettings.self, provider: Provider(name: "None")) { Look(name: "1 None", entry: $0) }
            .configurationDisplayName("1 None").supportedFamilies([.systemSmall])
    }
}
struct WordWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Word", intent: WordSettings.self, provider: Provider(name: "Word")) { Look(name: "2 Word", entry: $0) }
            .configurationDisplayName("2 Word").supportedFamilies([.systemSmall])
    }
}
struct NumberWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Number", intent: NumberSettings.self, provider: Provider(name: "Number")) { Look(name: "3 Number", entry: $0) }
            .configurationDisplayName("3 Number").supportedFamilies([.systemSmall])
    }
}
struct ColorWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Color", intent: ColorSettings.self, provider: Provider(name: "Color")) { Look(name: "4 Color", entry: $0) }
            .configurationDisplayName("4 Color").supportedFamilies([.systemSmall])
    }
}
struct MaybeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Maybe", intent: MaybeSettings.self, provider: Provider(name: "Maybe")) { Look(name: "5 Maybe", entry: $0) }
            .configurationDisplayName("5 Maybe").supportedFamilies([.systemSmall])
    }
}
