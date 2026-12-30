import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An element of an XML file, such as a storyboard.
package final class MarkupNode {
    package let name: String
    package let attributes: [String: String]
    package fileprivate(set) var children: [MarkupNode] = []
    package fileprivate(set) var text = ""

    package init(_ name: String, _ attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    package subscript(_ attribute: String) -> String? { attributes[attribute] }
    package var id: String { attributes["id"] ?? "" }
    package func first(_ name: String) -> MarkupNode? { children.first { $0.name == name } }
    package func all(_ name: String) -> [MarkupNode] { children.filter { $0.name == name } }
    /// The child that sets the given property.
    package func child(for key: String) -> MarkupNode? { children.first { $0["key"] == key } }
    package func isOn(_ attribute: String) -> Bool { attributes[attribute] == "YES" }
    package func isOff(_ attribute: String) -> Bool { attributes[attribute] == "NO" }
    package func number(_ attribute: String) -> Double? { attributes[attribute].flatMap(Double.init) }

    package static func parse(_ data: Data) throws -> MarkupNode {
        let builder = Builder(), parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), builder.open.isEmpty, let root = builder.root else {
            throw ImportError("isn't valid: \(parser.parserError?.localizedDescription ?? "it ends too early")")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: MarkupNode?
        private(set) var open: [MarkupNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let node = MarkupNode(name, attributes)
            if let parent = open.last { parent.children.append(node) } else { root = node }
            open.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { open.removeLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) { open.last?.text += string }
    }
}
