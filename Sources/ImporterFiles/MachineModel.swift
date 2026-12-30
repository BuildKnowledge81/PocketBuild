import Foundation
import ImporterBase

/// A Core ML model: a `.mlmodel` file or a `.mlpackage` folder.
///
/// iOS turns it into the form that apps use. This reads what goes in and out, to write the same Swift class as Xcode.
/// The format is described at https://github.com/apple/coremltools/tree/main/mlmodel/format
public struct MachineModel {
    package static let types: Set<String> = ["mlmodel", "mlpackage"]

    enum Kind: Equatable {
        case int64, double, string
        case image(width: Int, height: Int, pixels: String)
        /// The name of the numbers in it, if Swift has a type for them.
        case array(element: String?)
        case dictionary(key: String)
        case sequence
        case state
    }

    struct Feature: Equatable {
        let name: String, kind: Kind, isOptional: Bool
    }

    /// The name of the class.
    package let name: String
    /// The name in the app, without its ending.
    let file: String
    let inputs: [Feature], outputs: [Feature], hasState: Bool

    public init(_ file: URL) throws {
        let title = file.lastPathComponent
        var description = file
        if file.pathExtension.lowercased() == "mlpackage" {
            guard let data = try? Data(contentsOf: file.appendingPathComponent("Manifest.json")),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let root = manifest["rootModelIdentifier"] as? String,
                  let path = ((manifest["itemInfoEntries"] as? [String: Any])?[root] as? [String: Any])?["path"] as? String,
                  !path.split(separator: "/").contains("..") else { throw ImportError("\(title) has no usable list of its files") }
            description = file.appendingPathComponent("Data").appendingPathComponent(path)
        }
        // Mapped, because models can be larger than what fits in memory, and only a little of it is needed.
        guard let data = try? Data(contentsOf: description, options: .mappedIfSafe) else { throw ImportError("\(title) can't be read") }
        guard let model = Message(data), let interface = model.message(2) else { throw ImportError("\(title) isn't a Core ML model") }
        var own = interface
        // A model can have several functions. The class that Xcode makes is for the default one.
        if interface.messages(1).isEmpty, let main = interface.messages(20).first(where: { $0.text(1) == interface.text(21) }) ?? interface.messages(20).first {
            own = Message(name: main.text(1) ?? "", inputs: main.messages(2), outputs: main.messages(3), states: main.messages(6))
        }
        inputs = own.messages(1).compactMap(Self.feature)
        outputs = own.messages(10).compactMap(Self.feature)
        hasState = !own.messages(13).isEmpty
        self.file = file.deletingPathExtension().lastPathComponent
        name = Self.identifier(self.file)
    }

    /// Zips and Git often leave out empty folders, but iOS refuses a model if one that it lists isn't there.
    package static func restoreEmptyFolders(in file: URL) {
        guard file.pathExtension.lowercased() == "mlpackage", let data = try? Data(contentsOf: file.appendingPathComponent("Manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = manifest["itemInfoEntries"] as? [String: Any] else { return }
        for path in items.values.compactMap({ ($0 as? [String: Any])?["path"] as? String }) {
            let item = file.appendingPathComponent("Data").appendingPathComponent(path)
            // Files have an ending. One that's missing is a real problem.
            guard item.pathExtension.isEmpty, !path.split(separator: "/").contains(".."), !FileManager.default.fileExists(atPath: item.path) else { continue }
            try? FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        }
    }

    /// A name as Swift allows it.
    static func identifier(_ text: String) -> String {
        let name = String(text.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
        return name.first.map { $0.isNumber } ?? true ? "_" + name : name
    }

    private static func feature(_ message: Message) -> Feature? {
        guard let name = message.text(1), !name.isEmpty, let type = message.message(3) else { return nil }
        let kind: Kind
        if type.has(1) { kind = .int64 } else if type.has(2) { kind = .double } else if type.has(3) { kind = .string }
        else if let image = type.message(4) {
            let pixels = switch image.number(3) ?? 0 {
            case 10: "kCVPixelFormatType_OneComponent8"
            case 40: "kCVPixelFormatType_OneComponent16Half"
            default: "kCVPixelFormatType_32ARGB"
            }
            kind = .image(width: image.number(1) ?? 0, height: image.number(2) ?? 0, pixels: pixels)
        } else if let array = type.message(5) {
            let element: String? = switch array.number(2) ?? 0 {
            case 65568: "Float"
            case 65600: "Double"
            case 131104: "Int32"
            case 65552: "Float16"
            default: nil
            }
            kind = .array(element: element)
        } else if let dictionary = type.message(6) { kind = .dictionary(key: dictionary.has(1) ? "Int64" : "String") }
        else if type.has(7) { kind = .sequence } else if type.has(8) { kind = .state } else { return nil }
        return Feature(name: name, kind: kind, isOptional: type.number(1000) == 1)
    }

    // MARK: Swift

    /// The classes that Xcode makes: one for the model, one for what goes in and one for what comes out.
    /// - Parameter bundle: code for the bundle with the model in it.
    package func swiftSource(bundle: String? = nil) -> String {
        let model = Self.escaped(name)
        let input = name + "Input", output = name + "Output"
        func list(_ features: [Feature]) -> String { features.map { Self.quoted($0.name) }.joined(separator: ", ") }
        func parameters(_ features: [Feature]) -> String {
            features.map { "\(Self.label($0)): \($0.type)" + ($0.isOptional ? "? = nil" : "") }.joined(separator: ", ")
        }
        func copies(_ features: [Feature]) -> String { features.map { "        self.\(Self.variable($0)) = \(Self.variable($0))\n" }.joined() }
        func passed(_ features: [Feature]) -> String { features.map { "\(Self.label($0)): \(Self.variable($0))" }.joined(separator: ", ") }

        var text = """
            // Made by PocketBuild from the model \(name).
            import CoreGraphics
            import CoreML
            import CoreVideo
            import Foundation

            nonisolated class \(input): MLFeatureProvider, @unchecked Sendable {

            """
        for feature in inputs { text += "    var \(Self.variable(feature)): \(feature.type)\(feature.isOptional ? "?" : "")\n" }
        text += "    var featureNames: Set<String> { [\(list(inputs))] }\n\n"
        text += "    func featureValue(for featureName: String) -> MLFeatureValue? {\n        switch featureName {\n"
        for feature in inputs {
            let name = Self.variable(feature)
            text += "        case \(Self.quoted(feature.name)): return " + (feature.isOptional ? "\(name).flatMap { \(feature.wrapped("$0")) }\n" : "\(feature.wrapped(name))\n")
        }
        text += "        default: return nil\n        }\n    }\n\n    init(\(parameters(inputs))) {\n\(copies(inputs))    }\n"
        let arrays = inputs.filter { $0.element != nil }, pictures = inputs.filter { $0.picture != nil }
        if !arrays.isEmpty {
            // Values that Swift itself checks the type of.
            let shaped = inputs.map { feature in
                "\(Self.label(feature)): \(feature.element.map { "MLShapedArray<\($0)>" } ?? feature.type)" + (feature.isOptional ? "? = nil" : "")
            }.joined(separator: ", ")
            let converted = inputs.map { feature in
                let name = Self.variable(feature)
                return "\(Self.label(feature)): " + (feature.element == nil ? name : feature.isOptional ? "\(name).map { MLMultiArray($0) }" : "MLMultiArray(\(name))")
            }.joined(separator: ", ")
            text += "\n    @available(iOS 15.0, tvOS 15.0, macOS 12.0, *)\n    @_disfavoredOverload convenience init(\(shaped)) {\n        self.init(\(converted))\n    }\n"
        }
        if !pictures.isEmpty {
            for (type, suffix, make) in [("CGImage", "With", "cgImage"), ("URL", "At", "imageAt")] {
                let list = inputs.map { feature in
                    let name = Self.variable(feature)
                    return feature.picture == nil ? "\(Self.label(feature)): \(feature.type)" + (feature.isOptional ? "? = nil" : "")
                        : "\(Self.plain(feature))\(suffix) \(name): \(type)"
                }.joined(separator: ", ")
                let values = inputs.map { feature in "\(Self.label(feature)): " + (feature.picture.map { Self.picture($0, Self.variable(feature), make) } ?? Self.variable(feature)) }
                text += "\n    convenience init(\(list)) throws {\n        self.init(\(values.joined(separator: ", ")))\n    }\n"
            }
            for feature in pictures {
                guard let size = feature.picture else { continue }
                let name = Self.variable(feature), title = Self.plain(feature).prefix(1).uppercased() + Self.plain(feature).dropFirst()
                for (type, make) in [("CGImage", "cgImage"), ("URL", "imageAt")] {
                    text += "\n    func set\(title)(with \(name): \(type)) throws {\n        self.\(name) = \(Self.picture(size, name, make))\n    }\n"
                }
            }
        }
        text += "}\n\nnonisolated class \(output): MLFeatureProvider, @unchecked Sendable {\n    private let provider: MLFeatureProvider\n\n"
        for feature in outputs {
            let value = "provider.featureValue(for: \(Self.quoted(feature.name)))"
            text += "    var \(Self.variable(feature)): \(feature.type)\(feature.isOptional ? "?" : "") { \(feature.unwrapped(value)) }\n"
            if let element = feature.element {
                let array = Self.variable(feature)
                text += "    @available(iOS 15.0, tvOS 15.0, macOS 12.0, *)\n    var \(Self.plain(feature))ShapedArray: MLShapedArray<\(element)>\(feature.isOptional ? "?" : "") { "
                    + (feature.isOptional ? "\(array).map { MLShapedArray<\(element)>($0) }" : "MLShapedArray<\(element)>(\(array))") + " }\n"
            }
        }
        text += """
                var featureNames: Set<String> { provider.featureNames }
                func featureValue(for featureName: String) -> MLFeatureValue? { provider.featureValue(for: featureName) }
                init(features: MLFeatureProvider) { provider = features }

            """
        if !outputs.isEmpty {
            let values = outputs.map { feature in
                let name = Self.variable(feature)
                return "        " + (feature.isOptional ? "if let \(name) { values[\(Self.quoted(feature.name))] = \(feature.wrapped(name)) }" : "values[\(Self.quoted(feature.name))] = \(feature.wrapped(name))") + "\n"
            }
            text += "    init(\(parameters(outputs))) {\n        var values: [String: MLFeatureValue] = [:]\n\(values.joined())        provider = try! MLDictionaryFeatureProvider(dictionary: values)\n    }\n"
        }
        text += """
            }

            nonisolated class \(model): @unchecked Sendable {
                let model: MLModel

                class var urlOfModelInThisBundle: URL {
                    \(bundle ?? "Bundle(for: \(model).self)").url(forResource: \(Self.quoted(file)), withExtension: "mlmodelc")!
                }

                init(model: MLModel) { self.model = model }
                @available(*, deprecated, message: "Use init(configuration:) instead and handle errors appropriately.")
                convenience init() { try! self.init(contentsOf: type(of: self).urlOfModelInThisBundle) }
                convenience init(configuration: MLModelConfiguration) throws {
                    try self.init(contentsOf: type(of: self).urlOfModelInThisBundle, configuration: configuration)
                }
                convenience init(contentsOf modelURL: URL) throws { try self.init(model: MLModel(contentsOf: modelURL)) }
                convenience init(contentsOf modelURL: URL, configuration: MLModelConfiguration) throws {
                    try self.init(model: MLModel(contentsOf: modelURL, configuration: configuration))
                }

                class func load(configuration: MLModelConfiguration = MLModelConfiguration(),
                                completionHandler handler: @escaping (Swift.Result<\(model), Error>) -> Void) {
                    load(contentsOf: urlOfModelInThisBundle, configuration: configuration, completionHandler: handler)
                }
                @available(iOS 15.0, tvOS 15.0, macOS 12.0, *)
                class func load(configuration: MLModelConfiguration = MLModelConfiguration()) async throws -> \(model) {
                    try await load(contentsOf: urlOfModelInThisBundle, configuration: configuration)
                }
                class func load(contentsOf modelURL: URL, configuration: MLModelConfiguration = MLModelConfiguration(),
                                completionHandler handler: @escaping (Swift.Result<\(model), Error>) -> Void) {
                    MLModel.load(contentsOf: modelURL, configuration: configuration) { result in
                        handler(result.map { \(model)(model: $0) })
                    }
                }
                @available(iOS 15.0, tvOS 15.0, macOS 12.0, *)
                class func load(contentsOf modelURL: URL, configuration: MLModelConfiguration = MLModelConfiguration()) async throws -> \(model) {
                    \(model)(model: try await MLModel.load(contentsOf: modelURL, configuration: configuration))
                }

                func prediction(input: \(input)) throws -> \(output) { try prediction(input: input, options: MLPredictionOptions()) }
                func prediction(input: \(input), options: MLPredictionOptions) throws -> \(output) {
                    \(output)(features: try model.prediction(from: input, options: options))
                }
                @available(iOS 17.0, tvOS 17.0, macOS 14.0, *)
                func prediction(input: \(input), options: MLPredictionOptions = MLPredictionOptions()) async throws -> \(output) {
                    \(output)(features: try await model.prediction(from: input, options: options))
                }
                func predictions(inputs: [\(input)], options: MLPredictionOptions = MLPredictionOptions()) throws -> [\(output)] {
                    let results = try model.predictions(from: MLArrayBatchProvider(array: inputs), options: options)
                    return (0..<results.count).map { \(output)(features: results.features(at: $0)) }
                }

            """
        // With one input called "input" of the same type, this would be the function above.
        if !inputs.isEmpty {
            text += "    func prediction(\(parameters(inputs))) throws -> \(output) {\n        try prediction(input: \(input)(\(passed(inputs))))\n    }\n"
        }
        if hasState {
            text += """
                    @available(iOS 18.0, tvOS 18.0, macOS 15.0, *)
                    func makeState() -> MLState { model.makeState() }
                    @available(iOS 18.0, tvOS 18.0, macOS 15.0, *)
                    func prediction(input: \(input), using state: MLState, options: MLPredictionOptions = MLPredictionOptions()) throws -> \(output) {
                        \(output)(features: try model.prediction(from: input, using: state, options: options))
                    }
                    @available(iOS 18.0, tvOS 18.0, macOS 15.0, *)
                    func prediction(input: \(input), using state: MLState, options: MLPredictionOptions = MLPredictionOptions()) async throws -> \(output) {
                        \(output)(features: try await model.prediction(from: input, using: state, options: options))
                    }

                """
        }
        return text + "}\n"
    }
}

extension MachineModel {
    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func plain(_ feature: Feature) -> String { identifier(feature.name) }
    private static func variable(_ feature: Feature) -> String { escaped(plain(feature)) }

    /// The name in front of a value in brackets, which can be nearly anything.
    private static func label(_ feature: Feature) -> String { ["inout", "var", "let"].contains(plain(feature)) ? variable(feature) : plain(feature) }

    /// Names that mean something else in Swift need quotes.
    private static func escaped(_ name: String) -> String { reserved.contains(name) ? "`\(name)`" : name }

    private static let reserved: Set<String> = [
        "class", "struct", "enum", "protocol", "func", "var", "let", "init", "deinit", "extension", "import", "operator", "subscript", "typealias",
        "associatedtype", "static", "public", "private", "fileprivate", "internal", "inout", "in", "is", "as", "if", "else", "for", "while", "repeat",
        "do", "switch", "case", "default", "break", "continue", "fallthrough", "return", "throw", "throws", "rethrows", "try", "catch", "guard",
        "defer", "where", "super", "self", "Self", "Any", "true", "false", "nil",
    ]

    /// Code that makes an image of the size that the model asks for.
    private static func picture(_ size: (width: Int, height: Int, pixels: String), _ value: String, _ kind: String) -> String {
        "try MLFeatureValue(\(kind): \(value), pixelsWide: \(size.width), pixelsHigh: \(size.height), pixelFormatType: \(size.pixels), options: nil).imageBufferValue!"
    }
}

private extension MachineModel.Feature {
    var type: String {
        switch kind {
        case .int64: "Int64"
        case .double: "Double"
        case .string: "String"
        case .image: "CVPixelBuffer"
        case .array, .state: "MLMultiArray"
        case .dictionary(let key): "[\(key): Double]"
        case .sequence: "MLSequence"
        }
    }

    var element: String? { if case .array(let element) = kind { element } else { nil } }
    var picture: (width: Int, height: Int, pixels: String)? {
        if case .image(let width, let height, let pixels) = kind { (width, height, pixels) } else { nil }
    }

    /// Code for a feature value with the value in it.
    func wrapped(_ value: String) -> String {
        switch kind {
        case .int64: "MLFeatureValue(int64: \(value))"
        case .double: "MLFeatureValue(double: \(value))"
        case .string: "MLFeatureValue(string: \(value))"
        case .image: "MLFeatureValue(pixelBuffer: \(value))"
        case .array, .state: "MLFeatureValue(multiArray: \(value))"
        case .dictionary: "try! MLFeatureValue(dictionary: \(value) as [AnyHashable: NSNumber])"
        case .sequence: "MLFeatureValue(sequence: \(value))"
        }
    }

    /// Code for the value in an optional feature value.
    func unwrapped(_ value: String) -> String {
        let force = isOptional ? "" : "!", after = isOptional ? "?" : "!"
        return switch kind {
        case .int64: "\(value)\(after).int64Value"
        case .double: "\(value)\(after).doubleValue"
        case .string: "\(value)\(after).stringValue"
        case .image: "\(value)\(after).imageBufferValue\(force)"
        case .array, .state: "\(value)\(after).multiArrayValue\(force)"
        case .dictionary: "\(value)\(after).dictionaryValue as\(isOptional ? "?" : "!") \(type)"
        case .sequence: "\(value)\(after).sequenceValue\(force)"
        }
    }
}

/// Reads the format that Core ML models are saved in: numbered fields, each a number or some bytes. (Protocol Buffers)
private struct Message {
    private var numbers: [Int: Int] = [:]
    private var parts: [Int: [Data]] = [:]

    init(name: String, inputs: [Message], outputs: [Message], states: [Message]) {
        parts = [1: inputs, 10: outputs, 13: states].mapValues { $0.map(\.data) }
        data = Data()
    }

    private let data: Data

    /// Large parts are skipped without reading them.
    init?(_ data: Data) {
        self.data = data
        var position = data.startIndex
        func number() -> UInt64? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while position < data.endIndex, shift < 64 {
                let byte = data[position]
                position += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        while position < data.endIndex {
            guard let key = number(), let field = Int(exactly: key >> 3), field > 0 else { return nil }
            switch key & 7 {
            case 0:
                guard let value = number() else { return nil }
                numbers[field] = Int(truncatingIfNeeded: value)
            case 1, 5:
                let size = key & 7 == 1 ? 8 : 4
                guard data.endIndex - position >= size else { return nil }
                position += size
            case 2:
                guard let length = number().flatMap({ Int(exactly: $0) }), length <= data.endIndex - position else { return nil }
                parts[field, default: []].append(data[position..<position + length])
                position += length
            default: return nil
            }
        }
    }

    func has(_ field: Int) -> Bool { numbers[field] != nil || parts[field] != nil }
    func number(_ field: Int) -> Int? { numbers[field] }
    func text(_ field: Int) -> String? { parts[field]?.last.map { String(decoding: $0, as: UTF8.self) } }
    func message(_ field: Int) -> Message? { parts[field]?.last.flatMap(Message.init) }
    func messages(_ field: Int) -> [Message] { (parts[field] ?? []).compactMap(Message.init) }
}

/// Turns a Core ML model into the folder that apps have. iOS can do this itself.
package struct ModelCompiler {
    /// Returns a folder that can be deleted afterwards, or nil if this system can't do it.
    package var compile: (URL) throws -> URL?
}

#if canImport(CoreML)
import CoreML

extension ModelCompiler {
    package static let system = ModelCompiler { try MLModel.compileModel(at: $0) }
}
#else
extension ModelCompiler {
    package static let system = ModelCompiler { _ in nil }
}
#endif
