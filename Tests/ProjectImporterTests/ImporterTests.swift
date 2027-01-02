import XCTest
@testable import ImporterBase
@testable import ImporterFiles
@testable import ImporterPictures
@testable import ImporterScripts
@testable import ProjectImporter

final class ImporterTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pb-" + UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func write(_ path: String, _ text: String = "") throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // MARK: Property list

    func testPlistParsing() throws {
        let text = "// !$*UTF8*$!\n{ a = b/c.swift /* note */; \"q k\" = \"x\\n\\\"y\\\"\"; list = (1, /* c */ two, ); d = { }; }"
        let v = try OpenStepPlistParser.parse(Data(text.utf8))
        XCTAssertEqual(v["a"], .string("b/c.swift"))
        XCTAssertEqual(v["q k"], .string("x\n\"y\""))
        XCTAssertEqual(v["list"]?.strings, ["1", "two"])
        XCTAssertEqual(v["d"], .dict([:]))
    }

    func testDamagedPlistThrows() {
        for text in ["", "{ a = ", "{ a = \"b", "( 1 2 )", "{ a = b; } extra", "/* never", String(repeating: "(", count: 5000)] {
            XCTAssertThrowsError(try OpenStepPlistParser.parse(Data(text.utf8)), text)
        }
    }

    // MARK: Zip

    func zip(name: String, body: [UInt8], method: UInt16 = 0, size: Int? = nil, crc: UInt32? = nil, mode: UInt32 = 0o100644) -> Data {
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 0xFF) } }
        let c = Int(crc ?? ZipArchive.crc32(body)), full = size ?? body.count, n = Array(name.utf8)
        let common = le(0, 2) + le(Int(method), 2) + le(0, 4) + le(c, 4) + le(body.count, 4) + le(full, 4) + le(n.count, 2) + le(0, 2)
        let local = le(0x0403_4b50, 4) + le(20, 2) + common + n + body
        let central = le(0x0201_4b50, 4) + le(20, 2) + le(20, 2) + common + le(0, 2) + le(0, 2) + le(0, 2) + le(Int(mode) << 16, 4) + le(0, 4) + n
        let end = le(0x0605_4b50, 4) + le(0, 4) + le(1, 2) + le(1, 2) + le(central.count, 4) + le(local.count, 4) + le(0, 2)
        return Data(local + central + end)
    }

    func testStoredZip() throws {
        try ZipArchive.extract(zip(name: "a/b.txt", body: Array("hi".utf8)), to: folder)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("a/b.txt"), encoding: .utf8), "hi")
    }

    func testUnsafeZipPathsAreRefused() {
        for name in ["../evil", "a/../../evil", "/etc/evil", "a\\..\\evil"] {
            XCTAssertThrowsError(try ZipArchive.extract(zip(name: name, body: [1]), to: folder), name)
        }
    }

    func testSymlinksAreSkipped() throws {
        try ZipArchive.extract(zip(name: "link", body: Array("/etc/passwd".utf8), mode: 0o120777), to: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testDamagedZipThrows() {
        let good = zip(name: "a", body: [1, 2, 3])
        XCTAssertThrowsError(try ZipArchive.extract(Data("not a zip, just some ordinary text".utf8), to: folder))
        XCTAssertThrowsError(try ZipArchive.extract(zip(name: "a", body: [1, 2, 3], crc: 7), to: folder))
        XCTAssertThrowsError(try ZipArchive.extract(zip(name: "a", body: [1, 2, 3], size: 1 << 31), to: folder))
        XCTAssertThrowsError(try ZipArchive.extract(zip(name: "a", body: [0xFF, 0xFF], method: 8, size: 10), to: folder))
        // Cutting or flipping any byte must never crash.
        for i in 0..<good.count {
            try? ZipArchive.extract(good.prefix(i), to: folder)
            var flipped = good
            flipped[i] ^= 0xFF
            try? ZipArchive.extract(flipped, to: folder)
        }
    }

    // MARK: Source scanning

    func testScannerIgnoresCommentsAndStrings() {
        let source = """
        import SwiftUI
        @testable import MyKit
        import struct Foundation.URL; import MapKit
        // import Fake
        /* @Model /* nested */ import Fake2 */
        let a = "#Preview \\(b("@Query")) import Fake3"
        let c = #"@Entry " still "#
        @Observable class Real { @State var x = 1 }
        """
        let found = SourceScanner.scan(source)
        XCTAssertEqual(found.imports, ["SwiftUI", "MyKit", "Foundation", "MapKit"])
        XCTAssertEqual(found.macros, ["@Observable"])
    }

    // MARK: Settings

    func testVariableExpansion() {
        let s = ["TARGET_NAME": "My App", "PRODUCT_NAME": "$(TARGET_NAME)", "LOOP": "$(LOOP)", "KEY": "TARGET"]
        XCTAssertEqual(XcodeProject.expand("com.me.$(PRODUCT_NAME:rfc1034identifier)", using: s), "com.me.My-App")
        XCTAssertEqual(XcodeProject.expand("${PRODUCT_NAME:c99extidentifier}!", using: s), "My_App!")
        XCTAssertEqual(XcodeProject.expand("$($(KEY)_NAME)", using: s), "My App")
        XCTAssertEqual(XcodeProject.expand("$(NOPE:default=x) $5 $(open", using: s), "x $5 $(open")
        _ = XcodeProject.expand("$(LOOP)", using: s)
    }

    func testXcconfig() throws {
        try write("Base.xcconfig", "A = 1 // note\n")
        try write("App.xcconfig", "#include \"Base.xcconfig\"\nB[sdk=iphoneos*] = two words\nC = x=y\nD = NO; // off\nE = \"a;b\" ;\n")
        let values = XcodeProject.xcconfig(folder.appendingPathComponent("App.xcconfig"))
        XCTAssertEqual(values.map(\.0), ["A", "B[sdk=iphoneos*]", "C", "D", "E"])
        XCTAssertEqual(values.map(\.1), ["1", "two words", "x=y", "NO", "\"a;b\""])
    }

    // MARK: Whole projects

    /// An Xcode 16 style project, where the app's folder syncs automatically.
    func writeProject(extra: String = "", project: String = "", target: String = "", phases: String = "") throws {
        try write("Demo/Demo.xcodeproj/project.pbxproj", """
        // !$*UTF8*$!
        { archiveVersion = 1; objectVersion = 77; rootObject = P; objects = {
          P = { isa = PBXProject; buildConfigurationList = PL; mainGroup = G; targets = (T, W); projectDirPath = ""; \(project) };
          G = { isa = PBXGroup; children = (S, K, EXT); sourceTree = "<group>"; };
          S = { isa = PBXFileSystemSynchronizedRootGroup; path = Demo; sourceTree = "<group>"; exceptions = (X, X2); };
          X = { isa = PBXFileSystemSynchronizedBuildFileExceptionSet; target = T; membershipExceptions = (Info.plist, Skip.swift); };
          X2 = { isa = PBXFileSystemSynchronizedBuildFileExceptionSet; target = W; membershipExceptions = (Shared.swift); };
          K = { isa = PBXGroup; path = Old; children = (F); sourceTree = "<group>"; };
          F = { isa = PBXFileReference; path = Classic.swift; sourceTree = "<group>"; };
          BF = { isa = PBXBuildFile; fileRef = F; };
          SP = { isa = PBXSourcesBuildPhase; files = (BF); };
          T = { isa = PBXNativeTarget; name = Demo; productType = "com.apple.product-type.application";
                buildConfigurationList = TL; buildPhases = (SP, \(phases)); fileSystemSynchronizedGroups = (S); \(target) };
          W = { isa = PBXNativeTarget; name = Widget; productType = "com.apple.product-type.app-extension"; buildConfigurationList = PL; };
          PL = { isa = XCConfigurationList; buildConfigurations = (PD, PR); };
          PD = { isa = XCBuildConfiguration; name = Debug; buildSettings = { SWIFT_VERSION = 4.0; }; };
          PR = { isa = XCBuildConfiguration; name = Release; buildSettings = { SDKROOT = iphoneos; SWIFT_VERSION = 5.0; IPHONEOS_DEPLOYMENT_TARGET = 17.0; }; };
          TL = { isa = XCConfigurationList; buildConfigurations = (TR); };
          TR = { isa = XCBuildConfiguration; name = Release; buildSettings = {
                PRODUCT_BUNDLE_IDENTIFIER = "com.me.$(PRODUCT_NAME)"; INFOPLIST_FILE = Demo/Info.plist; SWIFT_VERSION = 6.0; }; };
          \(extra)
        }; }
        """)
        try write("Demo/Demo/DemoApp.swift", "import SwiftUI")
        try write("Demo/Demo/Skip.swift")
        try write("Demo/Demo/Shared.swift")
        try write("Demo/Demo/Info.plist")
        try write("Demo/Demo/Views/Home.swift")
        try write("Demo/Demo/logo.png")
        try write("Demo/Old/Classic.swift")
    }

    func plan() throws -> BuildPlan {
        let file = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first)
        return try XCTUnwrap(ProjectImporter.plans(for: file, importedFolder: folder).first)
    }

    func testSimpleProjectIsReady() throws {
        try writeProject()
        let p = try plan()
        XCTAssertEqual(p.swiftFiles, ["Demo/Demo/DemoApp.swift", "Demo/Demo/Shared.swift", "Demo/Demo/Views/Home.swift", "Demo/Old/Classic.swift"])
        XCTAssertEqual(p.resources, ["Demo/Demo/logo.png"])
        XCTAssertEqual(p.infoPlist, "Demo/Demo/Info.plist")
        XCTAssertEqual([p.bundleID, p.minimumOS, p.swiftVersion], ["com.me.Demo", "17.0", "6.0"])
        XCTAssertEqual(p.issues, [])
    }

    func testWrongCapitalizationStillFindsFiles() throws {
        try writeProject()
        try FileManager.default.moveItem(at: folder.appendingPathComponent("Demo/Demo"), to: folder.appendingPathComponent("Demo/dEMO"))
        let p = try plan()
        XCTAssertEqual(p.issues, [])
        XCTAssertEqual(p.infoPlist, "Demo/dEMO/Info.plist")
        XCTAssertEqual(p.swiftFiles.count, 4)
    }

    func testSharedFileJoinsOtherTarget() throws {
        try writeProject()
        let project = try XcodeProject(projectFile: folder.appendingPathComponent("Demo/Demo.xcodeproj"))
        let widget = try XCTUnwrap(project.targets.first { $0.name == "Widget" })
        XCTAssertEqual(project.files(of: widget).map(\.lastPathComponent), ["Shared.swift"])
    }

    func testFrameworksOfTheProject() throws {
        func framework(_ id: String, _ rest: String) -> String {
            "\(id) = { isa = PBXNativeTarget; name = \(id); productType = \"com.apple.product-type.framework\"; buildConfigurationList = PL; productReference = R\(id); \(rest) };"
        }
        try writeProject(extra: framework("Core", "buildPhases = (HP); fileSystemSynchronizedGroups = (CF);")
            + framework("Look", "dependencies = (DC);") + framework("Unused", "") + """
              DC = { isa = PBXTargetDependency; target = Core; }; DL = { isa = PBXTargetDependency; target = Look; };
              CF = { isa = PBXFileSystemSynchronizedRootGroup; path = Core; sourceTree = SOURCE_ROOT; };
              HP = { isa = PBXHeadersBuildPhase; files = (H1, H2); };
              H1 = { isa = PBXBuildFile; fileRef = HF; settings = { ATTRIBUTES = (Public, ); }; }; H2 = { isa = PBXBuildFile; fileRef = HF2; };
              HF = { isa = PBXFileReference; path = Core/Core.h; sourceTree = SOURCE_ROOT; };
              HF2 = { isa = PBXFileReference; path = Core/Private.h; sourceTree = SOURCE_ROOT; };
              """, project: "targets = (T, W, Unused, Look, Core);", target: "dependencies = (DL);")
        for name in ["Core.h", "Private.h", "a.swift", "logo.png", "extra.txt"] { try write("Demo/Core/" + name) }
        let p = try plan()
        XCTAssertEqual(p.frameworks.map(\.target), ["Core", "Look"]) // Core first, because Look needs it.
        XCTAssertEqual(p.frameworks[0].publicHeaders, ["Demo/Core/Core.h"])
        XCTAssertEqual(p.frameworks[0].swiftFiles, ["Demo/Core/a.swift"])
        XCTAssertEqual(p.resources, ["Demo/Demo/logo.png", "Demo/Core/extra.txt"])
        XCTAssertEqual(p.issues.map(\.title), ["Files with the same name"])
    }

    /// Frameworks can be in another project, next to this one in a workspace or inside of it.
    func testFrameworksOfOtherProjects() throws {
        func project(_ path: String, _ name: String, type: String = "framework", _ rest: String, _ linked: String, root: String = "iphoneos", packages: String = "") throws {
            try write(path, """
            { rootObject = P; objects = {
              P = { isa = PBXProject; buildConfigurationList = L; mainGroup = G; targets = (T); packageReferences = (\(packages)); };
              G = { isa = PBXGroup; children = (S); sourceTree = "<group>"; };
              S = { isa = PBXFileSystemSynchronizedRootGroup; path = Code; sourceTree = "<group>"; };
              T = { isa = PBXNativeTarget; name = \(name); productType = "com.apple.product-type.\(type)"; buildConfigurationList = L; productReference = R;
                    buildPhases = (FP); fileSystemSynchronizedGroups = (S); \(rest) };
              R = { isa = PBXFileReference; path = "\(type == "framework" ? name + ".framework" : "lib\(name).a")"; sourceTree = BUILT_PRODUCTS_DIR; };
              FP = { isa = PBXFrameworksBuildPhase; files = (\(linked.isEmpty ? "" : "FB")); }; FB = { isa = PBXBuildFile; fileRef = FR; };
              FR = { isa = PBXFileReference; path = "\(linked)"; sourceTree = BUILT_PRODUCTS_DIR; };
              PK = { isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/a/Words"; };
              PP = { isa = XCSwiftPackageProductDependency; package = PK; productName = Words; };
              L = { isa = XCConfigurationList; buildConfigurations = (C); };
              C = { isa = XCBuildConfiguration; name = Release; buildSettings = { SDKROOT = \(root); PRODUCT_BUNDLE_IDENTIFIER = "com.me.\(name)"; }; };
            }; }
            """)
        }
        try writeProject(extra: """
          FP = { isa = PBXFrameworksBuildPhase; files = (B1, B2); }; B1 = { isa = PBXBuildFile; fileRef = R1; }; B2 = { isa = PBXBuildFile; fileRef = R2; };
          R1 = { isa = PBXFileReference; path = Kit.framework; sourceTree = BUILT_PRODUCTS_DIR; }; R2 = { isa = PBXFileReference; path = Gone.framework; sourceTree = BUILT_PRODUCTS_DIR; };
          SUB = { isa = PBXFileReference; path = ../Sub/Sub.xcodeproj; sourceTree = SOURCE_ROOT; };
          DP = { isa = PBXTargetDependency; name = Sub; targetProxy = PX; }; PX = { isa = PBXContainerItemProxy; containerPortal = SUB; proxyType = 1; remoteInfo = Sub; };
          """, target: "dependencies = (DP);", phases: "FP")
        try project("Mac/Kit.xcodeproj/project.pbxproj", "Kit", "", "", root: "macosx")
        try project("Kit/Kit.xcodeproj/project.pbxproj", "Kit", "packageProductDependencies = (PP);", "libDeep.a", packages: "PK")
        try project("Deep/Deep.xcodeproj/project.pbxproj", "Deep", type: "library.static", "", "Kit.framework")
        try project("Sub/Sub.xcodeproj/project.pbxproj", "Sub", "", "")
        try project("Other/Other.xcodeproj/project.pbxproj", "Gone", "", "") // Not in the workspace.
        for name in ["Kit", "Deep", "Sub", "Mac"] { try write("\(name)/Code/\(name).swift") }
        for name in ["Localizable.strings", "InfoPlist.strings"] { for place in ["Demo/Demo", "Kit/Code"] { try write("\(place)/en.lproj/\(name)", "a = b;") } }
        try write("All.xcworkspace/contents.xcworkspacedata", """
        <Workspace version="1.0"><FileRef location="group:Mac/Kit.xcodeproj"/><Group location="container:" name="Parts"><FileRef location="group:Kit/Kit.xcodeproj"/>
        <Group location="group:Deep" name="D"><FileRef location="group:Deep.xcodeproj"/></Group></Group><FileRef location="container:Demo/Demo.xcodeproj"/>
        <FileRef location="group:../../outside/Bad.xcodeproj"/></Workspace>
        """)
        func pins(_ commit: String) -> String { "{\"pins\":[{\"location\":\"https://github.com/a/Words\",\"state\":{\"revision\":\"\(commit)\"}}]}" }
        try write("Kit/Kit.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", pins("aa"))
        try ProjectImporter.choose(folder.appendingPathComponent("Demo/Demo.xcodeproj"), in: folder)
        XCTAssertEqual(PackageDownloader.pins(in: folder), ["words": "aa"])
        try write("All.xcworkspace/xcshareddata/swiftpm/Package.resolved", pins("bb"))
        XCTAssertEqual(PackageDownloader.pins(in: folder), ["words": "bb"]) // What the workspace says goes first.
        let p = try plan()
        XCTAssertEqual(p.frameworks.map(\.target), ["Deep", "Kit", "Sub"])
        XCTAssertEqual(p.frameworks.flatMap(\.swiftFiles), ["Deep/Code/Deep.swift", "Kit/Code/Kit.swift", "Sub/Code/Sub.swift"])
        XCTAssertEqual(p.frameworks.map(\.bundleID), ["com.me.Deep", "com.me.Kit", "com.me.Sub"])
        XCTAssertEqual(p.packageProducts, ["Words"])
        XCTAssertEqual(p.downloads.map(\.location), ["https://github.com/a/Words"])
        XCTAssertEqual(p.issues.first { $0.title == "Parts from another project" }?.detail, "These are made by an Xcode project that isn't here: Gone.framework.")
        XCTAssertEqual(p.resources.filter { $0.contains(".lproj") }, ["Demo/Demo/en.lproj/InfoPlist.strings", "Demo/Demo/en.lproj/Localizable.strings", "Kit/Code/en.lproj/Localizable.strings"])
        XCTAssertFalse(p.issues.contains { $0.title == "Files with the same name" })
    }

    /// Xcode can copy a folder as it is, instead of the files in it.
    func testFoldersThatStayWhole() throws {
        try writeProject()
        let file = folder.appendingPathComponent("Demo/Demo.xcodeproj/project.pbxproj"), text = try String(contentsOf: file, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "path = Demo; sourceTree = \"<group>\";", with: "path = Demo; explicitFolders = (Web/_locales, Gone); sourceTree = \"<group>\";").utf8).write(to: file)
        for language in ["en", "de"] { try write("Demo/Demo/Web/_locales/\(language)/messages.json", language) }
        try write("Demo/Demo/Web/page.html")
        XCTAssertEqual(try plan().resources, ["Demo/Demo/Web/_locales", "Demo/Demo/Web/page.html", "Demo/Demo/logo.png"])
        try write("Demo/Demo/Info.plist", #"<plist version="1.0"><dict/></plist>"#)
        let app = try package(program()).app
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("_locales/de/messages.json"), encoding: .utf8), "de")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("page.html").path))
        XCTAssertNoThrow(try IPAPackager.check(plan(), importedFolder: folder))
        try write("Demo/Demo/Other/Page.html")
        XCTAssertThrowsError(try IPAPackager.check(plan(), importedFolder: folder)) { XCTAssertTrue("\($0)".hasPrefix("Two files would both be named"), "\($0)") }
    }

    /// An Info.plist can have parts that are only for some of the project's apps.
    func testConditionsInThePropertyList() throws {
        try write("App/Info.plist", """
        <?xml version="1.0"?>
        <plist version="1.0"><dict>
        #include "names.h"
        #ifdef PRO
        <key>Kind</key><string>pro</string>
        #elif defined(FREE) && !defined PRO
        <key>Kind</key><string>free</string>
        #else
        <key>Kind</key><string>other</string>
        #endif
        #if 0
        #if 1
        <key>Never</key><true/>
        #else
        <key>Never2</key><true/>
        #endif
        #elif (LEVEL >= 2 && LEVEL != 5) || MISSING
          <key>Level</key><string>LEVEL of $(TARGET_NAME) https://a.b/LEVELS</string>
        #endif
        <key>Text</key><string>FULL</string>
        </dict></plist>
        """)
        try write("App/names.h", "/* one\n#define NO 1 */\n#ifndef LEVEL\n#define LEVEL 3 // three\n#endif\n#define FULL v \\\n LEVEL\n")
        func info(_ settings: [String: String]) throws -> [String: Any] {
            var plan = BuildPlan(project: "A", target: "A", bundleID: "a.b", minimumOS: "17.0", swiftVersion: "5")
            plan.infoPlist = "App/Info.plist"
            plan.settings = settings.merging(["SRCROOT": folder.path, "INFOPLIST_PREPROCESS": "YES", "TARGET_NAME": "A"]) { $1 }
            return try IPAPackager.infoPlist(for: plan, importedFolder: folder)
        }
        let free = try info(["INFOPLIST_PREPROCESSOR_DEFINITIONS": "FREE"])
        XCTAssertEqual(free["Kind"] as? String, "free")
        XCTAssertEqual(free["Level"] as? String, "3 of A https://a.b/LEVELS")
        XCTAssertEqual(free["Text"] as? String, "v  3")
        XCTAssertNil(free["Never"])
        XCTAssertNil(free["Never2"])
        let pro = try info(["INFOPLIST_PREPROCESSOR_DEFINITIONS": "FREE PRO=1", "INFOPLIST_OTHER_PREPROCESSOR_FLAGS": "-C -DLEVEL=5"])
        XCTAssertEqual(pro["Kind"] as? String, "pro")
        XCTAssertNil(pro["Level"])
        XCTAssertEqual(try info([:])["Kind"] as? String, "other")
        try write("App/Info.plist", "#if 1\n<plist version=\"1.0\"><dict/></plist>")
        XCTAssertThrowsError(try info([:])) { XCTAssertEqual("\($0)", "App/Info.plist can't be read. There's an #if without an #endif") }
        // Icons that the project lists itself are kept next to the ones of the asset catalog.
        let icons = IPAPackager.combined(["Other": ["a": 1], "Name": "mine"], ["Main": ["b": 2], "Name": "other"]) as? [String: Any]
        XCTAssertEqual(icons?.keys.sorted(), ["Main", "Name", "Other"])
        XCTAssertEqual(icons?["Name"] as? String, "mine")
    }

    func testTextsWithTheSameFileName() throws {
        var texts = MergedTexts()
        texts.add("en.lproj/Localizable.strings", Data("/* App */ \"a\" = \"app\";\n".utf8))
        texts.add("en.lproj/localizable.strings", try XCTUnwrap("\"a\" = \"kit\";\n// It's {here}\n\"b %d\" = \"Grüße \\\"x\\\"\";".data(using: .utf16)))
        texts.add("en.lproj/Localizable.strings", try PropertyListSerialization.data(fromPropertyList: ["c": "three"], format: .xml, options: 0))
        texts.add("en.lproj/Localizable.strings", Data())
        texts.add("alone.strings", Data("not read".utf8))
        let files = try texts.files()
        XCTAssertEqual(files.map(\.path), ["en.lproj/Localizable.strings", "alone.strings"])
        XCTAssertEqual(try PropertyListSerialization.propertyList(from: files[0].data, options: [], format: nil) as? [String: String], ["a": "app", "b %d": "Grüße \"x\"", "c": "three"])
        XCTAssertEqual(files[1].data, Data("not read".utf8))
        texts.add("alone.strings", Data("broken {".utf8))
        XCTAssertThrowsError(try texts.files())
    }

    func testProblemsAreReported() throws {
        try writeProject(
            extra: """
              R = { isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/a/Kit.git"; };
              SH = { isa = PBXShellScriptBuildPhase; name = Lint; };
              LP = { isa = XCSwiftPackageProductDependency; productName = LocalKit; };
              D = { isa = PBXTargetDependency; target = WA; };
              WA = { isa = PBXNativeTarget; name = Watch; productType = "com.apple.product-type.application.watchapp2"; buildConfigurationList = PL; };
              """,
            project: "packageReferences = (R); targets = (T, W, WA);", target: "dependencies = (D); packageProductDependencies = (LP);", phases: "SH")
        try write("Demo/Demo/Main.storyboard")
        try write("Demo/Demo/LaunchScreen.storyboard")
        try write("Demo/Demo/Assets.xcassets/Contents.json")
        try write("Demo/Demo/Store.swift", "let a = #Playground(b)")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Demo/Old/Classic.swift"))
        let p = try plan()
        XCTAssertEqual(p.worst, .blocked)
        XCTAssertEqual(p.issues.map(\.title), ["Missing files", "Storyboards", "Packages to download", "Swift macros",
                                               "Build scripts", "Launch screen", "Extensions left out"])
        XCTAssertEqual(p.packageProducts, ["LocalKit"])
        XCTAssertFalse(p.resources.contains("Demo/Demo/LaunchScreen.storyboard"))
        XCTAssertTrue(p.resources.contains("Demo/Demo/Assets.xcassets"))
        XCTAssertEqual(p.macros, ["#Playground"])
    }

    // MARK: Packaging

    /// The smallest header that counts as an iPhone program.
    func program(cpu: UInt32 = 0x0100_000C, platform: UInt32 = 2) -> Data {
        let words: [UInt32] = [0xFEED_FACF, cpu, 0, 2, 1, 24, 0, 0, 0x32, 24, platform, 0, 0, 0]
        return Data(words.flatMap { w in (0..<4).map { UInt8(truncatingIfNeeded: w >> (8 * UInt32($0))) } })
    }

    func package(_ data: Data) throws -> (app: URL, skipped: [String]) {
        let file = folder.appendingPathComponent("prog"), ipa = folder.appendingPathComponent("out.ipa")
        try data.write(to: file)
        let skipped = try IPAPackager.package(plan(), importedFolder: folder, executable: file, to: ipa)
        let out = folder.appendingPathComponent("out")
        try ZipArchive.extract(Data(contentsOf: ipa), to: out)
        return (out.appendingPathComponent("Payload/Demo.app"), skipped)
    }

    /// Some projects put files in a folder of the app with a step of its own.
    func testCopiesFilesIntoFolders() throws {
        try writeProject()
        try write("Demo/Demo/Info.plist", #"<plist version="1.0"><dict/></plist>"#)
        for name in ["Web/index.html", "Web/js/a.js", "voice.bin", "Out.txt"] { try write("Demo/Extra/" + name, name) }
        let file = folder.appendingPathComponent("Demo/Demo.xcodeproj/project.pbxproj"), text = try String(contentsOf: file, encoding: .utf8)
        func step(_ id: String, _ place: String, _ spec: Int, _ files: String) -> String {
            "\(id) = {isa = PBXCopyFilesBuildPhase; dstPath = \"\(place)\"; dstSubfolderSpec = \(spec); files = (\(files)); runOnlyForDeploymentPostprocessing = 0; };\n"
        }
        let added = [("COPY1", "Extra/Web"), ("COPY2", "Extra/voice.bin"), ("COPY3", "Extra/Out.txt")].map { "\($0) = {isa = PBXFileReference; path = \"\($1)\"; sourceTree = SOURCE_ROOT; };\nBUILT\($0) = {isa = PBXBuildFile; fileRef = \($0); };\n" }.joined()
            + step("COPYSTEP1", "", 7, "BUILTCOPY1") + step("COPYSTEP2", "Data/$(PRODUCT_NAME)", 1, "BUILTCOPY2") + step("COPYSTEP3", "../..", 7, "BUILTCOPY3") + step("COPYSTEP4", "/tmp", 0, "BUILTCOPY3")
        let list = try XCTUnwrap(text.range(of: #"buildPhases = \("#, options: .regularExpression)), objects = try XCTUnwrap(text.range(of: "objects = {"))
        var changed = text
        changed.insert(contentsOf: " COPYSTEP1, COPYSTEP2, COPYSTEP3, COPYSTEP4, ", at: list.upperBound)
        changed.insert(contentsOf: "\n" + added, at: try XCTUnwrap(changed.range(of: String(text[objects]))).upperBound)
        try Data(changed.utf8).write(to: file)
        let copied = try plan().copiedFiles
        XCTAssertEqual(copied[""], ["Demo/Extra/Web"])
        XCTAssertEqual(copied.values.flatMap { $0 }.sorted(), ["Demo/Extra/Web", "Demo/Extra/voice.bin"])
        let app = try package(program()).app
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("Web/js/a.js"), encoding: .utf8), "Web/js/a.js")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Data/Demo/voice.bin").path), "\(copied)")
    }

    func testPackagesResourcesOfPackages() throws {
        try writeProject()
        try write("Demo/Demo/Info.plist", #"<plist version="1.0"><dict/></plist>"#)
        try write("Kit/Web/css/style.css", "a")
        try write("Kit/Res/en.lproj/words.strings", "b")
        try write("Ready.framework/Ready", "c")
        var module = PackageModule(name: "Kit", package: "Kit")
        module.bundle = "Kit_Kit.bundle"
        module.resources = ["Kit/Web", "Kit/Res/en.lproj/words.strings"]
        var plan = try plan()
        plan.packageModules = [module]
        let file = folder.appendingPathComponent("prog"), ipa = folder.appendingPathComponent("out.ipa"), out = folder.appendingPathComponent("out")
        try program().write(to: file)
        try IPAPackager.package(plan, importedFolder: folder, executable: file, frameworks: [folder.appendingPathComponent("Ready.framework")], to: ipa)
        try ZipArchive.extract(Data(contentsOf: ipa), to: out)
        for path in ["Kit_Kit.bundle/Web/css/style.css", "Kit_Kit.bundle/en.lproj/words.strings", "Kit_Kit.bundle/Info.plist", "Frameworks/Ready.framework/Ready"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("Payload/Demo.app/\(path)").path), path)
        }
    }

    func testGivesItsCompilerToANewVersion() throws {
        try writeProject()
        try write("Demo/Demo/Info.plist", #"<plist version="1.0"><dict/></plist>"#)
        for path in ["Frameworks/BuildEngine.framework/BuildEngine", "Frameworks/BuildEngine.framework/_CodeSignature/CodeResources",
                     "Frameworks/libPocketCompiler.dylib", "Frameworks/libSwiftUIMacros.dylib", "Frameworks/Tweak.dylib",
                     "SwiftResources/a/b.h", "MiniSDK/c", "Licenses.txt", "embedded.mobileprovision", "PocketBuild"] { try write("Old.app/" + path, "old") }
        try write("Demo/Compiler/Frameworks/libSwiftUIMacros.dylib", "new")
        try write("Demo/Compiler/SwiftResources/a/new.h", "new")
        var plan = try plan()
        let old = folder.appendingPathComponent("Old.app"), file = folder.appendingPathComponent("prog"), ipa = folder.appendingPathComponent("out.ipa")
        try program().write(to: file)
        func files() throws -> [String: String] {
            try IPAPackager.package(plan, importedFolder: folder, executable: file, compiler: OwnCompiler(app: old), to: ipa)
            let out = folder.appendingPathComponent("out")
            try? FileManager.default.removeItem(at: out)
            try ZipArchive.extract(Data(contentsOf: ipa), to: out)
            let app = out.appendingPathComponent("Payload/Demo.app")
            return try Dictionary(uniqueKeysWithValues: FileManager.default.subpathsOfDirectory(atPath: app.path).compactMap { path in
                (try? String(contentsOf: app.appendingPathComponent(path), encoding: .utf8)).map { (path, $0) }
            }).filter { ["old", "new"].contains($0.value) }
        }
        XCTAssertEqual(try files(), [:]) // Other apps don't get it.
        plan.packageModules = ["ProjectImporter", "ProjectBuilder"].map { PackageModule(name: $0, package: "PocketBuild") }
        XCTAssertEqual(try files(), ["Frameworks/BuildEngine.framework/BuildEngine": "old", "Frameworks/libPocketCompiler.dylib": "old",
                                     "Frameworks/libSwiftUIMacros.dylib": "new", "SwiftResources/a/b.h": "old", "SwiftResources/a/new.h": "new",
                                     "MiniSDK/c": "old", "Licenses.txt": "old"])
        // A new version that can't build anything is worse than none.
        try FileManager.default.removeItem(at: old.appendingPathComponent("Frameworks/libPocketCompiler.dylib"))
        XCTAssertThrowsError(try files())
        XCTAssertFalse(FileManager.default.fileExists(atPath: ipa.path + ".part"))
    }

    func testPackagesAnIPA() throws {
        try writeProject()
        try write("Demo/Demo/Info.plist", """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
        <key>UILaunchStoryboardName</key><string>LaunchScreen</string>
        <key>Mine</key><array><string>$(PRODUCT_NAME)!</string></array>
        </dict></plist>
        """)
        try write("Demo/Demo/fr.lproj/Localizable.strings", "bonjour")
        try write("Demo/Demo/Data.bundle/inner/a.txt", "a")
        try write("Demo/Demo/Shader.metal")
        try write("Demo/Demo/Words.xcstrings", #"{"sourceLanguage":"en","strings":{},"version":"1.0"}"#)
        try write("Demo/Demo/Assets.xcassets/Pic.imageset/Contents.json", #"{"images":[{"filename":"p.jpg","idiom":"universal","scale":"2x"}]}"#)
        try write("Demo/Demo/Assets.xcassets/Pic.imageset/p.jpg", "jpeg")
        let (app, skipped) = try package(program())
        XCTAssertEqual(skipped, ["Demo/Demo/Shader.metal"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Pic@2x.png").path))
        for path in ["Demo", "PkgInfo", "logo.png", "fr.lproj/Localizable.strings", "Data.bundle/inner/a.txt", "en.lproj/Words.strings"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent(path).path), path)
        }
        let data = try Data(contentsOf: app.appendingPathComponent("Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "com.me.Demo")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "Demo")
        XCTAssertEqual(info["MinimumOSVersion"] as? String, "17.0")
        XCTAssertEqual(info["Mine"] as? [String], ["Demo!"])
        XCTAssertNil(info["UILaunchStoryboardName"])
        XCTAssertNotNil(info["UILaunchScreen"])
    }

    func testWrongProgramsAndClashesAreRefused() throws {
        try writeProject()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Demo/Demo/Info.plist"))
        try write("Demo/Demo/Info.plist", "<plist version=\"1.0\"><dict/></plist>")
        XCTAssertThrowsError(try package(Data("#!/bin/sh".utf8)))
        XCTAssertThrowsError(try package(program(cpu: 0x0100_0007)))
        XCTAssertThrowsError(try package(program(platform: 7)))
        _ = try package(program())
        try write("Demo/Demo/Other/LOGO.png")
        XCTAssertThrowsError(try package(program()))
    }

    // MARK: Assets

    func testPNGRoundTripAndResize() throws {
        // Left half red, right half transparent.
        var image = PNGImage(width: 4, height: 2, pixels: [])
        for _ in 0..<2 { for x in 0..<4 { image.pixels += x < 2 ? [255, 0, 0, 255] : [0, 255, 0, 0] } }
        XCTAssertEqual(try PNGImage(image.data), image)
        XCTAssertEqual(image.resized(to: 2, 1).pixels, [255, 0, 0, 255, 0, 0, 0, 0])
        XCTAssertEqual(image.resized(to: 1, 1).pixels, [255, 0, 0, 128]) // Transparent green must not leak in.
        for i in 0..<image.data.count {
            var damaged = image.data
            damaged[i] ^= 0xFF
            _ = try? PNGImage(damaged)
            _ = try? PNGImage(image.data.prefix(i))
        }
    }

    func testAssetCatalog() throws {
        try write("A.xcassets/NS/Contents.json", #"{"properties":{"provides-namespace":true}}"#)
        try write("A.xcassets/NS/Logo.imageset/Contents.json", """
        {"images":[{"filename":"a.png","idiom":"universal","scale":"1x"},{"filename":"b.png","idiom":"universal","scale":"3x"},
        {"filename":"d.png","idiom":"universal","scale":"3x","appearances":[{"appearance":"luminosity","value":"dark"}]},{"idiom":"universal","scale":"2x"}]}
        """)
        for name in ["a", "b", "d"] { try write("A.xcassets/NS/Logo.imageset/\(name).png", name) }
        try write("A.xcassets/Vec.imageset/Contents.json", #"{"images":[{"filename":"v.svg","idiom":"universal"}]}"#)
        try write("A.xcassets/Vec.imageset/v.svg")
        try write("A.xcassets/Brand Color.colorset/Contents.json", """
        {"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0xFF","green":"0.500","blue":"51","alpha":"1.000"}}},
        {"idiom":"universal","appearances":[{"appearance":"luminosity","value":"dark"}],"color":{"color-space":"gray-gamma-22","components":{"white":"0.25","alpha":"0.5"}}}]}
        """)
        try write("A.xcassets/AccentColor.colorset/Contents.json", #"{"colors":[{"idiom":"universal"}]}"#)
        let icon = PNGImage(width: 8, height: 8, pixels: [UInt8](repeating: 255, count: 256))
        try write("A.xcassets/AppIcon.appiconset/Contents.json", #"{"images":[{"filename":"i.png","idiom":"universal","platform":"ios","size":"1024x1024"}]}"#)
        try icon.data.write(to: folder.appendingPathComponent("A.xcassets/AppIcon.appiconset/i.png"))

        let c = try AssetCatalog(catalogs: [folder.appendingPathComponent("A.xcassets")], icon: "AppIcon")
        XCTAssertEqual(c.files.filter { $0.path.hasPrefix("NS/") }.map { "\($0.path)=\(String(decoding: $0.data, as: UTF8.self))" },
                       ["NS/Logo.png=a", "NS/Logo@3x.png=b", "NS/Logo-PocketBuildDark@3x.png=d"])
        XCTAssertEqual(c.special, [.init(name: "NS/Logo", isTemplate: false, hasDark: true)])
        XCTAssertEqual(c.drawings.map(\.name), ["Vec"])
        XCTAssertEqual(c.colors.map(\.name), ["Brand Color"])
        XCTAssertEqual(c.colors[0].light, [1, 0.5, 0.2, 1])
        XCTAssertEqual(c.colors[0].dark, [0.25, 0.25, 0.25, 0.5])
        XCTAssertEqual(c.problems, [])
        let big = try XCTUnwrap(c.files.first { $0.path == "AppIcon60x60@3x.png" })
        XCTAssertEqual(try PNGImage(big.data).width, 180)
        XCTAssertNotNil(c.infoPlist["CFBundleIcons"])
    }

    private struct TestPicture: Picture {
        let width = 10.0, height = 20.0, text: String
        func png(scale: Double) -> Data? { Data("\(text) \(scale)".utf8) }
    }

    func testMachineModels() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/ModelApp").standardizedFileURL
        let prices = try MachineModel(example.appendingPathComponent("ModelApp/Prices.mlmodel"))
        XCTAssertEqual(prices.inputs, [.init(name: "features", kind: .array(element: "Double"), isOptional: false)])
        XCTAssertEqual(prices.outputs.map(\.name), ["price"])
        let colors = try MachineModel(example.appendingPathComponent("ModelApp/MainColor.mlpackage"))
        XCTAssertEqual(colors.inputs, [.init(name: "image", kind: .image(width: 32, height: 32, pixels: "kCVPixelFormatType_32ARGB"), isOptional: false)])
        XCTAssertEqual(colors.outputs.map(\.kind), [.string, .dictionary(key: "String")])
        let copy = folder.appendingPathComponent("Copy.mlpackage"), weights = copy.appendingPathComponent("Data/com.apple.CoreML/weights")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: example.appendingPathComponent("ModelApp/MainColor.mlpackage"), to: copy)
        try FileManager.default.removeItem(at: weights)
        MachineModel.restoreEmptyFolders(in: copy)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: weights.path), [])
        XCTAssertEqual(MachineModel.identifier("2 fast-model"), "_2_fast_model")
        XCTAssertThrowsError(try MachineModel(example.appendingPathComponent("make-models.py")))

        let plan = try XCTUnwrap(ProjectImporter.plans(for: example.appendingPathComponent("ModelApp.xcodeproj"), importedFolder: example).first)
        XCTAssertEqual(plan.issues.filter { $0.level != .note }, [])
        XCTAssertEqual(plan.resources.sorted(), ["ModelApp/MainColor.mlpackage", "ModelApp/Prices.mlmodel"])
        let sources = try BuildPlan.machineModelSources(plan.resources, importedFolder: example)
        XCTAssertEqual(sources.map(\.name).sorted(), ["MainColorModel.swift", "PricesModel.swift"])
        XCTAssertTrue(sources.contains { $0.text.contains("convenience init(imageWith image: CGImage) throws") })
        // A package may have a class of its own, or not use one at all.
        for (code, count) in [("let a = Prices()", 1), ("class Prices {}", 0), ("", 0)] {
            XCTAssertEqual(try BuildPlan.machineModelSources(["ModelApp/Prices.mlmodel"], importedFolder: example, code: [code]).count, count)
        }

        IPAPackager.models = ModelCompiler { file in
            let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mlmodelc")
            try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
            try Data(file.lastPathComponent.utf8).write(to: result.appendingPathComponent("model.mil"))
            return result
        }
        defer { IPAPackager.models = .system }
        let program = folder.appendingPathComponent("program"), ipa = folder.appendingPathComponent("App.ipa"), out = folder.appendingPathComponent("out")
        try self.program().write(to: program)
        XCTAssertEqual(try IPAPackager.package(plan, importedFolder: example, executable: program, to: ipa), [])
        try ZipArchive.extract(Data(contentsOf: ipa), to: out)
        let app = out.appendingPathComponent("Payload/ModelApp.app")
        for name in ["Prices.mlmodel", "MainColor.mlpackage"] {
            let model = app.appendingPathComponent(name.split(separator: ".")[0] + ".mlmodelc/model.mil")
            XCTAssertEqual(try String(contentsOf: model, encoding: .utf8), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: app.appendingPathComponent(name).path))
        }
        if let place = ProcessInfo.processInfo.environment["MODEL_SOURCE"] {
            let folder = URL(fileURLWithPath: place), files = try FileManager.default.contentsOfDirectory(atPath: place + "/in")
            for source in try BuildPlan.machineModelSources(files, importedFolder: folder.appendingPathComponent("in")) {
                try Data(source.text.utf8).write(to: folder.appendingPathComponent("out/" + source.name))
            }
        }
    }

    func testDrawings() throws {
        try write("A.xcassets/Doc.imageset/Contents.json", """
        {"images":[{"filename":"a.pdf","idiom":"universal"},{"filename":"b.pdf","idiom":"universal","appearances":[{"appearance":"luminosity","value":"dark"}]}],
        "properties":{"template-rendering-intent":"template"}}
        """)
        for name in ["a", "b"] { try write("A.xcassets/Doc.imageset/\(name).pdf", name) }
        try write("A.xcassets/Bad.imageset/Contents.json", #"{"images":[{"filename":"bad.svg","idiom":"universal"}]}"#)
        try write("A.xcassets/Bad.imageset/bad.svg", "bad")
        try write("A.xcassets/Star.symbolset/Contents.json", #"{"symbols":[{"filename":"s.svg","idiom":"universal"}]}"#)
        try write("A.xcassets/Star.symbolset/s.svg", """
        <svg viewBox="0 0 3300 2200"><style>.a{fill:#000}</style><g id="Guides"><line id="Baseline-M" x1="263" y1="1126"/><line id="Capline-M" y1="1026"/>
        <line id="left-margin-Regular-M" x1="1400"/><path id="right-margin-Regular-M" d="M1500,56 l0,110"/></g>
        <g id="Symbols"><g id="Bold-M"><path d="M9"/></g><g id="Regular-M" transform="matrix(1 0 0 1 1400 1126)"><path class="a SFSymbolsPreviewWireframe" d="M1&amp;"/></g></g></svg>
        """)
        var assets = try AssetCatalog(catalogs: [folder.appendingPathComponent("A.xcassets")], icon: nil)
        XCTAssertEqual(assets.problems, [])
        XCTAssertEqual(assets.files.count, 0)
        let failed = assets.draw(with: Pictures(open: { data, type in data == Data("bad".utf8) ? nil : TestPicture(text: type + ":" + String(decoding: data, as: UTF8.self)) }, icon: { _, _ in nil }))
        XCTAssertEqual(failed, ["Bad (SVG)"])
        let files = Dictionary(uniqueKeysWithValues: assets.files.map { ($0.path, String(decoding: $0.data, as: UTF8.self)) })
        XCTAssertEqual(files.keys.sorted(), ["Doc-PocketBuildDark@2x.png", "Doc-PocketBuildDark@3x.png", "Doc@2x.png", "Doc@3x.png", "Star@2x.png", "Star@3x.png"])
        XCTAssertEqual(files["Doc@3x.png"], "pdf:a 3.0")
        XCTAssertEqual(files["Doc-PocketBuildDark@2x.png"], "pdf:b 2.0")
        let star = try XCTUnwrap(files["Star@2x.png"])
        XCTAssertTrue(star.contains(#"viewBox="1388.0 976.0 124.0 200.0""#) && star.contains(#"d="M1&amp;""#) && star.contains(".a{fill:#000}"), star)
        XCTAssertFalse(star.contains("M9") || star.contains("Wireframe") || star.contains("<line"), star)
        assets.system = "17.0"
        let swift = assets.swiftSource(), c = assets.colorLookupSource()
        XCTAssertEqual(swift.components(separatedBy: "extension SwiftUI.Image {").count, 3, swift)
        XCTAssertTrue(swift.contains(#"[Swift.String](["Bad", "Doc", "Star"])"#), swift)
        XCTAssertTrue(c.contains(#"{ "Doc", 1, 1 },"#) && c.contains(#"{ "Star", 1, 0 },"#), c)
        XCTAssertTrue(assets.needsLookup)
        if let path = ProcessInfo.processInfo.environment["DRAWING_SOURCE"] {
            try Data(swift.utf8).write(to: URL(fileURLWithPath: path + ".swift"))
            try Data(c.utf8).write(to: URL(fileURLWithPath: path + ".c"))
        }
    }

    func testIconComposer() throws {
        try write("Icon.icon/icon.json", """
        {"fill-specializations":[{"value":{"linear-gradient":["gray:1.0,1.0","srgb:0,0,1,1"],"orientation":{"start":{"x":0,"y":0},"stop":{"x":1,"y":1}}}},{"appearance":"dark","value":"system-dark"}],
        "groups":[{"layers":[{"image-name":"top.svg","fill":{"solid":"display-p3:0.1,0.2,0.3,1"},"position":{"scale":0.5,"translation-in-points":[10,20]}},{"image-name":"gone.svg","hidden":true}],
        "position":{"scale":2,"translation-in-points":[1,2]},"opacity":0.5},
        {"layers":[{"image-name-specializations":[{"value":"round.png"},{"idiom":"square","value":"back.png"}],"blend-mode":"screen","fill":"automatic"}]}]}
        """)
        for name in ["top.svg", "back.png"] { try write("Icon.icon/Assets/" + name, name) }
        let icon = try IconDrawing(folder.appendingPathComponent("Icon.icon"))
        XCTAssertEqual(icon.background.colors, [.init(values: [1, 1, 1, 1]), .init(values: [0, 0, 1, 1])])
        XCTAssertEqual(icon.background.stop.x, 1)
        XCTAssertEqual(icon.layers.map(\.name), ["back.png", "top.svg"])
        XCTAssertEqual(icon.layers.map(\.blend), ["screen", "normal"])
        XCTAssertNil(icon.layers[0].fill)
        XCTAssertEqual([icon.layers[1].x, icon.layers[1].y, icon.layers[1].scale, icon.layers[1].opacity], [21, 42, 1, 0.5])
        XCTAssertEqual(icon.layers[1].fill?.colors, [.init(values: [0.1, 0.2, 0.3, 1], isWide: true)])
        try write("Icon.icon/icon.json", #"{"groups":[{"layers":[{"image-name":"missing.svg"}]}]}"#)
        XCTAssertThrowsError(try IconDrawing(folder.appendingPathComponent("Icon.icon")))
        // The app's own icon, and one that it can switch to.
        var assets = try AssetCatalog(catalogs: [], icon: nil)
        let square = PNGImage(width: 8, height: 8, pixels: [UInt8](repeating: 255, count: 256))
        assets.addIcon(square, name: nil)
        assets.addIcon(square, name: "Night")
        assets.addIcon(square, name: nil)
        XCTAssertEqual(assets.files.count, 8)
        let icons = try XCTUnwrap(assets.infoPlist["CFBundleIcons"] as? [String: Any])
        XCTAssertEqual((icons["CFBundlePrimaryIcon"] as? [String: [String]])?["CFBundleIconFiles"], ["AppIcon60x60"])
        XCTAssertEqual((icons["CFBundleAlternateIcons"] as? [String: [String: [String]]])?["Night"]?["CFBundleIconFiles"], ["Night60x60"])
    }

    func testStoryboardsAreConverted() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/StoryboardApp")
        let project = try XCTUnwrap(ProjectImporter.findProjects(in: example).first)
        let plan = try ProjectImporter.plans(for: project, importedFolder: example)[0]
        XCTAssertEqual(plan.issues.map(\.title), [])

        let program = folder.appendingPathComponent("program"), ipa = folder.appendingPathComponent("App.ipa")
        try self.program().write(to: program)
        XCTAssertEqual(try IPAPackager.package(plan, importedFolder: example, executable: program, to: ipa), [])
        let out = folder.appendingPathComponent("out"), app = out.appendingPathComponent("Payload/StoryboardApp.app")
        try ZipArchive.extract(Data(contentsOf: ipa), to: out)
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any]
        XCTAssertEqual(info?["UILaunchStoryboardName"] as? String, "LaunchScreen")
        XCTAssertNil(info?["UILaunchScreen"])

        let main = app.appendingPathComponent("Base.lproj/Main.storyboardc")
        let index = try PropertyListSerialization.propertyList(from: Data(contentsOf: main.appendingPathComponent("Info.plist")), format: nil) as? [String: Any]
        XCTAssertEqual(index?["UIStoryboardDesignatedEntryPointIdentifier"] as? String, "UITabBarController-tab-Ma-in0")
        let names = try XCTUnwrap(index?["UIViewControllerIdentifiersToNibNames"] as? [String: String])
        XCTAssertEqual(names["Detail"], "Detail")
        for name in names.values { XCTAssertTrue(FileManager.default.fileExists(atPath: main.appendingPathComponent(name + ".nib").path), name) }

        let nib = try Data(contentsOf: main.appendingPathComponent("che-ck-svc-view-che-vi-ew0.nib"))
        XCTAssertEqual(nib.prefix(10), Data("NIBArchive".utf8))
        for text in ["_TtC13StoryboardApp9RoundView", "sum-la-bel.text", "Brand", "boxHeight", "UIViewSafeAreaLayoutGuide"] {
            XCTAssertNotNil(nib.range(of: Data(text.utf8)), text)
        }
        for name in ["Panel.nib", "PlainCell.nib", "es.lproj/Main.strings", "Base.lproj/LaunchScreen.storyboardc/Info.plist"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent(name).path), name)
        }
    }

    func testChoosesPackageFileForNewerSwift() {
        func choose(_ names: [String], _ versions: [String: [Int]] = [:]) -> String? { PackageManifest.special(for: names, toolsVersion: { versions[$0] ?? [] }) }
        let old = "Package@swift-5.7.swift", new = "Package@swift-6.0.swift", next = "Package@swift-6.5.swift"
        XCTAssertNil(choose(["Package.swift", next]))
        XCTAssertEqual(choose(["Package.swift", old], ["Package.swift": [5, 5], old: [5, 7]]), old)
        XCTAssertEqual(choose(["Package.swift", old, new, next], ["Package.swift": [5, 5], old: [5, 7], new: [6, 0]]), new)
        // Often the ordinary file is the newest, and the others are for people with an older Swift.
        XCTAssertNil(choose(["Package.swift", old], ["Package.swift": [6, 0], old: [5, 7]]))
        XCTAssertEqual(choose(["Package.swift", "Package@swift-6.4.swift"], ["Package.swift": [6, 4]]), "Package@swift-6.4.swift")
        XCTAssertEqual(PackageManifest.toolsVersion("// swift-tools-version: 5.10\nimport X"), [5, 10])
    }

    func testMatchesExcludedFiles() {
        let file = URL(fileURLWithPath: "/a/Phone/PhoneView.swift")
        for pattern in ["Phone*.swift", "PhoneView.swift", "Phone/*", "/a/Phone/*"] { XCTAssertTrue(XcodeProject.matches(file, pattern), pattern) }
        for pattern in ["TV*", "View.swift", "TV/*"] { XCTAssertFalse(XcodeProject.matches(file, pattern), pattern) }
    }

    func testLeavesOutWhatIsForOtherDevices() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = folder.appendingPathComponent("A.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for name in ["Both", "Phone", "TV"] { try Data().write(to: folder.appendingPathComponent(name + ".swift")) }
        try Data("""
        { objects = {
            P = { isa = PBXProject; mainGroup = G; targets = (T); };
            G = { isa = PBXGroup; children = (F1, F2, F3); sourceTree = "<group>"; };
            F1 = { isa = PBXFileReference; path = Both.swift; sourceTree = "<group>"; };
            F2 = { isa = PBXFileReference; path = Phone.swift; sourceTree = "<group>"; };
            F3 = { isa = PBXFileReference; path = TV.swift; sourceTree = "<group>"; };
            T = { isa = PBXNativeTarget; name = App; productType = "com.apple.product-type.application"; buildPhases = (S, L); packageProductDependencies = (K1, K2); };
            S = { isa = PBXSourcesBuildPhase; files = (B1, B2, B3); };
            B1 = { isa = PBXBuildFile; fileRef = F1; };
            B2 = { isa = PBXBuildFile; fileRef = F2; platformFilter = ios; };
            B3 = { isa = PBXBuildFile; fileRef = F3; platformFilters = (tvos, xros); };
            L = { isa = PBXFrameworksBuildPhase; files = (B4, B5); };
            B4 = { isa = PBXBuildFile; productRef = K1; platformFilter = ios; };
            B5 = { isa = PBXBuildFile; productRef = K2; };
            K1 = { isa = XCSwiftPackageProductDependency; productName = Web; };
            K2 = { isa = XCSwiftPackageProductDependency; productName = Kit; };
        }; rootObject = P; }
        """.utf8).write(to: project.appendingPathComponent("project.pbxproj"))
        func read(_ platform: Platform) throws -> ([String], [String]) {
            try Platform.$current.withValue(platform) {
                let project = try XcodeProject(projectFile: project), app = project.targets[0]
                return (project.files(of: app).map(\.lastPathComponent), project.packageProducts(of: app))
            }
        }
        let phone = try read(.iPhone), tv = try read(.appleTV)
        XCTAssertEqual(phone.0, ["Both.swift", "Phone.swift"])
        XCTAssertEqual(phone.1, ["Kit", "Web"])
        XCTAssertEqual(tv.0, ["Both.swift", "TV.swift"])
        XCTAssertEqual(tv.1, ["Kit"])
    }

    func testDescribesAppsForLists() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func plan(_ path: String) throws -> (BuildPlan, URL) {
            let folder = root.appendingPathComponent(path)
            return (try XCTUnwrap(ProjectImporter.plans(for: XCTUnwrap(ProjectImporter.findProjects(in: folder).first), importedFolder: folder).first), folder)
        }
        // PocketBuild itself, which has an ordinary icon.
        let own = try XCTUnwrap(ProjectImporter.plans(for: root.appendingPathComponent("App/PocketBuild.xcodeproj"), importedFolder: root).first)
        // An update of PocketBuild is only possible if it finds all its parts, each after the ones it uses.
        let parts = own.packageModules.map(\.name)
        XCTAssertEqual(Set(parts), ["Catcher", "ImporterBase", "ImporterFiles", "ImporterPictures", "ImporterScripts", "ProjectImporter", "ProjectBuilder"])
        XCTAssertEqual(parts.suffix(2), ["ProjectImporter", "ProjectBuilder"])
        for (first, second) in [("Catcher", "ImporterFiles"), ("ImporterBase", "ImporterFiles"), ("ImporterBase", "ImporterPictures"), ("ImporterBase", "ImporterScripts")] {
            XCTAssertLessThan(try XCTUnwrap(parts.firstIndex(of: first)), try XCTUnwrap(parts.firstIndex(of: second)))
        }
        let small = try PNGImage(XCTUnwrap(own.icon(importedFolder: root)))
        XCTAssertEqual([small.width, small.height], [180, 180])
        // The layers of an Apple TV icon are put together. The one in the back is opaque.
        let (tv, tvFolder) = try plan("Examples/TVIcon")
        let wide = try PNGImage(XCTUnwrap(tv.icon(importedFolder: tvFolder)))
        XCTAssertEqual([wide.width, wide.height], [400, 240])
        XCTAssertEqual(wide.pixels[3], 255)
        if let place = ProcessInfo.processInfo.environment["ICON_OUTPUT"] { try wide.data.write(to: URL(fileURLWithPath: place)) }
        let (plain, plainFolder) = try plan("Examples/StoryboardApp")
        XCTAssertNil(plain.icon(importedFolder: plainFolder))

        let program = folder.appendingPathComponent("program"), ipa = folder.appendingPathComponent("App.ipa")
        try self.program().write(to: program)
        try IPAPackager.package(own, importedFolder: root, executable: program, to: ipa)
        let found = try AppSummary.read(ipa: ipa)
        XCTAssertEqual([found.app.bundleID, found.app.minimumOS, found.app.platform.name], [own.bundleID, own.minimumOS, "iPhone"])
        XCTAssertFalse(found.app.name.isEmpty || found.app.version.isEmpty)
        XCTAssertEqual(try found.icon.map(PNGImage.init), small)
        XCTAssertThrowsError(try AppSummary.read(ipa: program))
    }

    func testMakesAppleTVIcons() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples/TVIcon/TVIcon/Assets.xcassets")
        let icon = "App Icon & Top Shelf Image"
        let place = ProcessInfo.processInfo.environment["CATALOG_OUTPUT"]
        var pictures = Pictures.system
        // The largest ones take long here, so they're only used for a file to look at.
        if place == nil { pictures.pixels = { $0[18] > 5 ? Bitmap(width: 8, height: 4, pixels: [UInt8](repeating: 255, count: 128)) : nil } }
        try Platform.$current.withValue(.appleTV) {
            var assets = try AssetCatalog(catalogs: [example], icon: icon)
            XCTAssertEqual(assets.layered.map(\.name), ["App Icon", "Card"])
            XCTAssertEqual(assets.layered.first?.layers.map(\.name), ["App Icon/Back/Content", "App Icon/Middle/Content", "App Icon/Front/Content"])
            XCTAssertEqual(assets.shelves.map(\.name), ["Top Shelf Image", "Top Shelf Image Wide"])
            XCTAssertEqual(assets.draw(with: pictures), [])
            XCTAssertEqual((assets.infoPlist["CFBundleIcons"] as? [String: String])?["CFBundlePrimaryIcon"], "App Icon")
            XCTAssertEqual(assets.infoPlist["TVTopShelfImage"] as? [String: String], ["TVTopShelfPrimaryImage": "Top Shelf Image", "TVTopShelfPrimaryImageWide": "Top Shelf Image Wide"])
            let catalog = try XCTUnwrap(assets.files.first { $0.path == "Assets.car" }?.data)
            XCTAssertTrue(catalog.starts(with: Data("BOMStore".utf8)))
            for text in ["RENDITIONS", "FACETKEYS", "App Icon/Front/Content", "public.layeredimage", "ZZZZRadiosityImage-2.0.0", "shelf@2x.png"] {
                XCTAssertNotNil(catalog.range(of: Data(text.utf8)), text)
            }
            if let place { try catalog.write(to: URL(fileURLWithPath: place)) }
        }
        // iPhones have no such icons.
        var assets = try AssetCatalog(catalogs: [example], icon: icon)
        _ = assets.draw(with: .system)
        XCTAssertFalse(assets.files.contains { $0.path == "Assets.car" })
        XCTAssertNil(assets.infoPlist["CFBundleIcons"])
    }

    /// iOS finds the color for buttons by itself, so it has to be in Apple's format.
    func testAccentColor() throws {
        let catalog = folder.appendingPathComponent("Assets.xcassets"), set = catalog.appendingPathComponent("AccentColor.colorset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        func write(_ colors: String) throws { try Data("{\"colors\": [\(colors)]}".utf8).write(to: set.appendingPathComponent("Contents.json")) }
        func color(_ space: String, _ r: String, _ g: String, _ b: String, more: String = "") -> String {
            #"{"idiom": "universal", \#(more) "color": {"color-space": "\#(space)", "components": {"red": "\#(r)", "green": "\#(g)", "blue": "\#(b)", "alpha": "1.000"}}}"#
        }
        func make() throws -> (car: Data?, info: [String: Any]) {
            var assets = try AssetCatalog(catalogs: [catalog], icon: nil)
            assets.ownColors = ["NSAccentColorName": "AccentColor", "NSWidgetBackgroundColorName": "Missing"]
            XCTAssertEqual(assets.draw(with: .system), [])
            return (assets.files.first { $0.path == "Assets.car" }?.data, assets.infoPlist)
        }
        // What Xcode 26.5 makes of the same color.
        func xcode(_ space: String, _ numbers: String) -> Data {
            let hex = "1c000000010000000000000030000000ec030000080000000000000000000000ee0300000400000001000000524c4f4301000000" + space + "00000004000000" + numbers
            return Data(stride(from: 0, to: hex.count, by: 2).map { i in
                let start = hex.index(hex.startIndex, offsetBy: i)
                return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
            })
        }
        let green = xcode("01", "00000040b6f3e13f000000c0c876ea3f000000406210e43f000000000000f03f")
        let dark = #""appearances": [{"appearance": "luminosity", "value": "dark"}],"#
        for platform in [Platform.iPhone, .appleTV] {
            try Platform.$current.withValue(platform) {
                try write(color("srgb", "0.561", "0.827", "0.627"))
                var made = try make()
                XCTAssertEqual(made.info["NSAccentColorName"] as? String, "AccentColor")
                XCTAssertNil(made.info["NSWidgetBackgroundColorName"])
                XCTAssertNotNil(made.car?.range(of: green))
                XCTAssertNil(made.car?.range(of: Data("UIAppearanceDark".utf8)))
                try write(color("srgb", "0.561", "0.827", "0.627") + "," + color("display-p3", "1.000", "0.000", "0.000", more: dark))
                made = try make()
                XCTAssertNotNil(made.car?.range(of: green))
                XCTAssertNotNil(made.car?.range(of: Data("UIAppearanceDark".utf8)))
                XCTAssertNotNil(made.car?.range(of: Data("RLOC".utf8) + [1, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0]))
                if let place = ProcessInfo.processInfo.environment["COLOR_OUTPUT"] { try made.car?.write(to: URL(fileURLWithPath: place + "/\(platform).car")) }
                // Every new project has an empty one, which means the system's own color.
                try write(#"{"idiom": "universal"}"#)
                made = try make()
                XCTAssertNil(made.car)
                XCTAssertNil(made.info["NSAccentColorName"])
            }
        }
    }

    /// The whole way, from the project's settings to the finished app.
    func testExamplesHaveAccentColors() throws {
        let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples")
        for (name, platform) in [("ImageApp", Platform.iPhone), ("TVCheck", .appleTV)] {
            let root = examples.appendingPathComponent(name)
            let project = try XCTUnwrap(ProjectImporter.findProjects(in: root).first { $0.lastPathComponent == name + ".xcodeproj" })
            let plan = try XCTUnwrap(ProjectImporter.plans(for: project, importedFolder: root).first)
            try Platform.$current.withValue(platform) {
                var assets = try plan.assets(importedFolder: root)
                _ = plan.draw(&assets, importedFolder: root, with: .system)
                XCTAssertEqual(assets.infoPlist["NSAccentColorName"] as? String, "AccentColor", name)
                XCTAssertEqual(assets.files.filter { $0.path == "Assets.car" }.count, 1, name)
            }
        }
    }

    func testCompressesIPAs() throws {
        let text = Data(String(repeating: "PocketBuild ", count: 40).utf8), old = ZipWriter.compress
        defer { ZipWriter.compress = old }
        // What zlib makes of it.
        ZipWriter.compress = { $0 == text ? Data(base64Encoded: "C8hPzk4tcSrNzElRCBhlDzs2AA==") : $0 + [0] }
        var zip = ZipWriter()
        try zip.add("a.txt", text)
        try zip.add("b.txt", text + [1])
        let data = try zip.finish(), place = folder.appendingPathComponent("unzipped")
        XCTAssertLessThan(data.count, text.count * 2)
        try ZipArchive.extract(data, to: place)
        XCTAssertEqual(try Data(contentsOf: place.appendingPathComponent("a.txt")), text)
        XCTAssertEqual(try Data(contentsOf: place.appendingPathComponent("b.txt")), text + [1])
        if let place = ProcessInfo.processInfo.environment["COLOR_OUTPUT"] { try data.write(to: URL(fileURLWithPath: place + "/made.zip")) }
    }

    func testStoryboardProblemsAreExplained() throws {
        func convert(_ text: String) throws -> CompiledInterface {
            let file = folder.appendingPathComponent("Main.storyboard")
            try Data(text.utf8).write(to: file)
            return try CompiledInterface(file, module: "App")
        }
        XCTAssertThrowsError(try convert("<document")) { XCTAssertTrue("\($0)".contains("Main.storyboard"), "\($0)") }
        XCTAssertThrowsError(try convert(#"<document type="x" targetRuntime="MacOSX.Cocoa"/>"#)) { XCTAssertTrue("\($0)".contains("isn't for an iPhone or Apple TV"), "\($0)") }
        let odd = try convert(#"<document targetRuntime="iOS.CocoaTouch"><scenes><scene sceneID="1"><objects><viewController id="2"><view key="view" id="3"><subviews><holodeck id="4"/></subviews></view></viewController></objects></scene></scenes></document>"#)
        XCTAssertEqual(odd.unsupported, ["holodeck"])
    }

    func testDataModels() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/DataApp").standardizedFileURL
        let plan = try XCTUnwrap(ProjectImporter.plans(for: example.appendingPathComponent("DataApp.xcodeproj"), importedFolder: example).first)
        XCTAssertNil(plan.worst)
        XCTAssertEqual(plan.resources, ["DataApp/Notes.xcdatamodeld"])

        let model = try DataModel(example.appendingPathComponent(plan.resources[0]))
        XCTAssertEqual(model.versions.map(\.name), ["Notes 2", "Notes"])
        XCTAssertEqual(model.current, "Notes 2")
        XCTAssertEqual(model.versions[0].entities.map { $0.fullClassName(module: "App") }, ["Entry", "App.Folder", "Note", "Step"])

        let made = Dictionary(uniqueKeysWithValues: model.swiftSources().map { ($0.name, $0.text) })
        XCTAssertEqual(made.keys.sorted(), ["Entry+CoreDataClass.swift", "Entry+CoreDataProperties.swift", "Folder+CoreDataProperties.swift",
                                            "Note+CoreDataClass.swift", "Note+CoreDataProperties.swift"])
        XCTAssertTrue(made["Note+CoreDataClass.swift"]!.contains("@objc(Note)\npublic class Note: Entry {"))
        for line in ["var folder: Folder?", "var tags: [String]?", "var priority: Int16", "var steps: NSOrderedSet?", "func insertIntoSteps(_ value: Step, at idx: Int)"] {
            XCTAssertTrue(made["Note+CoreDataProperties.swift"]!.contains("@NSManaged public \(line)\n"), line)
        }
        XCTAssertTrue(made["Folder+CoreDataProperties.swift"]!.contains("@objc(addNotesObject:)"))
    }

    func testSwiftDataExample() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/SwiftDataApp").standardizedFileURL
        let plan = try XCTUnwrap(ProjectImporter.plans(for: example.appendingPathComponent("SwiftDataApp.xcodeproj"), importedFolder: example).first)
        XCTAssertEqual(plan.swiftFiles.count, 4)
        XCTAssertTrue(Set(["#Predicate", "#Expression", "@Model", "@ModelActor", "@Query", "@Animatable"]).isSubset(of: plan.macros))
        XCTAssertEqual(plan.issues.map(\.title), ["Previews left out"])
    }

    func testWidgets() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/WidgetApp").standardizedFileURL
        let plan = try XCTUnwrap(ProjectImporter.plans(for: example.appendingPathComponent("WidgetApp.xcodeproj"), importedFolder: example).first)
        XCTAssertEqual(plan.worst, .note)
        XCTAssertEqual(plan.extensions.map(\.target), ["Widgets", "ChoiceWidget", "ShareNote"])
        XCTAssertEqual(plan.extensions.map(\.extensionFolder), ["PlugIns", "PlugIns", "PlugIns"])
        XCTAssertEqual(plan.extensions[0].frameworks.map(\.target), ["Core"])
        let info = try IPAPackager.infoPlist(for: plan.extensions[2], importedFolder: example)
        XCTAssertEqual((info["NSExtension"] as? [String: Any])?["NSExtensionPrincipalClass"] as? String, "ShareNote.ShareController")
        XCTAssertEqual(info["CFBundlePackageType"] as? String, "XPC!")
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Save Note")
        XCTAssertNil(info["UILaunchScreen"])
        let widgets = try String(contentsOf: example.appendingPathComponent("Widgets/Widgets.swift"), encoding: .utf8)
        let prepared = try XCTUnwrap(BuildPlan.prepared(widgets))
        XCTAssertFalse(prepared.contains("#Preview") || prepared.contains("timeline: {") || prepared.contains("count: 3"))
        XCTAssertEqual(prepared.filter { $0 == "\n" }.count, widgets.filter { $0 == "\n" }.count)

        // An extension that can't be built doesn't stop the app.
        var app = plan, broken = plan.extensions[0]
        app.extensions = []
        broken.issues.append(Issue(level: .blocked, title: "Missing files", detail: "The project lists files that aren't in the zip: A.swift."))
        app.add(extension: broken)
        app.leaveOut("Watch")
        XCTAssertTrue(app.extensions.isEmpty)
        XCTAssertEqual(app.issues.last, Issue(level: .note, title: "Extensions left out", detail:
            "The main app would be built without: Widgets (missing files: The project lists files that aren't in the zip: A.swift), Watch."))
        XCTAssertEqual(app.worst, .note)
    }

    /// Compares the description of App Intents with what Xcode makes from the same code.
    func testAppIntentsMetadata() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("AppIntents")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        func read(_ name: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(name))) }
        func text(_ value: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
        }
        /// Puts lists that have no order in the same one.
        func sorted(_ value: Any, _ key: String = "") throws -> Any {
            if let object = value as? [String: Any] { return try Dictionary(uniqueKeysWithValues: object.map { ($0.key, try sorted($0.value, $0.key)) }) }
            guard let list = value as? [Any] else { return value }
            let new = try list.map { try sorted($0) }
            if key == "resolvableInputTypes" { return try new.sorted { try text($0) < text($1) } }
            if key == "typeSpecificMetadata" {
                return stride(from: 0, to: new.count, by: 2).map { [new[$0], new[$0 + 1]] }.sorted { ($0[0] as! String) < ($1[0] as! String) }.flatMap { $0 }
            }
            return new
        }
        func compare(_ ours: Any, _ xcode: Any, _ place: String) throws {
            if let ours = ours as? [String: Any], let xcode = xcode as? [String: Any] {
                XCTAssertEqual(ours.keys.sorted(), xcode.keys.sorted(), place)
                for (key, value) in ours { if let other = xcode[key] { try compare(value, other, place + "/" + key) } }
            } else if let ours = ours as? [Any], let xcode = xcode as? [Any], ours.count == xcode.count {
                for (i, pair) in Swift.zip(ours, xcode).enumerated() { try compare(pair.0, pair.1, place + "/\(i)") }
            } else { XCTAssertEqual(try text(ours), try text(xcode), place) }
        }
        var count = 0
        for file in files where file.hasSuffix(".actionsdata.json") {
            let name = file.replacingOccurrences(of: ".actionsdata.json", with: ""), source = String(name.prefix { $0 != "." })
            let values = files.filter { $0.hasPrefix(source + ".swiftconst") || $0.hasPrefix(source + "+") }
            let made = try IntentsMetadata(values: values.map { try Data(contentsOf: folder.appendingPathComponent($0)) }, minimumOS: String(name.dropFirst(source.count + 1)))
            var ours = try XCTUnwrap(sorted(made.content) as? [String: Any]), xcode = try XCTUnwrap(sorted(read(file)) as? [String: Any])
            if source == "Unsupported" {
                XCTAssertEqual(made.problems.count, 8, made.problems.joined(separator: "\n"))
                XCTAssertEqual((ours["actions"] as? [String: Any])?.keys.sorted(), ["Known", "Plays", "WithSummary"])
                for key in ["Known", "Plays"] { try compare((ours["actions"] as! [String: Any])[key]!, (xcode["actions"] as! [String: Any])[key]!, key) }
                continue
            }
            XCTAssertEqual(made.problems, [], name)
            ours["generator"] = nil
            xcode["generator"] = nil
            try compare(ours, xcode, name)
            count += 1
        }
        XCTAssertGreaterThan(count, 15)
        XCTAssertTrue(try IntentsMetadata(values: [Data("[]".utf8)], minimumOS: "17.0").files.isEmpty)
    }

    func testAppShortcutsMetadata() throws {
        let intent = #"{"typeName":"A.Ping","mangledTypeName":"1A4PingV","conformances":["AppIntents.AppIntent"],"associatedTypeAliases":[{"typeAliasName":"PerformResult","substitutedTypeName":"some AppIntents.IntentResult","opaqueTypeProtocolRequirements":["AppIntents.IntentResult"]}],"properties":[{"label":"title","isStatic":"true","valueKind":"RawLiteral","value":"Ping"}]}"#
        let provider = #"{"typeName":"A.All","mangledTypeName":"1A3AllV","conformances":["AppIntents.AppShortcutsProvider"],"properties":[{"label":"appShortcuts","isStatic":"true","valueKind":"Builder","value":{"members":[{"kind":"buildExpression","element":{"valueKind":"InitCall","value":{"type":"AppIntents.AppShortcut","arguments":[{"label":"intent","type":"A.Ping","valueKind":"InitCall","value":{"type":"A.Ping","arguments":[]}},{"label":"phrases","valueKind":"Array","value":[{"valueKind":"InterpolatedStringLiteral","value":{"segments":[{"valueKind":"RawLiteral","value":"Ping with "},{"valueKind":"Enum","value":{"name":"applicationName"}}]}}]}]}}}]}}]}"#
        let made = try IntentsMetadata(values: [Data("[\(provider)]".utf8), Data("[\(intent)]".utf8)], minimumOS: "17.0")
        XCTAssertEqual(made.problems, [])
        XCTAssertEqual(made.content["autoShortcutProviderMangledName"] as? String, "1A3AllV")
        let shortcut = try XCTUnwrap((made.content["autoShortcuts"] as? [[String: Any]])?.first)
        XCTAssertEqual(shortcut["actionIdentifier"] as? String, "Ping")
        XCTAssertEqual((shortcut["phraseTemplates"] as? [[String: Any]])?.first?["key"] as? String, "Ping with ${applicationName}")
    }

    func testIntents() throws {
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/IntentsApp").standardizedFileURL
        let plan = try XCTUnwrap(ProjectImporter.plans(for: example.appendingPathComponent("IntentsApp.xcodeproj"), importedFolder: example).first)
        XCTAssertNil(plan.worst)
        XCTAssertEqual(plan.resources, ["IntentsApp/Kitchen.intentdefinition"])

        let code = try plan.swiftFiles.map { try String(contentsOf: example.appendingPathComponent($0), encoding: .utf8) }
        let made = try XCTUnwrap(plan.intentSources(plan.resources, importedFolder: example, code: code).first)
        XCTAssertEqual(made.name, "KitchenIntents.swift")
        for line in ["public class OrderSoupIntent: INIntent {\n    override public class var supportsSecureCoding: Bool { true }", "@NSManaged public var soup: Soup?", "@NSManaged public var size: SoupSize\n", "@NSManaged public var extras: [String]?",
                     "func resolveSize(for intent: OrderSoupIntent) async -> SoupSizeResolutionResult", "with completion: @escaping (OrderSoupQuantityResolutionResult) -> Swift.Void",
                     "optional func confirm(intent: OrderSoupIntent, completion:", "case soldOut = 100",
                     "public static func success(soup: Soup, minutes: NSNumber) -> OrderSoupIntentResponse {"] {
            XCTAssertTrue(made.text.contains(line), line)
        }

        // Another part of the project can be the one that makes the classes.
        var other = plan
        other.intentsWithoutCode = plan.resources
        XCTAssertTrue(try other.intentSources(plan.resources, importedFolder: example, code: code).isEmpty)

        let app = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: app) }
        let data = try IntentDefinition(example.appendingPathComponent(plan.resources[0])).compiled()
        let file = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertNotNil((file["INIntents"] as? [[String: Any]])?.first?["INIntentHash"])
        try Data("no".utf8).write(to: app)
        XCTAssertThrowsError(try IntentDefinition(app))
    }

    func testIntentCodeStyles() {
        func styles(_ code: String) -> [Bool] { let found = IntentDefinition.styles(of: "handle", intent: "AIntent", in: [code]); return [found.closure, found.async] }
        XCTAssertEqual(styles("func handle(intent: AIntent) async -> R { completion() }"), [false, true])
        XCTAssertEqual(styles("func handle(intent: AIntent,\n completion: @escaping (R) -> Void) {"), [true, false])
        XCTAssertEqual(styles("func handle(intent: BAIntent) async -> R {"), [false, false])
    }

    func testDataModelProblemsAreExplained() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), model = folder.appendingPathComponent("A.xcdatamodel")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func problem(_ contents: String?) throws -> String {
            if let contents { try Data(contents.utf8).write(to: model.appendingPathComponent("contents")) }
            do { _ = try DataModel(model); return "" } catch { return "\(error)" }
        }
        XCTAssertTrue(try problem(nil).contains("old format"))
        XCTAssertNotEqual(try problem("<model><entity"), "")
        XCTAssertTrue(try problem("<model><entity name='B'><attribute name='c' attributeType='Composite'/></entity></model>").contains("Composite"))
        XCTAssertTrue(try problem("<model><entity name='B'><relationship name='c' destinationEntity='D'/></entity></model>").contains("links B to D"))
        XCTAssertEqual(try problem("<model><entity name='B'/></model>"), "")
    }

    func testPodfileWithCodeAndDamage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Podfile")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = """
            require File.join(File.dirname(`node --print "require.resolve('a/package.json')"`), "scripts/b")
            podfile_properties = JSON.parse(File.read(File.join(__dir__, 'a.json'))) rescue {}
            puts "It's #{x.map { |y| "\\"#{y}" }} done"
            note = <<~TEXT
              isn't
            TEXT
            target 'App' do
              pod "One", "~> #{ENV['V']}"
              pod 'Two', '1.0' # it's fine
            end
            """
        try Data(text.utf8).write(to: file)
        XCTAssertEqual(try Podfile(folder: folder).pods(for: "App").map(\.name), ["Two"])
        // Whatever is wrong with a file, reading it has to end.
        let characters = Array(text), marks = Array("'\"`#{}[]()<%:\\\n")
        for index in characters.indices {
            var changed = characters
            changed[index] = marks[index % marks.count]
            for damaged in [String(characters[..<index]), String(changed)] {
                try Data(damaged.utf8).write(to: file)
                _ = try Podfile(folder: folder)
            }
        }
    }

    func testPodVersions() {
        func fitting(_ rules: String...) -> [String] {
            ["0.9", "1.2", "1.2.3", "1.9.0", "2.0.0-beta.1", "2.0", "3.1.15.7"].filter { PodVersion($0).fits(rules) }
        }
        XCTAssertEqual(fitting("~> 1.2"), ["1.2", "1.2.3", "1.9.0"])
        XCTAssertEqual(fitting("~> 1.2.0"), ["1.2", "1.2.3"])
        XCTAssertEqual(fitting("~> 3.1.15.7"), ["3.1.15.7"])
        XCTAssertEqual(fitting(">= 1.9, < 3"), ["1.9.0", "2.0"])
        XCTAssertEqual(fitting("1.2.0"), ["1.2"])
        XCTAssertEqual(fitting("2.0.0-beta.1"), ["2.0.0-beta.1"])
        XCTAssertEqual(["1.10", "1.9", "1.0-rc1", "1.0", "1.0-beta2"].map { PodVersion($0) }.sorted().map(\.text), ["1.0-beta2", "1.0-rc1", "1.0", "1.9", "1.10"])
        XCTAssertEqual(MD5.hex(Data("Alamofire".utf8)), "da208d9cbd49253cc75271c6c269ebce")
        XCTAssertEqual(MD5.hex(Data(repeating: 97, count: 64)), "014842d480b571495a4a0363793f7367")
    }

    func testPodfile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("""
            # pod 'NotThis'
            platform :ios, '15.0'
            pod 'Everywhere'
            def shared(extra = false)
              pod "Quoted+Name", "~> 1.0", :inhibit_warnings => true # and a note
            end
            abstract_target 'Base' do
              pod 'Parts', '2.0', :subspecs => ['One', 'Two']
              target 'App' do
                shared
                pod 'Fork', :git => 'https://github.com/a/fork.git',
                            :branch => 'main'
                pod 'DebugOnly', configurations: %w[Debug]
                if ENV['X']
                  pod 'Perhaps'
                end
                target 'AppTests' do
                  inherit! :search_paths
                  pod 'OnlyTests'
                end
              end
              target 'Other' do
                inherit! :none
                pod 'Alone', path: '../alone'
              end
            end
            post_install do |installer|
              installer.pods_project.targets.each do |target|
                target.build_configurations.each { |config| config.build_settings['A'] = 'B' }
              end
            end
            """.utf8).write(to: folder.appendingPathComponent("Podfile"))
        try Data("""
            PODS:
              - "Quoted+Name (1.4)":
                - Parts/One (= 2.0)
              - Parts/One (2.0)

            CHECKOUT OPTIONS:
              Fork:
                :commit: abc123
                :git: https://github.com/a/fork.git

            COCOAPODS: 1.15.2
            """.utf8).write(to: folder.appendingPathComponent("Podfile.lock"))
        let podfile = try Podfile(folder: folder)
        XCTAssertEqual(podfile.problems, [])
        XCTAssertEqual(podfile.versions, ["Quoted+Name": "1.4", "Parts": "2.0"])
        XCTAssertEqual(podfile.pods(for: "App").map(\.name), ["Quoted+Name", "Fork", "Perhaps", "Parts/One", "Parts/Two", "Everywhere"])
        XCTAssertEqual(podfile.pods(for: "App")[0].rules, ["~> 1.0"])
        XCTAssertEqual(podfile.pods(for: "App")[1].source, ["git": "https://github.com/a/fork.git", "branch": "main", "commit": "abc123"])
        XCTAssertEqual(podfile.pods(for: "Other"), [Podfile.Pod(name: "Alone", source: ["path": "../alone"])])
        XCTAssertEqual(podfile.pods(for: "Missing"), [])
    }

    func testPodFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in ["A/x.h", "A/x.m", "A/deep/er/y.M", "A/deep/z.swift", "R/en.lproj/L.strings", "R/P.bundle/i.png", "R/P.bundle/j.png", "LICENSE"] {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        let files = PodFiles(folder: folder)
        XCTAssertEqual(files.matching(["A/**/*.{h,m}"]), ["A/x.h", "A/x.m", "A/deep/er/y.M"])
        XCTAssertEqual(files.matching(["A/*.[mh]"]), ["A/x.h", "A/x.m"])
        XCTAssertEqual(files.expandingFolders(files.matching(["A"])), ["A/x.h", "A/x.m"])
        XCTAssertEqual(files.resources(files.matching(["R/**/*"])), ["R/P.bundle", "R/en.lproj/L.strings"])
        XCTAssertEqual(PodFiles.alternatives("{a,b{1,2}}.{h}"), ["a.h", "b1.h", "b2.h"])
    }

    func testColorsForUIKit() throws {
        let color = folder.appendingPathComponent("A.xcassets/Brand Blue.colorset")
        try FileManager.default.createDirectory(at: color, withIntermediateDirectories: true)
        try Data(#"{"colors":[{"idiom":"universal","color":{"components":{"red":"0","green":"0.5","blue":"1.0","alpha":"1"}}}]}"#.utf8).write(to: color.appendingPathComponent("Contents.json"))
        let assets = try AssetCatalog(catalogs: [color.deletingLastPathComponent()], icon: nil)
        XCTAssertTrue(assets.colorLookupSource().contains(#"{ "Brand\040Blue", { 0.0, 0.5, 1.0, 1.0 }, { 0.0, 0.5, 1.0, 1.0 }, 0, 0, 0 },"#), assets.colorLookupSource())
        XCTAssertTrue(assets.uiKitSource(extending: true).contains("nonisolated static var brandBlue: UIKit.UIColor { UIKit.UIColor(named: \"Brand Blue\", in: .main, compatibleWith: nil)! }"))
        XCTAssertFalse(assets.uiKitSource(extending: true, skipping: ["brandBlue"]).contains("UIColor(named"))
        XCTAssertFalse(assets.uiKitSource(extending: false).contains("UIColor(named"))
    }

    /// Since Xcode 16, a settings file can be described by a folder and its path in there.
    func testSettingsFilesInFolders() throws {
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try write("config/app/Release.xcconfig", "#include \"../All.xcconfig\"\nPRODUCT_BUNDLE_IDENTIFIER = com.example.a\n")
        try write("config/All.xcconfig", "IPHONEOS_DEPLOYMENT_TARGET = $(RECOMMENDED_IPHONEOS_DEPLOYMENT_TARGET)\nMARKETING_VERSION = 7.4\nSWIFT_VERSION =\n")
        try write("A.xcodeproj/project.pbxproj", """
        // !$*UTF8*$!
        { objects = {
            P = { isa = PBXProject; mainGroup = G; targets = (T, ); buildConfigurationList = PL; };
            G = { isa = PBXGroup; children = (F, ); sourceTree = "<group>"; };
            F = { isa = PBXFileSystemSynchronizedRootGroup; path = config; sourceTree = "<group>"; };
            T = { isa = PBXNativeTarget; name = A; productType = "com.apple.product-type.application"; buildPhases = (); buildConfigurationList = TL; };
            PL = { isa = XCConfigurationList; buildConfigurations = (PC, ); };
            PC = { isa = XCBuildConfiguration; name = Release; buildSettings = { }; };
            TL = { isa = XCConfigurationList; buildConfigurations = (TC, ); };
            TC = { isa = XCBuildConfiguration; name = Release; baseConfigurationReferenceAnchor = F; baseConfigurationReferenceRelativePath = app/Release.xcconfig;
                buildSettings = { }; };
        }; rootObject = P; }
        """)
        let project = try XcodeProject(projectFile: folder.appendingPathComponent("A.xcodeproj"))
        let settings = project.settings(for: try XCTUnwrap(project.targets.first))
        XCTAssertEqual(settings["PRODUCT_BUNDLE_IDENTIFIER"], "com.example.a")
        XCTAssertEqual(settings["MARKETING_VERSION"], "7.4")
        XCTAssertEqual(settings["IPHONEOS_DEPLOYMENT_TARGET"], "15.0")
        XCTAssertNil(settings["SWIFT_VERSION"])
    }

    func testEmptyKeys() throws {
        func names(_ code: String, _ file: String = "A.swift") -> [String] { EmptyKeys.names(in: code, file: file) }
        for (code, name) in [
            (#"    static let weatherToken = """#, "weatherToken"), (#"let apiKey: String = "YOUR_API_KEY" // from the site"#, "apiKey"), (#"enum A { static let clientID = "" }"#, "clientID"),
            (#"public static let `mapSecret`: String? = "<your secret>";"#, "mapSecret"), (#"private let API_KEY = "xxxxxxxx""#, "API_KEY"), (#"let sdkKey = "insert-key-here""#, "sdkKey"), (#"let token = "<api-key>""#, "token"),
        ] { XCTAssertEqual(names(code), [name], code) }
        for code in [#"let apiKey = "a1b2c3""#, #"// let apiKey = """#, #"var token = """#, "let token = \"\"\"\n a\n\"\"\"", #"let apiKeyTitle = """#, #"let imageToken = "<|image|>""#, #"let mockToken = """#,
                     #"let apiKey = "Enter your key""#, #"let token = "" + other"#, #"let name = """#, #"let secret = "addison""#] { XCTAssertEqual(names(code), [], code) }
        // In a file for keys, everything is one.
        XCTAssertEqual(names(#"static let weather = """#, "App/Secrets.swift"), ["weather"])
        XCTAssertEqual(names("static NSString *const kAPIKey = @\"\";\n#define MAP_TOKEN @\"\"\n#define OTHER @\"\"\nNSString *token = @\"a\";", "A.m"), ["kAPIKey", "MAP_TOKEN"])

        try writeProject(extra: "", project: "")
        try write("Demo/Demo/Info.plist", """
        <plist version="1.0"><dict><key>MapKey</key><string>$(MAP_API_KEY)</string><key>Full</key><string>$(FULL_TOKEN)</string><key>WeatherToken</key><string></string>
        <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>app-$(LOGIN_CLIENT_ID)</string></array></dict></array></dict></plist>
        """)
        let file = folder.appendingPathComponent("Demo/Demo.xcodeproj/project.pbxproj")
        try Data(String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "SWIFT_VERSION = 6.0;", with: "SWIFT_VERSION = 6.0; MAP_API_KEY = \"\"; FULL_TOKEN = do-not-show-me;").utf8).write(to: file)
        try write("Demo/Demo/Services/Secrets.swift", "enum Secrets {\n    static let listings = \"\"\n    static let real = \"do-not-show-me\"\n}")
        try write("Demo/Demo/Keys.plist", #"<plist version="1.0"><dict><key>Stats</key><string>YOUR_KEY</string></dict></plist>"#)
        let warning = try XCTUnwrap(plan().issues.first { $0.title == Issue.emptyKeys })
        XCTAssertEqual(warning.level, .risky)
        XCTAssertTrue(warning.detail.hasPrefix("LOGIN_CLIENT_ID in the build settings, MAP_API_KEY in the build settings, WeatherToken in Demo/Demo/Info.plist, Stats in Demo/Demo/Keys.plist, listings in Demo/Demo/Services/Secrets.swift. "), warning.detail)
        XCTAssertFalse(warning.detail.contains("do-not-show-me"))
    }

    func testPermissions() throws {
        func names(_ code: String) -> [String] { SourceScanner.usedPermissions(code).sorted().map { SourceScanner.permissions[$0].name } }
        // A pattern with a mistake in it would never find anything.
        for permission in SourceScanner.permissions { XCTAssertNoThrow(try NSRegularExpression(pattern: permission.use), permission.name) }
        for (code, name) in [
            ("engine?.inputNode.installTap(onBus: 0)", "the microphone"), ("try AVAudioRecorder(url: a)", "the microphone"), ("[[AVAudioRecorder alloc] initWithURL:a]", "the microphone"),
            ("AVCaptureDevice.requestAccess(for: .audio) { _ in }", "the microphone"), ("AVCaptureDevice.requestAccess(for: .video)", "the camera"),
            ("picker.sourceType = .camera", "the camera"), ("picker.sourceType = UIImagePickerControllerSourceTypeCamera;", "the camera"),
            ("SFSpeechRecognizer.requestAuthorization { }", "speech recognition"), ("[SFSpeechRecognizer requestAuthorization:^{}]", "speech recognition"),
            ("let a = CNContactStore()", "contacts"), ("PHPhotoLibrary.requestAuthorization(for: .readWrite)", "the photo library"),
            ("PHPhotoLibrary.requestAuthorization(for: .addOnly)", "saving photos"), ("UIImageWriteToSavedPhotosAlbum(a, nil, nil, nil)", "saving photos"),
            ("CBCentralManager(delegate: self, queue: nil)", "Bluetooth"), ("manager.requestWhenInUseAuthorization()", "the location"),
            ("manager.requestAlwaysAuthorization()", "the location at any time"), ("store.requestAccess(to: .event)", "the calendar"),
            ("store.requestFullAccessToEvents()", "the calendar"), ("store.requestWriteOnlyAccessToEvents()", "adding to the calendar"),
            ("store.requestAccess(to: .reminder)", "reminders"), ("CMPedometer()", "motion and fitness"),
            ("store.requestAuthorization(toShare: [], read: a)", "health data"), ("HMHomeManager()", "home devices"),
            ("MusicAuthorization.request()", "the music library"), ("context.evaluatePolicy(.a)", "Face ID"), ("[context evaluatePolicy:a]", "Face ID"),
            ("ATTrackingManager.requestTrackingAuthorization()", "tracking"), ("NFCNDEFReaderSession(delegate: self)", "NFC"),
            ("INPreferences.requestSiriAuthorization { }", "Siri"), ("INFocusStatusCenter.default.requestAuthorization()", "the Focus status"),
            ("NISession()", "nearby devices"), ("AlarmManager.shared.requestAuthorization()", "alarms"),
            ("NWBrowser(for: a, using: b)", "finding devices on the network"), ("manager.allowsBackgroundLocationUpdates = true", "the location in the background"),
            ("BGTaskScheduler.shared.register(forTaskWithIdentifier: a)", "tasks in the background"),
        ] { XCTAssertEqual(names(code), [name], code) }
        for code in ["// CNContactStore()", "\"CNContactStore()\"", "func a(_ store: CNContactStore) {}", "picker.sourceType = .photoLibrary", "MyCNContactStore()",
                     "UNUserNotificationCenter.current().requestAuthorization(options: [])", "manager.allowsBackgroundLocationUpdates = false"] { XCTAssertEqual(names(code), [], code) }
    }

    func testColorFormats() throws {
        let catalog = folder.appendingPathComponent("A.xcassets")
        func write(_ path: String, _ text: String) throws {
            let file = catalog.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        func color(_ name: String, _ versions: [(String?, String)]) throws {
            let list = versions.map { mode, color in
                #"{"idiom":"universal","color":\#(color)"# + (mode.map { #","appearances":[{"appearance":"luminosity","value":"\#($0)"}]"# } ?? "") + "}"
            }
            try write("\(name).colorset/Contents.json", "{\"colors\":[\(list.joined(separator: ","))]}")
        }
        func rgb(_ r: String, _ g: String, _ b: String, _ space: String = "srgb") -> String {
            #"{"color-space":"\#(space)","components":{"red":"\#(r)","green":"\#(g)","blue":"\#(b)","alpha":"1.000"}}"#
        }
        func system(_ name: String) -> String { #"{"platform":"ios","reference":"\#(name)"}"# }
        try color("Back", [(nil, system("systemBackgroundColor"))])
        try color("Mixed", [(nil, rgb("1.000", "0.000", "0.000")), ("dark", system("systemRedColor"))])
        try color("Mint", [(nil, system("systemMintColor"))])
        try color("Wide", [(nil, rgb("1.000", "0.000", "0.000", "display-p3"))])
        try color("White", [(nil, rgb("1.000", "1.000", "1.000", "display-p3"))])
        try color("Three", [(nil, rgb("0", "0", "0")), ("light", rgb("255", "0", "0")), ("dark", rgb("0", "0xFF", "0"))])
        try color("separator", [(nil, rgb("0", "0", "0"))])
        try color("Odd", [(nil, system("somethingNewColor"))])
        try write("Empty.colorset/Contents.json", #"{"colors":[{"idiom":"universal"}]}"#)
        try write("AccentColor.colorset/Contents.json", #"{"colors":[{"idiom":"universal"}]}"#)
        try write("box/Contents.json", #"{"properties":{"provides-namespace":true}}"#)
        try write("box/Words.dataset/Contents.json", #"{"data":[{"filename":"words.json","idiom":"universal"}]}"#)
        try write("box/Words.dataset/words.json", "[1]")

        var assets = try AssetCatalog(catalogs: [catalog], icon: nil)
        assets.system = "17.0"
        XCTAssertEqual(assets.problems, ["Color Odd uses a format that isn't supported"])
        let colors = Dictionary(uniqueKeysWithValues: assets.colors.map { ($0.name, $0) })
        XCTAssertEqual(colors.keys.sorted(), ["Back", "Mint", "Mixed", "Three", "White", "Wide", "separator"])
        XCTAssertEqual(colors["Back"]?.system, "systemBackground")
        XCTAssertEqual(colors["Mixed"]?.darkSystem, "systemRed")
        XCTAssertNil(colors["Mixed"]?.system)
        XCTAssertNil(colors["Mint"]?.system)
        XCTAssertNotEqual(colors["Mint"]?.light, colors["Mint"]?.dark)
        XCTAssertEqual(colors["Three"]?.light, [1, 0, 0, 1])
        XCTAssertEqual(colors["Three"]?.dark, [0, 1, 0, 1])
        // The known values for the reddest red of a wide-color screen.
        for (a, b) in Swift.zip(try XCTUnwrap(colors["Wide"]).light, [1.0930, -0.2267, -0.1501, 1.0]) { XCTAssertEqual(a, b, accuracy: 0.0005) }
        for (a, b) in Swift.zip(try XCTUnwrap(colors["White"]).light, [1.0, 1.0, 1.0, 1.0]) { XCTAssertEqual(a, b, accuracy: 0.0001) }

        let swift = assets.swiftSource(), kit = assets.uiKitSource(extending: true), c = assets.colorLookupSource()
        XCTAssertTrue(swift.contains("\"Back\": UIKit.UIColor.systemBackground,"), swift)
        XCTAssertTrue(swift.contains(".dark ? UIKit.UIColor.systemRed : UIKit.UIColor(red: 1.0, green: 0.0"), swift)
        XCTAssertTrue(c.contains("0, \"systemBackgroundColor\", 0 },"), c)
        XCTAssertTrue(c.contains("1, 0, \"systemRedColor\" },"), c)
        // UIKit has a separator of its own.
        XCTAssertTrue(kit.contains("static var separator: UIKit.ColorResource"))
        XCTAssertFalse(kit.contains("static var separator: UIKit.UIColor"))
        XCTAssertFalse(swift.contains("static var separator: UIKit.UIColor"))
        for source in [swift, kit] { XCTAssertEqual(source.components(separatedBy: "final class NSDataAsset").count, 2) }
        XCTAssertEqual(assets.files.map(\.path), ["PocketBuildData/box/Words"])
        XCTAssertEqual(assets.files.first?.data, Data("[1]".utf8))
    }

    func testErrorsSayWhatIsWrong() {
        XCTAssertEqual((ImportError("It's too large") as Error).localizedDescription, "It's too large")
    }

    func testAssetSymbolNames() {
        let names = AssetCatalog.symbols(["AccentColor", "brand-blue", "Red", "2nd", "Default", "Brand Blue", "--"], dropping: "Color")
        XCTAssertEqual(names.map(\.symbol), ["accent", "brandBlue", "_2nd", "`default`"])
    }

    func testNamesInFolders() throws {
        try write("A.xcassets/Contents.json", "{}")
        for folder in ["brand kit", "brand kit/2 dark", "Plain"] { try write("A.xcassets/\(folder)/Contents.json", folder == "Plain" ? "{}" : #"{"properties":{"provides-namespace":true}}"#) }
        for name in ["brand kit/Sky", "brand kit/red", "brand kit/2 dark/skyColor", "Plain/Sea"] { try write("A.xcassets/\(name).colorset/Contents.json", #"{"colors":[{"idiom":"universal","color":{"components":{"red":"1.0","green":"0.0","blue":"0.0"}}}]}"#) }
        let assets = try AssetCatalog(catalogs: [folder.appendingPathComponent("A.xcassets")], icon: nil)
        let kit = assets.uiKitSource(extending: false)
        XCTAssertTrue(kit.contains("""
        extension ColorResource {
            nonisolated static var sea: ColorResource { ColorResource(name: "Sea", bundle: .main) }
            enum BrandKit {
                nonisolated static var sky: ColorResource { ColorResource(name: "brand kit/Sky", bundle: .main) }
                nonisolated static var red: ColorResource { ColorResource(name: "brand kit/red", bundle: .main) }
                enum _2Dark {
                    nonisolated static var sky: ColorResource { ColorResource(name: "brand kit/2 dark/skyColor", bundle: .main) }
                }
            }
        }
        """), kit)
        // An app that has a type with that name keeps it.
        let swift = assets.swiftSource(skipping: ["BrandKit"])
        XCTAssertFalse(swift.contains("var sky: SwiftUI.Color"), swift)
        XCTAssertTrue(swift.contains("var sea: SwiftUI.Color") && swift.contains("enum BrandKit"), swift)
        // Some libraries have an ImageResource of their own.
        XCTAssertTrue(assets.uiKitSource(extending: false, skipping: ["ImageResource"]).contains("extension UIKit.ColorResource {"))
    }

    func testLinksThatGoInCircles() throws {
        try write("Code/A.swift")
        try write("Other/B.swift")
        for (place, target) in [("Code/up", ".."), ("Code/self", "."), ("Code/other", "../Other"), ("Other/back", "../Code")] {
            try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent(place).path, withDestinationPath: target)
        }
        let found = XcodeProject.walk(folder.appendingPathComponent("Code")).map(\.lastPathComponent)
        XCTAssertTrue(found.contains("A.swift") && found.contains("B.swift"), "\(found)")
        XCTAssertLessThan(found.count, 10)
    }

    // MARK: Translations

    func testStringCatalog() throws {
        let json = #"""
        {"sourceLanguage":"en","version":"1.0","strings":{
          "Hello":{"localizations":{"fr":{"stringUnit":{"state":"translated","value":"Bonjour"}},"de":{"stringUnit":{"state":"new","value":""}}}},
          "Untranslated":{},
          "Tap":{"localizations":{"fr":{"variations":{"device":{"mac":{"stringUnit":{"state":"translated","value":"Cliquer"}},"other":{"stringUnit":{"state":"translated","value":"Toucher"}}}}}}},
          "%lld items":{"localizations":{"en":{"variations":{"plural":{"one":{"stringUnit":{"state":"translated","value":"%lld item"}},"other":{"stringUnit":{"state":"translated","value":"%lld items"}}}}}}},
          "%@ has %lld":{"localizations":{"en":{"stringUnit":{"state":"translated","value":"%1$@ has %#@n@"},
            "substitutions":{"n":{"argNum":2,"formatSpecifier":"lld","variations":{"plural":{"one":{"stringUnit":{"state":"translated","value":"%arg cat"}},"other":{"stringUnit":{"state":"translated","value":"%arg cats"}}}}}}}}}
        }}
        """#
        let files = Dictionary(uniqueKeysWithValues: try StringCatalog.convert(Data(json.utf8), table: "T").map { ($0.path, $0.data) })
        XCTAssertEqual(files.keys.sorted(), ["de.lproj/T.strings", "en.lproj/T.strings", "en.lproj/T.stringsdict", "fr.lproj/T.strings"])
        func read(_ path: String) throws -> [String: Any] {
            try XCTUnwrap(PropertyListSerialization.propertyList(from: try XCTUnwrap(files[path]), format: nil) as? [String: Any])
        }
        XCTAssertEqual(try read("fr.lproj/T.strings") as? [String: String], ["Hello": "Bonjour", "Tap": "Toucher"])
        XCTAssertEqual(try read("de.lproj/T.strings").count, 0)
        let dict = try read("en.lproj/T.stringsdict")
        let items = try XCTUnwrap((dict["%lld items"] as? [String: Any])?["value"] as? [String: String])
        XCTAssertEqual(items, ["one": "%lld item", "other": "%lld items", "NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld"])
        let cats = try XCTUnwrap(dict["%@ has %lld"] as? [String: Any])
        XCTAssertEqual(cats["NSStringLocalizedFormatKey"] as? String, "%1$@ has %2$#@n@")
        XCTAssertEqual((cats["n"] as? [String: String])?["other"], "%lld cats")
        XCTAssertThrowsError(try StringCatalog.convert(Data("{}".utf8), table: "T"))
    }

    func testNumberSpecifiers() {
        XCTAssertEqual(["%lld a", "100%% of %d", "%2$lu x", "%@ only", "50%"].map(StringCatalog.firstNumberSpecifier), ["lld", "d", "lu", nil, nil])
    }

    /// Prints the generated asset code, so it can be compiled against stand-ins for SwiftUI.
    func testGeneratedAssetCode() throws {
        try write("A.xcassets/Brand.colorset/Contents.json", """
        {"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"1.0","green":"0.0","blue":"0.0","alpha":"1.0"}}},
        {"idiom":"universal","appearances":[{"appearance":"luminosity","value":"dark"}],"color":{"color-space":"srgb","components":{"red":"0.0","green":"0.0","blue":"1.0","alpha":"1.0"}}}]}
        """)
        try write("A.xcassets/Red.colorset/Contents.json", #"{"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0.9","green":"0.0","blue":"0.0","alpha":"1.0"}}}]}"#)
        try write("A.xcassets/Logo.imageset/Contents.json", #"{"images":[{"filename":"a.png","idiom":"universal"}]}"#)
        try write("A.xcassets/Logo.imageset/a.png", "x")
        let source = try AssetCatalog(catalogs: [folder.appendingPathComponent("A.xcassets")], icon: nil).swiftSource()
        XCTAssertTrue(source.contains("static var brand: SwiftUI.Color"))
        XCTAssertFalse(source.contains("static var red:"))
        if let path = ProcessInfo.processInfo.environment["ASSET_SOURCE"] { try Data(source.utf8).write(to: URL(fileURLWithPath: path)) }
    }

    // MARK: Packages

    func testPackageManifest() throws {
        let m = try PackageManifest(source: """
        // swift-tools-version: 5.9
        import PackageDescription
        let shared: [Target.Dependency] = ["Core", .product(name: "Log", package: "swift-log")]
        let package = Package(
            name: "Kit", /* a comment */ platforms: [.iOS(.v17)],
            products: [.library(name: "Kit", type: .static, targets: ["Kit", "Core"])],
            dependencies: [
                .package(url: "https://example.com/swift-log.git", from: "1.2.0"),
                .package(url: "https://example.com/b", .upToNextMajor(from: "2.0.0")),
                .package(url: "https://example.com/c", "3.0.0"..<"4.0.0"),
                .package(path: "../Local"),
            ],
            targets: [
                .target(name: "Core", path: "Src/Core", exclude: ["a.md"], resources: [.process("Res"), .copy("x.json")],
                        swiftSettings: [.define("X", .when(configuration: .debug))]),
                Target.target(name: "Kit", dependencies: shared + [.target(name: "Extra"),
                    .product(name: "Glibc", package: "g", condition: .when(platforms: [.linux]))]),
                .testTarget(name: "KitTests", dependencies: ["Kit"]),
            ]
        )
        for target in package.targets { target.swiftSettings = [] }
        """)
        XCTAssertEqual(m.name, "Kit")
        XCTAssertEqual(m.products, ["Kit": ["Kit", "Core"]])
        XCTAssertEqual(m.packages.map(\.version), ["1.2.0", "2.0.0", "3.0.0", nil])
        XCTAssertEqual(m.packages.map(\.isLocal), [false, false, false, true])
        XCTAssertEqual(m.targets.map(\.name), ["Core", "Kit", "KitTests"])
        XCTAssertEqual(m.targets[0].path, "Src/Core")
        XCTAssertEqual(m.targets[0].resources, ["Res", "x.json"])
        XCTAssertEqual(m.targets[1].dependencies.map(\.name), ["Core", "Log", "Extra"])
        XCTAssertEqual(m.notUnderstood, [])
    }

    func testPackageManifestAdmitsWhatItCannotRead() throws {
        let m = try PackageManifest(source: #"""
        let package = Package(name: "K", targets: [.target(name: "A", dependencies: useX ? ["X"] : [])] + makeTargets())
        """#)
        XCTAssertEqual(m.targets.map(\.name), ["A"])
        XCTAssertEqual(m.notUnderstood, ["targets", "dependencies of A"])
        let changed = try PackageManifest(source: """
        let package = Package(name: "K", targets: [])
        if unknown { package.dependencies += [.package(path: "x")] } else { package.targets.append(.target(name: "B")) }
        for target in package.targets { target.swiftSettings = [] }
        """)
        XCTAssertEqual(changed.notUnderstood, ["changes to targets"])
        XCTAssertThrowsError(try PackageManifest(source: "let x = 1"))
        for broken in ["let package = Package(", "let package = Package(name: [", "let a = \"", "let a = " + String(repeating: "(", count: 5000)] {
            _ = try? PackageManifest(source: broken) // Must not crash or hang.
        }
    }

    func testPackageResolver() throws {
        try write("App/Kit/Package.swift", """
        let package = Package(name: "Kit", products: [.library(name: "Kit", targets: ["Kit"])],
            dependencies: [.package(path: "../Core"), .package(url: "https://example.com/net", from: "1.0.0")],
            targets: [.target(name: "Kit", dependencies: ["Kit-Help", .product(name: "Core", package: "Core"), .product(name: "Net", package: "net")],
                              exclude: ["Old"], resources: [.process("Res"), .copy("Web")], swiftSettings: [.define("A"), .define("B", .when(configuration: .debug)), .enableUpcomingFeature("X")]),
                      .target(name: "Kit-Help", path: "Help"),
                      .target(name: "Escape", path: "../../../..")])
        """)
        try write("App/Kit/Sources/Kit/A.swift")
        try write("App/Kit/Sources/Kit/Sub/B.swift")
        try write("App/Kit/Sources/Kit/Old/C.swift")
        try write("App/Kit/Sources/Kit/Res/data.json")
        try write("App/Kit/Sources/Kit/Res/en.lproj/words.strings")
        try write("App/Kit/Sources/Kit/Web/css/style.css")
        try write("App/Kit/Help/H.swift")
        try write("App/Core/Package.swift", #"let package = Package(name: "Core", products: [.library(name: "Core", targets: ["Core"]), .library(name: "Esc", targets: ["Esc"])], targets: [.target(name: "Core"), .target(name: "Esc", path: "../../.."), .macro(name: "M")])"#)
        try write("App/Core/Sources/Core/core.c")

        let r = PackageResolver(products: ["Kit"], importedFolder: folder)
        XCTAssertEqual(r.modules.map(\.name), ["Kit_Help", "Core", "Kit"])
        XCTAssertEqual(r.missing, ["Net"])
        XCTAssertEqual(r.problems, [])
        let kit = try XCTUnwrap(r.modules.last)
        XCTAssertEqual(kit.swiftFiles, ["App/Kit/Sources/Kit/A.swift", "App/Kit/Sources/Kit/Sub/B.swift"])
        XCTAssertEqual(kit.resources, ["App/Kit/Sources/Kit/Res/data.json", "App/Kit/Sources/Kit/Res/en.lproj/words.strings", "App/Kit/Sources/Kit/Web"])
        XCTAssertEqual(kit.bundle, "Kit_Kit.bundle")
        XCTAssertEqual(kit.options.swiftDefines, ["A"])
        XCTAssertEqual(kit.options.upcomingFeatures, ["X"])
        XCTAssertEqual(kit.dependencies, ["Kit_Help", "Core"])
        XCTAssertEqual(r.modules[1].clangFiles, ["App/Core/Sources/Core/core.c"])

        let outside = PackageResolver(products: ["Esc"], importedFolder: folder)
        XCTAssertEqual(outside.modules, [])
        XCTAssertEqual(outside.problems, ["Core: the files for Esc are missing"])
    }

    func testPackageVersions() throws {
        XCTAssertTrue(PackageVersion("v1.10")! > PackageVersion("1.9.9")!)
        XCTAssertTrue(PackageVersion("2.0.0-beta.2")! < PackageVersion("2.0.0-beta.10")!)
        XCTAssertTrue(PackageVersion("2.0.0-beta.2")! < PackageVersion("2.0.0")!)
        XCTAssertNil(PackageVersion("release-5"))
        XCTAssertNil(PackageVersion("99999999999999999999.0.0"))
        func allowed(_ r: PackageRequirement) -> [String] { ["1.2.0", "1.2.9", "1.3.0", "2.0.0-beta.1", "2.0.0"].filter { r.allows(PackageVersion($0)!) } }
        XCTAssertEqual(allowed(.upToNextMajor("1.2.5")), ["1.2.9", "1.3.0"])
        XCTAssertEqual(allowed(.upToNextMinor("1.2.0")), ["1.2.0", "1.2.9"])
        XCTAssertEqual(allowed(.exact("2.0.0")), ["2.0.0"])

        let manifest = try PackageManifest(source: """
        var package = Package(name: "A", dependencies: [.package(url: "https://x.com/a", from: "1.0.0"), .package(url: "https://x.com/b", "1.0.0"..."2.0.0"),
            .package(url: "https://x.com/c", .upToNextMinor(from: "1.1.0")), .package(url: "https://x.com/d", branch: "main")])
        let local = Context.environment["LOCAL"] != nil
        if local { package.dependencies += [.package(path: "../e")] } else { package.dependencies += [.package(url: "https://x.com/e.git", exact: "3.0.0")] }
        """)
        XCTAssertEqual(manifest.packages.map(\.requirement), [.range(from: "1.0.0", to: "2.0.0"), .range(from: "1.0.0", to: "2.0.1"),
                                                              .range(from: "1.1.0", to: "1.2.0"), .branch("main"), .exact("3.0.0")])
    }

    func testPackageDownloads() throws {
        let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
        let refs = PackageDownloader.references(in: Data("001e# service=git-upload-pack\n0000015a\(a) HEAD\0caps here\n003d\(a) refs/tags/1.0.0\n0040\(b) refs/tags/1.0.0^{}\n003f\(a) refs/heads/main\n0000".utf8))
        XCTAssertEqual(refs, ["refs/tags/1.0.0": b, "refs/heads/main": a])
        XCTAssertEqual(PackageDownloader.Repository("git@github.com:Some/Kit.git")?.zip(a).absoluteString, "https://codeload.github.com/Some/Kit/zip/\(a)")
        XCTAssertEqual(PackageDownloader.Repository("https://gitlab.com/x/y/kit")?.zip(a).absoluteString, "https://gitlab.com/x/y/kit/-/archive/\(a)/kit-\(a).zip")
        for bad in ["https://github.com/a/../b", "file:///etc/x/y", "https://example.com/a/b", "https://me:pass@github.com/a/b"] {
            XCTAssertNil(PackageDownloader.Repository(bad), bad)
        }
        XCTAssertEqual(PackageDownload(location: "https://github.com/a/Kit.git").identity, "kit")
        XCTAssertEqual(PackageDownloader.describe(received: 0, expected: -1), "connecting")
        XCTAssertEqual(PackageDownloader.describe(received: 2_500_000, expected: -1), "2.5 MB")
        XCTAssertEqual(PackageDownloader.describe(received: 50_000_000, expected: 200_000_000), "25% of 200 MB")
        let kept = ["Info.plist", "ios-arm64/x.a", "ios-arm64_armv7/x.a", "ios-arm64_x86_64-simulator/x.a", "ios-arm64_x86_64-maccatalyst/x.a", "macos-arm64/x.a"]
            .filter { PackageDownloader.isUseful("Kit-1/L.xcframework/" + $0) }
        XCTAssertEqual(kept, ["Info.plist", "ios-arm64/x.a", "ios-arm64_armv7/x.a"])

        // Older versions of PocketBuild only kept what's for iPhones, so an Apple TV app needs those packages again.
        let half = PackageDownload(location: "https://github.com/a/Half", requirement: .exact("1.0.0"))
        try write("PocketBuild Packages/half/Package.swift", """
        let package = Package(name: "Half", products: [.library(name: "Half", targets: ["Half"])], targets: [.binaryTarget(name: "Half", path: "Half.xcframework")])
        """)
        try write("PocketBuild Packages/half/Half.xcframework/ios-arm64/x.a", "")
        try write("PocketBuild Packages/half/Half.xcframework/Info.plist", String(decoding: PropertyListSerialization.data(fromPropertyList: ["AvailableLibraries": [
            ["LibraryIdentifier": "ios-arm64", "SupportedPlatform": "ios"], ["LibraryIdentifier": "tvos-arm64", "SupportedPlatform": "tvos"],
        ]], format: .xml, options: 0), as: UTF8.self))
        XCTAssertEqual(PackageResolver(products: ["Half"], sources: [half], importedFolder: folder).downloads, [])
        Platform.$current.withValue(.appleTV) {
            let resolver = PackageResolver(products: ["Half"], sources: [half], importedFolder: folder)
            XCTAssertEqual(resolver.downloads, [half])
            XCTAssertEqual(resolver.missing, ["Half"])
        }
        try write("PocketBuild Packages/half/Half.xcframework/tvos-arm64/x.a", "")
        Platform.$current.withValue(.appleTV) {
            XCTAssertEqual(PackageResolver(products: ["Half"], sources: [half], importedFolder: folder).downloads, [])
        }

        // A project's own packages are asked for first, and then what they need.
        let net = PackageDownload(location: "https://github.com/a/Net.git", requirement: .exact("1.0.0"))
        XCTAssertEqual(PackageResolver(products: ["Net"], sources: [net], importedFolder: folder).downloads, [net])
        try write("PocketBuild Packages/net/Package.swift", """
        let package = Package(name: "Net", products: [.library(name: "Net", targets: ["Net"])],
            dependencies: [.package(url: "https://github.com/a/docs", from: "1.0.0"), .package(url: "https://github.com/a/core", from: "2.0.0")],
            targets: [.target(name: "Net", dependencies: [.product(name: "Core", package: "core"), "Bin"]),
                      .binaryTarget(name: "Bin", url: "https://example.com/bin.zip", checksum: "abc")])
        """)
        try write("PocketBuild Packages/net/Sources/Net/a.swift")
        let next = PackageResolver(products: ["Net"], sources: [net], importedFolder: folder)
        XCTAssertEqual(next.missing, ["Core", "Bin"])
        XCTAssertEqual(next.downloads, [
            PackageDownload(location: "https://github.com/a/core", requirement: .range(from: "2.0.0", to: "3.0.0")),
            PackageDownload(location: "https://example.com/bin.zip", libraryFolder: "PocketBuild Packages/net/Downloaded Bin", checksum: "abc"),
        ])
    }

    func testMetalCodeIsRedirected() {
        let source = "let a = device.makeDefaultLibrary()\n#Preview { A() }\n"
        XCTAssertEqual(BuildPlan.prepared(source, hasShaders: true)?.hasPrefix("let a = device.pocketBuildLibrary()\n"), true)
        XCTAssertEqual(BuildPlan.prepared(source)?.hasPrefix("let a = device.makeDefaultLibrary()\n"), true)
        XCTAssertNil(BuildPlan.prepared("// device.makeDefaultLibrary()", hasShaders: true))
    }

    func testPreviewsAreLeftOut() throws {
        let source = """
        // #Preview { in a comment }
        struct A { let text = "#Preview { }" }
        #Preview("One } name", traits: .landscapeLeft) {
            A(text: "}") // }
        }
        @available(iOS 18, *)
        #Preview { A() }
        struct B {}
        #PreviewSomething { }
        """
        let result = SourceScanner.removingPreviews(source)
        let lines = result.components(separatedBy: "\n"), before = source.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, before.count)
        XCTAssertEqual(lines[0...1], before[0...1])
        XCTAssertEqual(lines[2...6].map { $0.trimmingCharacters(in: .whitespaces) }, ["", "", "", "", ""])
        XCTAssertEqual(lines[7...8], before[7...8])
        XCTAssertNil(BuildPlan.prepared("struct A {}"))

        // The older kind of previews.
        let old = """
        struct A: View {}
        @available(iOS 15, *)
        @MainActor
        private struct A_Previews: PreviewProvider {
            static var previews: some View { A(text: "}").environment(sampleStore) }
        }
        struct B { }
        struct C_Previews : PreviewProvider { static let c = 1; static var previews: some View { B() } }
        struct D_Previews: PreviewProvider { static var previews: some View { B() } }
        let d = D_Previews.previews
        // struct E: PreviewProvider {
        """
        let left = try XCTUnwrap(BuildPlan.prepared(old)).components(separatedBy: "\n"), all = old.components(separatedBy: "\n")
        XCTAssertEqual(left.count, all.count)
        XCTAssertEqual(left[1...5].map { $0.trimmingCharacters(in: .whitespaces) }, ["", "", "", "", ""])
        XCTAssertEqual([left[0]] + left[6...], [all[0]] + all[6...])
        for broken in ["#Preview", "#Preview {", "#Preview(", "#Preview \"\"\"", "/* #Preview {}"] { _ = SourceScanner.removingPreviews(broken) }
    }

    func testSafeLinksCanBeKept() throws {
        func links(_ name: String, _ target: String) throws -> Bool {
            let place = folder.appendingPathComponent(UUID().uuidString)
            try ZipArchive.extract(zip(name: name, body: Array(target.utf8), mode: 0o120777), to: place, keepingLinks: true)
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: place.appendingPathComponent(name).path)) == target
        }
        XCTAssertTrue(try links("A.framework/A.tbd", "Versions/Current/A.tbd"))
        XCTAssertTrue(try links("a/b/c", "../../d"))
        for bad in ["/etc/passwd", "../../../etc", "x/../../../../etc", ""] { XCTAssertFalse(try links("a/b/c", bad), bad) }
    }
}
