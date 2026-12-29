import Foundation
import Observation
import SwiftData

/// Saves a small database and reads it back, checking each part of SwiftData on the way.
enum Checks {
    typealias Result = (name: String, passed: Bool)

    @MainActor
    static func run() async -> (results: [Result], error: String?) {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }

            let store = folder.appendingPathComponent("Library.store")
            func open() throws -> ModelContainer {
                try ModelContainer(for: Author.self, Book.self, Stamp.self,
                                   configurations: ModelConfiguration(url: store, cloudKitDatabase: .none))
            }

            // Write everything, then look at it through a second connection to the same file.
            let first = try open(), writing = ModelContext(first)
            let ada = Author(name: "Ada", born: 1815)
            ada.home = Place(city: "London", country: "England")
            let notes = Book(title: "Notes on the Engine", author: ada)
            check("Starting values", notes.pages == 100 && notes.genre == .story && notes.rating == nil)
            notes.pages = 350
            notes.rating = 4.5
            notes.genre = .science
            notes.tags = ["old", "clever"]
            notes.cover = Data(repeating: 7, count: 300_000)
            notes.opened = true
            writing.insert(ada)
            writing.insert(notes)
            writing.insert(Book(title: "Letters", author: ada))
            writing.insert(Book(title: "A Cookbook"))
            try writing.save()

            let second = try open(), context = second.mainContext
            func books(_ predicate: Predicate<Book>? = nil) throws -> [Book] {
                try context.fetch(FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.title)]))
            }
            let all = try books()
            check("Saved and read back", all.map(\.title) == ["A Cookbook", "Letters", "Notes on the Engine"])
            guard let book = all.last, let author = book.author else { return (results, "The books can't be read back") }
            check("Numbers", book.pages == 350 && book.rating == 4.5 && book.isLong)
            check("Own enum", book.genre == .science)
            check("Own struct", author.home == Place(city: "London", country: "England"))
            check("List of texts", book.tags == ["old", "clever"])
            check("Large data", book.cover?.count == 300_000)
            check("@Transient isn't saved", !book.opened)
            check("Relationship from both sides", author.name == "Ada" && author.books.count == 2)

            // Searching
            let word = "ENGINE"
            check("Search text", try books(#Predicate { $0.title.localizedStandardContains(word) }).map(\.title) == [book.title])
            let name = "Ada", limit = 200
            check("Search through a relationship", try books(#Predicate { $0.author?.name == name && $0.pages < limit }).map(\.title) == ["Letters"])
            check("Search with a missing value", try books(#Predicate { ($0.rating ?? 0) > 4 }).count == 1)
            let writers = FetchDescriptor<Author>(predicate: #Predicate { author in author.books.contains { $0.pages > limit } })
            check("Search in a list", try context.fetchCount(writers) == 1)
            let long = #Expression<Book, Bool> { $0.pages > limit }
            check("#Expression", try books(#Predicate { long.evaluate($0) }).count == 1)
            var longest = FetchDescriptor<Book>(sortBy: [SortDescriptor(\.pages, order: .reverse), SortDescriptor(\.title)])
            longest.fetchLimit = 2
            check("Sort and limit", try context.fetch(longest).map(\.title) == ["Notes on the Engine", "A Cookbook"])

            // Changing
            let seen = Flag()
            withObservationTracking { _ = book.title } onChange: { seen.isSet = true }
            book.title = "Changed"
            check("Screen hears about changes", seen.isSet && context.hasChanges)
            context.rollback()
            check("Undo unsaved changes", try books().last?.title == "Notes on the Engine")

            let other = Author(name: "Ada", born: 1816)
            context.insert(other)
            try context.save()
            let namesakes = try context.fetch(FetchDescriptor<Author>())
            check("@Attribute(.unique)", namesakes.count == 1 && namesakes.first?.born == 1816)
            for note in ["first", "second"] {
                context.insert(Stamp(country: "Peru", year: 1900, note: note))
                try context.save()
            }
            context.insert(Stamp(country: "Peru", year: 1901, note: "third"))
            try context.save()
            let stamps = try context.fetch(FetchDescriptor<Stamp>(sortBy: [SortDescriptor(\.year)]))
            check("#Unique and #Index", stamps.map(\.note) == ["second", "third"])

            check("@ModelActor", try await Importer(modelContainer: second).add(["One", "Two"]) == 5)

            let reader = ModelContext(second)
            let owner = Author(name: "Grace")
            reader.insert(owner)
            reader.insert(Book(title: "Compilers", author: owner))
            try reader.save()
            let before = try reader.fetchCount(FetchDescriptor<Book>())
            reader.delete(owner)
            try reader.save()
            check("Deleting an author deletes the books", try before == 6 && reader.fetchCount(FetchDescriptor<Book>()) == 5)

            // A database from the first version of the app.
            let pets = folder.appendingPathComponent("Pets.store")
            try autoreleasepool {
                let old = try ModelContainer(for: Schema(versionedSchema: FirstVersion.self),
                                             configurations: ModelConfiguration(url: pets, cloudKitDatabase: .none))
                let context = ModelContext(old)
                context.insert(FirstVersion.Pet(title: "Rex"))
                try context.save()
            }
            let updated = try ModelContainer(for: Schema(versionedSchema: SecondVersion.self), migrationPlan: Update.self,
                                             configurations: ModelConfiguration(url: pets, cloudKitDatabase: .none))
            let pet = try ModelContext(updated).fetch(FetchDescriptor<SecondVersion.Pet>()).first
            check("Old database is updated", pet?.name == "Rex" && pet?.legs == 4)
            check("Own steps during the update", pet?.shout == "REX")
        } catch {
            return (results, "\(error)")
        }
        return (results, nil)
    }

    private final class Flag: @unchecked Sendable {
        var isSet = false
    }
}
