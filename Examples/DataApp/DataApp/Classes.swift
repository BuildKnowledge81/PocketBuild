import CoreData

// Xcode makes the rest of this one's code from the data model.
public class Folder: NSManagedObject {
    var shout: String { (name ?? "").uppercased() }
}

// This one is written completely by hand.
@objc(Step)
public class Step: NSManagedObject {
    @NSManaged public var text: String?
    @NSManaged public var note: Note?
}
