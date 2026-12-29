import Intents

/// What happens when someone orders soup, from the Shortcuts app or by asking Siri.
/// `OrderSoupIntentHandling` and the other classes here are made from Kitchen.intentdefinition.
final class Kitchen: NSObject, OrderSoupIntentHandling {
    static let menu: [Soup] = [("tomato", "Tomato Soup", false), ("chili", "Chili Soup", true)].map { id, name, isSpicy in
        let soup = Soup(identifier: id, display: name)
        soup.isSpicy = NSNumber(value: isSpicy)
        return soup
    }

    func provideSoupOptionsCollection(for intent: OrderSoupIntent, with completion: @escaping (INObjectCollection<Soup>?, Error?) -> Void) {
        completion(INObjectCollection(items: Self.menu), nil)
    }

    func resolveSoup(for intent: OrderSoupIntent, with completion: @escaping (SoupResolutionResult) -> Void) {
        completion(intent.soup.map { SoupResolutionResult.success(with: $0) } ?? .disambiguation(with: Self.menu))
    }

    func resolveSize(for intent: OrderSoupIntent) async -> SoupSizeResolutionResult {
        intent.size == .unknown ? .needsValue() : .success(with: intent.size)
    }

    func resolveQuantity(for intent: OrderSoupIntent, with completion: @escaping (OrderSoupQuantityResolutionResult) -> Void) {
        let quantity = intent.quantity?.intValue ?? 1
        completion(quantity > 10 ? .unsupported(forReason: .tooMany) : .success(with: quantity))
    }

    func resolveExtras(for intent: OrderSoupIntent) async -> [INStringResolutionResult] {
        (intent.extras ?? []).map { .success(with: $0) }
    }

    func handle(intent: OrderSoupIntent, completion: @escaping (OrderSoupIntentResponse) -> Void) {
        guard let soup = intent.soup else { return completion(OrderSoupIntentResponse(code: .failure, userActivity: nil)) }
        completion(soup.identifier == "chili" ? .soldOut(soup: soup) : .success(soup: soup, minutes: 5))
    }
}
