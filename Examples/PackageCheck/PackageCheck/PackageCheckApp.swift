import Algorithms
import Kit
import SQLite3
import SwiftUI

@main
struct PackageCheckApp: App {
    private let checks: [(name: String, passed: Bool)] = [
        ("Downloaded package", Array([1, 1, 2, 3, 3].uniqued()) == [1, 2, 3]),
        ("Objective-C", Kit.greeting("Kit") == "Hi, Kit"),
        ("C++", Kit.joinedLength("pocket", "build") == 11),
        ("C bridging header", bridged_length("hello") == 5),
        ("File in a package", Kit.file()?.hasPrefix("Hello from a file") == true),
        ("Metal", Kit.double([1, 2, 3]) == [2, 4, 6]),
        ("SQLite", sqlite3_libversion_number() > 3_000_000),
    ]

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
            }
        }
    }
}
