import Foundation
import ImporterBase

/// Converts asset catalogs without Apple's `actool`. Images and icons become ordinary files in the app.
/// Colors become Swift code, because iOS can only look up named colors in Apple's private compiled format.
public struct AssetCatalog {
    public private(set) var files: [(path: String, data: Data)] = []
    public private(set) var infoPlist: [String: Any] = [:]
    /// Things that will look or behave differently from an Xcode build.
    public private(set) var problems: [String] = []

    struct NamedColor {
        let name: String
        let light: [Double]
        let dark: [Double]?
        /// The names of Apple's own colors to use instead, which follow the person's settings.
        var system: String?, darkSystem: String?
    }
    private(set) var colors: [NamedColor] = []
    private(set) var images: [String] = []
    /// Names of files that code asks for with `NSDataAsset`.
    private(set) var dataNames: [String] = []
    static let dataFolder = "PocketBuildData"
    /// An image that iOS has to treat in a special way when it's looked up by name.
    struct SpecialImage: Equatable {
        let name: String
        /// Whether it takes on the color of its surroundings.
        let isTemplate: Bool
        /// Whether there's another version for dark mode, in a file that ends in `darkSuffix`.
        let hasDark: Bool
    }
    private(set) var special: [SpecialImage] = []
    static let darkSuffix = "-PocketBuildDark"

    /// A drawing that has to become an ordinary picture first.
    struct Drawing: Equatable {
        enum Kind: String { case pdf = "PDF", svg = "SVG", symbol = "symbol" }
        let name: String, file: URL, kind: Kind
    }
    private(set) var drawings: [Drawing] = []

    /// What's only for Apple TVs: pictures with layers, the ones for the top of the Home Screen, and the name of the app's icon.
    private(set) var layered: [LayeredImage] = []
    private(set) var shelves: [LayeredImage.Layer] = []
    package private(set) var layeredIcon: String?
    /// The oldest version of the system that the app is for.
    package var system = "13.0"
    /// The colors that iOS looks up by itself, by the Info.plist entry that has their name: the one for buttons and the one behind widgets.
    package var ownColors: [String: String] = [:]

    private struct Contents: Decodable {
        struct Appearance: Decodable { let appearance: String?; let value: String? }
        struct Image: Decodable {
            let filename: String?, idiom: String?, scale: String?, size: String?
            let appearances: [Appearance]?
        }
        struct Color: Decodable {
            struct Value: Decodable {
                let components: [String: String]?, space: String?, reference: String?
                enum CodingKeys: String, CodingKey { case components, space = "color-space", reference }
            }
            let color: Value?, idiom: String?
            let appearances: [Appearance]?
        }
        struct Properties: Decodable {
            let namespace: Bool?, intent: String?
            enum CodingKeys: String, CodingKey { case namespace = "provides-namespace", intent = "template-rendering-intent" }
        }
        struct Symbol: Decodable { let filename: String? }
        struct Brand: Decodable { let filename: String?, role: String?, size: String? }
        let images: [Image]?, colors: [Color]?, symbols: [Symbol]?, data: [Symbol]?, layers: [Symbol]?, assets: [Brand]?
        let properties: Properties?
    }

    /// - Parameters:
    ///   - icon: the app icon's name, or nil to skip making icon files.
    ///   - otherIcons: whether an icon is one that the app can switch to.
    public init(catalogs: [URL], icon: String?, otherIcons: (String) -> Bool = { _ in false }) throws {
        for catalog in catalogs { try walk(catalog, prefix: "", icon: icon, otherIcons: otherIcons) }
        colors.sort { $0.name < $1.name }
        images.sort()
        dataNames.sort()
        special.sort { $0.name < $1.name }
    }

    /// Turns the drawings into pictures for each kind of screen. This takes a while, so it's only done for the finished app.
    /// - Returns: what couldn't be drawn.
    package mutating func draw(with pictures: Pictures) -> [String] {
        var failed: [String] = []
        for drawing in drawings {
            guard var data = try? Data(contentsOf: drawing.file) else { failed.append(drawing.name); continue }
            if drawing.kind == .symbol { data = (try? SymbolImage.svg(data)) ?? Data() }
            let picture = pictures.open(data, drawing.kind == .pdf ? "pdf" : "svg")
            let made = [2, 3].compactMap { scale in picture?.png(scale: Double(scale)).map { (path: "\(drawing.name)@\(scale)x.png", data: $0) } }
            if made.count == 2 { files += made } else { failed.append("\(drawing.name) (\(drawing.kind.rawValue))") }
        }
        drawings = []
        return failed + addCompiled(with: pictures)
    }

    /// - Returns: what couldn't be used.
    private mutating func addCompiled(with pictures: Pictures) -> [String] {
        let own = ownColors.compactMap { key, name in colors.first { $0.name == name }.map { (key: key, color: $0) } }.sorted { $0.key < $1.key }
        guard !layered.isEmpty || !shelves.isEmpty || !own.isEmpty else { return [] }
        var catalog = CompiledCatalog(system: system, platform: Platform.current), failed: [String] = [], made: Set<String> = []
        func bitmap(_ file: URL) -> Bitmap? {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return pictures.pixels(data) ?? (try? PNGImage(data)).map(Bitmap.init)
        }
        for image in layered where !catalog.has(image.name) {
            // Only sizes that every layer has.
            let scales = [1, 2].filter { scale in image.layers.allSatisfy { $0.versions.contains { $0.scale == scale } } }
            var flat: [(scale: Int, image: Bitmap)] = [], parts: [(LayeredImage.Layer, URL, Int, Bitmap)] = []
            for scale in scales {
                var all: Bitmap?
                for layer in image.layers {
                    guard let file = layer.versions.first(where: { $0.scale == scale })?.file, let picture = bitmap(file) else { all = nil; break }
                    if all == nil, layer.name != image.layers.first?.name { break }
                    parts.append((layer, file, scale, picture))
                    if all == nil { all = picture } else { all?.add(picture) }
                }
                if let all { flat.append((scale, all)) }
            }
            guard let first = flat.first, flat.count == scales.count, !catalog.isFull else { failed.append(image.name); continue }
            for (layer, file, scale, picture) in parts { catalog.add(layer.name, file: file.lastPathComponent, scale: scale, picture) }
            catalog.add(image.name, layers: image.layers.map(\.name), size: (first.image.width / first.scale, first.image.height / first.scale), flat: flat)
            made.insert(image.name)
        }
        for shelf in shelves where !catalog.has(shelf.name) {
            for version in shelf.versions {
                guard let picture = bitmap(version.file) else { failed.append(shelf.name); break }
                catalog.add(shelf.name, file: version.file.lastPathComponent, scale: version.scale, picture)
                made.insert(shelf.name)
            }
        }
        for (key, color) in own {
            catalog.add(color)
            infoPlist[key] = color.name
        }
        if let layeredIcon, made.contains(layeredIcon) { infoPlist["CFBundleIcons"] = ["CFBundlePrimaryIcon": layeredIcon] }
        if let top = infoPlist["TVTopShelfImage"] as? [String: String] { 
            let usable = top.filter { made.contains($0.value) }
            infoPlist["TVTopShelfImage"] = usable.isEmpty ? nil : usable
        }
        if !catalog.isEmpty { files.append(("Assets.car", catalog.data)) }
        return failed
    }

    /// - Parameter folder: a folder with a `Contents.json` that lists pictures.
    private static func layer(_ name: String, _ folder: URL) -> LayeredImage.Layer? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Contents.json")), let contents = try? JSONDecoder().decode(Contents.self, from: data) else { return nil }
        let images = (contents.images ?? []).filter { [nil, "tv", "universal"].contains($0.idiom) && $0.filename != nil }
        let versions = [1, 2].compactMap { scale in
            images.first { ($0.scale ?? "1x") == "\(scale)x" }?.filename.map { LayeredImage.Version(scale: scale, file: folder.appendingPathComponent($0)) }
        }
        return versions.isEmpty ? nil : LayeredImage.Layer(name: name, versions: versions)
    }

    private static func layered(_ name: String, _ folder: URL) -> LayeredImage? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Contents.json")), let contents = try? JSONDecoder().decode(Contents.self, from: data) else { return nil }
        // The first one in the list is the one in front. Xcode ignores ones without a picture.
        let layers = (contents.layers ?? []).reversed().compactMap(\.filename).compactMap { file in
            layer("\(name)/\((file as NSString).deletingPathExtension)/Content", folder.appendingPathComponent(file).appendingPathComponent("Content.imageset"))
        }
        return layers.isEmpty ? nil : LayeredImage(name: name, layers: layers)
    }

    private static func primaryIcon(_ folder: URL, _ contents: Contents?) -> LayeredImage? {
        // The large icon is only for the App Store.
        let icons = (contents?.assets ?? []).filter { $0.role == "primary-app-icon" && $0.filename != nil }
        guard let file = (icons.first { $0.size == "400x240" } ?? icons.first)?.filename else { return nil }
        return layered((file as NSString).deletingPathExtension, folder.appendingPathComponent(file))
    }

    /// Adds an Apple TV app's icon, and the picture that's above it on the Home Screen.
    private mutating func addBrand(_ folder: URL, _ contents: Contents?) {
        if contents?.assets?.contains(where: { $0.role == "primary-app-icon" && $0.filename != nil }) == true {
            if let icon = Self.primaryIcon(folder, contents) { layered.append(icon); layeredIcon = icon.name } else { problems.append("The app icon is empty") }
        }
        var top: [String: String] = [:]
        for (role, key) in [("top-shelf-image", "TVTopShelfPrimaryImage"), ("top-shelf-image-wide", "TVTopShelfPrimaryImageWide")] {
            guard let file = contents?.assets?.first(where: { $0.role == role })?.filename else { continue }
            let name = (file as NSString).deletingPathExtension
            if let shelf = Self.layer(name, folder.appendingPathComponent(file)) { shelves.append(shelf); top[key] = name }
        }
        if !top.isEmpty { infoPlist["TVTopShelfImage"] = top }
    }

    private mutating func walk(_ folder: URL, prefix: String, icon: String?, otherIcons: (String) -> Bool) throws {
        for child in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where !child.hasPrefix(".") {
            let url = folder.appendingPathComponent(child)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let contents = (try? Data(contentsOf: url.appendingPathComponent("Contents.json")))
                .flatMap { try? JSONDecoder().decode(Contents.self, from: $0) }
            let base = url.deletingPathExtension().lastPathComponent, name = prefix + base
            switch url.pathExtension {
            case "":
                try walk(url, prefix: contents?.properties?.namespace == true ? name + "/" : prefix, icon: icon, otherIcons: otherIcons)
            case "imageset": addImage(name, url, contents)
            case "colorset": addColor(name, contents)
            case "symbolset":
                guard let file = contents?.symbols?.compactMap(\.filename).first else { break }
                drawings.append(Drawing(name: name, file: url.appendingPathComponent(file), kind: .symbol))
                images.append(name)
                special.append(SpecialImage(name: name, isTemplate: true, hasDark: false))
            case "appiconset": if base == icon { try addIcon(url, contents) } else if icon != nil, otherIcons(base) { try addIcon(url, contents, name: base) }
            case "dataset":
                guard let file = contents?.data?.compactMap(\.filename).first, let data = try? Data(contentsOf: url.appendingPathComponent(file)) else { break }
                files.append(("\(Self.dataFolder)/\(name)", data))
                dataNames.append(name)
            case "brandassets" where Platform.current == .appleTV: if base == icon { addBrand(url, contents) }
            case "imagestack" where Platform.current == .appleTV:
                guard let image = Self.layered(name, url) else { break }
                layered.append(image)
                images.append(name)
            // These are for other devices.
            case "launchimage", "brandassets", "complicationset", "solidimagestack", "imagestack": break
            default: problems.append("\(name) (\(url.pathExtension)) is left out")
            }
        }
    }

    /// Sorts versions for light and dark mode. Most only have a normal one and maybe a dark one, but some have a light one too.
    private static func versions<T>(_ all: [T], _ appearances: (T) -> [Contents.Appearance]?) -> (light: [T], dark: [T]) {
        let any = all.filter { appearances($0)?.isEmpty ?? true }, dark = all.filter { isDark(appearances($0)) }
        let light = all.filter { appearances($0)?.count == 1 && appearances($0)?[0].value == "light" }
        return light.isEmpty ? (any, dark) : (light, dark.isEmpty ? any : dark)
    }

    private static func isDark(_ appearances: [Contents.Appearance]?) -> Bool {
        appearances?.count == 1 && appearances?[0].value == "dark"
    }

    private mutating func addImage(_ name: String, _ folder: URL, _ contents: Contents?) {
        let all = (contents?.images ?? []).filter { $0.filename != nil }
        guard !all.isEmpty else { return } // An empty slot, which Xcode ignores too.
        func isUsable(_ image: Contents.Image) -> Bool { ["universal", Platform.current.idiom, nil].contains(image.idiom) }
        let normal = Self.versions(all, \.appearances).light, (usable, dark) = Self.versions(all.filter(isUsable), \.appearances)
        guard addFiles(name, folder, usable.isEmpty ? normal : usable) else { return }
        images.append(name)
        let hasDark = !dark.isEmpty && addFiles(name + Self.darkSuffix, folder, dark), isTemplate = contents?.properties?.intent == "template"
        if hasDark || isTemplate { special.append(SpecialImage(name: name, isTemplate: isTemplate, hasDark: hasDark)) }
    }

    /// - Returns: whether there was anything usable.
    private mutating func addFiles(_ name: String, _ folder: URL, _ images: [Contents.Image]) -> Bool {
        var scales: Set<String> = []
        for image in images {
            guard let filename = image.filename,
                  let data = try? Data(contentsOf: folder.appendingPathComponent(filename)) else { continue }
            let type = URL(fileURLWithPath: filename).pathExtension.lowercased()
            if let kind = ["pdf": Drawing.Kind.pdf, "svg": .svg][type] {
                // One drawing is enough for every size.
                if scales.isEmpty { drawings.append(Drawing(name: name, file: folder.appendingPathComponent(filename), kind: kind)) }
                scales.insert("drawing")
                break
            }
            guard ["png", "jpg", "jpeg", "heic"].contains(type) else {
                problems.append("\(name) is a \(type.uppercased()), so it's left out")
                continue
            }
            let scale = image.scale.map { $0 == "1x" ? "" : "@\($0)" } ?? ""
            guard scales.insert(scale).inserted else { continue }
            // Lookup by name only tries .png. iOS checks the contents, so a JPEG inside still opens.
            files.append(("\(name)\(scale).png", data))
        }
        return !scales.isEmpty
    }

    private mutating func addColor(_ name: String, _ contents: Contents?) {
        func value(_ color: Contents.Color?) -> [Double]? {
            guard let parts = color?.color?.components else { return nil }
            func number(_ key: String) -> Double? {
                guard let text = parts[key]?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
                if text.hasPrefix("0x") { return Int(text.dropFirst(2), radix: 16).map { Double($0) / 255 } }
                return text.contains(".") ? Double(text) : Double(text).map { $0 / 255 }
            }
            let alpha = parts["alpha"].flatMap(Double.init) ?? 1, isWide = color?.color?.space == "display-p3"
            if let white = number("white") { return [white, white, white, alpha] }
            guard let r = number("red"), let g = number("green"), let b = number("blue") else { return nil }
            return isWide ? SystemColors.fromDisplayP3([r, g, b, alpha]) : [r, g, b, alpha]
        }
        func system(_ color: Contents.Color?) -> String? {
            guard let name = color?.color?.reference else { return nil }
            return name.hasSuffix("Color") ? String(name.dropLast(5)) : name
        }
        let all = (contents?.colors ?? []).filter { ["universal", Platform.current.idiom, nil].contains($0.idiom) }
        let (lights, darks) = Self.versions(all, \.appearances), light = lights.first, dark = darks.first
        // An empty color is normal, and Xcode ignores those too. An empty AccentColor means the system's blue.
        guard light?.color != nil else { return }
        let names = (system(light), system(dark)), values = SystemColors.values
        func known(_ name: String?) -> String? { name.flatMap { values[$0] == nil || !SystemColors.isInSystem($0) ? nil : $0 } }
        if let newer = names.0.flatMap({ SystemColors.newer[$0] }) {
            colors.append(NamedColor(name: name, light: newer.0, dark: value(dark) ?? names.1.flatMap { SystemColors.newer[$0]?.1 ?? values[$0] } ?? newer.1, darkSystem: known(names.1)))
            return
        }
        guard let main = value(light) ?? names.0.flatMap({ values[$0] }) else {
            problems.append("Color \(name) uses a format that isn't supported")
            return
        }
        colors.append(NamedColor(name: name, light: main, dark: value(dark) ?? names.1.flatMap { SystemColors.newer[$0]?.1 ?? values[$0] },
                                 system: known(names.0), darkSystem: known(names.1)))
    }

    private static func largestIcon(_ folder: URL, _ contents: Contents?) -> Data? {
        let candidates = (contents?.images ?? [])
            .filter { ($0.appearances?.isEmpty ?? true) && $0.idiom != "mac" && $0.idiom != "watch" }
            .compactMap { image -> (Double, String)? in
                guard let file = image.filename, let size = image.size?.split(separator: "x").first.flatMap({ Double($0) }) else { return nil }
                return (size * (image.scale.flatMap { Double($0.dropLast()) } ?? 1), file)
            }
        return candidates.max { $0.0 < $1.0 }.flatMap { try? Data(contentsOf: folder.appendingPathComponent($0.1)) }
    }

    /// Finds a set of pictures by its name, and reads what's in it.
    private static func find(_ name: String, in catalogs: [URL]) -> (folder: URL, contents: Contents)? {
        for catalog in catalogs {
            let found = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
            while let folder = found?.nextObject() as? URL {
                guard folder.lastPathComponent == name, let data = try? Data(contentsOf: folder.appendingPathComponent("Contents.json")) else { continue }
                return (try? JSONDecoder().decode(Contents.self, from: data)).map { (folder, $0) }
            }
        }
        return nil
    }

    /// Only the app's icon, without reading everything else.
    package static func icon(_ name: String, in catalogs: [URL]) -> PNGImage? {
        find(name + ".appiconset", in: catalogs).flatMap { largestIcon($0.folder, $0.contents) }.flatMap { try? PNGImage($0) }
    }

    /// The same for an Apple TV app, with its layers put together.
    package static func layeredIcon(_ name: String, in catalogs: [URL], with pictures: Pictures) -> PNGImage? {
        guard let (folder, contents) = find(name + ".brandassets", in: catalogs), let icon = primaryIcon(folder, contents) else { return nil }
        var all: Bitmap?
        for layer in icon.layers {
            guard let file = layer.versions.first?.file, let data = try? Data(contentsOf: file),
                  let picture = pictures.pixels(data) ?? (try? PNGImage(data)).map(Bitmap.init) else { return nil }
            if all == nil { all = picture } else { all?.add(picture) }
        }
        guard var image = all.map({ PNGImage(width: $0.width, height: $0.height, pixels: $0.pixels) }) else { return nil }
        for i in stride(from: 0, to: image.pixels.count, by: 4) { image.pixels.swapAt(i, i + 2) }
        return image
    }

    /// - Parameter name: the name of an icon that the app can switch to, or nil for its normal one.
    private mutating func addIcon(_ folder: URL, _ contents: Contents?, name: String? = nil) throws {
        guard let data = Self.largestIcon(folder, contents) else {
            problems.append(name.map { "The icon \($0) is empty" } ?? "The app icon is empty")
            return
        }
        try addIcon(PNGImage(data), name: name)
    }

    /// Adds a large picture as the app's icon, or as one with a name that the app can switch to.
    package mutating func addIcon(_ icon: PNGImage, name: String?) {
        let base = name ?? "AppIcon"
        let sizes = [("60x60@2x", 120), ("60x60@3x", 180), ("76x76@2x~ipad", 152), ("83.5x83.5@2x~ipad", 167)]
        files.removeAll { file in sizes.contains { file.path == base + $0.0 + ".png" } }
        for (size, pixels) in sizes { files.append((base + size + ".png", icon.resized(to: pixels, pixels).data)) }
        for (key, names) in [("CFBundleIcons", ["60x60"]), ("CFBundleIcons~ipad", ["60x60", "76x76", "83.5x83.5"])] {
            var icons = infoPlist[key] as? [String: Any] ?? [:]
            let entry = ["CFBundleIconFiles": names.map { base + $0 }]
            if let name {
                var others = icons["CFBundleAlternateIcons"] as? [String: Any] ?? [:]
                others[name] = entry
                icons["CFBundleAlternateIcons"] = others
            } else { icons["CFBundlePrimaryIcon"] = entry }
            infoPlist[key] = icons
        }
    }

    // MARK: Generated code

    /// Swift code to compile into the app, standing in for the color lookups and names that Xcode provides.
    /// Its `Color("Name")` is chosen over SwiftUI's own because it's declared inside the app.
    public var needsSwiftSource: Bool { !colors.isEmpty || !images.isEmpty || !dataNames.isEmpty }

    /// Whether any app needs `colorLookupSource`, and not just one with colors for UIKit.
    public var needsLookup: Bool { !special.isEmpty }

    /// The red, green, blue and alpha of each color, by name.
    public var colorValues: [String: [Double]] { Dictionary(colors.map { ($0.name, $0.light) }, uniquingKeysWith: { a, _ in a }) }

    /// C code that teaches UIKit the app's colors, for `UIColor(named:)`, Objective-C and storyboards, and its images
    /// that are tinted or different in dark mode.
    /// It declares what it needs itself, so that it compiles with any SDK.
    /// - Parameter bundle: the file name of the bundle that the catalog is for, if it isn't the app's own.
    public func colorLookupSource(bundle: String? = nil) -> String {
        func quoted(_ text: String) -> String {
            "\"" + text.utf8.map { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ? String(UnicodeScalar($0)) : "\\" + String($0, radix: 8).leftPadded(to: 3) }.joined() + "\""
        }
        let rows = colors.map { c in "    { \(quoted(c.name)), { \(c.light.map { "\($0)" }.joined(separator: ", ")) }, { \((c.dark ?? c.light).map { "\($0)" }.joined(separator: ", ")) }, \(c.dark == nil ? 0 : 1), \(c.system.map { quoted($0 + "Color") } ?? "0"), \(c.darkSystem.map { quoted($0 + "Color") } ?? "0") }," }
        let pictures = special.map { "    { \(quoted($0.name)), \($0.isTemplate ? 1 : 0), \($0.hasDark ? 1 : 0) }," }
        return """
        // Made by PocketBuild from the asset catalog.
        typedef struct object *id;
        typedef struct selector *SEL;
        typedef id (*Function)(void);
        extern id objc_getClass(const char *);
        extern SEL sel_registerName(const char *);
        extern void *class_getClassMethod(id, SEL);
        extern void *class_getInstanceMethod(id, SEL);
        extern Function method_setImplementation(void *, Function);
        extern void objc_msgSend(void);
        #define SEND(type, ...) ((type (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
        #define NAME(text) sel_registerName(text)

        static const struct { const char *name; double light[4], dark[4]; int hasDark; const char *system, *darkSystem; } colors[] = {
        \(rows.joined(separator: "\n"))
        };

        static id make(const double *c, const char *system) {
            if (system) return SEND(id)(objc_getClass("UIColor"), sel_registerName(system));
            return SEND(id, double, double, double, double)(objc_getClass("UIColor"), NAME("colorWithRed:green:blue:alpha:"), c[0], c[1], c[2], c[3]);
        }
        static id find(id name) {
            const char *text = name ? SEND(const char *)(name, NAME("UTF8String")) : 0;
            for (unsigned i = 0; text && i < sizeof colors / sizeof *colors; i++) {
                const char *a = text, *b = colors[i].name;
                while (*a && *a == *b) a++, b++;
                if (*a != *b) continue;
                if (!colors[i].hasDark) return make(colors[i].light, colors[i].system);
                return SEND(id, id (^)(id))(objc_getClass("UIColor"), NAME("colorWithDynamicProvider:"), ^id(id traits) {
                    int isDark = SEND(long)(traits, NAME("userInterfaceStyle")) == 2;
                    return make(isDark ? colors[i].dark : colors[i].light, isDark ? colors[i].darkSystem : colors[i].system);
                });
            }
            return 0;
        }

        static int same(const char *a, const char *b) {
            while (*a && *a == *b) a++, b++;
            return *a == *b;
        }
        /// Whether something that's looked up in a bundle can be in this asset catalog.
        static int isOurs(id bundle) {
            const char *own = \(bundle.map(quoted) ?? "0");
            if (!bundle || bundle == SEND(id)(objc_getClass("NSBundle"), NAME("mainBundle"))) return !own;
            id path = SEND(id)(bundle, NAME("bundlePath"));
            if (!path) return 0;
            if (own) return same(SEND(const char *)(SEND(id)(path, NAME("lastPathComponent")), NAME("UTF8String")), own);
            // The code of frameworks is part of the app, but packages have their own catalogs.
            return !same(SEND(const char *)(SEND(id)(path, NAME("pathExtension")), NAME("UTF8String")), "bundle");
        }

        static Function named, decoded;
        static id colorNamed(id self, SEL command, id name, id bundle, id traits) {
            id color = isOurs(bundle) ? find(name) : 0;
            if (color && traits) color = SEND(id, id)(color, NAME("resolvedColorWithTraitCollection:"), traits);
            return color ? color : ((id (*)(id, SEL, id, id, id))named)(self, command, name, bundle, traits);
        }
        static id colorWithCoder(id self, SEL command, id coder) {
            id key = SEND(id, const char *)(objc_getClass("NSString"), NAME("stringWithUTF8String:"), "UIDynamicCatalogName");
            id color = SEND(signed char, id)(coder, NAME("containsValueForKey:"), key) ? find(SEND(id, id)(coder, NAME("decodeObjectForKey:"), key)) : 0;
            if (!color) return ((id (*)(id, SEL, id))decoded)(self, command, coder);
            SEND(void)(self, NAME("release"));
            return SEND(id)(color, NAME("retain"));
        }

        static const struct { const char *name; int isTemplate, hasDark; } images[] = {
        \(pictures.joined(separator: "\n"))
        };
        enum { imageCount = sizeof images / sizeof *images };
        static id pairs[imageCount + 1]; // Kept, because an image doesn't keep its other version by itself.
        static Function image1, image2, image3;
        static _Thread_local int depth;

        /// Traits with the scale of an image. Without that, iOS shows an image from a pair as if it were made for an old screen: much too large.
        static id scaled(id traits, id image) {
            id class = objc_getClass("UITraitCollection");
            id parts[] = { traits, SEND(id, double)(class, NAME("traitCollectionWithDisplayScale:"), SEND(double)(image, NAME("scale"))) };
            id list = SEND(id, const id *, unsigned long)(objc_getClass("NSArray"), NAME("arrayWithObjects:count:"), parts, 2);
            return SEND(id, id)(class, NAME("traitCollectionWithTraitsFromCollections:"), list);
        }
        static id finish(id image, id name, id bundle) {
            if (!image || !name || depth) return image;
            if (!isOurs(bundle)) return image;
            const char *text = SEND(const char *)(name, NAME("UTF8String"));
            for (unsigned i = 0; text && i < imageCount; i++) {
                const char *a = text, *b = images[i].name;
                while (*a && *a == *b) a++, b++;
                if (*a != *b) continue;
                id traits = objc_getClass("UITraitCollection");
                if (images[i].hasDark && !pairs[i]) {
                    id suffix = SEND(id, const char *)(objc_getClass("NSString"), NAME("stringWithUTF8String:"), "\(Self.darkSuffix)");
                    depth++;
                    id dark = SEND(id, id, id, id)(objc_getClass("UIImage"), NAME("imageNamed:inBundle:compatibleWithTraitCollection:"),
                                                         SEND(id, id)(name, NAME("stringByAppendingString:"), suffix), bundle, (id)0);
                    depth--;
                    if (dark) {
                        id pair = SEND(id)(objc_getClass("UIImageAsset"), NAME("new"));
                        SEND(void, id, id)(pair, NAME("registerImage:withTraitCollection:"), image, scaled(SEND(id, long)(traits, NAME("traitCollectionWithUserInterfaceStyle:"), 1), image));
                        SEND(void, id, id)(pair, NAME("registerImage:withTraitCollection:"), dark, scaled(SEND(id, long)(traits, NAME("traitCollectionWithUserInterfaceStyle:"), 2), dark));
                        pairs[i] = pair;
                    }
                }
                if (pairs[i]) {
                    id right = SEND(id, id)(pairs[i], NAME("imageWithTraitCollection:"), scaled(SEND(id)(traits, NAME("currentTraitCollection")), image));
                    if (right) image = right;
                }
                return images[i].isTemplate ? SEND(id, long)(image, NAME("imageWithRenderingMode:"), 2) : image;
            }
            return image;
        }
        static id imageNamed(id self, SEL command, id name) {
            depth++;
            id image = ((id (*)(id, SEL, id))image1)(self, command, name);
            depth--;
            return finish(image, name, 0);
        }
        static id imageWithTraits(id self, SEL command, id name, id bundle, id traits) {
            depth++;
            id image = ((id (*)(id, SEL, id, id, id))image2)(self, command, name, bundle, traits);
            depth--;
            return finish(image, name, bundle);
        }
        static id imageWithSettings(id self, SEL command, id name, id bundle, id settings) {
            depth++;
            id image = ((id (*)(id, SEL, id, id, id))image3)(self, command, name, bundle, settings);
            depth--;
            return finish(image, name, bundle);
        }
        __attribute__((constructor)) static void start(void) {
            if (imageCount) {
                id class = objc_getClass("UIImage");
                void *method = class_getClassMethod(class, NAME("imageNamed:"));
                if (method) image1 = method_setImplementation(method, (Function)imageNamed);
                method = class_getClassMethod(class, NAME("imageNamed:inBundle:compatibleWithTraitCollection:"));
                if (method) image2 = method_setImplementation(method, (Function)imageWithTraits);
                method = class_getClassMethod(class, NAME("imageNamed:inBundle:withConfiguration:"));
                if (method) image3 = method_setImplementation(method, (Function)imageWithSettings);
            }
            id class = objc_getClass("UIColor");
            void *method = class_getClassMethod(class, NAME("colorNamed:inBundle:compatibleWithTraitCollection:"));
            if (method) named = method_setImplementation(method, (Function)colorNamed);
            method = class_getInstanceMethod(class, NAME("initWithCoder:"));
            if (method) decoded = method_setImplementation(method, (Function)colorWithCoder);
        }

        """
    }

    /// Xcode's names for colors and images are for iOS 17 and later. For an older iOS, it adds types of its own that work the same.
    /// - Parameter used: names that the app already gives to something of its own.
    private func needsOwnResources(_ used: Set<String>) -> Bool {
        !system.isEmpty && system.compare("17.0", options: .numeric) == .orderedAscending && used.isDisjoint(with: ["ColorResource", "ImageResource"])
    }

    private static func ownResources(withSwiftUI: Bool, hasColors: Bool = false) -> String {
        ["ColorResource", "ImageResource"].map {
            """
            nonisolated struct \($0): Swift.Hashable, @unchecked Swift.Sendable {
                fileprivate let name: Swift.String, bundle: Foundation.Bundle
                init(name: Swift.String, bundle: Foundation.Bundle) { (self.name, self.bundle) = (name, bundle) }
            }

            """
        }.joined() + """
        extension UIKit.UIColor { nonisolated convenience init(resource: ColorResource) { self.init(named: resource.name, in: resource.bundle, compatibleWith: nil)! } }
        extension UIKit.UIImage { nonisolated convenience init(resource: ImageResource) { self.init(named: resource.name, in: resource.bundle, compatibleWith: nil)! } }
        """ + (withSwiftUI ? """

        @available(iOS 13.0, tvOS 13.0, *)
        extension SwiftUI.Color { nonisolated init(_ resource: ColorResource) { self.init(\(hasColors ? "pocketBuildColor(resource.name, resource.bundle)" : "UIKit.UIColor(resource: resource)")) } }
        @available(iOS 13.0, tvOS 13.0, *)
        extension SwiftUI.Image { nonisolated init(_ resource: ImageResource) { self.init(uiImage: pocketBuildImage(resource.name, resource.bundle)) } }
        """ : "")
    }

    /// The code that gives each color or image a name. Ones in a folder with a name of its own are used like `.Brand.sky`.
    /// - Parameter line: the code for one, from its name in Swift and in the catalog.
    private static func members(_ names: [String], dropping suffix: String, level: Int = 0, skipping skipped: (String) -> Bool = { _ in false }, _ line: (String, String) -> String) -> [String] {
        let indent = String(repeating: "    ", count: level + 1)
        func parts(_ name: String) -> [Substring] { name.split(separator: "/") }
        var lines = symbols(names.filter { parts($0).count == level + 1 }, dropping: suffix, isNested: level > 0)
            .filter { level > 0 || !skipped($0.symbol) }.map { indent + line($0.symbol, $0.name) }
        var types: Set<String> = []
        for (folder, inside) in Dictionary(grouping: names.filter { parts($0).count > level + 1 }, by: { parts($0)[level] }).sorted(by: { $0.key < $1.key }) {
            var type = folder.split { !($0.isLetter || $0.isNumber) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            if type.first?.isNumber == true { type = "_" + type }
            guard !type.isEmpty, !["Type", "Protocol", "Self", "Any"].contains(type), level > 0 || !skipped(type), types.insert(type).inserted else { continue }
            lines += [indent + "enum \(type) {"] + members(inside, dropping: suffix, level: level + 1, line) + [indent + "}"]
        }
        return lines
    }

    /// Swift names for the colors and images of an app that doesn't use SwiftUI.
    /// - Parameter extending: also adds the names to UIColor and UIImage themselves.
    /// - Parameter bundle: Swift code for the bundle that the catalog is in.
    public func uiKitSource(extending: Bool, skipping used: Set<String> = [], bundle: String = ".main") -> String {
        var lines = ["// Made by PocketBuild from the asset catalog.", "import Foundation", "import UIKit"]
        let isOwn = needsOwnResources(used), place = isOwn ? "" : "UIKit."
        if isOwn { lines += ["", Self.ownResources(withSwiftUI: false)] }
        for (names, suffix, resource, type) in [(colors.map(\.name), "Color", place + "ColorResource", "UIKit.UIColor"), (images, "Image", place + "ImageResource", "UIKit.UIImage")] where !names.isEmpty {
            lines += ["", isOwn ? "" : "@available(iOS 17.0, tvOS 17.0, *)", "extension \(resource) {"]
            lines += Self.members(names, dropping: suffix) { "nonisolated static var \($0): \(resource) { \(resource)(name: \(Self.literal($1)), bundle: \(bundle)) }" } + ["}"]
            guard extending else { continue }
            lines += ["", "extension \(type) {"]
            // UIKit's own names win, as in Xcode.
            lines += Self.members(names, dropping: suffix, skipping: { used.contains($0) || suffix == "Color" && SystemColors.has($0) }) {
                "nonisolated static var \($0): \(type) { \(type)(named: \(Self.literal($1)), in: \(bundle), compatibleWith: nil)! }"
            } + ["}"]
        }
        if !dataNames.isEmpty { lines += ["", Self.dataSource] }
        return lines.joined(separator: "\n") + "\n"
    }

    /// iOS only finds data in Apple's compiled catalogs, so this takes the place of UIKit's class in the app's own code.
    private static var dataSource: String {
        """
        nonisolated final class NSDataAsset: @unchecked Sendable {
            let name: Swift.String, data: Foundation.Data, typeIdentifier = "public.data"
            nonisolated convenience init?(name: Swift.String) { self.init(name: name, bundle: .main) }
            nonisolated init?(name: Swift.String, bundle: Foundation.Bundle) {
                guard let file = bundle.resourceURL?.appendingPathComponent("\(dataFolder)").appendingPathComponent(name), let data = try? Foundation.Data(contentsOf: file) else { return nil }
                (self.name, self.data) = (name, data)
            }
        }
        """
    }

    private static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Everything is called by its full name, because an app can have a `Text` or `Color` of its own.
    /// - Parameter used: names that the app already gives to colors of its own.
    /// - Parameter bundle: Swift code for the bundle that the catalog is in.
    /// - Parameter extendingImages: also adds the names of images to UIImage itself.
    public func swiftSource(skipping used: Set<String> = [], bundle: String = ".main", extendingImages: Bool = false) -> String {
        let literal = Self.literal, isOwn = needsOwnResources(used), place = isOwn ? "" : "UIKit."
        func color(_ v: [Double], _ system: String?) -> String { system.map { "UIKit.UIColor.\($0)" } ?? "UIKit.UIColor(red: \(v[0]), green: \(v[1]), blue: \(v[2]), alpha: \(v[3]))" }
        var lines = ["// Made by PocketBuild from the asset catalog.", "import Foundation", "import SwiftUI", "import UIKit"]
        if !colors.isEmpty {
            lines += ["", "@available(iOS 13.0, tvOS 13.0, *)", "nonisolated private let pocketBuildColors: [Swift.String: UIKit.UIColor] = ["]
            for c in colors {
                let value = c.dark.map { "UIKit.UIColor { $0.userInterfaceStyle == .dark ? \(color($0, c.darkSystem)) : \(color(c.light, c.system)) }" } ?? color(c.light, c.system)
                lines.append("    \(literal(c.name)): \(value),")
            }
            // `Color(uiColor:)` needs iOS 15, but it's the same without the label.
            lines += ["]", "", "@available(iOS 13.0, tvOS 13.0, *)", "nonisolated private func pocketBuildColor(_ name: Swift.String, _ bundle: Foundation.Bundle?) -> UIKit.UIColor {",
                      "    pocketBuildColors[name] ?? UIKit.UIColor(named: name, in: bundle, compatibleWith: nil) ?? .clear", "}",
                      "", "@available(iOS 13.0, tvOS 13.0, *)", "extension SwiftUI.Color {",
                      "    @usableFromInline nonisolated init(_ name: Swift.String, bundle: Foundation.Bundle? = nil) {",
                      "        self.init(pocketBuildColor(name, bundle))",
                      "    }", "}"]
            let names = colors.map(\.name)
            for (header, type) in [("extension SwiftUI.Color", "SwiftUI.Color"), ("extension SwiftUI.ShapeStyle where Self == SwiftUI.Color", "SwiftUI.Color"), ("extension UIKit.UIColor", "UIKit.UIColor")] {
                lines += ["", "@available(iOS 13.0, tvOS 13.0, *)", "\(header) {"]
                // Swift can't have types inside a protocol.
                lines += Self.members(header.contains("where") ? names.filter { !$0.contains("/") } : names, dropping: "Color", skipping: { used.contains($0) || type == "UIKit.UIColor" && SystemColors.has($0) }) {
                    "nonisolated static var \($0): \(type) { \(type == "SwiftUI.Color" ? "SwiftUI.Color(\(literal($1)))" : "pocketBuildColors[\(literal($1))]!") }"
                } + ["}"]
            }
        }
        for (names, suffix) in [(colors.map(\.name), "Color"), (images, "Image")] where !names.isEmpty {
            lines += ["", isOwn ? "" : "@available(iOS 17.0, tvOS 17.0, *)", "extension \(place)\(suffix)Resource {"]
            lines += Self.members(names, dropping: suffix) { "nonisolated static var \($0): \(place)\(suffix)Resource { \(place)\(suffix)Resource(name: \(literal($1)), bundle: \(bundle)) }" } + ["}"]
        }
        if extendingImages, !images.isEmpty {
            // UIKit has a few images of its own.
            let system: Set<String> = ["add", "remove", "actions", "checkmark", "strokedCheckmark"]
            lines += ["", "extension UIKit.UIImage {"]
            lines += Self.members(images, dropping: "Image", skipping: { used.contains($0) || system.contains($0) }) { "nonisolated static var \($0): UIKit.UIImage { pocketBuildImage(\(literal($1)), \(bundle)) }" } + ["}"]
        }
        if !dataNames.isEmpty { lines += ["", Self.dataSource] }
        // SwiftUI only looks for named images in Apple's compiled catalogs, but UIKit also finds ordinary files.
        // `colorLookupSource` takes care of tinting and dark mode.
        lines += ["", """
            nonisolated private func pocketBuildImage(_ name: Swift.String, _ bundle: Foundation.Bundle?) -> UIKit.UIImage {
                if let image = UIKit.UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
                for size in ["@3x", "@2x", ""] {
                    if let path = (bundle ?? .main).path(forResource: name + size, ofType: "png"), let image = UIKit.UIImage(contentsOfFile: path) { return image }
                }
                Swift.print("PocketBuild: there's no image named \\(name)")
                return UIKit.UIImage()
            }
            @available(iOS 13.0, tvOS 13.0, *)
            extension SwiftUI.Image {
                @usableFromInline nonisolated init(_ name: Swift.String, bundle: Foundation.Bundle? = nil) { self.init(uiImage: pocketBuildImage(name, bundle)) }
                @usableFromInline nonisolated init(decorative name: Swift.String, bundle: Foundation.Bundle? = nil) { self.init(uiImage: pocketBuildImage(name, bundle)) }
            }
            @available(iOS 14.0, tvOS 14.0, *)
            extension SwiftUI.Label where Title == SwiftUI.Text, Icon == SwiftUI.Image {
                init(_ title: SwiftUI.LocalizedStringKey, image name: Swift.String) { self.init { SwiftUI.Text(title) } icon: { SwiftUI.Image(name) } }
                @_disfavoredOverload init<S: Swift.StringProtocol>(_ title: S, image name: Swift.String) { self.init { SwiftUI.Text(title) } icon: { SwiftUI.Image(name) } }
            }
            """]
        guard !isOwn else { return (lines + ["", Self.ownResources(withSwiftUI: true, hasColors: !colors.isEmpty)]).joined(separator: "\n") + "\n" }
        func list(_ names: [String], _ type: String) -> String {
            "Swift.Dictionary([Swift.String]([\(names.map(literal).joined(separator: ", "))]).map { (UIKit.\(type)(name: $0, bundle: \(bundle)), $0) }) { a, _ in a }"
        }
        lines += ["""
            // A resource keeps its name to itself. One from another module can only be asked for it in a roundabout way.
            @available(iOS 17.0, tvOS 17.0, *)
            nonisolated private let pocketBuildNames: [UIKit.ImageResource: Swift.String] = \(list(images, "ImageResource"))
            @available(iOS 17.0, tvOS 17.0, *)
            nonisolated private let pocketBuildColorNames: [UIKit.ColorResource: Swift.String] = \(list(colors.map(\.name), "ColorResource"))
            nonisolated private func pocketBuildPlace(_ resource: Any) -> (name: Swift.String, bundle: Foundation.Bundle?) {
                let parts = Swift.Mirror(reflecting: resource).children.map(\\.value)
                return (parts.compactMap { $0 as? Swift.String }.first ?? "", parts.compactMap { $0 as? Foundation.Bundle }.first)
            }
            @available(iOS 17.0, tvOS 17.0, *)
            extension SwiftUI.Image {
                nonisolated init(_ resource: UIKit.ImageResource) {
                    let place = pocketBuildNames[resource].map { (name: $0, bundle: \(bundle)) } ?? pocketBuildPlace(resource)
                    self.init(uiImage: pocketBuildImage(place.name, place.bundle))
                }
            }
            """]
        // Without colors of its own, there's nothing here that knows them.
        if !colors.isEmpty {
            lines += ["""
                @available(iOS 17.0, tvOS 17.0, *)
                extension SwiftUI.Color {
                    nonisolated init(_ resource: UIKit.ColorResource) {
                        if let name = pocketBuildColorNames[resource] { self.init(pocketBuildColor(name, \(bundle))); return }
                        let place = pocketBuildPlace(resource)
                        self.init(UIKit.UIColor(named: place.name, in: place.bundle, compatibleWith: nil) ?? .clear)
                    }
                }
                """]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Turns names such as "Brand-Blue Color" into `brandBlue`, as Xcode does. Unusable or repeated names are dropped.
    /// - Parameter isNested: for the ones in a folder with a name of its own, where Apple's names aren't in the way.
    static func symbols(_ names: [String], dropping suffix: String, isNested: Bool = false) -> [(symbol: String, name: String)] {
        let reserved: Set<String> = ["default", "in", "is", "as", "class", "import", "return", "self", "switch", "case", "public", "private",
                                     "internal", "static", "true", "false", "nil", "repeat", "where", "for", "while", "if", "else", "func", "var", "let",
                                     "init", "enum", "struct", "protocol", "extension", "operator", "do", "try", "catch", "throw", "break", "continue", "guard", "defer"]
        // SwiftUI and UIKit already have these.
        let builtIn: Set<String> = ["red", "green", "blue", "black", "white", "gray", "clear", "orange", "yellow", "pink", "purple", "primary",
                                    "secondary", "brown", "cyan", "indigo", "mint", "teal", "magenta", "darkGray", "lightGray", "label", "link", "tint", "accentColor"]
        var used: Set<String> = []
        return names.compactMap { name in
            var words = (name.split(separator: "/").last ?? "").split { !($0.isLetter || $0.isNumber) }.map(String.init)
            guard !words.isEmpty else { return nil }
            words = [words[0]] + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }
            var symbol = words.joined()
            if symbol.hasSuffix(suffix), symbol.count > suffix.count { symbol = String(symbol.dropLast(suffix.count)) }
            symbol = symbol.prefix(1).lowercased() + symbol.dropFirst()
            if symbol.first?.isNumber == true { symbol = "_" + symbol }
            guard !(suffix == "Color" && !isNested && builtIn.contains(symbol)), used.insert(symbol).inserted else { return nil }
            return (reserved.contains(symbol) ? "`\(symbol)`" : symbol, name)
        }
    }
}

private extension String {
    func leftPadded(to length: Int) -> String { String(repeating: "0", count: max(0, length - count)) + self }
}
