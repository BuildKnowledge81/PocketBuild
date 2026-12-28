import Core
import SwiftUI

public struct CheckRow: View {
    let name: String, passed: Bool

    public init(_ name: String, passed: Bool) { (self.name, self.passed) = (name, passed) }

    public static var usesCore: Bool { Greeter().greet("Look") == "Hi, Look" }

    public var body: some View {
        Label(name, systemImage: passed ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(passed ? .green : .red)
    }
}
