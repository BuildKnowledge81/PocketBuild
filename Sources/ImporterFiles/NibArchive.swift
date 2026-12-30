import Foundation
import ImporterBase

/// One object in a compiled interface file (`.nib`).
final class NibObject {
    enum Value {
        case int(Int), bool(Bool), float(Double), double(Double), bytes([UInt8]), null, object(NibObject)
    }

    private(set) var className: String
    /// What iOS should create if it doesn't know the class.
    private(set) var fallback: String?
    private(set) var values: [(key: String, value: Value)] = []
    /// The UIKit class, even when the object uses one of the app's own classes.
    let kind: String

    init(_ className: String, fallback: String? = nil, _ values: [(String, Value?)] = []) {
        self.className = className
        self.fallback = fallback
        kind = className
        for (key, value) in values { self[key] = value }
    }

    subscript(_ key: String) -> Value? {
        get { values.first { $0.key == key }?.value }
        set {
            if let index = values.firstIndex(where: { $0.key == key }) {
                if let newValue { values[index].value = newValue } else { values.remove(at: index) }
            } else if let newValue { values.append((key, newValue)) }
        }
    }

    /// Makes iOS create one of the app's own classes in place of the UIKit one.
    func useClass(_ name: String) {
        self["UIClassName"] = .text(name)
        self["UIOriginalClassName"] = .text(kind)
        className = "UIClassSwapper"
        fallback = nil
    }

    /// Adds to a list of objects, creating it when needed.
    func append(_ item: NibObject, to key: String, list type: String = "NSMutableArray") {
        guard case .object(let list)? = self[key] else { return self[key] = .list([item], type: type) }
        list.values.append((Self.element, .object(item)))
    }

    var items: [NibObject] {
        values.compactMap { if $0.key == Self.element, case .object(let item) = $0.value { return item } else { return nil } }
    }

    fileprivate static let element = "UINibEncoderEmptyKey"

    static func collection(_ type: String, _ values: [Value]) -> NibObject {
        let object = NibObject(type, [("NSInlinedValue", .bool(true))])
        object.values += values.map { (element, $0) }
        return object
    }
}

extension NibObject.Value {
    typealias Value = NibObject.Value

    static func text(_ text: String) -> Value { .object(NibObject("NSString", [("NS.bytes", .bytes(Array(text.utf8)))])) }
    static func numbers(_ numbers: [Double]) -> Value {
        .bytes([7] + numbers.flatMap { number in withUnsafeBytes(of: number.bitPattern.littleEndian) { Array($0) } })
    }
    static func list(_ items: [NibObject], type: String = "NSArray") -> Value { .object(.collection(type, items.map { .object($0) })) }
    static func dictionary(_ pairs: [(Value, Value)], type: String = "NSDictionary") -> Value {
        .object(.collection(type, pairs.flatMap { [$0.0, $0.1] }))
    }
    static func number(_ number: Int) -> Value { .object(NibObject("NSNumber", [("NS.intval", .int(number))])) }
    static func number(_ number: Double) -> Value { .object(NibObject("NSNumber", [("NS.dblval", .double(number))])) }
}

/// Writes objects in the form that iOS reads interface files from.
enum NibArchive {
    static func encode(_ root: NibObject) -> Data {
        // Every object gets a number the first time it's met. Equal strings are shared.
        var indexes: [ObjectIdentifier: Int] = [:], strings: [[UInt8]: Int] = [:], objects: [NibObject] = []
        func text(_ object: NibObject) -> [UInt8]? {
            guard object.className == "NSString", case .bytes(let bytes)? = object["NS.bytes"] else { return nil }
            return bytes
        }
        func visit(_ object: NibObject) {
            guard indexes[ObjectIdentifier(object)] == nil else { return }
            if let bytes = text(object) {
                if let index = strings[bytes] { indexes[ObjectIdentifier(object)] = index; return }
                strings[bytes] = objects.count
            }
            indexes[ObjectIdentifier(object)] = objects.count
            objects.append(object)
            for case (_, .object(let child)) in object.values { visit(child) }
        }
        visit(root)

        var keys: [String: Int] = [:], keyNames: [String] = [], classes: [String: Int] = [:], classNames: [(name: String, fallback: String?)] = []
        func key(_ name: String) -> Int {
            if let index = keys[name] { return index }
            keys[name] = keyNames.count
            keyNames.append(name)
            return keyNames.count - 1
        }
        func classIndex(_ name: String, _ fallback: String?) -> Int {
            if let index = classes[name] { return index }
            classes[name] = classNames.count
            classNames.append((name, fallback))
            return classNames.count - 1
        }
        var objectBytes: [UInt8] = [], valueBytes: [UInt8] = [], valueCount = 0
        for object in objects {
            varint(classIndex(object.className, object.fallback), to: &objectBytes)
            varint(valueCount, to: &objectBytes)
            varint(object.values.count, to: &objectBytes)
            valueCount += object.values.count
            for (name, value) in object.values {
                varint(key(name), to: &valueBytes)
                switch value {
                case .int(let number):
                    if let small = Int8(exactly: number) { append(0, small, to: &valueBytes) }
                    else if let medium = Int16(exactly: number) { append(1, medium, to: &valueBytes) }
                    else if let large = Int32(exactly: number) { append(2, large, to: &valueBytes) }
                    else { append(3, Int64(number), to: &valueBytes) }
                case .bool(let flag): valueBytes.append(flag ? 5 : 4)
                case .float(let number): append(6, Float(number).bitPattern, to: &valueBytes)
                case .double(let number): append(7, number.bitPattern, to: &valueBytes)
                case .bytes(let bytes):
                    valueBytes.append(8)
                    varint(bytes.count, to: &valueBytes)
                    valueBytes += bytes
                case .null: valueBytes.append(9)
                case .object(let child): append(10, UInt32(indexes[ObjectIdentifier(child)]!), to: &valueBytes)
                }
            }
        }
        for (_, fallback) in classNames { if let fallback { _ = classIndex(fallback, nil) } }
        var keyBytes: [UInt8] = [], classBytes: [UInt8] = []
        for name in keyNames {
            varint(name.utf8.count, to: &keyBytes)
            keyBytes += Array(name.utf8)
        }
        for (name, fallback) in classNames {
            varint(name.utf8.count + 1, to: &classBytes)
            varint(fallback == nil ? 0 : 1, to: &classBytes)
            if let fallback { withUnsafeBytes(of: UInt32(classes[fallback]!).littleEndian) { classBytes += $0 } }
            classBytes += Array(name.utf8) + [0]
        }

        var header: [UInt8] = Array("NIBArchive".utf8), offset = 50
        for number in [1, 10] { withUnsafeBytes(of: UInt32(number).littleEndian) { header += $0 } }
        for (count, bytes) in [(objects.count, objectBytes), (keyNames.count, keyBytes), (valueCount, valueBytes), (classNames.count, classBytes)] {
            for number in [count, offset] { withUnsafeBytes(of: UInt32(number).littleEndian) { header += $0 } }
            offset += bytes.count
        }
        return Data(header + objectBytes + keyBytes + valueBytes + classBytes)
    }

    private static func append<T: FixedWidthInteger>(_ type: UInt8, _ number: T, to bytes: inout [UInt8]) {
        bytes.append(type)
        withUnsafeBytes(of: number.littleEndian) { bytes += $0 }
    }

    /// Seven bits at a time, with the top bit marking the last byte.
    private static func varint(_ number: Int, to bytes: inout [UInt8]) {
        var rest = number
        while rest > 0x7F {
            bytes.append(UInt8(rest & 0x7F))
            rest >>= 7
        }
        bytes.append(UInt8(rest) | 0x80)
    }
}
