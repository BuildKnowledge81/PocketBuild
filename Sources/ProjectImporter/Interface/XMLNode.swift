import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An element of an XML file, such as a storyboard.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    fileprivate(set) var children: [XMLNode] = []
    fileprivate(set) var text = ""

    init(_ name: String, _ attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }
    var id: String { attributes["id"] ?? "" }
    func first(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }
    /// The child that sets the given property.
    func child(for key: String) -> XMLNode? { children.first { $0["key"] == key } }
    func isOn(_ attribute: String) -> Bool { attributes[attribute] == "YES" }
    func isOff(_ attribute: String) -> Bool { attributes[attribute] == "NO" }
    func number(_ attribute: String) -> Double? { attributes[attribute].flatMap(Double.init) }

    static func parse(_ data: Data) throws -> XMLNode {
        let builder = Builder(), parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), builder.open.isEmpty, let root = builder.root else {
            throw ImportError("isn't valid: \(parser.parserError?.localizedDescription ?? "it ends too early")")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        private(set) var open: [XMLNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let node = XMLNode(name, attributes)
            if let parent = open.last { parent.children.append(node) } else { root = node }
            open.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { open.removeLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) { open.last?.text += string }
    }
}
