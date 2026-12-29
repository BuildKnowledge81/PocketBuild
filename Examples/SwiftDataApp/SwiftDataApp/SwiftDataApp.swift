import SwiftData
import SwiftUI

@main
struct SwiftDataAppApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .modelContainer(for: [Author.self, Book.self, Stamp.self])
    }
}

struct ContentView: View {
    @State private var results: [Checks.Result] = []
    @State private var error: String?
    @State private var onlyLong = false

    var body: some View {
        List {
            Section("My books") {
                Toggle("Only long ones", isOn: $onlyLong.animation())
                BookList(onlyLong: onlyLong)
            }
            Section("Passed \(results.filter(\.passed).count) of 24") {
                ForEach(results, id: \.name) { result in
                    Label(result.name, systemImage: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(result.passed ? .green : .red)
                }
            }
            if let error { Section("Stopped") { Text(error).textSelection(.enabled) } }
        }
        .task {
            guard results.isEmpty else { return }
            let outcome = await Checks.run()
            var wedge = Wedge(start: 1, end: 2)
            wedge.animatableData = Wedge(start: 3, end: 5).animatableData
            results = outcome.results + [("@Animatable", wedge.start == 3 && wedge.end == 5)]
            error = outcome.error
        }
    }
}

/// These books stay in the app, also after closing it.
struct BookList: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @Query(sort: \Author.name) private var authors: [Author]

    init(onlyLong: Bool) {
        _books = Query(filter: #Predicate { !onlyLong || $0.pages > 300 }, sort: \.added, order: .reverse, animation: .default)
    }

    var body: some View {
        Button("Add a book", systemImage: "plus") {
            let author = authors.first ?? Author(name: "Me")
            let book = Book(title: "Book \(books.count + 1)", author: author)
            book.pages = .random(in: 50...600)
            book.added = .now
            context.insert(book)
        }
        ForEach(books) { book in
            HStack {
                Wedge(start: 0, end: Double(book.pages) / 600).frame(width: 24, height: 24)
                Text(book.title)
                Spacer()
                Text("\(book.pages) pages").foregroundStyle(.secondary)
            }
        }
        .onDelete { for index in $0 { context.delete(books[index]) } }
    }
}

/// A slice of a circle.
@Animatable
struct Wedge: Shape {
    var start: Double
    var end: Double
    @AnimatableIgnored var clockwise = false

    init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            path.move(to: center)
            path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(start * 360 - 90), endAngle: .degrees(end * 360 - 90), clockwise: clockwise)
        }
    }
}

#Preview {
    ContentView()
}
