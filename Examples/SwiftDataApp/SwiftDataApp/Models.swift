import Foundation
import SwiftData

enum Genre: String, Codable {
    case story, science
}

struct Place: Codable, Equatable {
    var city: String
    var country: String
}

@Model
final class Author {
    @Attribute(.unique) var name: String
    var born: Int?
    var home: Place?
    @Relationship(deleteRule: .cascade, inverse: \Book.author) var books: [Book] = []

    init(name: String, born: Int? = nil) {
        self.name = name
        self.born = born
    }
}

@Model
final class Book {
    var title: String
    var pages: Int = 100
    var rating: Double?
    var genre: Genre = Genre.story
    var tags: [String] = []
    var added = Date(timeIntervalSince1970: 0)
    @Attribute(.externalStorage) var cover: Data?
    @Transient var opened = false
    var author: Author?

    var isLong: Bool { pages > 300 }

    init(title: String, author: Author? = nil) {
        self.title = title
        self.author = author
    }
}

/// There can only be one stamp for each country and year.
@Model
final class Stamp {
    #Unique<Stamp>([\.country, \.year])
    #Index<Stamp>([\.year], [\.country, \.year])

    var country: String
    var year: Int
    var note: String

    init(country: String, year: Int, note: String) {
        self.country = country
        self.year = year
        self.note = note
    }
}

/// Works with the database away from the screen.
@ModelActor
actor Importer {
    func add(_ titles: [String]) throws -> Int {
        for title in titles { modelContext.insert(Book(title: title)) }
        try modelContext.save()
        return try modelContext.fetchCount(FetchDescriptor<Book>())
    }
}
