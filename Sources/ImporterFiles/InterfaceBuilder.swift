import Foundation
import ImporterBase

/// Compiles storyboards and xibs without Apple's `ibtool`, which only runs on a Mac.
public struct CompiledInterface {
    /// The files to put in the app, such as `Main.storyboardc/Info.plist` or `Cell.nib`.
    public let files: [(path: String, data: Data)]
    /// Things in the file that will be missing or look different.
    public let unsupported: [String]

    /// - Parameters:
    ///   - module: the app's module name, for its own classes.
    ///   - isLocalized: whether translations can replace the text.
    ///   - colors: the red, green, blue and alpha of the app's own colors, by name.
    public init(_ file: URL, module: String, isLocalized: Bool = false, colors: [String: [Double]] = [:]) throws {
        let name = file.deletingPathExtension().lastPathComponent
        do {
            let document = try MarkupNode.parse(Data(contentsOf: file))
            guard document.name == "document" else { throw ImportError("isn't an interface file") }
            guard ["iOS", "AppleTV"].contains(where: { document["targetRuntime"]?.hasPrefix($0) ?? true }) else { throw ImportError("isn't for an iPhone or Apple TV") }
            let builder = InterfaceBuilder(document, module: module, isLocalized: isLocalized)
            builder.namedColors = colors
            files = document.first("scenes") != nil || file.pathExtension == "storyboard"
                ? try builder.storyboard().map { ("\(name).storyboardc/\($0.path)", $0.data) } : [("\(name).nib", builder.xib())]
            unsupported = builder.unsupported.sorted()
        } catch let error as ImportError {
            throw ImportError("\(file.lastPathComponent) \(error.description)")
        }
    }
}

final class InterfaceBuilder {
    /// One `.nib` file while it's being made.
    final class Nib {
        let parent: Nib?
        var topLevel: [NibObject] = []
        var objects: [NibObject] = []
        var connections: [NibObject] = []
        var accessibility: [NibObject] = []
        var keyValues: [NibObject] = []
        var traits: [NibObject] = []
        var traitDescendants: [NibObject] = []
        /// Objects from the surrounding file, which iOS passes in when it opens this one.
        var external: [(name: String, object: NibObject)] = []
        var placeholders: [String: NibObject] = [:]
        let owner = Nib.proxy("IBFilesOwner"), responder = Nib.proxy("IBFirstResponder")
        lazy var storyboard = Nib.proxy("UIStoryboardPlaceholder")
        /// Called once the file is complete.
        var finish: (Nib) -> Void = { _ in }
        var depth: Int { parent.map { $0.depth + 1 } ?? 0 }

        init(parent: Nib?) { self.parent = parent }

        static func proxy(_ name: String) -> NibObject { NibObject("UIProxyObject", [("UIProxiedObjectIdentifier", .text(name))]) }

        func connect(_ label: String, _ source: NibObject, _ destination: NibObject) {
            connections.append(NibObject("UIRuntimeOutletConnection", [("UILabel", .text(label)), ("UISource", .object(source)), ("UIDestination", .object(destination))]))
        }

        func encoded(proxies: [NibObject]) -> Data {
            let root = NibObject("NSObject"), empty = NibValue.list([])
            func list(_ items: [NibObject]) -> NibValue { items.isEmpty ? empty : .list(items) }
            let first = proxies + external.compactMap { placeholders[$0.name] }
            root["UINibTopLevelObjectsKey"] = list(first + topLevel)
            var seen = Set(topLevel.map(ObjectIdentifier.init))
            root["UINibObjectsKey"] = list(first + topLevel + objects.filter { seen.insert(ObjectIdentifier($0)).inserted })
            root["UINibConnectionsKey"] = list(connections)
            root["UINibVisibleWindowsKey"] = empty
            root["UINibAccessibilityConfigurationsKey"] = list(accessibility)
            if traits.isEmpty || topLevel.isEmpty { root["UINibTraitStorageListsKey"] = empty } else {
                root["UINibTraitStorageListsKey"] = .list([NibObject("_UITraitStorageList", [
                    ("UITopLevelObject", .object(topLevel[0])), ("UITraitStorages", .list(traits)), ("UIDescendants", .list(traitDescendants, type: "NSSet")),
                ])])
            }
            root["UINibKeyValuePairsKey"] = list(keyValues)
            return NibArchive.encode(root)
        }
    }

    let document: MarkupNode, module: String, isLocalized: Bool
    private(set) var unsupported: Set<String> = []
    /// Colors and pictures that the file describes, by type and name.
    let resources: [String: MarkupNode]
    var namedColors: [String: [Double]] = [:]
    var colors: [String: NibObject] = [:], fonts: [String: NibObject] = [:]

    // Reset for each of a storyboard's screens.
    private var nibs: [Nib] = []
    private var homes: [String: Nib] = [:]
    private(set) var made: [String: NibObject] = [:]
    private var later: [() -> Void] = []
    private var responders: Set<String> = []

    init(_ document: MarkupNode, module: String, isLocalized: Bool) {
        self.document = document
        self.module = module
        self.isLocalized = isLocalized
        resources = Dictionary((document.first("resources")?.children ?? []).map { ("\($0.name) \($0["name"] ?? "")", $0) }, uniquingKeysWith: { a, _ in a })
    }

    func note(_ problem: String) { unsupported.insert(problem) }

    // MARK: Objects

    func newNib(in parent: Nib?, finish: @escaping (Nib) -> Void) -> Nib {
        let nib = Nib(parent: parent)
        nib.finish = finish
        nibs.append(nib)
        return nib
    }

    func register(_ object: NibObject, _ id: String, in nib: Nib) {
        nib.objects.append(object)
        guard !id.isEmpty else { return }
        homes[id] = nib
        made[id] = object
    }

    /// Runs once every object exists, because objects can mention others further down the file.
    func afterwards(_ work: @escaping () -> Void) { later.append(work) }

    /// Finds an object for use in the given file. One from the surrounding file is replaced by a placeholder.
    func find(_ id: String, from nib: Nib) -> NibObject? {
        if responders.contains(id) { return nib.responder }
        if let home = homes[id], home === nib { return made[id] }
        if let known = nib.placeholders["#" + id] { return known }
        guard let parent = nib.parent, let object = find(id, from: parent) else { return nil }
        let name = "UpstreamPlaceholder-\(nib.external.count + 1)", placeholder = Nib.proxy(name)
        nib.external.append((name, object))
        nib.placeholders[name] = placeholder
        nib.placeholders["#" + id] = placeholder
        return placeholder
    }

    func home(of id: String) -> Nib? { homes[id] }

    /// The dictionary that gives a nested file the objects it uses from around it.
    static func external(_ nib: Nib, type: String = "NSDictionary") -> NibValue {
        .dictionary(nib.external.map { (.text($0.name), .object($0.object)) }, type: type)
    }

    private func finishAll() {
        while !later.isEmpty {
            let work = later
            later = []
            for item in work { item() }
        }
        // Files inside other files are done first, because they add to what's around them.
        for nib in nibs.enumerated().sorted(by: { ($0.element.depth, $1.offset) > ($1.element.depth, $0.offset) }) { nib.element.finish(nib.element) }
        nibs = []
    }

    private func reset() { (nibs, homes, made, later) = ([], [:], [:], []) }

    /// How iOS knows one of the app's classes.
    func runtimeName(_ node: MarkupNode) -> String? {
        guard let name = node["customClass"], !name.isEmpty else { return nil }
        let given = node["customModule"] ?? ""
        let home = node["customModuleProvider"] == "target" ? module : given
        guard !home.isEmpty, node["customModuleProvider"] == "target" || !given.isEmpty else { return name }
        return "_TtC\(home.utf8.count)\(home)\(name.utf8.count)\(name)"
    }

    func setClass(_ object: NibObject, _ node: MarkupNode) {
        if let name = runtimeName(node), name != object.kind { object.useClass(name) }
    }

    /// Sets a property by name when the file is opened.
    func set(_ path: String, _ value: NibValue, on object: NibObject, in nib: Nib) {
        nib.keyValues.append(NibObject("UINibKeyValuePair", [("UIObject", .object(object)), ("UIValue", value), ("UIKeyPath", .text(path))]))
    }

    /// Settings that every kind of object can have.
    func common(_ node: MarkupNode, _ object: NibObject, in nib: Nib) {
        for attribute in node.first("userDefinedRuntimeAttributes")?.children ?? [] {
            guard let path = attribute["keyPath"] else { continue }
            let child = attribute.child(for: "value")
            var value: NibValue?
            switch attribute["type"] {
            case "boolean": value = .number(attribute.isOn("value") ? 1 : 0)
            case "number":
                let text = child?["value"] ?? attribute["value"] ?? "0"
                value = Int(text).map { .number($0) } ?? .number(Double(text) ?? 0)
            case "string": value = .text(attribute["value"] ?? child.map(Self.contents) ?? "")
            case "localizedString": value = .text(attribute["value"] ?? child.map(Self.contents) ?? "")
            case "color": value = color(child)
            case "image": value = image(attribute, "value")
            case "size", "point", "rect":
                guard let child else { break }
                func words(_ names: String...) -> String { "{" + names.map { Self.long(child.number($0) ?? 0) }.joined(separator: ", ") + "}" }
                let parts: (Int, String, String) = attribute["type"] == "size" ? (2, "NS.sizeval", words("width", "height"))
                    : attribute["type"] == "point" ? (1, "NS.pointval", words("x", "y")) : (3, "NS.rectval", "{\(words("x", "y")), \(words("width", "height"))}")
                value = .object(NibObject("NSValue", [("NS.special", .int(parts.0)), (parts.1, .text(parts.2))]))
            case "nil": value = .null
            default: break
            }
            if let value { set(path, value, on: object, in: nib) } else { note("the runtime attribute \(path)") }
        }
        if let accessibility = node.child(for: "accessibilityConfiguration") {
            let settings = NibObject("UIRuntimeAccessibilityConfiguration", [("UIAccessibileObject", .object(object))])
            for (name, key) in [("label", "UIAccessibilityLabel"), ("hint", "UIAccessibilityHint"), ("value", "UIAccessibilityValue")] {
                if let value = accessibility[name] ?? accessibility.child(for: name).map(Self.contents) {
                    settings[key] = text(value, for: node, "accessibility" + name.prefix(1).uppercased() + name.dropFirst())
                }
            }
            if let traits = accessibility.child(for: "traits") {
                settings["UIAccessibilityTraits"] = .number(InterfaceNames.traits.reduce(0) { traits.isOn($1.key) ? $0 | $1.value : $0 })
            }
            if let flag = accessibility.child(for: "isElement") { settings["UIIsAccessibilityElement"] = .number(flag.isOn("value") ? 1 : 0) }
            settings["UIAccessibilityIdentifier"] = accessibility["identifier"].map { .text($0) }
            nib.accessibility.append(settings)
        }
    }

    static func long(_ number: Double) -> String { number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number) }

    // MARK: Connections

    /// Outlets, actions and segues that start at the given object.
    /// - Parameter controller: the screen that the object is on, which segues start from.
    func connect(_ node: MarkupNode, controller: MarkupNode?) {
        guard let connections = node.first("connections") else { return }
        let source = node.id
        var collections: [(name: String, nodes: [MarkupNode])] = []
        for connection in connections.children {
            let destination = connection["destination"] ?? ""
            switch connection.name {
            case "outlet":
                afterwards { [self] in
                    guard let (nib, from, to) = ends(source, destination), let property = connection["property"] else { return }
                    nib.connect(property, from, to)
                }
            case "outletCollection":
                let name = connection["property"] ?? ""
                if let index = collections.firstIndex(where: { $0.name == name }) { collections[index].nodes.append(connection) } else { collections.append((name, [connection])) }
            case "action":
                afterwards { [self] in
                    guard let (nib, from, to) = ends(source, destination), let selector = connection["selector"] else { return }
                    action(selector, from, to, event: connection["eventType"], in: nib)
                }
            case "segue": segue(connection, from: node, controller: controller)
            default: note("\(connection.name) connections")
            }
        }
        for (name, nodes) in collections {
            afterwards { [self] in
                // Everything has to be in the innermost file that holds any of it.
                let ids = [source] + nodes.compactMap { $0["destination"] }
                guard let nib = ids.compactMap({ homes[$0] }).max(by: { $0.depth < $1.depth }), let from = find(source, from: nib) else { return }
                nib.connections.append(NibObject("UIRuntimeOutletCollectionConnection", [
                    ("UILabel", .text(name)), ("UISource", .object(from)),
                    ("UIDestination", .list(nodes.compactMap { $0["destination"].flatMap { find($0, from: nib) } }, type: "NSMutableArray")),
                    ("runtimeCollectionClassName", .text(nodes[0]["collectionClass"] ?? "NSArray")), ("addsContentToExistingCollection", .bool(nodes[0].isOn("appends"))),
                ]))
            }
        }
    }

    private func ends(_ source: String, _ destination: String) -> (Nib, NibObject, NibObject)? {
        let homes = [homes[source], homes[destination]].compactMap { $0 }
        guard let nib = homes.max(by: { $0.depth < $1.depth }), let from = find(source, from: nib), let to = find(destination, from: nib) else { return nil }
        return (nib, from, to)
    }

    private func action(_ selector: String, _ from: NibObject, _ to: NibObject, event: String?, in nib: Nib) {
        nib.connections.append(NibObject("UIRuntimeEventConnection", [
            ("UILabel", .text(selector)), ("UISource", .object(from)), ("UIDestination", .object(to)),
            ("UIEventMask", event.flatMap { InterfaceNames.events[$0] }.map { .int($0) }),
        ]))
    }

    private func segue(_ segue: MarkupNode, from node: MarkupNode, controller: MarkupNode?) {
        guard let kind = segue["kind"], kind != "relationship" else { return }
        guard let controller, let screen = made[controller.id], let nib = homes[controller.id] else { return note("segues outside a storyboard") }
        let types = ["show": "Show", "showDetail": "Show", "presentation": "Presentation", "modal": "Modal", "push": "Push", "embed": "Embed", "unwind": "Unwind",
                     "popoverPresentation": "PopoverPresentation", "popover": "Popover", "replace": "Replace", "custom": ""]
        guard let type = types[kind] else { return note("\(kind) segues") }
        let template = NibObject("UIStoryboard\(type)SegueTemplate")
        template["UIIdentifier"] = segue["identifier"].map { .text($0) }
        template["UIDestinationViewControllerIdentifier"] = kind == "unwind" ? .null : segue["destination"].flatMap { screens[$0] }.map { .text(Self.identifier($0)) }
        template["UICustomPrepareForChildViewControllersSegueName"] = segue["destinationCreationSelector"].map { .text($0) }
        switch kind {
        case "show": template["UIActionName"] = .text("showViewController:sender:")
        case "showDetail": template["UIActionName"] = .text("showDetailViewController:sender:")
        case "push": (template["UIDestinationContainmentContext"], template["UISplitViewControllerIndex"]) = (.int(0), .int(0))
        case "replace": (template["UIDestinationContainmentContext"], template["UISplitViewControllerIndex"]) = (.int(1), .int(1))
        case "embed": (template["UIPerformOnViewLoad"], template["UIContainerView"]) = (.bool(true), .null)
        case "unwind": template["UIAction"] = .text(segue["unwindAction"] ?? "")
        default: break
        }
        if let name = segue["customClass"], !name.isEmpty { template["UISegueClassName"] = .text(runtimeName(segue) ?? name) }
        if let style = segue["modalPresentationStyle"].flatMap({ InterfaceNames.presentation[$0] }) { template["UIModalPresentationStyle"] = .int(style) }
        if let style = segue["modalTransitionStyle"].flatMap({ InterfaceNames.transition[$0] }) { template["UIModalTransitionStyle"] = .int(style) }
        if segue.isOff("animates") { template["UIAnimates"] = .bool(false) }
        if let direction = segue.child(for: "popoverArrowDirection") {
            template["UIPermittedArrowDirections"] = .int(["up": 1, "down": 2, "left": 4, "right": 8].reduce(0) { direction.isOn($1.key) ? $0 | $1.value : $0 })
        }
        screen.append(template, to: "UIStoryboardSegueTemplates", list: "NSArray")
        register(template, segue.id, in: nib)
        nib.connect("viewController", template, screen)

        afterwards { [self] in
            guard node.id != controller.id, let (nib, from, to) = ends(node.id, segue.id) else { return }
            switch (kind, from.kind) {
            case ("embed", _): nib.connect("containerView", to, from)
            case (_, "UITableViewCell"), (_, "UICollectionViewCell"):
                nib.connect(segue["trigger"] == "accessoryAction" ? "accessoryActionSegueTemplate" : "selectionSegueTemplate", from, to)
            default:
                if kind.hasPrefix("popover") { nib.connect("anchorView", to, from) }
                let isControl = InterfaceViews.controls.contains(from.kind)
                action("perform:", from, to, event: isControl ? segue["trigger"] ?? (from.kind == "UIButton" ? "touchUpInside" : "valueChanged") : nil, in: nib)
            }
        }
    }

    /// Gives a screen the color chosen for the whole file.
    private func tint(_ view: NibObject) {
        if view["UITintColor"] == nil, let color = color(document.child(for: "tintColor")) { view["UITintColor"] = color }
    }

    // MARK: Xibs

    func xib() -> Data {
        var result = Data()
        let nib = newNib(in: nil) { nib in result = nib.encoded(proxies: [nib.owner, nib.responder]) }
        for node in document.first("objects")?.children ?? [] {
            if node.name == "placeholder" { placeholder(node, in: nib) } else if let object = topLevel(node, in: nib, controller: nil) {
                nib.topLevel.append(object)
                if InterfaceViews.classes[node.name] != nil { tint(object) }
            }
        }
        finishAll()
        return result
    }

    private func placeholder(_ node: MarkupNode, in nib: Nib) {
        if node["placeholderIdentifier"] == "IBFirstResponder" { responders.insert(node.id) } else {
            homes[node.id] = nib
            made[node.id] = nib.owner
        }
        connect(node, controller: nil)
    }

    private func topLevel(_ node: MarkupNode, in nib: Nib, controller: MarkupNode?) -> NibObject? {
        if let gesture = gesture(node, in: nib) {
            connect(node, controller: controller)
            return gesture
        }
        switch node.name {
        case "customObject":
            let object = NibObject("UICustomObject")
            object.useClass(runtimeName(node) ?? "NSObject")
            register(object, node.id, in: nib)
            common(node, object, in: nib)
            connect(node, controller: controller)
            return object
        case "barButtonItem": return barButton(node, in: nib, controller: controller)
        case "navigationItem": return navigationItem(node, in: nib, controller: controller)
        case "collectionViewFlowLayout": return flowLayout(node, in: nib)
        case _ where Self.controllerClasses[node.name] != nil: return self.controller(node, in: nib, parent: nil)
        case _ where InterfaceViews.classes[node.name] != nil: return view(node, in: nib, controller: controller)
        default:
            note(node.name)
            return nil
        }
    }

    // MARK: Storyboards

    static let controllerClasses = [
        "viewController": "UIViewController", "tableViewController": "UITableViewController", "collectionViewController": "UICollectionViewController",
        "navigationController": "UINavigationController", "tabBarController": "UITabBarController", "splitViewController": "UISplitViewController",
        "pageViewController": "UIPageViewController", "avPlayerViewController": "AVPlayerViewController", "glkViewController": "GLKViewController",
        "hostingController": "UIViewController", "viewControllerPlaceholder": "UIStoryboardViewControllerPlaceholder",
    ]

    /// Each screen in a storyboard, by the identifier inside the file.
    private lazy var screens: [String: MarkupNode] = Dictionary(sceneObjects.compactMap { scene in
        scene.first { Self.controllerClasses[$0.name] != nil }.map { ($0.id, $0) }
    }, uniquingKeysWith: { a, _ in a })
    private lazy var sceneObjects: [[MarkupNode]] = (document.first("scenes")?.all("scene") ?? []).map { $0.first("objects")?.children ?? [] }
    private var screenFiles: [String: Data] = [:]

    static func identifier(_ node: MarkupNode) -> String {
        if let name = node["storyboardIdentifier"], !name.isEmpty { return name }
        // A reference to another storyboard is known as an ordinary screen.
        return "\(node.name == "viewControllerPlaceholder" ? "UIViewController" : controllerClasses[node.name]!)-\(node.id)"
    }

    private func children(of screen: MarkupNode) -> [(relationship: String, screen: MarkupNode)] {
        (screen.first("connections")?.children ?? []).compactMap { segue in
            guard segue["kind"] == "relationship", let child = segue["destination"].flatMap({ screens[$0] }) else { return nil }
            return (segue["relationship"] ?? "", child)
        }
    }

    func storyboard() throws -> [(path: String, data: Data)] {
        // A screen that's only ever inside another, such as a tab, is stored with it.
        var contained: Set<String> = [], targets: Set<String> = []
        for screen in screens.values { contained.formUnion(children(of: screen).map(\.screen.id)) }
        func walk(_ node: MarkupNode) {
            if node.name == "segue", node["kind"] != "relationship", let id = node["destination"] { targets.insert(id) }
            node.children.forEach(walk)
        }
        for scene in sceneObjects { scene.forEach(walk) }
        let initial = document["initialViewController"]
        var names: [String: String] = [:], references: [String: [String: String]] = [:]
        for (id, screen) in screens.sorted(by: { $0.key < $1.key }) {
            let name = Self.identifier(screen)
            if screen.name == "viewControllerPlaceholder" {
                var reference = ["UIReferencedStoryboardName": screen["storyboardName"] ?? ""]
                reference["UIReferencedControllerIdentifier"] = screen["referencedIdentifier"]
                if let bundle = screen["bundleIdentifier"] { reference["UIReferencedBundleIdentifier"] = bundle }
                references[name] = reference
            }
            guard id == initial || !(screen["storyboardIdentifier"] ?? "").isEmpty || targets.contains(id) || !contained.contains(id) else { continue }
            guard !name.contains("/"), names.updateValue(name, forKey: name) == nil else { throw ImportError("uses the name \(name) twice") }
            build(screen, name: name)
        }
        var info: [String: Any] = ["UIStoryboardVersion": 1, "UIViewControllerIdentifiersToNibNames": names]
        info["UIStoryboardDesignatedEntryPointIdentifier"] = initial.flatMap { screens[$0] }.map(Self.identifier)
        if !references.isEmpty { info["UIViewControllerIdentifiersToExternalStoryboardReferences"] = references }
        return screenFiles.sorted { $0.key < $1.key }.map { ($0.key + ".nib", $0.value) }
            + [("Info.plist", try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0))]
    }

    private func build(_ screen: MarkupNode, name: String) {
        reset()
        let nib = newNib(in: nil) { [self] nib in screenFiles[name] = nib.encoded(proxies: [nib.owner, nib.responder, nib.storyboard]) }
        var included: Set<String> = []
        func add(_ screen: MarkupNode, parent: NibObject?) -> NibObject? {
            guard included.insert(screen.id).inserted else { return nil } // A screen can't contain itself.
            let extras = sceneObjects.first { $0.contains { $0 === screen } } ?? []
            for node in extras where node["placeholderIdentifier"] == "IBFirstResponder" { responders.insert(node.id) }
            let object = controller(screen, in: nib, parent: parent)
            var kept: [NibObject] = []
            for node in extras where node !== screen && node["placeholderIdentifier"] == nil && node.name != "exit" {
                if let object = topLevel(node, in: nib, controller: screen) { kept.append(object) }
            }
            if !kept.isEmpty { object["UITopLevelObjectsToKeepAliveFromStoryboard"] = .list(kept) }
            if object.kind != "UIStoryboardViewControllerPlaceholder" { nib.connect("storyboard", object, nib.storyboard) }
            embed(children(of: screen).compactMap { child in add(child.screen, parent: object).map { (child.relationship, child.screen, $0) } }, in: object, screen)
            return object
        }
        guard let object = add(screen, parent: nil) else { return }
        nib.topLevel = [object]
        nib.connect("sceneViewController", nib.owner, object)
        finishAll()
    }

    private func embed(_ children: [(relationship: String, screen: MarkupNode, object: NibObject)], in object: NibObject, _ node: MarkupNode) {
        guard !children.isEmpty else { return }
        let objects = children.map(\.object), list = NibValue.list(objects, type: "NSMutableArray")
        object["UIChildViewControllers"] = list
        switch object.kind {
        case "UINavigationController":
            object["UIViewControllers"] = .list(objects, type: "NSMutableArray")
            let items = objects.compactMap { child -> NibObject? in if case .object(let item)? = child["UINavigationItem"] { return item } else { return nil } }
            if case .object(let bar)? = object["UINavigationBar"], !items.isEmpty {
                bar["UIItems"] = .list(items, type: "NSMutableArray")
                for item in items { item["UINavigationBar"] = .object(bar) }
            }
        case "UITabBarController":
            object["UIViewControllers"] = .list(objects, type: "NSMutableArray")
            object["UICustomizableViewControllers"] = .list(objects, type: "NSMutableArray")
            if case .object(let bar)? = object["UITabBar"] {
                bar["UIItems"] = .list(children.compactMap { child in child.screen.child(for: "tabBarItem").flatMap { made[$0.id] } })
            }
        case "UISplitViewController": break
        default: note("screens inside a \(object.kind)")
        }
    }

    // MARK: Screens

    private func controller(_ node: MarkupNode, in nib: Nib, parent: NibObject?) -> NibObject {
        let object = NibObject(Self.controllerClasses[node.name]!)
        register(object, node.id, in: nib)
        object["UIParentViewController"] = parent.map { .object($0) }
        if node.name == "viewControllerPlaceholder" {
            object["UIStoryboardIdentifier"] = .text(Self.identifier(node))
            if let item = node.child(for: "tabBarItem") { _ = tabBarItem(item, in: nib) }
            return object
        }
        if ["UINavigationController", "UITabBarController", "UISplitViewController"].contains(object.kind) { object.useClass(runtimeName(node) ?? object.kind) } else { setClass(object, node) }
        if node.name == "hostingController" { note("SwiftUI hosting controllers") }
        if node.name == "avPlayerViewController" || node.name == "glkViewController" { note("\(node.name) settings") }
        object["UIStoryboardIdentifier"] = node["storyboardIdentifier"].map { .text($0) }
        object["UITitle"] = text(of: node, "title")
        if node.isOn("useStoryboardIdentifierAsRestorationIdentifier"), let id = node["storyboardIdentifier"] { object["UIRestorationIdentifier"] = .text(id) }
        if let id = node["restorationIdentifier"] { object["UIRestorationIdentifier"] = .text(id) }
        if node.isOn("hidesBottomBarWhenPushed") { set("hidesBottomBarWhenPushed", .number(1), on: object, in: nib) }
        if node.isOff("automaticallyAdjustsScrollViewInsets") { object["UIKeyAutomaticallyAdjustsScrollViewInsets"] = .int(0) }
        if let style = node["modalPresentationStyle"].flatMap({ InterfaceNames.presentation[$0] }) { object["UIModalPresentationStyle"] = .int(style) }
        if let style = node["modalTransitionStyle"].flatMap({ InterfaceNames.transition[$0] }) { object["UIModalTransitionStyle"] = .int(style) }
        for name in ["extendedLayoutIncludesOpaqueBars", "definesPresentationContext", "providesPresentationContextTransitionStyle", "clearsSelectionOnViewWillAppear"] {
            if let value = node[name] { set(name, .number(value == "YES" ? 1 : 0), on: object, in: nib) }
        }
        if let edges = node.child(for: "edgesForExtendedLayout") {
            set("edgesForExtendedLayout", .number(["top": 1, "left": 2, "bottom": 4, "right": 8].reduce(0) { edges.isOn($1.key) ? $0 | $1.value : $0 }), on: object, in: nib)
        }
        if let size = node.child(for: "contentSizeForViewInPopover") ?? node.child(for: "preferredContentSize") {
            object["UIPreferredContentSize"] = .numbers([size.number("width") ?? 0, size.number("height") ?? 0])
        }
        common(node, object, in: nib)
        if let item = node.child(for: "tabBarItem") { object["UITabBarItem"] = .object(tabBarItem(item, in: nib)) }
        if let item = node.child(for: "navigationItem") { object["UINavigationItem"] = .object(navigationItem(item, in: nib, controller: node)) }
        let tools = node.first("toolbarItems")?.children ?? []
        if !tools.isEmpty { object["UIToolbarItems"] = .list(tools.map { barButton($0, in: nib, controller: node) }) }
        for (key, name) in [("navigationBar", "UINavigationBar"), ("toolbar", "UIToolbar"), ("tabBar", "UITabBar")] {
            guard let bar = node.child(for: key), let made = view(bar, in: nib, controller: node) else { continue }
            object[name] = .object(made)
            if key != "toolbar" { made["UIDelegate"] = .object(object) }
            if key == "navigationBar" { made["UIIsLocked"] = .bool(true) }
            tint(made)
        }
        if node.isOn("navigationBarHidden") { set("navigationBarHidden", .number(1), on: object, in: nib) }
        if node.isOff("toolbarHidden") { object["UIToolbarShown"] = .bool(true) }
        if node.name == "pageViewController" {
            // Its stored names aren't confirmed, and these can't be changed later, so both likely ones are there.
            for (name, value) in [("TransitionStyle", node["transitionStyle"] == "scroll" ? 1 : 0), ("NavigationOrientation", node["navigationOrientation"] == "vertical" ? 1 : 0),
                                  ("SpineLocation", ["min": 1, "mid": 2, "max": 3][node["spineLocation"] ?? ""] ?? 0)] {
                object["UI" + name] = .int(value)
                object["UIPageViewController" + name] = .int(value)
            }
        }
        if let refresh = node.child(for: "refreshControl") { set("refreshControl", .object(view(refresh, in: nib, controller: node)!), on: object, in: nib) }
        if let root = node.child(for: "view") {
            for guide in node.first("layoutGuides")?.children ?? [] { legacyGuides[guide.id] = (root.id, guide["type"] == "bottom") }
            let name = "\(node.id)-view-\(root.id)"
            let inner = newNib(in: nib) { [self] inner in
                screenFiles[name] = inner.encoded(proxies: [inner.owner, inner.responder])
                object["UIExternalObjectsTableForViewLoading"] = Self.external(inner)
            }
            object["UINibName"] = .text(name)
            if let view = view(root, in: inner, controller: node) {
                inner.topLevel.insert(view, at: 0)
                tint(view)
                inner.connect("view", inner.owner, view)
            }
        }
        connect(node, controller: node)
        return object
    }

    /// The tops and bottoms of screens in storyboards from before iOS 11, and the views they belong to.
    var legacyGuides: [String: (view: String, isBottom: Bool)] = [:]
    /// Safe areas by identifier, with the views they belong to.
    var guides: [String: NibObject] = [:]
    /// The visible and scrolling areas of scroll views.
    var scrollGuides: [String: (view: String, isFrame: Bool)] = [:], madeScrollGuides: [String: NibObject] = [:]
    var knownCellLabels: Set<String>?
}
