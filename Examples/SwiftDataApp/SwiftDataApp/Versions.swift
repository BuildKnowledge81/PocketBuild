import Foundation
import SwiftData

/// The first version of an app's data.
enum FirstVersion: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Pet.self] }

    @Model
    final class Pet {
        var title: String

        init(title: String) { self.title = title }
    }
}

/// The second version, with one field renamed and two new ones.
enum SecondVersion: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [Pet.self] }

    @Model
    final class Pet {
        @Attribute(originalName: "title") var name: String
        var legs: Int = 4
        var shout: String = ""

        init(name: String) { self.name = name }
    }
}

enum Update: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [FirstVersion.self, SecondVersion.self] }
    static var stages: [MigrationStage] {
        [.custom(fromVersion: FirstVersion.self, toVersion: SecondVersion.self, willMigrate: nil) { context in
            for pet in try context.fetch(FetchDescriptor<SecondVersion.Pet>()) { pet.shout = pet.name.uppercased() }
            try context.save()
        }]
    }
}
