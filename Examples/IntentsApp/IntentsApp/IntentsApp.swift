import Intents
import SwiftUI

@main
struct IntentsAppApp: App {
    @UIApplicationDelegateAdaptor private var delegate: Delegate
    private let checks = Checks.run()

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
                Section("Then try it") {
                    Text("Open the Shortcuts app, make a new shortcut, and search for \u{201C}Order Soup\u{201D}. Pick Tomato Soup and run it.")
                }
            }
        }
    }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is OrderSoupIntent ? Kitchen() : nil
    }
}

enum Checks {
    static func run() -> [(name: String, passed: Bool)] {
        let intent = OrderSoupIntent()
        intent.soup = Kitchen.menu[0]
        intent.size = .large
        intent.quantity = 3
        intent.extras = ["Bread", "Salt"]
        let copy = intent.copy() as? OrderSoupIntent
        let saved = (try? NSKeyedArchiver.archivedData(withRootObject: intent, requiringSecureCoding: true))
            .flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: OrderSoupIntent.self, from: $0) }

        var answer: OrderSoupIntentResponse?, soldOut: OrderSoupIntentResponse?, soups: [Soup] = []
        let kitchen: OrderSoupIntentHandling = Kitchen()
        kitchen.handle(intent: intent) { answer = $0 }
        kitchen.provideSoupOptionsCollection(for: intent) { options, _ in soups = options?.allItems ?? [] }
        let chili = OrderSoupIntent()
        chili.soup = Kitchen.menu[1]
        kitchen.handle(intent: chili) { soldOut = $0 }

        return [
            ("The intent file is in the app", Bundle.main.url(forResource: "Kitchen", withExtension: "intentdefinition") != nil),
            ("Own type in an action", intent.soup?.identifier == "tomato" && intent.soup?.displayString == "Tomato Soup"),
            ("Own type's extra detail", Kitchen.menu[1].isSpicy?.boolValue == true && Kitchen.menu[0].isSpicy?.boolValue == false),
            ("Choice from a list", intent.size == .large && chili.size != .large),
            ("Number and list of words", intent.quantity == 3 && intent.extras == ["Bread", "Salt"]),
            ("Copying an action", copy?.size == .large && copy?.soup?.identifier == "tomato"),
            ("Saving and reading an action", saved?.quantity == 3 && saved?.extras?.count == 2),
            ("iOS accepts it as a shortcut", INShortcut(intent: intent) != nil),
            ("Choices for the Shortcuts app", soups.map(\.displayString) == ["Tomato Soup", "Chili Soup"]),
            ("Answer with details", answer?.code == .success && answer?.minutes == 5 && answer?.soup?.identifier == "tomato"),
            ("Own kind of answer", soldOut?.code == .soldOut && soldOut?.soup?.identifier == "chili"),
            ("Names that iOS looks for", ["handleOrderSoup:completion:", "resolveSizeForOrderSoup:withCompletion:", "provideSoupOptionsCollectionForOrderSoup:withCompletion:"]
                .allSatisfy { Kitchen.instancesRespond(to: NSSelectorFromString($0)) }),
        ]
    }
}
