import Foundation
import ImporterBase

/// A `.intentdefinition` file, which describes an app's Siri and Shortcuts actions and older configurable widgets.
/// Xcode copies it into the app almost unchanged, and writes classes for the actions in it.
public struct IntentDefinition {
    private let root: [String: Any]

    public init(_ file: URL) throws {
        guard let data = try? Data(contentsOf: file),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], root["INIntents"] != nil else {
            throw ImportError("\(file.lastPathComponent) can't be read")
        }
        self.root = root
    }

    private func list(_ key: String, in object: [String: Any]) -> [[String: Any]] { object[key] as? [[String: Any]] ?? [] }
    private var intents: [[String: Any]] { list("INIntents", in: root).filter { $0["INIntentType"] as? String != "System" } }

    /// The file for the app. Each action gets a number that changes when the action does.
    package func compiled() throws -> Data {
        var result = root
        result["INIntents"] = try list("INIntents", in: root).map { intent -> [String: Any] in
            var intent = intent
            if intent["INIntentHash"] == nil {
                let bytes = try JSONSerialization.data(withJSONObject: intent, options: .sortedKeys)
                let hash = bytes.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
                intent["INIntentHash"] = Int(hash >> 1)
            }
            return intent
        }
        return try PropertyListSerialization.data(fromPropertyList: result, format: .xml, options: 0)
    }

    // MARK: Classes

    /// What a value looks like in Swift: its type, the type inside a list, and the class with the answers an app can give about it.
    private struct Kind { var type: String, item: String, result: String }

    private func kind(_ object: [String: Any], _ prefix: String) -> Kind {
        // Choices from a list are saved as numbers.
        let type = object[prefix + "EnumType"] != nil ? "Enum" : object[prefix + "Type"] as? String ?? "String"
        func simple(_ type: String, _ result: String, item: String? = nil) -> Kind { Kind(type: type + "?", item: item ?? type, result: "IN\(result)ResolutionResult") }
        switch type {
        case "Object":
            guard let name = object[prefix + "ObjectType"] as? String else { return simple("INObject", "Object") }
            let isApples = object[prefix + "ObjectTypeNamespace"] as? String == "System"
            let full = isApples ? "IN" + name : className(ofType: name)
            return Kind(type: full + "?", item: full, result: full + "ResolutionResult")
        case "Integer": return simple("NSNumber", "Integer")
        case "Boolean": return simple("NSNumber", "Boolean")
        case "Decimal", "Double": return simple("NSNumber", "Double")
        case "Duration", "TimeInterval": return simple("NSNumber", "TimeInterval")
        case "Date", "DateTime", "Time", "DateComponents": return simple("DateComponents", "DateComponents")
        case "DateComponentsRange": return simple("INDateComponentsRange", "DateComponentsRange")
        case "URL": return simple("URL", "URL")
        case "Person": return simple("INPerson", "Person")
        case "File": return simple("INFile", "File")
        case "Placemark", "Location": return simple("CLPlacemark", "Placemark")
        case "CurrencyAmount": return simple("INCurrencyAmount", "CurrencyAmount")
        case "PaymentMethod": return simple("INPaymentMethod", "PaymentMethod")
        case "SpeakableString": return simple("INSpeakableString", "SpeakableString")
        case "Temperature": return simple("Measurement<UnitTemperature>", "Temperature")
        case "Distance", "Length": return simple("Measurement<UnitLength>", "Length")
        case "Mass": return simple("Measurement<UnitMass>", "Mass")
        case "Speed": return simple("Measurement<UnitSpeed>", "Speed")
        case "Volume": return simple("Measurement<UnitVolume>", "Volume")
        case "Energy": return simple("Measurement<UnitEnergy>", "Energy")
        case "Enum":
            let name = object[prefix + "EnumType"] as? String ?? "", isApples = object[prefix + "EnumTypeNamespace"] as? String == "System"
            let full = isApples ? "IN" + name : className(ofEnum: name)
            return Kind(type: full, item: "NSNumber", result: full + "ResolutionResult")
        default: return simple("String", "String")
        }
    }

    private func className(ofType name: String) -> String {
        let prefix = list("INTypes", in: root).first { $0["INTypeName"] as? String == name }?["INTypeClassPrefix"] as? String
        return (prefix ?? "") + name
    }
    private func className(ofEnum name: String) -> String {
        let prefix = list("INEnums", in: root).first { $0["INEnumName"] as? String == name }?["INEnumClassPrefix"] as? String
        return (prefix ?? "") + name
    }

    /// Without this, iOS doesn't save them in its strict way, which it does when it hands them to other apps.
    private static let saving = "    override public class var supportsSecureCoding: Bool { true }"
    private static func capital(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }
    private static func word(_ name: String) -> String { DataModel.word(name) }

    /// - Parameter code: the Swift files that may have the code for these actions. It can be written in two styles, and the classes have to match.
    public func swiftSource(for code: [String]) -> String {
        var lines = ["// Made by PocketBuild from an intent definition file.", "", "import CoreLocation", "import Foundation", "import Intents", ""]
        for item in list("INEnums", in: root) { lines += enumeration(item) }
        for item in list("INTypes", in: root) { lines += type(item) }
        for intent in intents { lines += self.intent(intent, code: code) }
        return lines.joined(separator: "\n") + "\n"
    }

    private func enumeration(_ item: [String: Any]) -> [String] {
        let name = className(ofEnum: item["INEnumName"] as? String ?? "")
        let cases = list("INEnumValues", in: item).map { value in
            "    case \(Self.word(value["INEnumValueName"] as? String ?? "unknown")) = \(value["INEnumValueIndex"] as? Int ?? 0)"
        }
        return ["@objc public enum \(name): Int {"] + cases + ["}", "",
            "@objc(\(name)ResolutionResult)", "public class \(name)ResolutionResult: INEnumResolutionResult {",
            "    @objc(successWithResolved\(name):)", "    public class func success(with resolvedValue: \(name)) -> Self { __success(withResolvedValue: resolvedValue.rawValue) }", "",
            "    @objc(confirmationRequiredWith\(name)ToConfirm:)",
            "    public class func confirmationRequired(with valueToConfirm: \(name)) -> Self { __confirmationRequiredWithValue(toConfirm: valueToConfirm.rawValue) }", "}", ""]
    }

    private func property(_ item: [String: Any], _ prefix: String) -> String {
        let kind = kind(item, prefix), isList = item[prefix + "SupportsMultipleValues"] as? Bool == true || (item[prefix + "FixedSizeArray"] as? Int ?? 0) != 0
        return "    @NSManaged public var \(Self.word(item[prefix + "Name"] as? String ?? "")): \(isList ? "[\(kind.item)]?" : kind.type)"
    }

    private func type(_ item: [String: Any]) -> [String] {
        let name = className(ofType: item["INTypeName"] as? String ?? "")
        let properties = list("INTypeProperties", in: item).filter { $0["INTypePropertyDefault"] as? Bool != true }.map { property($0, "INTypeProperty") }
        return ["@objc(\(name))", "public class \(name): INObject {", Self.saving] + properties + ["}", "",
            "@objc(\(name)ResolutionResult)", "public class \(name)ResolutionResult: INObjectResolutionResult {",
            "    @objc(successWithResolved\(name):)", "    public class func success(with resolvedObject: \(name)) -> Self { super.success(with: resolvedObject as INObject) }", "",
            "    @objc(disambiguationWith\(name)sToDisambiguate:)",
            "    public class func disambiguation(with objectsToDisambiguate: [\(name)]) -> Self { super.disambiguation(with: objectsToDisambiguate as [INObject]) }", "",
            "    @objc(confirmationRequiredWith\(name)ToConfirm:)",
            "    public class func confirmationRequired(with objectToConfirm: \(name)?) -> Self { super.confirmationRequired(with: objectToConfirm as INObject?) }", "}", ""]
    }

    private func intent(_ intent: [String: Any], code: [String]) -> [String] {
        let short = intent["INIntentName"] as? String ?? "", name = (intent["INIntentClassPrefix"] as? String ?? "") + short + "Intent"
        let parameters = list("INIntentParameters", in: intent)
        var lines = ["@objc(\(name))", "public class \(name): INIntent {", Self.saving] + parameters.map { property($0, "INIntentParameter") } + ["}", ""]

        // The answers that an app can give are listed per value, when it has its own reasons for refusing one.
        var functions: [String] = []
        func add(_ function: String, _ selector: String, _ arguments: String, handler: String, result: String, throwing: String? = nil, optional isOptional: Bool = false) {
            let isAsync = Self.styles(of: function, intent: name, in: code), start = "    \(isOptional ? "optional " : "")func \(function)(\(arguments)"
            let available = function.hasSuffix("OptionsCollection") ? ["    @available(iOS 14.0, tvOS 14.0, *)"] : []
            if isAsync.closure || !isAsync.async {
                functions += available + ["    @objc(\(selector))", start + ", \(handler): @escaping (\(throwing.map { $0 + "?, Error?" } ?? result)) -> Swift.Void)", ""]
            }
            if isAsync.async { functions += available + ["    @objc(\(selector))", start + ") async \(throwing.map { "throws -> " + $0 } ?? "-> " + result)", ""] }
        }
        for parameter in parameters {
            let field = parameter["INIntentParameterName"] as? String ?? "", upper = Self.capital(field), kind = kind(parameter, "INIntentParameter")
            let isList = parameter["INIntentParameterSupportsMultipleValues"] as? Bool == true
            var result = kind.result
            let reasons = list("INIntentParameterUnsupportedReasons", in: parameter)
            if !reasons.isEmpty {
                let own = name.dropLast(6) + upper
                lines += ["@objc public enum \(own)UnsupportedReason: Int {"]
                    + reasons.enumerated().map { "    case \(Self.word($1["INIntentParameterUnsupportedReasonCode"] as? String ?? "reason\($0)")) = \($1["INIntentParameterUnsupportedReasonIndex"] as? Int ?? $0 + 1)" } + ["}", "",
                    "@objc(\(own)ResolutionResult)", "public class \(own)ResolutionResult: \(kind.result) {",
                    "    @objc(unsupportedForReason:)", "    public class func unsupported(forReason reason: \(own)UnsupportedReason) -> Self {",
                    "        // Apple's own classes use this too, but it isn't listed for Swift.",
                    "        let selector = NSSelectorFromString(\"unsupportedWithReason:\")",
                    "        guard responds(to: selector), let function = method(for: selector) else { return unsupported() }",
                    "        typealias Function = @convention(c) (AnyObject, Selector, Int) -> Unmanaged<AnyObject>",
                    "        return unsafeDowncast(unsafeBitCast(function, to: Function.self)(self, selector, reason.rawValue).takeUnretainedValue(), to: self)", "    }", "}", ""]
                result = own + "ResolutionResult"
            }
            if parameter["INIntentParameterSupportsResolution"] as? Bool == true {
                add("resolve\(upper)", "resolve\(upper)For\(short):withCompletion:", "for intent: \(name)", handler: "with completion", result: isList ? "[\(result)]" : result)
            }
            if parameter["INIntentParameterSupportsDynamicEnumeration"] as? Bool == true {
                let item = ["String": "NSString", "URL": "NSURL", "DateComponents": "NSDateComponents"][kind.item] ?? kind.item
                let isSearch = parameter["INIntentParameterSupportsSearch"] as? Bool == true
                add("provide\(upper)OptionsCollection", "provide\(upper)OptionsCollectionFor\(short):\(isSearch ? "searchTerm:" : "")withCompletion:",
                    "for intent: \(name)" + (isSearch ? ", searchTerm: String?" : ""), handler: "with completion", result: "", throwing: "INObjectCollection<\(item)>")
                // The older way, which only runs before iOS 14.
                add("provide\(upper)Options", "provide\(upper)OptionsFor\(short):withCompletion:", "for intent: \(name)", handler: "with completion", result: "",
                    throwing: "[\(item == "NSString" ? "String" : kind.item)]", optional: true)
                functions += ["    @objc(default\(upper)For\(short):)", "    optional func default\(upper)(for intent: \(name)) -> \(isList ? "[\(kind.item)]?" : kind.type)", ""]
            }
        }
        add("confirm", "confirm\(short):completion:", "intent: \(name)", handler: "completion", result: name + "Response", optional: true)
        add("handle", "handle\(short):completion:", "intent: \(name)", handler: "completion", result: name + "Response")
        lines += ["@objc(\(name)Handling)", "public protocol \(name)Handling: NSObjectProtocol {"] + functions + ["}", ""]
        return lines + response(intent["INIntentResponse"] as? [String: Any] ?? [:], for: name)
    }

    private func response(_ response: [String: Any], for name: String) -> [String] {
        let codes = list("INIntentResponseCodes", in: response), properties = list("INIntentResponseParameters", in: response)
        var lines = ["@objc public enum \(name)ResponseCode: Int {", "    case unspecified = 0, ready, continueInApp, inProgress, success, failure, failureRequiringAppLaunch"]
        for (number, code) in codes.compactMap({ $0["INIntentResponseCodeName"] as? String }).filter({ !["success", "failure"].contains($0) }).enumerated() {
            lines.append("    case \(Self.word(code)) = \(100 + number)")
        }
        lines += ["}", "", "@objc(\(name)Response)", "public class \(name)Response: INIntentResponse {", Self.saving] + properties.map { property($0, "INIntentResponseParameter") }
        lines += ["    @objc public fileprivate(set) var code: \(name)ResponseCode = .unspecified", "",
                  "    @objc(initWithCode:userActivity:)", "    public convenience init(code: \(name)ResponseCode, userActivity: NSUserActivity?) {",
                  "        self.init()", "        self.code = code", "        self.userActivity = userActivity", "    }", ""]
        // Answers with blanks in them, such as "Added ${item}", get a function that fills those in.
        for code in codes {
            guard let answer = code["INIntentResponseCodeName"] as? String else { continue }
            let text = [code["INIntentResponseCodeFormatString"], code["INIntentResponseCodeConciseFormatString"]].compactMap { $0 as? String }.joined(separator: " ")
            let used = properties.filter { text.contains("${\($0["INIntentResponseParameterName"] as? String ?? "?")}") }
            if used.isEmpty { continue }
            let fields = used.map { item -> (name: String, type: String) in
                let kind = kind(item, "INIntentResponseParameter"), isList = item["INIntentResponseParameterSupportsMultipleValues"] as? Bool == true
                return (item["INIntentResponseParameterName"] as? String ?? "", isList ? "[\(kind.item)]" : kind.type.hasSuffix("?") ? String(kind.type.dropLast()) : kind.type)
            }
            let selector = fields.enumerated().map { ($0 == 0 ? Self.capital($1.name) : $1.name) + ":" }.joined()
            lines += ["    @objc(\(answer)IntentResponseWith\(selector))",
                      "    public static func \(Self.word(answer))(\(fields.map { "\(Self.word($0.name)): \($0.type)" }.joined(separator: ", "))) -> \(name)Response {",
                      "        let response = \(name)Response(code: .\(answer), userActivity: nil)"]
                + fields.map { "        response.\($0.name) = \(Self.word($0.name))" } + ["        return response", "    }", ""]
        }
        return lines + ["}", ""]
    }

    /// Whether an app has a function in the older style, that calls something when it's done, or in the newer one with `async`.
    static func styles(of function: String, intent: String, in code: [String]) -> (closure: Bool, async: Bool) {
        var closure = false, async = false
        for text in code {
            var rest = Substring(text)
            while let start = rest.range(of: "func \(function)(") {
                rest = rest[start.upperBound...]
                let line = rest.prefix { $0 != "{" }
                guard line.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(Substring(intent)) else { continue }
                if line.contains("completion") || line.contains("@escaping") { closure = true } else { async = true }
            }
        }
        return (closure, async)
    }
}
