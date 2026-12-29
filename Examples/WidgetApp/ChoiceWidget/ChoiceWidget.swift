import AppIntents
import Core
import SwiftUI
import WidgetKit

enum Paint: String, AppEnum {
    case red, green, blue

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Color"
    static let caseDisplayRepresentations: [Paint: DisplayRepresentation] = [.red: "Red", .green: "Green", .blue: "Blue"]
    var color: Color { switch self { case .red: .red; case .green: .green; case .blue: .blue } }
}

/// What a person can change by holding the widget and choosing Edit Widget.
struct Choice: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a color"
    static let description = IntentDescription("Picks the color of the widget.")

    @Parameter(title: "Color", default: .green) var paint: Paint
}

struct ChoiceEntry: TimelineEntry {
    let date: Date
    let paint: Paint
}

struct ChoiceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ChoiceEntry { ChoiceEntry(date: .now, paint: .blue) }
    func snapshot(for choice: Choice, in context: Context) async -> ChoiceEntry { ChoiceEntry(date: .now, paint: choice.paint) }
    func timeline(for choice: Choice, in context: Context) async -> Timeline<ChoiceEntry> {
        Store.ran("Choice")
        return Timeline(entries: [ChoiceEntry(date: .now, paint: choice.paint)], policy: .never)
    }
}

@main
struct ChoiceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Choice", intent: Choice.self, provider: ChoiceProvider()) { entry in
            Text(entry.paint.rawValue.capitalized).font(.title.bold()).foregroundStyle(.white)
                .containerBackground(entry.paint.color, for: .widget)
        }
        .configurationDisplayName("Choice")
        .description("A color that you can change.")
        .supportedFamilies([.systemSmall])
    }
}
