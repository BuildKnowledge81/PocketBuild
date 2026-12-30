import Foundation
import ImporterBase
#if canImport(CoreData)
#if canImport(Catcher)
import Catcher
#endif
import CoreData

extension DataModel {
    /// The files to put in the app, such as `Notes.momd/Notes.mom`.
    /// - Parameter module: the module of classes that are marked as the app's own.
    package func compiled(module: String) throws -> [(path: String, data: Data)] {
        #if canImport(ObjectiveC) && canImport(Catcher)
        var result: Result<[(path: String, data: Data)], Error> = .success([])
        // Core Data uses exceptions for anything it doesn't accept, such as a filter that's written wrong.
        if let reason = PBCatchException({ result = Result { try make(module: module) } }) {
            throw ImportError("Core Data doesn't accept the data model \(name): \(reason)")
        }
        return try result.get()
        #else
        return try make(module: module)
        #endif
    }

    private func make(module: String) throws -> [(path: String, data: Data)] {
        var files: [(String, Data)] = [], hashes: [String: [String: Data]] = [:], checksums: [String: String] = [:]
        for version in versions {
            let model = try Self.model(version, module: module)
            hashes[version.name] = model.entityVersionHashesByName
            if #available(iOS 17.0, macOS 14.0, *) { checksums[version.name] = model.versionChecksum }
            let data = try NSKeyedArchiver.archivedData(withRootObject: model, requiringSecureCoding: false)
            files.append((isBundle ? "\(name).momd/\(version.name).mom" : "\(name).mom", data))
        }
        guard isBundle else { return files }
        var info: [String: Any] = ["NSManagedObjectModel_CurrentVersionName": current, "NSManagedObjectModel_VersionHashes": hashes]
        if !checksums.isEmpty { info["NSManagedObjectModel_VersionChecksums"] = checksums }
        files.append(("\(name).momd/VersionInfo.plist", try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)))
        return files
    }

    static func model(_ version: Version, module: String) throws -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        var entities: [String: NSEntityDescription] = [:], links: [String: NSRelationshipDescription] = [:]
        for source in version.entities {
            let entity = NSEntityDescription()
            entity.name = source.name
            entity.managedObjectClassName = source.fullClassName(module: module)
            entity.isAbstract = source.settings["isAbstract"] == "YES"
            if let old = source.settings["elementID"] { entity.renamingIdentifier = old }
            if let modifier = source.settings["versionHashModifier"] { entity.versionHashModifier = modifier }
            if !source.info.isEmpty { entity.userInfo = source.info }
            entities[source.name] = entity
        }
        for source in version.entities {
            var properties: [NSPropertyDescription] = try source.attributes.map(attribute)
            for link in source.relationships {
                let made = NSRelationshipDescription()
                common(made, link.name, link.settings, link.info)
                made.destinationEntity = entities[link.settings["destinationEntity"] ?? ""]
                made.minCount = link.settings["minCount"].flatMap { Int($0) } ?? 0
                made.maxCount = link.isToMany ? link.settings["maxCount"].flatMap { Int($0) } ?? 0 : 1
                made.isOrdered = link.isOrdered
                made.deleteRule = ["No Action": .noActionDeleteRule, "Cascade": .cascadeDeleteRule, "Deny": .denyDeleteRule][link.settings["deletionRule"] ?? ""] ?? .nullifyDeleteRule
                links["\(source.name).\(link.name)"] = made
                properties.append(made)
            }
            for item in source.fetched {
                let made = NSFetchedPropertyDescription()
                common(made, item.name, item.settings, item.info)
                if let request = item.request { made.fetchRequest = Self.request(request, entities) }
                properties.append(made)
            }
            entities[source.name]?.properties = properties
        }
        for source in version.entities {
            for link in source.relationships {
                guard let entity = link.settings["inverseEntity"] ?? link.settings["destinationEntity"], let name = link.settings["inverseName"] else { continue }
                links["\(source.name).\(link.name)"]?.inverseRelationship = links["\(entity).\(name)"]
            }
            let children = version.entities.filter { $0.parent == source.name }.compactMap { entities[$0.name] }
            if !children.isEmpty { entities[source.name]?.subentities = children }
        }
        model.entities = version.entities.compactMap { entities[$0.name] }
        // These look at an entity's properties, so everything else has to be in place.
        for source in version.entities {
            guard let entity = entities[source.name] else { continue }
            if !source.constraints.isEmpty { entity.uniquenessConstraints = source.constraints }
            let indexes = source.indexes.compactMap { index -> NSFetchIndexDescription? in
                let elements = index.elements.compactMap { element -> NSFetchIndexElementDescription? in
                    guard let property = element["property"].flatMap({ entity.propertiesByName[$0] }) else { return nil }
                    let made = NSFetchIndexElementDescription(property: property, collationType: element["type"] == "RTree" ? .rTree : .binary)
                    made.isAscending = element["order"] != "descending"
                    return made
                }
                guard elements.count == index.elements.count, !elements.isEmpty else { return nil }
                let made = NSFetchIndexDescription(name: index.name, elements: elements)
                if let predicate = index.predicate, !predicate.isEmpty { made.partialIndexPredicate = NSPredicate(format: predicate, argumentArray: nil) }
                return made
            }
            if !indexes.isEmpty { entity.indexes = indexes }
        }
        for configuration in version.configurations {
            model.setEntities(configuration.entities.compactMap { entities[$0] }, forConfigurationName: configuration.name)
        }
        for source in version.requests {
            if let name = source.settings["name"] { model.setFetchRequestTemplate(request(source, entities), forName: name) }
        }
        model.versionIdentifiers = [version.identifier]
        return model
    }

    private static func common(_ property: NSPropertyDescription, _ name: String, _ settings: [String: String], _ info: [String: String]) {
        property.name = name
        property.isOptional = settings["optional"] == "YES"
        property.isTransient = settings["transient"] == "YES"
        if let old = settings["elementID"] { property.renamingIdentifier = old }
        if let modifier = settings["versionHashModifier"] { property.versionHashModifier = modifier }
        if settings["spotlightIndexingEnabled"] == "YES" { property.isIndexedBySpotlight = true }
        if !info.isEmpty { property.userInfo = info }
    }

    private static func request(_ source: FetchRequest, _ entities: [String: NSEntityDescription]) -> NSFetchRequest<NSFetchRequestResult> {
        let settings = source.settings, request = NSFetchRequest<NSFetchRequestResult>()
        request.entity = settings["entity"].flatMap { entities[$0] }
        if let predicate = settings["predicateString"], !predicate.isEmpty { request.predicate = NSPredicate(format: predicate, argumentArray: nil) }
        if let type = settings["resultType"].flatMap({ UInt($0) }) { request.resultType = NSFetchRequestResultType(rawValue: type) }
        if let limit = settings["fetchLimit"].flatMap({ Int($0) }) { request.fetchLimit = limit }
        if let size = settings["fetchBatchSize"].flatMap({ Int($0) }) { request.fetchBatchSize = size }
        if let value = settings["includeSubentities"] { request.includesSubentities = value == "YES" }
        if let value = settings["includePropertyValues"] { request.includesPropertyValues = value == "YES" }
        if let value = settings["includesPendingChanges"] { request.includesPendingChanges = value == "YES" }
        if let value = settings["returnObjectsAsFaults"] { request.returnsObjectsAsFaults = value == "YES" }
        if let value = settings["returnDistinctResults"] { request.returnsDistinctResults = value == "YES" }
        return request
    }

    private static func attribute(_ source: Attribute) throws -> NSAttributeDescription {
        let settings = source.settings
        let made: NSAttributeDescription
        if source.isOn("derived"), let text = settings["derivationExpression"], !text.isEmpty {
            let derived = NSDerivedAttributeDescription()
            derived.derivationExpression = NSExpression(format: text, argumentArray: [])
            made = derived
        } else { made = NSAttributeDescription() }
        common(made, source.name, settings, source.info)
        made.attributeType = NSAttributeType(rawValue: DataModel.types[source.type] ?? 0) ?? .undefinedAttributeType
        if source.type == "Transformable" {
            if let transformer = settings["valueTransformerName"], !transformer.isEmpty { made.valueTransformerName = transformer }
            // Swift types such as [String] aren't classes that Core Data could look up.
            if let name = settings["customClassName"], !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || "_.".contains($0) }) { made.attributeValueClassName = name }
        }
        made.allowsExternalBinaryDataStorage = source.isOn("allowsExternalBinaryDataStorage")
        if source.isOn("allowsCloudEncryption") { made.allowsCloudEncryption = true }
        if source.isOn("preserveAfterDeletion") { made.preservesValueInHistoryOnDeletion = true }
        // Calculated values can't have a default, but Xcode still writes one down for numbers.
        let isDerived = made is NSDerivedAttributeDescription
        if !isDerived, let text = settings["defaultValueString"] { made.defaultValue = value(text, source.type) }
        if !isDerived, let time = settings["defaultDateTimeInterval"].flatMap({ Double($0) }) { made.defaultValue = Date(timeIntervalSinceReferenceDate: time) }

        // The limits that Xcode shows under "Validation".
        var rules: [(NSPredicate, Int)] = []
        let isText = source.type == "String", subject = isText ? "length" : "SELF"
        func limit(_ key: String) -> NSObject? {
            if source.type == "Date" { return settings[key.replacingOccurrences(of: "ValueString", with: "DateTimeInterval")].flatMap { Double($0) }.map { NSDate(timeIntervalSinceReferenceDate: $0) } }
            return settings[key].flatMap { isText ? Int($0).map { NSNumber(value: $0) } : value($0, source.type) as? NSNumber }
        }
        if let least = limit("minValueString") { rules.append((NSPredicate(format: "\(subject) >= %@", argumentArray: [least]), isText ? 1670 : source.type == "Date" ? 1640 : 1620)) }
        if let most = limit("maxValueString") { rules.append((NSPredicate(format: "\(subject) <= %@", argumentArray: [most]), isText ? 1660 : source.type == "Date" ? 1630 : 1610)) }
        if let pattern = settings["regularExpressionString"], !pattern.isEmpty { rules.append((NSPredicate(format: "SELF MATCHES %@", argumentArray: [pattern]), 1680)) }
        #if canImport(ObjectiveC)
        // Swift only allows text for the warnings, but Core Data turns numbers into its own error codes, which is what Xcode uses.
        if !rules.isEmpty {
            made.perform(#selector(NSPropertyDescription.setValidationPredicates(_:withValidationWarnings:)), with: rules.map(\.0), with: rules.map { NSNumber(value: $0.1) })
        }
        #endif
        return made
    }

    private static func value(_ text: String, _ type: String) -> Any? {
        switch type {
        case "String": return text
        case "Boolean": return NSNumber(value: ["YES", "true", "1"].contains(text))
        case "Integer 16", "Integer 32", "Integer 64": return Int64(text).map { NSNumber(value: $0) } ?? Double(text).map { NSNumber(value: Int64($0)) }
        case "Double": return Double(text).map { NSNumber(value: $0) }
        case "Float": return Float(text).map { NSNumber(value: $0) }
        case "Decimal": return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")).map { NSDecimalNumber(decimal: $0) }
        case "UUID": return UUID(uuidString: text)
        case "URI": return URL(string: text)
        default: return nil
        }
    }
}
#endif
