import Foundation
import ImporterBase

typealias NibValue = NibObject.Value

/// The numbers that UIKit gives to names used in interface files.
enum InterfaceNames {
    static let textStyles: [String: Double] = ["Title0": 34, "Title1": 28, "Title2": 22, "Title3": 20, "Headline": 17, "Subhead": 15, "Body": 17, "Callout": 16, "Footnote": 13, "Caption1": 12, "Caption2": 11]
    private static func list(_ names: String, from start: Int = 0) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: names.split(separator: " ").enumerated().map { (String($1), $0 + start) })
    }

    static let contentMode = list("scaleToFill scaleAspectFit scaleAspectFill redraw center top bottom left right topLeft topRight bottomLeft bottomRight")
        .merging(["TopLeft": 9], uniquingKeysWith: { a, _ in a })
    static let textAlignment = list("left center right justified natural")
    static let lineBreak = list("wordWrap characterWrap clip headTruncation tailTruncation middleTruncation")
        .merging(["wordWrapping": 0, "charWrapping": 1, "clipping": 2, "truncatingHead": 3, "truncatingTail": 4, "truncatingMiddle": 5], uniquingKeysWith: { a, _ in a })
    static let horizontal = list("center left right fill leading trailing")
    static let vertical = list("center top bottom fill")
    static let button = list("custom system detailDisclosure infoLight infoDark contactAdd plain close").merging(["roundedRect": 1], uniquingKeysWith: { a, _ in a })
    static let states = ["normal": 0, "highlighted": 1, "disabled": 2, "selected": 4, "focused": 8]
    static let attributes = list("left right top bottom leading trailing width height centerX centerY baseline firstBaseline leftMargin rightMargin topMargin bottomMargin leadingMargin trailingMargin centerXWithinMargins centerYWithinMargins", from: 1)
        .merging(["lastBaseline": 11], uniquingKeysWith: { a, _ in a })
    static let events = ["touchDown": 1, "touchDownRepeat": 2, "touchDragInside": 4, "touchDragOutside": 8, "touchDragEnter": 16, "touchDragExit": 32,
                         "touchUpInside": 64, "touchUpOutside": 128, "touchCancel": 256, "valueChanged": 4096, "primaryActionTriggered": 8192,
                         "editingDidBegin": 1 << 16, "editingChanged": 1 << 17, "editingDidEnd": 1 << 18, "editingDidEndOnExit": 1 << 19]
    static let barItem = list("done cancel edit save add flexibleSpace fixedSpace compose reply action organize bookmarks search refresh stop camera trash play pause rewind fastForward undo redo pageCurl close")
    static let tabItem = list("more favorites featured topRated recents contacts history bookmarks search downloads mostRecent mostViewed")
    static let presentation = list("fullScreen pageSheet formSheet currentContext custom overFullScreen overCurrentContext popover").merging(["automatic": -2], uniquingKeysWith: { a, _ in a })
    static let transition = list("coverVertical flipHorizontal crossDissolve partialCurl")
    static let blur = list("extraLight light dark extraDark regular prominent systemUltraThinMaterial systemThinMaterial systemMaterial systemThickMaterial systemChromeMaterial systemUltraThinMaterialLight systemThinMaterialLight systemMaterialLight systemThickMaterialLight systemChromeMaterialLight systemUltraThinMaterialDark systemThinMaterialDark systemMaterialDark systemThickMaterialDark systemChromeMaterialDark")
    static let vibrancy = list("label secondaryLabel tertiaryLabel quaternaryLabel fill secondaryFill tertiaryFill separator")
    static let keyboard = list("default alphabet numbersAndPunctuation URL numberPad phonePad namePhonePad emailAddress decimalPad twitter webSearch ASCIICapableNumberPad")
    static let returnKey = list("default go google join next route search send yahoo done emergencyCall continue")
    static let yesNo = list("default no yes")
    static let detectors = ["phoneNumber": 1, "link": 2, "address": 4, "calendarEvent": 8]
    static let traits = ["button": 1, "link": 2, "image": 4, "selected": 8, "playsSound": 16, "keyboardKey": 32, "staticText": 64, "summaryElement": 128,
                         "notEnabled": 256, "updatesFrequently": 512, "searchField": 1024, "startsMediaSession": 2048, "adjustable": 4096,
                         "allowsDirectInteraction": 8192, "causesPageTurn": 16384, "header": 65536, "none": 0]
    static let weights: [String: (name: String, usage: String)] = [
        "ultraLight": ("Ultralight", "CTFontUltraLightUsage"), "thin": ("Thin", "CTFontThinUsage"), "light": ("Light", "CTFontLightUsage"),
        "regular": ("Regular", "CTFontRegularUsage"), "medium": ("Medium", "CTFontMediumUsage"), "semibold": ("Semibold", "CTFontDemiUsage"),
        "bold": ("Bold", "CTFontBoldUsage"), "heavy": ("Heavy", "CTFontHeavyUsage"), "black": ("Black", "CTFontBlackUsage"),
    ]
    static let symbolWeights = list("unspecified ultraLight thin light regular medium semibold bold heavy black")
    static let symbolScales = ["default": -1, "unspecified": 0, "small": 1, "medium": 2, "large": 3]
}

/// Fonts, colors, pictures and text.
extension InterfaceBuilder {
    func text(_ value: String, for node: MarkupNode, _ property: String) -> NibValue {
        // Text in a "Base" file can be replaced by a translation, found by the object's identifier.
        guard isLocalized, !node.id.isEmpty, !value.isEmpty else { return .text(value) }
        let key = "\(node.id).\(property)"
        return .object(NibObject("NSLocalizableString", fallback: "NSString", [("NS.bytes", .bytes(Array(value.utf8))), ("NSKey", .text(key)), ("NSDev", .text(value))]))
    }

    /// A property that can be either an attribute or, for longer text, an element.
    func text(of node: MarkupNode, _ property: String) -> NibValue? {
        if let value = node[property] { return text(value, for: node, property) }
        guard let child = node.child(for: property), ["string", "mutableString"].contains(child.name) else { return nil }
        return text(Self.contents(of: child), for: node, property)
    }

    static func contents(of node: MarkupNode) -> String {
        guard node["base64-UTF8"] == "YES" else { return node.text }
        var encoded = node.text.filter { !$0.isWhitespace }
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        return Data(base64Encoded: encoded).map { String(decoding: $0, as: UTF8.self) } ?? node.text
    }

    // MARK: Colors

    func color(_ node: MarkupNode?) -> NibValue? {
        guard let node, node.name == "color" else { return nil }
        let key = node.attributes.filter { $0.key != "key" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        if let made = colors[key] { return .object(made) }
        let object = NibObject("UIColor", fallback: "NSColor")
        var values = node
        if let name = node["name"], node["catalog"] == nil {
            object["UIDynamicCatalogName"] = .text(name)
            object["UIDynamicCatalogUseNibBundle"] = .bool(true)
            values = namedColors[name].map { MarkupNode("color", ["red": "\($0[0])", "green": "\($0[1])", "blue": "\($0[2])", "alpha": "\($0[3])"]) }
                ?? resources["namedColor " + name]?.first("color") ?? MarkupNode("color", ["white": "0", "alpha": "1"])
        } else if let name = node["systemColor"] ?? node["cocoaTouchSystemColor"] ?? node["xcode11CocoaTouchSystemColor"] {
            object["UISystemColorName"] = .text(name)
            values = resources["systemColor " + name]?.first("color") ?? node
        }
        if values["red"] == nil, values["white"] == nil { values = MarkupNode("color", ["white": Self.systemWhites[node["systemColor"] ?? ""] ?? "0", "alpha": "1"]) }
        func part(_ name: String, _ attribute: String, or fallback: Double = 0) -> Double {
            let number = values.number(attribute) ?? fallback
            object["UI" + name] = .float(number)
            if Double(Float(number)) != number { object["UI\(name)-Double"] = .double(number) }
            return number
        }
        func words(_ numbers: [Double]) -> NibValue { .bytes(Array(numbers.map { Self.short($0) }.joined(separator: " ").utf8)) }
        if values["white"] != nil {
            object["UIColorComponentCount"] = .int(2)
            let white = part("White", "white"), alpha = part("Alpha", "alpha", or: 1)
            object["NSWhite"] = words(alpha == 1 ? [white] : [white, alpha])
            object["NSColorSpace"] = .int(4)
        } else {
            object["UIColorComponentCount"] = .int(4)
            let rgb = [part("Red", "red"), part("Green", "green"), part("Blue", "blue")], alpha = part("Alpha", "alpha", or: 1)
            object["NSRGB"] = words(alpha == 1 ? rgb : rgb + [alpha])
            object["NSColorSpace"] = .int(2)
        }
        colors[key] = object
        return .object(object)
    }

    static func short(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(format: "%.3g", number)
    }

    private static let systemWhites = ["whiteColor": "1", "systemBackgroundColor": "1", "secondarySystemGroupedBackgroundColor": "1", "darkGrayColor": "0.333", "lightGrayColor": "0.667", "grayColor": "0.5"]

    func systemColor(_ name: String, white: Double = 0, alpha: Double = 1) -> NibValue {
        color(MarkupNode("color", ["cocoaTouchSystemColor": name, "white": "\(white)", "alpha": "\(alpha)"]))!
    }

    // MARK: Fonts

    func font(_ node: MarkupNode?, defaultSize: Double = 17) -> NibValue? {
        guard let node, ["fontDescription", "font"].contains(node.name) else { return nil }
        let key = node.attributes.filter { $0.key != "key" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        if let made = fonts[key] { return .object(made) }
        var size = node.number("pointSize") ?? node.number("size") ?? defaultSize
        let object = NibObject("UIFont", fallback: "NSFont")
        var name = ".SFUI-Regular", traits = 0, isSystem = true
        if let style = node["style"] {
            size = InterfaceNames.textStyles[style.replacingOccurrences(of: "UICTFontTextStyle", with: "")] ?? 17
            if ["UICTFontTextStyleHeadline"].contains(style) { (name, traits) = (".SFUI-Semibold", 2) }
            object["UIIBTextStyle"] = .text(style)
        } else if let custom = node["name"], !custom.hasPrefix(".SFUI"), !custom.hasPrefix(".AppleSystem") {
            (name, isSystem) = (custom, false)
            if custom.localizedCaseInsensitiveContains("bold") { traits |= 2 }
            if custom.localizedCaseInsensitiveContains("italic") || custom.localizedCaseInsensitiveContains("oblique") { traits |= 1 }
        } else {
            let kind = node["type"] ?? node["metaFont"] ?? "system"
            var weight = node["weight"] ?? (kind.lowercased().contains("bold") ? "bold" : "regular")
            if InterfaceNames.weights[weight] == nil { weight = "regular" }
            let found = InterfaceNames.weights[weight]!
            name = ".SFUI-" + found.name
            if ["semibold", "bold", "heavy", "black"].contains(weight) { traits |= 2 }
            var attributes: [(NibValue, NibValue)] = [(.text("NSFontSizeAttribute"), .number(size))]
            if kind == "italicSystem" {
                (name, traits) = (".SFUI-RegularItalic", 1)
                attributes.append((.text("NSCTFontUIUsageAttribute"), .text("CTFontObliqueUsage")))
            } else if weight == "bold" {
                attributes.append((.text("NSCTFontUIUsageAttribute"), .text("CTFontEmphasizedUsage")))
                attributes.append((.text("NSCTFontUIUsageOverrideAttribute"), .text("CTFontBoldUsage")))
            } else {
                attributes.append((.text("NSCTFontUIUsageAttribute"), .text(found.usage)))
            }
            object["UIFontDescriptor"] = .object(NibObject("UIFontDescriptor", [
                ("UIFontDescriptorAttributes", .dictionary(attributes)), ("UIFontDescriptorOptions", .int(0x8000_8404)),
            ]))
        }
        for (key, value) in [("UIFontName", .text(name)), ("UIFontPointSize", .double(node["style"] == nil ? size : 0)), ("UIFontTextStyleForScaling", .null),
                             ("UIFontPointSizeForScaling", .double(0)), ("UIFontMaximumPointSizeAfterScaling", .double(0)), ("UIFontTraits", .int(traits)),
                             ("UISystemFont", .bool(isSystem)), ("NSName", .text(name)), ("NSSize", .double(size))] as [(String, NibValue)] { object[key] = value }
        fonts[key] = object
        return .object(object)
    }

    // MARK: Pictures

    /// A picture set by an attribute such as `image="Logo"` or by an element.
    func image(_ node: MarkupNode, _ property: String = "image") -> NibValue? {
        let reference = node.child(for: property)
        guard let name = node[property] ?? reference?["image"], !name.isEmpty else { return nil }
        let isSymbol = (reference ?? node)["catalog"] == "system" || resources["image " + name]?["catalog"] == "system"
        if let mode = reference?["renderingMode"], mode != "original" { note("picture rendering modes") }
        return .object(NibObject("UIImageNibPlaceholder", [
            ("UIImageWidth", .float(isSymbol ? 0 : 1)), ("UIImageHeight", .float(isSymbol ? 0 : 1)), ("UIResourceName", .text(name)),
            ("UISystemSymbolResourceName", isSymbol ? .text(name) : .null),
            ("UISymbolImageConfiguration", reference?["symbolScale"].flatMap { InterfaceNames.symbolScales[$0] }.map { .object(NibObject("UIImageSymbolConfiguration", [("UISymbolScale", .int($0))])) } ?? .null),
            ("UIResourceCatalogName", .null),
        ]))
    }

    func symbolConfiguration(_ node: MarkupNode?) -> NibValue? {
        guard let node, node.name == "preferredSymbolConfiguration" else { return nil }
        let object = NibObject("UIImageSymbolConfiguration")
        object["UIPointSize"] = node.number("pointSize").map { .float($0) }
        object["UISymbolWeight"] = node["weight"].flatMap { InterfaceNames.symbolWeights[$0] }.map { .int($0) }
        object["UISymbolScale"] = node["scale"].flatMap { InterfaceNames.symbolScales[$0] }.map { .int($0) }
        if let font = node.child(for: "fontDescription") {
            if let style = font["style"] { object["UITextStyle"] = .text(style) } else { object["UIPointSize"] = .float(font.number("pointSize") ?? 17) }
        }
        return .object(object)
    }

    // MARK: Formatted text

    func attributedText(_ node: MarkupNode?) -> NibValue? {
        guard let node, node.name == "attributedString" else { return nil }
        let fragments = node.all("fragment").map { fragment -> (text: String, attributes: NibValue) in
            let content = fragment["content"] ?? fragment.child(for: "content").map(Self.contents) ?? ""
            var pairs: [(NibValue, NibValue)] = []
            for attribute in fragment.first("attributes")?.children ?? [] {
                switch attribute["key"] {
                case "NSColor", "NSBackgroundColor", "NSStrokeColor", "NSUnderlineColor", "NSStrikethroughColor":
                    if let color = color(attribute) { pairs.append((.text(attribute["key"]!), color)) }
                case "NSFont": if let font = font(attribute, defaultSize: 12) { pairs.append((.text("NSFont"), font)) }
                case "NSParagraphStyle":
                    let style = NibObject("NSParagraphStyle", [("NSAlignment", .int(InterfaceNames.textAlignment[attribute["alignment"] ?? "natural"] ?? 4)), ("NSTabStops", .null)])
                    if let mode = attribute["lineBreakMode"].flatMap({ InterfaceNames.lineBreak[$0] }), mode != 0 { style["NSLineBreakMode"] = .int(mode) }
                    for (name, key) in [("lineSpacing", "NSLineSpacing"), ("paragraphSpacing", "NSParagraphSpacing"), ("firstLineHeadIndent", "NSFirstLineHeadIndent"),
                                        ("headIndent", "NSHeadIndent"), ("tailIndent", "NSTailIndent"), ("lineHeightMultiple", "NSLineHeightMultiple"),
                                        ("minimumLineHeight", "NSMinLineHeight"), ("maximumLineHeight", "NSMaxLineHeight")] {
                        if let number = attribute.number(name), number != 0 { style[key] = .double(number) }
                    }
                    pairs.append((.text("NSParagraphStyle"), .object(style)))
                case "NSUnderline", "NSStrikethrough", "NSKern", "NSLigature":
                    if let number = attribute.number("value") { pairs.append((.text(attribute["key"]!), .number(number))) }
                case "NSLink": if let link = attribute["value"] { pairs.append((.text("NSLink"), .text(link))) }
                default: note("text style \(attribute["key"] ?? attribute.name)")
                }
            }
            return (content, .dictionary(pairs))
        }
        let object = NibObject("NSAttributedString", [("NSString", .text(fragments.map(\.text).joined()))])
        if fragments.count == 1 {
            object["NSAttributes"] = fragments[0].attributes
        } else if !fragments.isEmpty {
            // Each run is a length followed by the number of its style, both seven bits at a time.
            var runs: [UInt8] = []
            func add(_ number: Int) {
                var rest = number
                while rest > 0x7F { runs.append(UInt8(rest & 0x7F) | 0x80); rest >>= 7 }
                runs.append(UInt8(rest))
            }
            for (index, fragment) in fragments.enumerated() { add(fragment.text.utf16.count); add(index) }
            object["NSAttributes"] = .object(.collection("NSArray", fragments.map(\.attributes)))
            object["NSAttributeInfo"] = .object(NibObject("NSData", [("NS.bytes", .bytes(runs))]))
        }
        return .object(object)
    }
}
