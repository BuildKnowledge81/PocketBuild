import CasePaths
import Dependencies
import DependenciesMacros
import Foundation
import Perception
import SQLiteData

@Table struct Person: Equatable {
    let id: Int
    var firstName = ""
    @Column("years") var age = 0
}

@CasePathable enum Choice {
    case number(Int), nothing
}

@DependencyClient struct Greeter: Sendable {
    var greet: @Sendable (_ name: String) -> String = { _ in "" }
}

extension Greeter: TestDependencyKey, DependencyKey {
    static let liveValue = Greeter(greet: { "Hello, \($0)" })
    static let testValue = Greeter()
}

@Perceptible final class Score {
    var points = 0
}

enum Checks {
    /// Saves people in a real database, using queries that @Table wrote.
    static func database() -> Bool {
        do {
            let database = try DatabaseQueue()
            return try database.write { db in
                try #sql("CREATE TABLE \"persons\" (\"id\" INTEGER PRIMARY KEY, \"firstName\" TEXT NOT NULL, \"years\" INTEGER NOT NULL)").execute(db)
                try Person.insert {
                    Person(id: 1, firstName: "Ada", age: 36)
                    Person(id: 2, firstName: "Tim", age: 9)
                    Person(id: 3, firstName: "Bo", age: 50)
                }.execute(db)
                let names = try Person.where { $0.age > 18 }.order(by: \.firstName).select(\.firstName).fetchAll(db)
                let count = try #sql("SELECT count(*) FROM \(Person.self)", as: Int.self).fetchOne(db)
                return names == ["Ada", "Bo"] && count == 3
            }
        } catch {
            print(error)
            return false
        }
    }

    static func casePaths() -> Bool {
        Choice.number(5)[case: \.number] == 5 && Choice.nothing.is(\.nothing) && !Choice.nothing.is(\.number)
    }

    static func dependencies() -> Bool {
        let normal = withDependencies { $0[Greeter.self] = .liveValue } operation: { hello() }
        let changed = withDependencies { $0[Greeter.self].greet = { "Bye, \($0)" } } operation: { hello() }
        return normal == "Hello, Kit" && changed == "Bye, Kit"
    }

    private static func hello() -> String {
        @Dependency(Greeter.self) var greeter
        return greeter.greet("Kit")
    }

    static func perception() -> Bool {
        final class Flag: @unchecked Sendable { var isOn = false }
        let score = Score(), flag = Flag()
        withPerceptionTracking { _ = score.points } onChange: { flag.isOn = true }
        score.points = 1
        return flag.isOn && score.points == 1
    }
}
