import CodableKit
import Equatable
import Foundation
import MemberwiseInit
import Spyable

@MemberwiseInit(.public) public struct Point {
    public var x = 1
    public let y: Int
}

@Codable struct User {
    @CodableKey("data.uid") let id: Int
    var name: String
    var age = 24

    @CodableHook(.didDecode) mutating func tidy() { name = name.trimmingCharacters(in: .whitespaces) }
}

@Equatable struct Row {
    let title: String
    @EquatableIgnored var closed = false
}

@Spyable protocol Greeter {
    func greet(name: String) -> String
}

/// Each uses a macro that PocketBuild has to make itself.
enum Checks {
    static func memberwiseInit() -> Bool {
        let point = Point(y: 3)
        return point.x == 1 && point.y == 3 && Point(x: 5, y: 6).x == 5
    }

    static func codableKit() -> Bool {
        guard let user = try? JSONDecoder().decode(User.self, from: Data(#"{"data": {"uid": 7}, "name": " Ann "}"#.utf8)),
              let text = (try? JSONEncoder().encode(user)).map({ String(decoding: $0, as: UTF8.self) }) else { return false }
        return user.id == 7 && user.name == "Ann" && user.age == 24 && text.contains(#""data":{"uid":7}"#)
    }

    static func equatable() -> Bool {
        Row(title: "a", closed: true) == Row(title: "a") && Row(title: "a") != Row(title: "b")
    }

    static func spyable() -> Bool {
        let spy = GreeterSpy()
        spy.greetNameReturnValue = "Hi"
        return spy.greet(name: "Bo") == "Hi" && spy.greetNameCallsCount == 1 && spy.greetNameReceivedName == "Bo"
    }
}
