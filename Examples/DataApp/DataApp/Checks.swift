import CoreData

/// Saves a small database and reads it back, checking each part of the data model on the way.
enum Checks {
    typealias Result = (name: String, passed: Bool)

    static func run() -> (results: [Result], error: String?) {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = folder.appendingPathComponent("Notes.sqlite")

            let bundle = Bundle.main.url(forResource: "Notes", withExtension: "momd")
            check("Data model is in the app", bundle != nil)
            guard let bundle, let old = NSManagedObjectModel(contentsOf: bundle.appendingPathComponent("Notes.mom")),
                  let model = NSManagedObjectModel(contentsOf: bundle) else { return (results, "The data model can't be opened") }
            check("Newest version is used", model.entitiesByName.count == 4 && old.entitiesByName.count == 1)

            // A database from the first version of the app.
            try autoreleasepool {
                let coordinator = NSPersistentStoreCoordinator(managedObjectModel: old)
                let opened = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: store)
                let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
                context.persistentStoreCoordinator = coordinator
                NSEntityDescription.insertNewObject(forEntityName: "Folder", into: context).setValue("Old folder", forKey: "title")
                try context.save()
                context.reset()
                try coordinator.remove(opened)
            }

            func open() throws -> NSPersistentContainer {
                let container = NSPersistentContainer(name: "Notes", managedObjectModel: model)
                container.persistentStoreDescriptions = [NSPersistentStoreDescription(url: store)]
                var problem: Error?
                container.loadPersistentStores { problem = $1 }
                if let problem { throw problem }
                return container
            }
            func close(_ container: NSPersistentContainer) throws {
                container.viewContext.reset()
                for store in container.persistentStoreCoordinator.persistentStores { try container.persistentStoreCoordinator.remove(store) }
            }

            let first = try open(), context = first.viewContext
            let folders: [Folder] = try context.fetch(Folder.fetchRequest())
            check("Old database is updated", folders.count == 1)
            check("Renamed field keeps its data", folders.first?.name == "Old folder")
            check("Class in the app's own code", folders.first?.shout == "OLD FOLDER")

            let note = Note(context: context)
            check("Starting values", note.title == "Untitled" && note.pinned && note.priority == 3)
            check("Starting decimal", note.price == NSDecimalNumber(string: "1.5"))
            note.title = "Shopping"
            note.created = Date(timeIntervalSince1970: 1000)
            note.link = URL(string: "https://example.com")
            note.uid = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")
            note.tags = ["red", "blue"]
            note.photo = Data(repeating: 7, count: 300_000)
            for text in ["one", "two", "three"] {
                let step = Step(context: context)
                step.text = text
                note.addToSteps(step)
            }
            folders.first?.addToNotes(note)
            try context.save()
            try close(first)

            let second = try open(), again = second.viewContext
            let notes: [Note] = try again.fetch(Note.fetchRequest())
            let found = notes.first
            check("Text and dates", found?.title == "Shopping" && found?.created == Date(timeIntervalSince1970: 1000))
            check("Links and IDs", found?.link?.host == "example.com" && found?.uid?.uuidString.hasPrefix("E621") == true)
            check("Lists", found?.tags == ["red", "blue"])
            check("Large files", found?.photo?.count == 300_000)
            check("Link to one", found?.folder?.name == "Old folder")
            check("Links in order", found?.steps?.compactMap { ($0 as? Step)?.text } == ["one", "two", "three"])
            check("Parent type", (found as Entry?) != nil && model.entitiesByName["Entry"]?.isAbstract == true)
            check("Calculated field", found?.folder?.noteCount == 1)

            let template = model.fetchRequestFromTemplate(withName: "FolderNamed", substitutionVariables: ["NAME": "Old folder"])
            check("Saved search", try template.map { try again.fetch($0).count } == 1)
            check("Fast lookup", model.entitiesByName["Note"]?.indexes.contains { $0.name == "byPriority" } == true)
            check("Configuration", model.entities(forConfigurationName: "Everything")?.count == 4)

            found?.priority = 9
            var refused = false
            do { try again.save() } catch { refused = (error as NSError).code == NSValidationNumberTooLargeError }
            check("Limits are enforced", refused)
            again.rollback()

            let copy = Folder(context: again)
            copy.name = "Old folder"
            var clash = false
            do { try again.save() } catch { clash = true }
            check("No duplicates", clash)
            again.rollback()

            if let owner = found?.folder { again.delete(owner) }
            try again.save()
            check("Deleting takes the rest along", try again.count(for: NSFetchRequest<Note>(entityName: "Note")) == 0 && again.count(for: NSFetchRequest<Step>(entityName: "Step")) == 0)
            try close(second)
            return (results, nil)
        } catch { return (results, "\(error)") }
    }
}
