import XCTest
@testable import ImporterBase
@testable import ImporterFiles
@testable import ImporterPictures
@testable import ImporterScripts
@testable import ProjectImporter
@testable import ProjectBuilder

final class BuilderTests: XCTestCase {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pbb-" + UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Examples/HelloPhone"), to: folder.appendingPathComponent("Hello"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func plan() throws -> BuildPlan {
        let project = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first)
        return try XCTUnwrap(ProjectImporter.plans(for: project, importedFolder: folder).first)
    }

    var miniSDK: URL { repo.appendingPathComponent("Engine/MiniSDK") }

    func testMissingSDKIsExplained() throws {
        try Data("import SwiftUI".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/App.swift"))
        XCTAssertEqual(ProjectBuilder.obstacle(for: try plan(), sdk: miniSDK)?.contains("needs SwiftUI"), true)
    }

    func testApplesSDKLeavesModulesToTheCompiler() throws {
        let sdk = folder.appendingPathComponent("Apple")
        var plan = try plan()
        plan.imports = ["SQLite3"]
        XCTAssertTrue(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("SQLite3") == true)
        try FileManager.default.createDirectory(at: sdk.appendingPathComponent("usr/include"), withIntermediateDirectories: true)
        XCTAssertFalse(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("SQLite3") == true)
        // A library that isn't Apple's has to come with the project.
        plan.settings["OTHER_LDFLAGS"] = "-lz -lmine"
        plan.settings["LIBRARY_SEARCH_PATHS"] = "\(folder!.path)/libs"
        try FileManager.default.createDirectory(at: sdk.appendingPathComponent("usr/lib"), withIntermediateDirectories: true)
        try Data().write(to: sdk.appendingPathComponent("usr/lib/libz.tbd"))
        XCTAssertTrue(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("libmine.a") == true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("libs"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("libs/libmine.a"))
        XCTAssertFalse(ProjectBuilder.obstacle(for: plan, sdk: sdk)?.contains("libmine.a") == true)
    }

    func testInstallsAnSDK() throws {
        func zip(_ canonicalName: String, _ root: String) throws -> Data {
            var zip = ZipWriter()
            let settings = ["Version": "26.5", "CanonicalName": canonicalName]
            try zip.add(root + "SDKSettings.plist", PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0))
            for path in ["usr/lib/swift/Swift.swiftmodule/arm64-apple-ios.swiftinterface", "usr/share/man/a.1"] {
                try zip.add(root + path, Data("x".utf8))
            }
            return try zip.finish()
        }
        let place = folder.appendingPathComponent("Support/SDK/iPhoneOS.sdk")
        let good = try zip("iphoneos26.5", "iPhoneOS.sdk/")
        let location = try XCTUnwrap(PhoneSDK.location(inZip: good))
        XCTAssertEqual(try PhoneSDK.install(zip: good, location: location, to: place).version, "26.5")
        let module = place.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: module.path), ["arm64-apple-ios.swiftinterface"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.appendingPathComponent("usr/share").path))
        // A wrong one is refused, and the good one stays.
        XCTAssertEqual(try PhoneSDK.platform(inZip: good, location: location), .iPhone)
        XCTAssertEqual(try PhoneSDK.platform(inZip: try zip("appletvos26.5", "A/AppleTVOS.sdk/"), location: "A/AppleTVOS.sdk/"), .appleTV)
        XCTAssertThrowsError(try PhoneSDK.platform(inZip: try zip("macosx26.5", "MacOSX.sdk/"), location: "MacOSX.sdk/"))
        XCTAssertEqual(PhoneSDK(folder: place)?.version, "26.5")
        var project = ZipWriter()
        try project.add("App/App.xcodeproj/project.pbxproj", Data("x".utf8))
        let zipped = try project.finish()
        XCTAssertNil(try PhoneSDK.location(inZip: zipped))
    }

    func testLanguageModes() {
        XCTAssertEqual(["5.0", "5.9", "6.0", "4.2", "4.0", ""].map(ProjectBuilder.languageMode), ["5", "5", "6", "4.2", "4", "5"])
    }

    /// Needs the local engine, a swift-frontend for this computer, and the output of Engine/build-stdlib.sh.
    /// Pods with the things that usually go wrong: headers in several folders, code without automatic memory,
    /// parts, and Swift and Objective-C that use each other.
    func testBuildsSwiftPods() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library), sdk = folder.appendingPathComponent("SDK")
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let tbd = sdk.appendingPathComponent("usr/lib/libobjc.tbd")
        let runtime = ["objc_retain", "objc_release", "objc_msgSendSuper2", "_objc_empty_cache", "objc_allocWithZone", "objc_opt_self", "objc_alloc_init", "objc_alloc",
                       "objc_autoreleaseReturnValue", "objc_retainAutoreleasedReturnValue", "OBJC_CLASS_$_NSObject", "OBJC_METACLASS_$_NSObject"].map { "'_\($0)'" }.joined(separator: ", ")
        try Data(String(contentsOf: tbd, encoding: .utf8).replacingOccurrences(of: "_objc_msgSend", with: runtime + ", _objc_msgSend").utf8).write(to: tbd)
        // Just enough of an SDK for Objective-C.
        try write("SDK/usr/include/module.modulemap", "module ObjectiveC [system] { header \"objc/objc.h\" export * }\n")
        try write("SDK/usr/include/objc/objc.h", "typedef signed char BOOL;\n")
        try write("SDK/usr/include/string.h", "#include <stddef.h>\nvoid *memcpy(void *, const void *, size_t);\n")
        try write("SDK/usr/include/stdint.h", "#pragma once\n" + ["8", "16", "32"].map { "typedef __INT\($0)_TYPE__ int\($0)_t;\ntypedef __UINT\($0)_TYPE__ uint\($0)_t;\ntypedef uint\($0)_t uint_least\($0)_t;\n" }.joined())
        for (name, header) in [("Foundation", """
            #include <objc/objc.h>
            typedef long NSInteger;
            __attribute__((objc_root_class)) @interface NSObject
            + (instancetype)alloc;
            - (instancetype)init;
            - (void)dealloc;
            - (instancetype)retain __attribute__((availability(swift, unavailable)));
            @end
            """), ("UIKit", "#import <Foundation/Foundation.h>\n")] {
            try write("SDK/System/Library/Frameworks/\(name).framework/Headers/\(name).h", header)
            try write("SDK/System/Library/Frameworks/\(name).framework/Modules/module.modulemap",
                      "framework module \(name) { umbrella header \"\(name).h\" export * module * { export * } }\n")
        }

        try write("Hello/Podfile", """
            platform :ios, '15.0'
            def shared
              pod 'Mixed', :path => 'Mixed'
            end
            target 'HelloSwift' do
              shared
              pod 'Old+Code/Extra', :path => './Old'
              pod 'OnlyForTests', :configurations => ['Debug']
            end
            post_install do |installer|
              installer.pods_project.targets.each do |target|
                puts target
              end
            end
            """)
        try write("Hello/Old/Old+Code.podspec", """
            version = '1.2'
            Pod::Spec.new do |s|
              s.name         = "Old+Code"
              s.version      = version
              s.description  = <<-DESC
                An end that isn't one: end
              DESC
              s.source       = { :git => "https://example.com/old.git", :tag => "v#{s.version}" }
              s.ios.deployment_target = '9.0'
              s.default_subspec = 'Core'
              s.requires_arc = false
              s.subspec 'Core' do |core|
                core.source_files = 'Classes/**/*.{h,m}'
                core.private_header_files = 'Classes/Secret/*.h'
                core.exclude_files = 'Classes/Broken/*'
              end
              s.subspec 'Extra' do |ss|
                ss.dependency 'Old+Code/Core'
                ss.source_files = 'Extra'
                ss.pod_target_xcconfig = { 'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) EXTRA=30' }
              end
            end
            """)
        try write("Hello/Old/Classes/Main/OldThing.h", "#import <UIKit/UIKit.h>\n#import \"OldKind.h\"\n@interface OldThing : NSObject\n- (OldKind)kind;\n@end\n")
        try write("Hello/Old/Classes/Kinds/OldKind.h", "typedef enum { OldKindOne = 1 } OldKind;\n")
        try write("Hello/Old/Classes/Secret/OldSecret.h", "@interface OldThing (Secret)\n- (void)secret;\n@end\n")
        // Uses a header in two ways, and memory by hand.
        try write("Hello/Old/Classes/Main/OldThing.m", """
            #import "OldThing.h"
            #import <Old_Code/OldKind.h>
            #import <Old_Code/OldSecret.h>
            @implementation OldThing
            - (OldKind)kind { [self retain]; return OldKindOne; }
            - (void)secret {}
            - (void)dealloc { [super dealloc]; }
            @end
            """)
        try write("Hello/Old/Classes/Broken/Broken.m", "this isn't code")
        try write("Hello/Old/Extra/OldExtra.h", "#import <Foundation/Foundation.h>\nNSInteger OldExtraNumber(void);\n")
        try write("Hello/Old/Extra/OldExtra.m", "#import \"OldExtra.h\"\nNSInteger OldExtraNumber(void) { return EXTRA; }\n")

        try write("Hello/Mixed/Mixed.podspec", """
            Pod::Spec.new do |s|
              s.name = 'Mixed'
              s.version = '0.1'
              s.platform = :ios, '12.0'
              s.swift_versions = ['5.0', '5.9']
              s.source_files = ['Sources/**/*.swift', 'Sources/**/*.{h,m}']
              s.dependency 'Old+Code', '~> 1.0'
            end
            """)
        try write("Hello/Mixed/Sources/MixedHelper.h", "#import <Old_Code/OldThing.h>\n@interface MixedHelper : NSObject\n- (NSInteger)number;\n@end\n")
        try write("Hello/Mixed/Sources/MixedHelper.m", """
            #import "MixedHelper.h"
            #import <Mixed/Mixed-Swift.h>
            @implementation MixedHelper
            - (NSInteger)number { return [[[OldThing alloc] init] kind] + [[[Counter alloc] init] five]; }
            @end
            """)
        try write("Hello/Mixed/Sources/Counter.swift", """
            import Foundation
            import Old_Code
            @objc(Counter) public class Counter: NSObject {
                @objc public func five() -> Int { 5 }
                @objc public func helper() -> MixedHelper { MixedHelper() }
                public static func total() -> Int { MixedHelper().number() + OldExtraNumber() }
            }
            """)
        let message = folder.appendingPathComponent("Hello/HelloSwift/Message.swift")
        try Data(("import Mixed\nimport Old_Code\n" + String(contentsOf: message, encoding: .utf8)
            .replacingOccurrences(of: "Swift works!", with: "\\(Counter.total() + Int(OldThing().kind().rawValue)) works!")).utf8).write(to: message)

        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        let plan = try plan()
        XCTAssertEqual(plan.issues.filter { $0.level == .blocked }, [])
        XCTAssertEqual(plan.frameworks.map(\.target), ["Old+Code", "Mixed"])
        final class Text: @unchecked Sendable { var value = "" }
        let text = Text()
        try? builder.build(plan, importedFolder: folder, scratch: folder.appendingPathComponent("scratch"), output: folder.appendingPathComponent("Hello.ipa")) { text.value += $0 }
        XCTAssertTrue(text.value.contains("Done in"), text.value)
    }

    /// An app for an older iOS that uses Span has to have a part of Swift inside it.
    func testAddsPartsOfSwift() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library), sdk = folder.appendingPathComponent("SDK")
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        // Apple's SDK says where these were before iOS 26.
        let tbd = sdk.appendingPathComponent("usr/lib/swift/libswiftCore.tbd"), text = try String(contentsOf: tbd, encoding: .utf8)
        let moved = ["_$ss4SpanVMa", "_$ss4SpanVMn"].map { "\"$ld$previous$@rpath/libswiftCompatibilitySpan.dylib$$2$1.0$26.0$\($0)$\"," }.joined()
        XCTAssertTrue(text.contains("\"_$ss4SpanVMa\""))
        try Data(text.replacingOccurrences(of: "\"_$ss4SpanVMa\"", with: moved + "\"_$ss4SpanVMa\"").utf8).write(to: tbd)
        let code = folder.appendingPathComponent("Hello/HelloSwift/Message.swift")
        try Data((String(contentsOf: code, encoding: .utf8) + """

            @inline(never) @_optimize(none) func size<T: ~Copyable & ~Escapable>(_ value: borrowing T) -> Int { MemoryLayout<T>.size }
            public func usesSpan(_ values: UnsafeBufferPointer<Int>) -> Int { size(Span(_unsafeElements: values)) }

            """).utf8).write(to: code)
        var builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> (log: String, files: [String]) {
            let text = Text(), ipa = folder.appendingPathComponent("Hello.ipa"), out = folder.appendingPathComponent("out")
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: folder.appendingPathComponent("scratch"), output: ipa) { text.value += $0 }
            } catch { return (text.value + "FAILED: \(error)", []) }
            try? files.removeItem(at: out)
            try ZipArchive.extract(Data(contentsOf: ipa), to: out)
            return (text.value, try files.subpathsOfDirectory(atPath: out.path))
        }
        let name = "libswiftCompatibilitySpan.dylib"
        var result = try build()
        XCTAssertTrue(result.log.contains("WARNING: program needs \(name), which isn't in the app"), result.log)
        builder.swiftLibraries = folder.appendingPathComponent("Parts")
        try files.createDirectory(at: folder.appendingPathComponent("Parts"), withIntermediateDirectories: true)
        try Data("library".utf8).write(to: folder.appendingPathComponent("Parts/" + name))
        result = try build()
        XCTAssertTrue(result.log.contains("Adding \(name)") && !result.log.contains("WARNING"), result.log)
        XCTAssertTrue(result.files.contains("Payload/HelloSwift.app/Frameworks/" + name), "\(result.files)")
        let program = try Data(contentsOf: folder.appendingPathComponent("out/Payload/HelloSwift.app/HelloSwift"))
        XCTAssertNotNil(program.range(of: Data("/usr/lib/swift\0".utf8)))
        XCTAssertNotNil(program.range(of: Data("@executable_path/Frameworks\0".utf8)))
    }

    func testProjectsWithoutMinimumOS() {
        var plan = BuildPlan(project: "A", target: "A", bundleID: "a", minimumOS: "", swiftVersion: "6.0"), part = plan
        part.minimumOS = "17.0"
        plan.extensions = [part, plan]
        func versions(_ sdk: String?, _ phone: String?) -> [String] {
            let result = ProjectBuilder.settingMinimumOS(of: plan, sdk: sdk, phone: phone)
            return [result.minimumOS] + result.extensions.map(\.minimumOS)
        }
        XCTAssertEqual(versions("26.5", "27.3"), ["26.5", "17.0", "26.5"])
        XCTAssertEqual(versions("26.5", "26.4"), ["26.4", "17.0", "26.4"])
        XCTAssertEqual(versions(nil, nil), ["15.0", "17.0", "15.0"])
        XCTAssertEqual(ProjectBuilder.settingMinimumOS(of: part, sdk: "26.5", phone: "27.3").minimumOS, "17.0")
    }

    /// Some packages keep private headers next to the public ones, and the main header leaves them out.
    func testPrivateHeadersOfPackages() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        for path in ["SDK/usr/include", "Kit/include"] { try files.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true) }
        for (path, text) in [
            ("Kit/include/Kit.h", "#import \"Counter.h\"\n"),
            ("Kit/include/Counter.h", "#pragma once\n__attribute__((objc_root_class)) @interface Counter\n+ (int)count;\n@end\n"),
            ("Kit/include/Inner.h", "#import \"Counter.h\"\n@interface Counter (Inner)\n+ (int)inner;\n@end\n"),
            ("Kit/Counter.m", "#import \"Counter.h\"\n#import \"Inner.h\"\n@implementation Counter\n+ (int)count { return [self inner]; }\n@end\n"),
        ] { try Data(text.utf8).write(to: folder.appendingPathComponent(path)) }
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: URL(fileURLWithPath: library).appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        var module = PackageModule(name: "Kit", package: "Kit", folder: "Kit")
        (module.clangFiles, module.headers) = (["Kit/Counter.m"], "Kit/include")
        let kit = module
        var log = "", failed = ""
        try await ProjectBuilder.runWithLargeStack {
            var products = Products()
            do { try builder.build(kit, minimumOS: "15.0", url: { folder.appendingPathComponent($0) }, scratch: folder.appendingPathComponent("scratch"), products: &products) { log += $0 } }
            catch { failed = "\(error)" }
        }
        XCTAssertEqual(failed, "", log)
    }

    /// The pictures and colors of a package are in its own bundle, where iOS can't find them by name without help.
    func testPackageAssets() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library), sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        // These stand in for the ones in Apple's SDK.
        try write("Foundation/a.swift", """
        public struct URL { public func appendingPathComponent(_ name: String) -> URL { self } }
        public struct Data { public init(contentsOf: URL) throws {} }
        public final class Bundle: Sendable {
            public static let main = Bundle()
            public init() {}
            public init?(url: URL) {}
            public var resourceURL: URL? { nil }
            public func path(forResource: String, ofType: String) -> String? { nil }
        }
        """)
        try write("UIKit/a.swift", """
        @_exported import Foundation
        public enum UIUserInterfaceStyle { case light, dark }
        public struct ColorResource: Hashable { public init(name: String, bundle: Bundle) {} }
        public struct ImageResource: Hashable, Sendable { public init(name: String, bundle: Bundle) {} }
        public class UITraitCollection { public var userInterfaceStyle = UIUserInterfaceStyle.dark }
        public final class UIColor: Sendable {
            public init(red: Double, green: Double, blue: Double, alpha: Double) {}
            public init(dynamicProvider: @escaping @Sendable (UITraitCollection) -> UIColor) {}
            public init?(named: String, in: Bundle?, compatibleWith: UITraitCollection?) { return nil }
            public static var systemRed: UIColor { clear }
            public static var clear: UIColor { UIColor(red: 0, green: 0, blue: 0, alpha: 0) }
        }
        public class UIImage {
            public init() {}
            public init?(named: String, in: Bundle?, compatibleWith: UITraitCollection?) { return nil }
            public init?(contentsOfFile: String) { return nil }
        }
        """)
        try write("SwiftUI/a.swift", """
        @_exported import UIKit
        public protocol ShapeStyle {}
        public struct Color: ShapeStyle {
            @available(*, unavailable, message: "This doesn't find anything") public init(_ name: String, bundle: Bundle? = nil) {}
            public init(_ color: UIColor) {}
        }
        public struct Image {
            @available(*, unavailable, message: "This doesn't find anything") public init(_ name: String, bundle: Bundle? = nil) {}
            public init(uiImage: UIImage) {}
            @available(iOS 17.0, *) @available(*, unavailable, message: "This doesn't find anything") public init(_ resource: ImageResource) {}
        }
        public struct LocalizedStringKey {}
        public struct Text { public init(_ key: LocalizedStringKey) {}; public init<S: StringProtocol>(_ text: S) {} }
        public struct Label<Title, Icon> { public init(title: () -> Title, icon: () -> Icon) {} }
        """)
        try write("Kit/Assets.xcassets/box/Contents.json", #"{"properties":{"provides-namespace":true}}"#)
        try write("Kit/Assets.xcassets/box/Lid.imageset/Contents.json", #"{"images":[{"filename":"a.png","idiom":"universal"}],"properties":{"template-rendering-intent":"template"}}"#)
        try write("Kit/Assets.xcassets/box/Lid.imageset/a.png", "x")
        try write("Kit/Assets.xcassets/box/Sky.colorset/Contents.json", #"{"colors":[{"idiom":"universal","color":{"components":{"red":"1.0","green":"0.0","blue":"0.0"}}}]}"#)
        try write("Kit/Assets.xcassets/Alert.colorset/Contents.json", #"{"colors":[{"idiom":"universal","color":{"platform":"ios","reference":"systemRedColor"}}]}"#)
        try write("Kit/Assets.xcassets/Words.dataset/Contents.json", #"{"data":[{"filename":"a.json"}]}"#)
        try write("Kit/Assets.xcassets/Words.dataset/a.json", "[]")
        try write("Kit/Kit.swift", """
        import SwiftUI
        public struct Box {
            public static let boxSky = Color("box/Sky", bundle: .module)
            public init(lid: Image = Image("box/Lid")) { _ = Image("box/Lid", bundle: .module) }
            @inlinable public static func plain() -> Image { Image("box/Lid", bundle: nil) }
        }
        @available(iOS 17.0, *) func resource() -> Image { Image(.boxLid) }
        """)
        try write("UIKitKit/Kit.swift", "import UIKit\npublic func lid() -> UIImage { .boxLid }\nlet words = NSDataAsset(name: \"Words\", bundle: .module)?.data\n")
        try write("User/User.swift", "import Kit\nimport SwiftUI\npublic func use() -> (Box, Image) { (Box(), Box.plain()) }\n")

        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        var modules: [PackageModule] = []
        try write("MainKit/Kit.swift", "import SwiftUI\nnonisolated enum Theme { static var words: Data? { NSDataAsset(name: \"Words\", bundle: .module)?.data }\n static var sky: Color { Color(\"box/Sky\") }\n static var lid: Image { Image(\"box/Lid\", bundle: .module) } }\n")
        for name in ["Foundation", "UIKit", "SwiftUI", "Kit", "UIKitKit", "MainKit", "User"] {
            var module = PackageModule(name: name, package: "Kit", folder: name)
            module.swiftFiles = [try XCTUnwrap(files.contentsOfDirectory(atPath: folder.appendingPathComponent(name).path).filter { $0.hasSuffix(".swift") }.map { "\(name)/\($0)" }.first)]
            if name.hasSuffix("Kit"), name != "UIKit" { (module.resources, module.bundle) = (["Kit/Assets.xcassets"], "Kit_\(name).bundle") }
            // Newer projects run everything on the main thread unless it says otherwise.
            if name == "MainKit" { (module.options.isOnMainActor, module.language) = (true, "6") }
            modules.append(module)
        }
        let all = modules
        var log = "", failed = ""
        try await ProjectBuilder.runWithLargeStack {
            var products = Products()
            for module in all {
                do { try builder.build(module, minimumOS: "15.0", url: { folder.appendingPathComponent($0) }, scratch: folder.appendingPathComponent("scratch"), products: &products) { log += $0 } }
                catch { failed += "\(error) "; break }
            }
            XCTAssertEqual(products.objects.filter { $0.hasSuffix("colors.o") }.count, 3)
        }
        XCTAssertEqual(failed, "", log)
        let code = try String(contentsOf: folder.appendingPathComponent("scratch/Packages/Kit/PocketBuildColors.c"), encoding: .utf8)
        XCTAssertTrue(code.contains("const char *own = \"Kit\\137Kit\\056bundle\";") && code.contains("{ \"box\\057Lid\", 1, 0 },"), code)
    }

    /// Some projects need a library that a script makes on a computer.
    func testBuildsWithoutAMissingLibrary() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        let sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        try files.createDirectory(at: sdk.appendingPathComponent("usr/include"), withIntermediateDirectories: true)
        try Data("char *GhostText(const char *text);\nvoid GhostStop(void);\n".utf8).write(to: folder.appendingPathComponent("Hello/Ghost.h"))
        let project = folder.appendingPathComponent("Hello/HelloSwift.xcodeproj/project.pbxproj"), code = folder.appendingPathComponent("Hello/HelloSwift/Message.swift")
        try Data(String(contentsOf: project, encoding: .utf8).replacingOccurrences(of: "SWIFT_VERSION = 5.0;",
            with: #"SWIFT_VERSION = 5.0; SWIFT_OBJC_BRIDGING_HEADER = Ghost.h; LIBRARY_SEARCH_PATHS = "$(SRCROOT)/build";"#)
            .replacingOccurrences(of: "-framework UIKit -framework", with: "-lghost -framework UIKit -framework")
            // Also a project for an iOS from before Swift was part of it.
            .replacingOccurrences(of: "IPHONEOS_DEPLOYMENT_TARGET = 17.0", with: "IPHONEOS_DEPLOYMENT_TARGET = 11.4").utf8).write(to: project)
        XCTAssertEqual(try plan().minimumOS, "12.2")
        XCTAssertTrue(try plan().issues.contains { $0.level == .note && $0.detail.contains("iOS 11.4") })
        let old = try String(contentsOf: code, encoding: .utf8)
        try Data((old + "\npublic func usesGhost() -> Bool { GhostStop(); return GhostText(\"a\") == nil }\n").utf8).write(to: code)
        var builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> String {
            let text = Text()
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: folder.appendingPathComponent("scratch"), output: folder.appendingPathComponent("Hello.ipa")) { text.value += $0 }
            } catch { return text.value + "FAILED: \(error)" }
            return text.value
        }
        XCTAssertEqual(ProjectBuilder.missingLibraries(for: try plan(), sdk: sdk), ["ghost"])
        XCTAssertTrue(ProjectBuilder.obstacle(for: try plan(), sdk: sdk)?.contains("libghost.a isn't in the project") == true)
        XCTAssertNil(ProjectBuilder.obstacle(for: try plan(), sdk: sdk, leavingOut: ["ghost"]))
        XCTAssertTrue(try build().contains("FAILED"))
        builder.leftOutLibraries = ["ghost"]
        var log = try build()
        XCTAssertTrue(log.contains("Built WITHOUT libghost. These functions do nothing, so what needs them won't work: GhostStop, GhostText\n") && log.contains("Done in"), log)
        // Something that's missing for another reason is still an error.
        try Data((old + "\n@_silgen_name(\"typo\") func typo()\npublic func usesTypo() { typo(); GhostStop() }\n").utf8).write(to: code)
        log = try build()
        XCTAssertTrue(log.contains("FAILED") && log.contains("typo"), log)
        // With the library there, nothing is left out.
        try files.createDirectory(at: folder.appendingPathComponent("Hello/build"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("Hello/build/libghost.a"))
        XCTAssertEqual(ProjectBuilder.missingLibraries(for: try plan(), sdk: sdk), [])
    }

    func testBuildsSwift() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        let sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        let output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> String {
            let text = Text()
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        var log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        if let keep = environment["KEEP_IPA"] {
            try? files.removeItem(atPath: keep)
            try files.copyItem(atPath: output.path, toPath: keep)
        }
        // Checking for a newer iOS needs a function that Xcode normally adds to apps.
        let message = try String(contentsOf: repo.appendingPathComponent("Examples/HelloSwift/HelloSwift/Message.swift"), encoding: .utf8)
            .replacingOccurrences(of: "    var i = 0\n", with: "    var i = 0\n    if #available(iOS 18, *) { buffer[0] = 65 }\n")
        XCTAssertTrue(message.contains("#available"))
        try Data((message + "\n#Preview { Missing() }\n").utf8).write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // Apple's SDK says its version, and only comes with a text description of each module, sometimes just for arm64e.
        let module = sdk.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        let interface = try String(contentsOf: module.appendingPathComponent("arm64-apple-ios.swiftinterface"), encoding: .utf8)
        try files.removeItem(at: module)
        try files.createDirectory(at: module, withIntermediateDirectories: true)
        try Data(interface.replacingOccurrences(of: "-target arm64-", with: "-target arm64e-").utf8)
            .write(to: module.appendingPathComponent("arm64e-apple-ios.swiftinterface"))
        try Data(#"{"CanonicalName":"iphoneos26.5","Version":"26.5","MaximumDeploymentTarget":"26.5.99","SupportedTargets":{}}"#.utf8)
            .write(to: sdk.appendingPathComponent("SDKSettings.json"))
        try PropertyListSerialization.data(fromPropertyList: ["Version": "26.5", "CanonicalName": "iphoneos26.5"], format: .xml, options: 0)
            .write(to: sdk.appendingPathComponent("SDKSettings.plist"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // PhotosPicker is in a module that's only loaded when an app uses both PhotosUI and SwiftUI.
        let frameworks = sdk.appendingPathComponent("System/Library/Frameworks")
        func addModule(_ name: String, _ code: String) throws {
            let folder = frameworks.appendingPathComponent("\(name).framework/Modules/\(name).swiftmodule")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("""
            // swift-interface-format-version: 1.0
            // swift-compiler-version: Swift version 6.4
            // swift-module-flags: -target arm64e-apple-ios17.0 -module-name \(name) -enable-library-evolution -swift-version 5 -O \
            -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import
            import Swift
            \(code)
            """.utf8).write(to: folder.appendingPathComponent("arm64e-apple-ios.swiftinterface"))
        }
        try addModule("Screens", "")
        try addModule("Pictures", "")
        try addModule("_Pictures_Screens", "@_exported import Pictures\n@_alwaysEmitIntoClient public func picker() -> Int { return 5 }")
        let combined = frameworks.appendingPathComponent("Pictures.framework/Modules/Pictures.swiftcrossimport")
        try files.createDirectory(at: combined, withIntermediateDirectories: true)
        try Data("---\nversion: 1\nmodules:\n- name: _Pictures_Screens\n".utf8).write(to: combined.appendingPathComponent("Screens.swiftoverlay"))
        try Data(("import Pictures\nimport Screens\n" + message.replacingOccurrences(of: "= 65 }", with: "= CChar(picker()) }")).utf8)
            .write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        // @Entry comes from SwiftUI, but the code behind it is PocketBuild's. This only works with the macro libraries next to the engine.
        try addModule("SwiftUI", """
        public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }
        public struct EnvironmentValues { public subscript<K>(key: K.Type) -> K.Value where K : SwiftUI.EnvironmentKey { get set } }
        @attached(accessor) @attached(peer, names: prefixed(__Key_)) public macro Entry() = #externalMacro(module: "SwiftUIMacros", type: "EntryMacro")
        """)
        try Data(("import SwiftUI\nextension EnvironmentValues { @Entry var size = 5 }\n" + message).utf8)
            .write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        try Data("func broken() -> Int { return \"text\" }".utf8).write(to: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"))
        log = try build()
        XCTAssertTrue(log.contains("Hello/HelloSwift/Message.swift:1:31: error: cannot convert return expression"), log)
        XCTAssertTrue(log.contains("FAILED: The Swift code didn't compile"), log)
    }

    /// Also needs the output of Engine/MacroKit/build.sh, and the libraries from Engine/MacroServer and Engine/MacroLinker next to the engine.
    func testMakesMacrosOfPackages() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"], let kit = environment["MACRO_KIT"] else {
            throw XCTSkip("The tools for macros aren't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let projectFile = folder.appendingPathComponent("Hello/HelloSwift.xcodeproj/project.pbxproj")
        try Data(String(contentsOf: projectFile, encoding: .utf8)
            .replacingOccurrences(of: "dependencies = ();", with: "dependencies = (); packageProductDependencies = (KIT, );")
            .replacingOccurrences(of: "objects = {", with: "objects = { KIT = { isa = XCSwiftPackageProductDependency; productName = Kit; };").utf8).write(to: projectFile)
        try write("Hello/Kit/Package.swift", """
        let package = Package(name: "Kit", products: [.library(name: "Kit", targets: ["Kit"])], dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax", from: "600.0.0")], targets: [
            .target(name: "Kit", dependencies: ["KitMacros"]), .target(name: "Words"),
            .macro(name: "KitMacros", dependencies: ["Words", .product(name: "SwiftSyntaxMacros", package: "swift-syntax"), .product(name: "SwiftCompilerPlugin", package: "swift-syntax")])])
        """)
        try write("Hello/Kit/Sources/Kit/Kit.swift", """
        @freestanding(expression) public macro length(_ text: StaticString) -> Int = #externalMacro(module: "KitMacros", type: "Length")
        @attached(member, names: arbitrary) public macro Names() = #externalMacro(module: "KitMacros", type: "Names")
        @Names public enum Two { case one, two }
        public let four = #length("four")
        """)
        try write("Hello/Kit/Sources/Words/Words.swift", "public func count(_ text: String) -> Int { text.count }")
        let plugin = """
        import Foundation
        import SwiftCompilerPlugin
        import SwiftSyntax
        import SwiftSyntaxMacros
        import Words

        struct Length: ExpressionMacro {
            static func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) throws -> ExprSyntax {
                guard let text = node.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { throw Problem.noText }
                return "\\(raw: count(text.trimmingCharacters(in: .whitespaces)))"
            }
        }
        struct Names: MemberMacro {
            static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax, conformingTo protocols: [TypeSyntax],
                                  in context: some MacroExpansionContext) throws -> [DeclSyntax] {
                guard declaration.is(EnumDeclSyntax.self) else { throw Problem.noEnum }
                let names = declaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\\.elements).map(\\.name.text)
                return names.map { "public static let \\(raw: $0)Name: StaticString = \\"\\(raw: $0.capitalized)\\"" }
            }
        }
        enum Problem: Error, CustomStringConvertible {
            case noText, noEnum
            var description: String { self == .noText ? "It needs a text" : "It only works on an enum" }
        }
        @main struct Plugin: CompilerPlugin { let providingMacros: [Macro.Type] = [Length.self, Names.self] }
        """
        try write("Hello/Kit/Sources/KitMacros/Plugin.swift", plugin)
        try write("Hello/HelloSwift/Extra.swift", """
        import Kit
        let checks: [Int] = [#length(" abc "), four]
        let names: [StaticString] = [Two.oneName, Two.twoName]
        """)
        MacroKit.folder = folder.appendingPathComponent("Tools")
        defer { MacroKit.folder = nil }
        try files.createDirectory(at: folder.appendingPathComponent("Tools"), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: XCTUnwrap(MacroKit.place), withDestinationURL: URL(fileURLWithPath: kit))
        let sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        var builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        let store = folder.appendingPathComponent("Made")
        builder.macroFolder = store
        let output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> String {
            let text = Text()
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        var log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        XCTAssertTrue(log.contains("Macro KitMacros (1 of 1)"), log)
        let program = try Data(contentsOf: scratch.appendingPathComponent("program"))
        for text in ["One", "Two"] { XCTAssertNotNil(program.range(of: Data((text + "\0").utf8)), text) }
        // Nothing of the macro goes in the app, and the next project with the same one doesn't make it again.
        XCTAssertNil(program.range(of: Data("It only works on an enum".utf8)))
        log = try build()
        XCTAssertTrue(log.contains("Done in") && !log.contains("Macro KitMacros"), log)
        // What a macro says about wrong code has the place in the project.
        try write("Hello/HelloSwift/Wrong.swift", "import Kit\n@Names struct Wrong {}")
        log = try build()
        XCTAssertTrue(log.contains("Hello/HelloSwift/Wrong.swift:2:1: error: It only works on an enum"), log)
        try files.removeItem(at: folder.appendingPathComponent("Hello/HelloSwift/Wrong.swift"))
        // A new version of a macro is another macro.
        try write("Hello/Kit/Sources/KitMacros/Plugin.swift", plugin.replacingOccurrences(of: "$0.capitalized", with: "$0.uppercased()"))
        log = try build()
        XCTAssertTrue(log.contains("Done in") && log.contains("Macro KitMacros"), log)
        XCTAssertNotNil(try Data(contentsOf: scratch.appendingPathComponent("program")).range(of: Data("TWO\0".utf8)))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: store.path).count, 2)
        ProjectBuilder.trimMacros(in: store, keeping: 1, limit: 0)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: store.path).count, 1)
        // One that crashes stops the build with an explanation, and not PocketBuild.
        try write("Hello/Kit/Sources/KitMacros/Plugin.swift", plugin.replacingOccurrences(of: "throw Problem.noText", with: "fatalError()").replacingOccurrences(of: "guard let text", with: "guard false, let text"))
        log = try build()
        XCTAssertTrue(log.contains("Hello/Kit/Sources/Kit/Kit.swift:4:19: error: The macro KitMacros stopped") && log.contains("FAILED"), log)
    }

    /// The same project for both, with an SDK for Apple TVs that's made from the small one for iPhones.
    func testBuildsForAppleTV() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        let projectFile = folder.appendingPathComponent("Hello/HelloSwift.xcodeproj/project.pbxproj")
        try Data(String(contentsOf: projectFile, encoding: .utf8)
            .replacingOccurrences(of: "SDKROOT = iphoneos;", with: #"SDKROOT = auto; SUPPORTED_PLATFORMS = "appletvos appletvsimulator iphoneos iphonesimulator"; TVOS_DEPLOYMENT_TARGET = 18.0; "OTHER_SWIFT_FLAGS[sdk=appletvos*]" = "-D ON_TV"; "#).utf8).write(to: projectFile)
        try Data("""
        #if os(tvOS) && !ON_TV || !os(tvOS) && ON_TV
        #error("Wrong settings")
        #endif
        public func newer() -> Int { if #available(iOS 26, tvOS 26, *) { return 1 }; return 2 }
        """.utf8).write(to: folder.appendingPathComponent("Hello/HelloSwift/Newer.swift"))
        let phone = folder.appendingPathComponent("Phone"), tv = folder.appendingPathComponent("TV")
        try files.copyItem(at: miniSDK, to: phone)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: phone.appendingPathComponent("usr/lib/swift"))
        try files.copyItem(at: phone, to: tv)
        let all = files.enumerator(at: tv, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for file in all where file.pathExtension == "tbd" {
            try Data(String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "arm64-ios", with: "arm64-tvos").utf8).write(to: file)
        }
        let module = tv.appendingPathComponent("usr/lib/swift/Swift.swiftmodule")
        try Data(String(contentsOf: module.appendingPathComponent("arm64-apple-ios.swiftinterface"), encoding: .utf8)
            .replacingOccurrences(of: "-target arm64-apple-ios", with: "-target arm64-apple-tvos").utf8).write(to: module.appendingPathComponent("arm64-apple-tvos.swiftinterface"))
        for type in ["swiftinterface", "swiftmodule"] { try files.removeItem(at: module.appendingPathComponent("arm64-apple-ios." + type)) }
        let project = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first), plans = try ProjectImporter.plans(for: project, importedFolder: folder)
        XCTAssertEqual(plans.map(\.platform), [.iPhone, .appleTV])
        XCTAssertEqual(plans.map(\.minimumOS), ["17.0", "18.0"])
        for plan in plans {
            let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: plan.platform == .iPhone ? phone : tv,
                                         swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
            let output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
            final class Text: @unchecked Sendable { var value = "" }
            let text = Text()
            do {
                try builder.build(plan, importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
            } catch { text.value += "FAILED: \(error)" }
            XCTAssertTrue(text.value.contains("Done in") && !text.value.contains("warning"), text.value)
            XCTAssertNoThrow(try IPAPackager.checkProgram(try Data(contentsOf: scratch.appendingPathComponent("program")), for: plan.platform))
            let unpacked = folder.appendingPathComponent(plan.platform.name)
            try ZipArchive.extract(Data(contentsOf: output), to: unpacked)
            let info = try XCTUnwrap(NSDictionary(contentsOf: unpacked.appendingPathComponent("Payload/HelloSwift.app/Info.plist")) as? [String: Any])
            XCTAssertEqual(info["UIDeviceFamily"] as? [Int], plan.platform == .iPhone ? [1] : [3])
            XCTAssertEqual(info["CFBundleSupportedPlatforms"] as? [String], [plan.platform == .iPhone ? "iPhoneOS" : "AppleTVOS"])
            XCTAssertEqual(info["MinimumOSVersion"] as? String, plan.minimumOS)
        }
    }

    func testSystemMessagesAreLeftOut() {
        let noise = "2026-12-28 15:32:15.073 PocketBuild[10511:805606] IAPAppRegisterClient: capabilities 0x8020\n"
        let real = "a.swift:1:2: error: wrong [see note]\n    let x = 1\n        ^\n"
        XCTAssertEqual(ProjectBuilder.withoutSystemMessages(noise + real + noise), real)
        XCTAssertEqual(ProjectBuilder.withoutSystemMessages(noise), "")
    }

    func testSwiftSettings() {
        XCTAssertEqual(ProjectBuilder.swiftSettings([:], language: "5"), [])
        XCTAssertEqual(ProjectBuilder.swiftSettings(["SWIFT_APPROACHABLE_CONCURRENCY": "YES", "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor", "SWIFT_UPCOMING_FEATURE_INFER_ISOLATED_CONFORMANCES": "NO",
                                                     "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY": "YES", "SWIFT_UPCOMING_FEATURE_EXISTENTIAL_ANY": "NO", "SWIFT_UPCOMING_FEATURE_IMPORT_OBJC_FORWARD_DECLS": "YES"], language: "6"),
                       ["-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "MemberImportVisibility", "-default-isolation", "MainActor"])
        XCTAssertEqual(ProjectBuilder.swiftSettings(["SWIFT_APPROACHABLE_CONCURRENCY": "YES"], language: "5").count, 10)
        XCTAssertEqual(ProjectBuilder.swiftSettings(["OTHER_SWIFT_FLAGS": "-Xfrontend -enable-experimental-feature -Xfrontend Extern -DX"], language: "5"), ["-enable-experimental-feature", "Extern"])
    }

    func testMinimumOfPackages() {
        func least(_ own: String?, _ app: String, _ needs: [String] = []) -> String {
            var module = PackageModule(name: "A", package: "a")
            (module.minimumOS, module.dependencies) = (own, needs)
            return ProjectBuilder.minimumOS(of: module, app: app, made: ["New": "16.0"])
        }
        XCTAssertEqual([least(nil, "17.0"), least("13.0", "17.0"), least("16.4", "17.0"), least("18.0", "17.0"), least("13.0", "14.0"), least("13.0", "17.0", ["New", "Other"])],
                       ["15.0", "15.0", "16.4", "17.0", "14.0", "16.0"])
    }

    func testLinkerFlags() {
        XCTAssertEqual(ProjectBuilder.linkerFlags("-framework UIKit -ObjC -lz -Xlinker x -weak_framework MapKit -framework"),
                       ["-framework", "UIKit", "-ObjC", "-lz", "-weak_framework", "MapKit"])
        XCTAssertEqual(ProjectBuilder.words(#"a "b c" d\ e ''"#), ["a", "b c", "d e", ""])
    }

    /// An app and an extension that both use a framework, and one that doesn't compile.
    func testBuildsExtensions() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let projectFile = "Hello/HelloSwift.xcodeproj/project.pbxproj"
        var project = try String(contentsOf: folder.appendingPathComponent(projectFile), encoding: .utf8)
        func target(_ name: String, _ type: String, _ dependencies: String, _ settings: String) -> String {
            """
            \(name) = { isa = PBXNativeTarget; name = \(name); productType = "com.apple.product-type.\(type)"; buildConfigurationList = \(name)L;
                fileSystemSynchronizedGroups = (\(name)F, ); dependencies = (\(dependencies)); };
            \(name)F = { isa = PBXFileSystemSynchronizedRootGroup; path = \(name); sourceTree = "<group>"; };
            \(name)D = { isa = PBXTargetDependency; target = \(name); };
            \(name)L = { isa = XCConfigurationList; buildConfigurations = (\(name)C, ); };
            \(name)C = { isa = XCBuildConfiguration; name = Release; buildSettings = { SWIFT_VERSION = 5.0; GENERATE_INFOPLIST_FILE = YES; \(settings) }; };

            """
        }
        for (old, new) in [
            ("dependencies = ();", "dependencies = (CoreD, GoodD, BadD, KitD, );"),
            ("targets = (", "targets = (Core, AppIntents, Good, Bad, Kit, "),
            ("children = (A00000000000000000000003, ", "children = (A00000000000000000000003, CoreF, AppIntentsF, GoodF, BadF, KitF, "),
            ("objects = {", "objects = { " + target("Core", "framework", "", "") + target("AppIntents", "framework", "", "") + target("Good", "app-extension", "CoreD, AppIntentsD, ", "PRODUCT_BUNDLE_IDENTIFIER = other.good; IPHONEOS_DEPLOYMENT_TARGET = 26.0;")
                + target("Bad", "app-extension", "CoreD, ", "PRODUCT_BUNDLE_IDENTIFIER = other.bad;")
                + target("Kit", "extensionkit-extension", "", "PRODUCT_BUNDLE_IDENTIFIER = com.pocketbuild.helloswift.kit;")),
        ] {
            XCTAssertEqual(project.components(separatedBy: old).count, 2, old)
            project = project.replacingOccurrences(of: old, with: new)
        }
        try write(projectFile, project)
        try write("Hello/Core/Core.swift", "public func shared() -> Int { 3 }\n")
        try write("Hello/Good/Good.swift", """
        import Core
        // @main is only a comment here
        @main struct Good { static func main() { _ = shared() } }
        @available(iOSApplicationExtension 27, *) func later() {}
        func now() { if #available(iOSApplicationExtension 27, *) { later() } }
        """)
        // Stands in for the one in Apple's SDK.
        try write("Hello/AppIntents/AppIntents.swift", """
        public protocol IntentResult {}
        public struct Done: IntentResult { public init() {} }
        public protocol AppIntent { associatedtype PerformResult: IntentResult; static var title: String { get }; func perform() -> PerformResult }
        extension Never: IntentResult {}
        public protocol WidgetConfigurationIntent: AppIntent { associatedtype NeverResult where NeverResult == Never }
        extension WidgetConfigurationIntent { public func perform() -> NeverResult { fatalError() } }
        """)
        try write("Hello/Good/Ping.swift", """
        import AppIntents
        struct Ping: AppIntent {
            static let title: String = "Ping it"
            func perform() -> some IntentResult { Done() }
        }
        struct Choice: WidgetConfigurationIntent { static let title: String = "Choose" }
        """)
        try write("Hello/Good/words.txt", "Only in the extension")
        try write("Hello/Bad/Bad.swift", "let number: Int = \"text\"\n")
        try write("Hello/Kit/Kit.swift", "// The @main in a comment doesn't count\npublic func nothing() {}\n")
        let message = try String(contentsOf: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"), encoding: .utf8)
        try write("Hello/HelloSwift/Message.swift", "import Core\n" + message.replacingOccurrences(of: "buffer[i] = 0", with: "buffer[i] = CChar(shared())"))

        let sdk = folder.appendingPathComponent("SDK"), foundation = sdk.appendingPathComponent("System/Library/Frameworks/Foundation.framework/Foundation.tbd")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        let stub = try String(contentsOf: foundation, encoding: .utf8)
        try Data(stub.replacingOccurrences(of: "symbols: [", with: "symbols: [ _NSExtensionMain,").utf8).write(to: foundation)
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        let plan = try plan(), output = folder.appendingPathComponent("app.ipa")
        var log = ""
        try await ProjectBuilder.runWithLargeStack { [folder] in
            try builder.build(plan, importedFolder: folder, scratch: folder.appendingPathComponent("build"), output: output) { log += $0 }
        }
        XCTAssertEqual(log.components(separatedBy: "Framework Core").count, 2, log)
        XCTAssertTrue(log.contains("Bad/Bad.swift:1:19: error"), log)
        XCTAssertTrue(log.contains("The app was built WITHOUT Bad."), log)
        let app = folder.appendingPathComponent("app")
        try ZipArchive.extract(Data(contentsOf: output), to: app)
        let place = app.appendingPathComponent("Payload/HelloSwift.app")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: place.appendingPathComponent("PlugIns").path), ["Good.appex"])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: place.appendingPathComponent("PlugIns/Good.appex").path).sorted(), ["Good", "Info.plist", "Metadata.appintents", "words.txt"])
        let actions = try JSONSerialization.jsonObject(with: Data(contentsOf: place.appendingPathComponent("PlugIns/Good.appex/Metadata.appintents/extract.actionsdata"))) as? [String: Any]
        let ping = try XCTUnwrap((actions?["actions"] as? [String: [String: Any]])?["Ping"], log)
        let choice = try XCTUnwrap((actions?["actions"] as? [String: [String: Any]])?["Choice"], log)
        XCTAssertEqual(choice["systemProtocols"] as? [String], ["com.apple.link.systemProtocol.WidgetConfiguration"])
        XCTAssertEqual(choice["isDiscoverable"] as? Bool, false)
        XCTAssertEqual(ping["mangledTypeName"] as? String, "4Good4PingV")
        XCTAssertEqual((ping["title"] as? [String: Any])?["key"] as? String, "Ping it")
        XCTAssertFalse(files.fileExists(atPath: place.appendingPathComponent("Metadata.appintents").path))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: place.appendingPathComponent("Extensions").path), ["Kit.appex"])
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: place.appendingPathComponent("PlugIns/Good.appex/Info.plist")), format: nil) as? [String: Any]
        XCTAssertEqual(info?["CFBundleIdentifier"] as? String, "com.pocketbuild.helloswift.good")
        XCTAssertEqual(info?["MinimumOSVersion"] as? String, "26.0")
        let program = try Data(contentsOf: place.appendingPathComponent("PlugIns/Good.appex/Good"))
        XCTAssertNotNil(program.range(of: Data("_main\0".utf8)))
        XCTAssertNotNil(program.range(of: Data("_NSExtensionMain\0".utf8)))
    }

    func testStopsWhenAsked() throws {
        guard let engine = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("The compiler isn't set up") }
        var builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: miniSDK, swiftResources: folder, moduleCache: folder)
        let output = folder.appendingPathComponent("App.ipa"), scratch = folder.appendingPathComponent("scratch")
        for word in ["Compiling", "Linking"] {
            var log = ""
            let progress = BuildProgress()
            builder.progress = progress
            XCTAssertThrowsError(try builder.build(plan(), importedFolder: folder, scratch: scratch, output: output) { text in
                log += text
                if text.hasPrefix(word) { progress.cancel() }
            })
            XCTAssertTrue(log.contains(word))
            XCTAssertFalse(log.contains(word == "Compiling" ? "Linking" : "Packaging"), log)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
        builder.progress = BuildProgress()
        try builder.build(plan(), importedFolder: folder, scratch: scratch, output: output) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    /// Compares the result with what Apple's kind of assembler makes of the same file.
    func testAssembly() throws {
        guard let engine = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("The compiler isn't set up") }
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: miniSDK, swiftResources: folder, moduleCache: folder)
        let place = folder.appendingPathComponent("Hello/HelloPhone")
        try Data(#"""
            /* A comment with ' and "
               over lines */
            #include "odd.h"
            #if defined(__APPLE__) && \
                defined(__aarch64__)
            # not a directive, don't fail
            .text ; don't ( stop
            .p2align 2
            .macro twice reg, by=#4 // it's
                add \reg, \reg, \by
            1:  cbz \reg, 1b
                b.eq 1f
            1:
            .endm
            .macro counter name
            Lone\name\(): nop
            .endm
            ENTRY(odd_first)
                .cfi_startproc
                twice x0
                twice reg=x1, by=#12
                counter 1
                counter 2
                WIDE(x2,
                     x3)
                adrp x8, NAME(text)@PAGE
                add  x8, x8, NAME(text)@PAGEOFF
                mov  w9, #'a'
                movz x10, #0xF1F2
                ret
                .cfi_endproc
            #else
            #error wrong
            #endif
            .cstring
            NAME(text): .asciz "a \"quoted\" \\ back\tslash; 100% // not a comment \x41\101"
            .data
            .globl NAME(numbers)
            NAME(numbers): .quad 1, 2, NAME(odd_first)
            .byte ';', '(', 'x'
            .subsections_via_symbols

            """#.utf8).write(to: place.appendingPathComponent("odd.S"))
        try Data(#"""
            #ifndef ODD
            #define ODD
            #define CAT_(a, b) a##b
            #define CAT(a, b) CAT_(a, b)
            #define NAME(x) CAT(_, x)
            #define ENTRY(x) .globl NAME(x) %% NAME(x):
            #define WIDE(a, b) ldp a, b, [sp], #16
            #ifndef __ASSEMBLER__
            int odd_first(void); // isn't assembly
            #endif
            .macro from_header
            nop
            .endm
            from_header
            #endif

            """#.utf8).write(to: place.appendingPathComponent("odd.h"))
        let object = folder.appendingPathComponent("odd.o")
        var log = ""
        XCTAssertTrue(builder.compile(place.appendingPathComponent("odd.S"), minimumOS: "15.0", object: object.path, arc: true,
                                      extra: ["-include", "missing.pch", "-std=gnu11", "-I", place.path]) { log += $0 }, log)
        XCTAssertEqual(log, "")
        let made = try Data(contentsOf: object)
        let words: [UInt32] = [0xd503201f, 0x91001000, 0xb4000000, 0x54000020, 0x91003021, 0xb4000001, 0x54000020, 0xd503201f, 0xd503201f,
                               0xa8c10fe2, 0x90000008, 0x91000108, 0x52800c29, 0xd29e3e4a, 0xd65f03c0]
        XCTAssertNotNil(made.range(of: Data(words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })))
        XCTAssertNotNil(made.range(of: Data("a \"quoted\" \\ back\tslash; 100% // not a comment AA\0".utf8)))
        XCTAssertNotNil(made.range(of: Data(";(x".utf8)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: object.path + ".asm"))

        // A project's settings say which C and C++ it's written in.
        try Data("_Static_assert(__STDC_VERSION__ == 201710L, \"C17\");\nvoid odd_first(void);\nvoid (*used)(void) = odd_first;\n".utf8).write(to: place.appendingPathComponent("old.c"))
        var plan = try plan()
        XCTAssertFalse(plan.issues.contains { $0.level == .blocked }, "\(plan.issues)")
        for (standard, works) in [("gnu17", true), ("gnu99", false)] {
            plan.settings["GCC_C_LANGUAGE_STANDARD"] = standard
            let output = folder.appendingPathComponent("\(standard).ipa")
            XCTAssertEqual((try? builder.build(plan, importedFolder: folder, scratch: folder.appendingPathComponent("scratch"), output: output) { log += $0 }) != nil, works, log)
        }
        let file = folder.appendingPathComponent("new.cpp")
        try Data("static_assert(__cplusplus == 202002L);\n".utf8).write(to: file)
        XCTAssertTrue(builder.compile(file, minimumOS: "15.0", object: object.path, arc: true, extra: ["-std=gnu++20"]) { log += $0 }, log)
    }

    func testSharedFolders() throws {
        XCTAssertTrue(AppGroups.areUsed(in: "UserDefaults(suiteName: name)"))
        guard let engine = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("The compiler isn't set up") }
        let source = folder.appendingPathComponent("groups.c")
        try Data(AppGroups.source.utf8).write(to: source)
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: miniSDK, swiftResources: folder, moduleCache: folder)
        var log = ""
        XCTAssertTrue(builder.engine.clang(builder.clangArguments(source, minimumOS: "15.0", object: folder.appendingPathComponent("groups.o").path, arc: false,
                                                                  extra: ["-Wall", "-Werror"])) { log += $0 }, log)
    }

    /// What was compiled has to stay usable after an update, but not with another compiler.
    func testKnowsTheCompiler() throws {
        let files = FileManager.default, kept = folder.appendingPathComponent("kept")
        /// A library with a number, and something at the end that's different each time, like a signature.
        func library(_ number: UInt8, _ end: String) -> Data {
            var data = Data(count: 32)
            data.replaceSubrange(0..<4, with: [0xcf, 0xfa, 0xed, 0xfe])
            data[20] = 40
            return data + [0x1d, 0, 0, 0, 16, 0, 0, 0] + Data(count: 8) + [0x1b, 0, 0, 0, 24, 0, 0, 0] + Data(repeating: number, count: 16) + Data(end.utf8)
        }
        func app(_ name: String, number: UInt8 = 1, resource: String = "a") throws -> Toolchain {
            let app = folder.appendingPathComponent(name)
            for (path, data) in [("Frameworks/BuildEngine.framework/BuildEngine", library(number, name)), ("Frameworks/libPocketCompiler.dylib", library(7, name)),
                                 ("Frameworks/Injected.dylib", Data(name.utf8)), ("SwiftResources/clang/a.h", Data(resource.utf8)), ("Info.plist", Data(name.utf8))] {
                let file = app.appendingPathComponent(path)
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file)
            }
            return Toolchain(app: app, folder: kept)
        }
        let first = try app("1"), header = first.resources.appendingPathComponent("clang/a.h")
        XCTAssertTrue(first.resources.path.hasPrefix(kept.path))
        let date = try files.attributesOfItem(atPath: header.path)[.modificationDate] as? Date
        let update = try app("2")
        XCTAssertEqual([update.id, update.resources.path], [first.id, first.resources.path])
        XCTAssertEqual(try files.attributesOfItem(atPath: header.path)[.modificationDate] as? Date, date)
        for other in [try app("3", number: 2), try app("4", resource: "b")] {
            XCTAssertNotEqual(other.id, first.id)
            XCTAssertEqual(try files.contentsOfDirectory(atPath: kept.path).count, 1)
        }
        // Assembly is rewritten before it's compiled. If this fails, raise Toolchain.format and put in the new number.
        let code = try Data(contentsOf: repo.appendingPathComponent("Sources/ProjectBuilder/Assembly.swift"))
        XCTAssertEqual("\(Toolchain.format) \(ZipArchive.crc32(code))", "1 3054649918")
    }

    /// A report of every kind, in the way that iOS writes them.
    func testExplainsCrashes() throws {
        func report(_ body: String, _ head: String = "") throws -> CrashReport {
            try CrashReport(Data((#"{"app_name":"Hello","timestamp":"2026-12-30 11:54:00.00 +0000","app_version":"1.2","bundleID":"a.b","os_version":"iPhone OS 27.3 (24D60)","bug_type":"309"\#(head)}"# + "\n{\n" + body + "\n}").utf8))
        }
        func signal(_ type: String, _ name: String, _ rest: String = "") -> String { #""exception":{"type":"\#(type)","signal":"\#(name)"}"# + (rest.isEmpty ? "" : "," + rest) }
        let kinds: [(String, String)] = [
            (signal("EXC_CRASH", "SIGABRT", #""termination":{"namespace":"TCC","code":0,"details":["This app has crashed because it attempted to access privacy-sensitive data without a usage description.  The app's Info.plist must contain an NSCameraUsageDescription key with a string value explaining to the user how the app uses this data."]}"#), "It didn't say why it needs the camera"),
            (signal("EXC_CRASH", "SIGABRT", #""termination":{"namespace":"DYLD","code":1,"indicator":"Library missing","reasons":["Library not loaded: @rpath/Kit.framework/Kit","Referenced from: <A> /private/var/containers/Bundle/Application/B/Hello.app/Hello","Reason: tried: '/usr/lib/swift/Kit.framework/Kit' (no such file)"]}"#), "Kit is missing"),
            (signal("EXC_CRASH", "SIGABRT", #""termination":{"namespace":"DYLD","code":1,"reasons":["Library not loaded: @rpath/Kit.framework/Kit","Reason: tried: '/a/Kit' (code signature invalid in <A>)"]}"#), "There's a problem with its signature"),
            (signal("EXC_CRASH", "SIGABRT", #""termination":{"namespace":"DYLD","code":4,"indicator":"Symbol missing","reasons":["Symbol not found: _$s7SwiftUI4TextV","Referenced from: a"]}"#), "Something it needs isn't there"),
            (signal("EXC_BAD_ACCESS", "SIGKILL", #""termination":{"namespace":"CODESIGNING","code":2,"indicator":"Invalid Page"}"#), "There's a problem with its signature"),
            (signal("EXC_CRASH", "SIGKILL", #""termination":{"namespace":"FRONTBOARD","code":2343432205,"reasons":["scene-create watchdog transgression: application<a.b>:1 exhausted real time allowance of 19.97 seconds"]}"#), "It took too long to start"),
            (signal("EXC_CRASH", "SIGKILL", #""termination":{"namespace":"RUNNINGBOARD","code":3735883980}"#), "It kept a file locked in the background"),
            (signal("EXC_BREAKPOINT", "SIGTRAP", #""asi":{"libswiftCore.dylib":["Hello/View.swift:12: Fatal error: Unexpectedly found nil while unwrapping an Optional value"]}"#), "It used a value that wasn't there"),
            (signal("EXC_BREAKPOINT", "SIGTRAP", #""asi":{"libswiftCore.dylib":["Swift/ContiguousArrayBuffer.swift:600: Fatal error: Index out of range"]}"#), "It asked for an item that doesn't exist"),
            (signal("EXC_BREAKPOINT", "SIGTRAP", #""asi":{"libswiftCore.dylib":["SwiftUI/EnvironmentObject.swift:93: Fatal error: No ObservableObject of type Library found. A View.environmentObject(_:) for Library may be missing as an ancestor of this view."]}"#), "A screen is missing its data"),
            (signal("EXC_BREAKPOINT", "SIGTRAP", #""asi":{"libdispatch.dylib":["BUG IN CLIENT OF LIBDISPATCH: Assertion failed: Block was expected to execute on queue [com.apple.main-thread]"]}"#), "It did two things at once that don't go together"),
            (signal("EXC_CRASH", "SIGABRT", #""exceptionReason":{"name":"CKException","composed_message":"The application is missing required entitlement com.apple.developer.icloud-services"},"lastExceptionBacktrace":[]"#), "Its signature doesn't allow iCloud"),
            (signal("EXC_CRASH", "SIGABRT", #""exceptionReason":{"name":"NSInvalidArgumentException","composed_message":"-[NSNull length]: unrecognized selector sent to instance 0x1"}"#), "It asked something for a thing it can't do"),
            (signal("EXC_CRASH", "SIGABRT", #""exceptionReason":{"name":"NSInternalInconsistencyException","composed_message":"Something odd"}"#), "Apple's code refused what it did"),
            (signal("EXC_BREAKPOINT", "SIGTRAP"), "The app stopped itself"), (signal("EXC_BAD_ACCESS", "SIGSEGV"), "It used memory that isn't its own"),
            (signal("EXC_CRASH", "SIGABRT", #""asi":{"libsystem_c.dylib":["abort() called"]}"#), "The app gave up"), (signal("EXC_CRASH", "SIGKILL"), "iOS closed the app"),
            (signal("EXC_BAD_ACCESS", "SIGSEGV", #""vmRegionInfo":"0x1 is in Stack Guard""#), "It went round in circles"),
            (#""largestProcess":"Other","memoryStatus":{"pageSize":16384},"processes":[{"name":"Other","rpages":1},{"name":"Hello","rpages":131072,"reason":"per-process-limit","states":["frontmost"]}]"#, "It used too much memory"),
            (#""usedImages":[]"#, "The app closed, but the report doesn't say why"),
        ]
        for (body, title) in kinds {
            let found = try report(body)
            XCTAssertEqual(found.title, title, body)
            XCTAssertFalse(found.text.isEmpty || found.advice.isEmpty, title)
            XCTAssertEqual([found.app, found.system], ["Hello", "iOS 27.3"])
        }
        XCTAssertTrue(try report(kinds[19].0).text.contains("2048 MB"))
        // The app's own function is the one that matters, not the ones in iOS above it.
        let crash = try report(signal("EXC_BREAKPOINT", "SIGTRAP", #""faultingThread":1,"usedImages":[{"name":"libswiftCore.dylib","path":"/usr/lib/swift/libswiftCore.dylib","uuid":"A"},{"name":"Hello","path":"/private/var/Hello.app/Hello","uuid":"B"}],"threads":[{"frames":[]},{"frames":[{"imageIndex":0,"imageOffset":1,"symbol":"_assertionFailure"},{"imageIndex":1,"imageOffset":2,"symbol":"$s5Hello4ViewV4bodySSvg"}]}]"#))
        XCTAssertEqual(crash.place, "Hello.View.body.getter")
        XCTAssertEqual(crash.frames.map(\.isOwn), [false, true])
        XCTAssertTrue(crash.summary.contains("Hello 1.2 closed by itself on iOS 27.3 (2026-12-30 11:54)"), crash.summary)
        XCTAssertTrue(CrashReport.isReport(Data(#"{"bug_type":"309"}"#.utf8 + [10] + "{}".utf8)))
        for wrong in ["", "hello", "{}\n{}", #"{"bug_type":"309"}"# + "\n{", "PK\u{3}\u{4}"] { XCTAssertThrowsError(try CrashReport(Data(wrong.utf8)), wrong) }
    }

    func testKeepsOnlyRecentModules() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        for (index, name) in ["iOS 15.0 SDK 1 with a", "iOS 16.0 SDK 1 with a", "iOS 17.0 SDK 1 with a", "iOS 18.0 SDK 1 with b", "clang"].enumerated() {
            let place = folder.appendingPathComponent(name)
            try files.createDirectory(at: place.appendingPathComponent("a"), withIntermediateDirectories: true)
            try Data(count: 100).write(to: place.appendingPathComponent("a/x.pcm"))
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index) * 1000)], ofItemAtPath: place.path)
        }
        let plan = BuildPlan(project: "A", target: "A", bundleID: "a", minimumOS: "18.0", swiftVersion: "6.0")
        let sdk = folder.appendingPathComponent("a.sdk")
        let chosen = ModuleFolders.prepare(in: folder, for: plan, sdk: sdk, compiler: "a", limit: 150)
        XCTAssertTrue(files.fileExists(atPath: chosen.path))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path).sorted(), [chosen.lastPathComponent, "iOS 17.0 SDK 1 with a"].sorted())
        XCTAssertEqual(ModuleFolders.list(in: folder).map(\.name), ["For iOS 17.0 or later"])
        // It's used again.
        try Data(count: 500).write(to: chosen.appendingPathComponent("y"))
        XCTAssertEqual(ModuleFolders.prepare(in: folder, for: plan, sdk: sdk, compiler: "a", limit: 150), chosen)
        XCTAssertTrue(files.fileExists(atPath: chosen.appendingPathComponent("y").path))
    }

    /// An app that uses a package with every kind of code, a library that's already compiled, and a bridging header.
    func testBuildsPackages() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let engine = environment["BUILD_ENGINE"], environment["SWIFT_FRONTEND"] != nil, let library = environment["SWIFT_LIBRARY"] else {
            throw XCTSkip("The Swift compiler isn't set up")
        }
        let folder = self.folder!, files = FileManager.default, stdlib = URL(fileURLWithPath: library)
        try files.removeItem(at: folder.appendingPathComponent("Hello"))
        try files.copyItem(at: repo.appendingPathComponent("Examples/HelloSwift"), to: folder.appendingPathComponent("Hello"))
        func write(_ path: String, _ text: String) throws {
            let file = folder.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let projectFile = "Hello/HelloSwift.xcodeproj/project.pbxproj"
        var project = try String(contentsOf: folder.appendingPathComponent(projectFile), encoding: .utf8)
        for (old, new) in [
            ("dependencies = ();", "dependencies = (); packageProductDependencies = (KIT, );"),
            ("SWIFT_VERSION = 5.0;", #"SWIFT_VERSION = 5.0; SWIFT_OBJC_BRIDGING_HEADER = "Bridge/Bridge.h"; SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) EXTRA";"#),
            ("targets = (", "targets = (TOP, BASE, "),
            ("children = (A00000000000000000000003, ", "children = (A00000000000000000000003, TOPF, BASEF, "),
            ("isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (", "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (LINK, "),
            ("objects = {", """
            objects = { KIT = { isa = XCSwiftPackageProductDependency; productName = Kit; };
            TOP = { isa = PBXNativeTarget; name = Top; productType = "com.apple.product-type.framework"; buildConfigurationList = FL; productReference = TOPR;
                fileSystemSynchronizedGroups = (TOPF, ); dependencies = (DEP, ); packageProductDependencies = (KIT, ); };
            BASE = { isa = PBXNativeTarget; name = Base; productType = "com.apple.product-type.framework"; buildConfigurationList = FL;
                fileSystemSynchronizedGroups = (BASEF, ); };
            DEP = { isa = PBXTargetDependency; target = BASE; }; LINK = { isa = PBXBuildFile; fileRef = TOPR; };
            TOPR = { isa = PBXFileReference; path = Top.framework; sourceTree = BUILT_PRODUCTS_DIR; };
            TOPF = { isa = PBXFileSystemSynchronizedRootGroup; path = Top; sourceTree = "<group>"; };
            BASEF = { isa = PBXFileSystemSynchronizedRootGroup; path = Base; sourceTree = "<group>"; exceptions = (HEAD, ); };
            HEAD = { isa = PBXFileSystemSynchronizedBuildFileExceptionSet; target = BASE; publicHeaders = (Base.h, ); };
            FL = { isa = XCConfigurationList; buildConfigurations = (FR, ); };
            FR = { isa = XCBuildConfiguration; name = Release; buildSettings = { SWIFT_VERSION = 5.0; SWIFT_ACTIVE_COMPILATION_CONDITIONS = PART; }; };
            """),
        ] {
            XCTAssertEqual(project.components(separatedBy: old).count, 2, old)
            project = project.replacingOccurrences(of: old, with: new)
        }
        try write(projectFile, project)
        try write("Hello/Kit/Package.swift", """
        // swift-tools-version:5.9
        import PackageDescription
        let package = Package(name: "Kit", platforms: [.iOS(.v13)], products: [.library(name: "Kit", targets: ["Kit"])], targets: [
            .target(name: "Kit", dependencies: ["c-math", "Objects", "Ready", "CZ"], swiftSettings: [.define("ON_PHONE", .when(platforms: [.iOS])), .define("ON_LINUX", .when(platforms: [.linux]))]),
            .target(name: "c-math", cSettings: [.define("EXTRA", to: "2"), .headerSearchPath("private")]),
            .target(name: "Objects", dependencies: ["c-math"]),
            .binaryTarget(name: "Ready", path: "Ready.xcframework"), .systemLibrary(name: "CZ"),
        ])
        """)
        try write("Hello/Kit/Sources/Kit/Kit.swift", """
        import c_math
        import Objects
        import Ready
        import CZ
        #if !ON_PHONE || ON_LINUX || !SWIFT_PACKAGE
        #error("Wrong settings")
        #endif
        // Fine for a package that supports older versions, even in an app that doesn't.
        @available(iOS, introduced: 13, obsoleted: 17) public struct Old<T> { let value: T }
        @available(iOS, introduced: 13, obsoleted: 17) extension Old: Equatable where T: Equatable {}
        extension Old { func again() -> Old { self } }
        public struct Kit {
            public init() {}
            public func total() -> Int32 { math_add(1, 2) + objects_count() + ready_number() + z_number() }
        }
        """)
        try write("Hello/Kit/Sources/CZ/module.modulemap", "module CZ [system] {\n    header \"shim.h\"\n    link \"zed\"\n    export *\n}\n")
        try write("Hello/Kit/Sources/CZ/shim.h", "int z_number(void);\n")
        try write("Hello/Kit/Sources/c-math/include/math_add.h", "#pragma once\n#ifdef __cplusplus\nextern \"C\"\n#endif\nint math_add(int a, int b);\n")
        try write("Hello/Kit/Sources/c-math/private/secret.h", "#define SECRET 1\n")
        try write("Hello/Kit/Sources/c-math/add.cpp", "#include \"math_add.h\"\n#include \"secret.h\"\ntemplate <class T> T sum(T a, T b) { return a + b * EXTRA * SECRET; }\nint math_add(int a, int b) { return sum(a, b); }\n")
        try write("Hello/Kit/Sources/Objects/include/Objects.h", "int objects_count(void);\n__attribute__((objc_root_class)) @interface Counter\n+ (int)count;\n@end\n")
        try write("Hello/Kit/Sources/Objects/Counter.m", "#import \"Objects.h\"\n#import <math_add.h>\n@implementation Counter\n+ (int)count { return math_add(1, 1); }\n@end\nint objects_count(void) { return [Counter count]; }\n")
        try write("Hello/Bridge/Bridge.h", "#include \"Nearby.h\"\n")
        try write("Hello/Elsewhere/Nearby.h", "static inline int bridged(void) { return 7; }\n")
        // The project's own frameworks. Base mixes Swift and Objective-C, and Top uses both it and the package.
        try write("Hello/Base/Base.h", "int base_number(void);\n")
        try write("Hello/Base/base.m", "#import <Base/Base.h>\n#import \"hidden.h\"\nint base_number(void) { return HIDDEN; }\n")
        try write("Hello/Base/hidden.h", "#define HIDDEN 5\n")
        try write("Hello/Base/Base.swift", "public func doubled() -> Int32 { base_number() * 2 }\n")
        try write("Hello/Top/Top.swift", "import Base\nimport Kit\n#if !PART || EXTRA\n#error(\"Wrong settings\")\n#endif\npublic func top() -> Int32 { doubled() + base_number() + Kit().total() }\n")
        try write("Hello/Top/note.txt", "From a framework")
        let message = try String(contentsOf: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"), encoding: .utf8)
        try write("Hello/HelloSwift/Message.swift", "import Kit\nimport Top\n#if !EXTRA\n#error(\"Missing setting\")\n#endif\n"
            + message.replacingOccurrences(of: "buffer[i] = 0", with: "buffer[i] = CChar(truncatingIfNeeded: Kit().total() + bridged() + top())"))

        let sdk = folder.appendingPathComponent("SDK")
        try files.copyItem(at: miniSDK, to: sdk)
        try files.copyItem(at: stdlib.appendingPathComponent("lib"), to: sdk.appendingPathComponent("usr/lib/swift"))
        // Enough for the linker to make a program that never runs.
        for (name, symbols) in [("libzed", "_z_number"), ("libc++", "___gxx_personality_v0"), ("libobjc", "__objc_empty_cache, _objc_msgSend, ___objc_personality_v0, _sel_registerName, _objc_getClass, _objc_registerClassPair, _class_addMethod, _objc_allocateClassPair")] {
            let file = sdk.appendingPathComponent("usr/lib/\(name).tbd")
            try? files.removeItem(at: file)
            try Data("--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-ios ]\ninstall-name: '/usr/lib/\(name).dylib'\nexports:\n  - targets: [ arm64-ios ]\n    symbols: [ \(symbols) ]\n...\n".utf8).write(to: file)
        }
        var builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: sdk,
                                     swiftResources: stdlib.appendingPathComponent("resources"), moduleCache: folder.appendingPathComponent("cache"))
        // The linker accepts a single object file in place of a library.
        // Ones that were made with Xcode can ask for one of its own files like this.
        try write("ready.c", """
        extern void fixes(void) __asm__("__swift_FORCE_LOAD_$_swiftCompatibility56");
        __attribute__((used)) void (*const mark)(void) = fixes;
        int ready_number(void) { return 4; }
        """)
        try write("Hello/Kit/Ready.xcframework/ios-arm64/Headers/ready.h", "int ready_number(void);\n")
        try write("Hello/Kit/Ready.xcframework/ios-arm64/Headers/module.modulemap", "module Ready { header \"ready.h\" export * }\n")
        try write("Hello/Kit/Ready.xcframework/Info.plist", String(decoding: PropertyListSerialization.data(fromPropertyList: ["AvailableLibraries": [
            ["LibraryIdentifier": "ios-arm64_x86_64-simulator", "LibraryPath": "libready.a", "SupportedPlatform": "ios", "SupportedPlatformVariant": "simulator", "SupportedArchitectures": ["arm64"]],
            ["LibraryIdentifier": "ios-arm64", "LibraryPath": "libready.a", "HeadersPath": "Headers", "SupportedPlatform": "ios", "SupportedArchitectures": ["arm64"]],
        ]], format: .xml, options: 0), as: UTF8.self))
        XCTAssertTrue(builder.engine.clang(builder.clangArguments(folder.appendingPathComponent("ready.c"), minimumOS: "17.0",
            object: folder.appendingPathComponent("Hello/Kit/Ready.xcframework/ios-arm64/libready.a").path, arc: true, extra: [])) { print($0) })

        final class Text: @unchecked Sendable { var value = "" }
        func build() throws -> String {
            let text = Text()
            do {
                try builder.build(try plan(), importedFolder: folder, scratch: folder.appendingPathComponent("scratch"),
                                  output: folder.appendingPathComponent("Hello.ipa")) { text.value += $0 }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        var log = try build()
        XCTAssertTrue(log.contains("Done in"), log)
        for name in ["c_math", "Objects", "Ready", "Kit"] { XCTAssertTrue(log.contains("Package \(name) ("), log) }
        XCTAssertTrue(log.contains("Framework Base (1 of 2)"), log)
        XCTAssertTrue(log.contains("Framework Top (2 of 2)"), log)
        // With what was compiled earlier, the result has to be the same as without, whatever changed.
        let plain = builder
        try write("Hello/HelloSwift/lines.c", "#include \"Nearby.h\"\n#include \"more.c\"\nint lines(void) { return bridged() + more(); }\n")
        try write("Hello/HelloSwift/more.c", "#ifndef MORE\n#define MORE\nstatic inline int more(void) { return 1; }\n#endif\n")
        try write("Hello/HelloSwift/only.c", "int only(void) { return 1; }\n")
        builder.cache = BuildCache(folder: folder.appendingPathComponent(".built"), tools: "1")
        func program(_ builder: ProjectBuilder, in folder: URL) throws -> (program: Data, log: String) {
            let text = Text(), scratch = folder.appendingPathComponent("scratch"), project = try XCTUnwrap(ProjectImporter.findProjects(in: folder).first)
            let plan = try XCTUnwrap(ProjectImporter.plans(for: project, importedFolder: folder).first)
            try builder.build(plan, importedFolder: folder, scratch: scratch, output: folder.appendingPathComponent("Hello.ipa")) { text.value += $0 }
            return (try Data(contentsOf: scratch.appendingPathComponent("program")), text.value)
        }
        func check(_ change: String, reused: Int, in folder: URL, line: UInt = #line) throws {
            let quick = try program(builder, in: folder), full = try program(plain, in: folder)
            XCTAssertEqual(quick.program, full.program, "\(change) gives a different program", line: line)
            let count = quick.log.firstMatch(of: #/Reused (\d+) part/#).flatMap { Int($0.output.1) } ?? 0
            XCTAssertEqual(count, reused, "\(change)\n\(quick.log)", line: line)
        }
        // 3 parts in packages, 3 in frameworks, and the app's Swift code and 4 C files.
        try check("The first build", reused: 0, in: folder)
        // A file that includes something that isn't a header is always compiled.
        try check("Nothing", reused: 10, in: folder)
        try write("Hello/HelloSwift/only.c", "int only(void) { return 2; }\n")
        try check("A C file", reused: 9, in: folder)
        try write("Hello/HelloSwift/more.c", "#ifndef MORE\n#define MORE\nstatic inline int more(void) { return 2; }\n#endif\n")
        try check("An included C file", reused: 9, in: folder)
        try write("Hello/HelloSwift/Message.swift", String(contentsOf: folder.appendingPathComponent("Hello/HelloSwift/Message.swift"), encoding: .utf8) + "\npublic func added() -> Int { 1 }\n")
        try check("The app's Swift code", reused: 9, in: folder)
        let top = "import Base\nimport Kit\npublic func top() -> Int32 { doubled() + base_number() + Kit().total() + 1 }\n"
        try write("Hello/Top/Top.swift", top)
        try check("A framework", reused: 8, in: folder)
        try write("Hello/Elsewhere/Nearby.h", "static inline int bridged(void) { return 8; }\n")
        try check("A header", reused: 0, in: folder)
        builder.cache = BuildCache(folder: folder.appendingPathComponent(".built"), tools: "2")
        try check("A new compiler", reused: 0, in: folder)
        // Importing the project again puts it in another folder.
        let again = folder.appendingPathComponent(".again")
        try files.createDirectory(at: again, withIntermediateDirectories: true)
        try files.copyItem(at: folder.appendingPathComponent("Hello"), to: again.appendingPathComponent("Hello"))
        try check("The place", reused: 10, in: again)
        // An update of PocketBuild puts the compiler's files in another folder, or in the same one with new dates.
        let resources = folder.appendingPathComponent(".resources")
        try files.copyItem(at: stdlib.appendingPathComponent("resources").resolvingSymlinksInPath(), to: resources)
        let saved = builder
        builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: engine)), sdk: saved.sdk, swiftResources: resources, moduleCache: folder.appendingPathComponent(".modules"))
        builder.cache = saved.cache
        try check("An update", reused: 10, in: again)
        builder = saved
        // A crash report without names gets them from the IPA, but only from the right one.
        let made = try Data(contentsOf: folder.appendingPathComponent("scratch/program")), number = Toolchain.id(of: folder.appendingPathComponent("scratch/program"))
        let names = CrashReport.names(in: made, at: Set(stride(from: 0, to: made.count, by: 256)))
        let known = try XCTUnwrap(names.first { $0.value.contains("HelloSwift.") && !$0.value.hasPrefix("$") }, "\(names.values.prefix(20))")
        func crash(_ uuid: String) throws -> CrashReport {
            try CrashReport(Data(#"{"app_name":"HelloSwift","bug_type":"309"}"#.utf8 + [10] + JSONSerialization.data(withJSONObject: [
                "exception": ["type": "EXC_BREAKPOINT", "signal": "SIGTRAP"], "usedImages": [["name": "HelloSwift", "uuid": uuid.uppercased(), "path": "/a/HelloSwift.app/HelloSwift"]],
                "threads": [["triggered": true, "frames": [["imageOffset": known.key, "imageIndex": 0]]]],
            ] as [String: Any])))
        }
        var right = try crash(number), wrong = try crash(String(repeating: "a", count: 32))
        XCTAssertTrue(right.addNames(from: folder.appendingPathComponent("Hello.ipa")))
        XCTAssertEqual(right.place, known.value)
        XCTAssertFalse(wrong.addNames(from: folder.appendingPathComponent("Hello.ipa")))
        XCTAssertNil(wrong.place)
        // Settings lists what's saved, by project.
        let list = BuildCache.parts(in: folder.appendingPathComponent(".built"))
        XCTAssertTrue(Set(list.map(\.name)).isSuperset(of: ["Kit", "Base", "Top", "HelloSwift", "C and Objective-C"]), "\(list.map(\.name))")
        XCTAssertEqual(Set(list.map(\.platform)), ["iPhone"])
        XCTAssertTrue(list.allSatisfy { $0.size > 0 } && list.contains { $0.project == ".again" })
        // A damaged result isn't used.
        for name in try files.contentsOfDirectory(atPath: folder.appendingPathComponent(".built").path) {
            try Data("x".utf8).write(to: folder.appendingPathComponent(".built/\(name)/0"))
        }
        try check("The results", reused: 0, in: folder)
        // Older iPhones only use one core, with everything in one result.
        var one = ProjectBuilder(engine: builder.engine, sdk: builder.sdk, swiftResources: builder.swiftResources, moduleCache: builder.moduleCache)
        one.cores = 1
        XCTAssertEqual([one, builder].map { $0.swiftObjects("a/b.o", files: 3) }, [["a/b.o"], ["a/b.o", "a/b.1.o", "a/b.2.o"]])
        XCTAssertTrue(try program(one, in: folder).log.contains("Done in"))
        builder.cache?.limit = 0
        builder.cache?.trim()
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.appendingPathComponent(".built").path), [])
        builder.cache?.limit = 100 << 20
        try files.removeItem(at: again)

        let out = folder.appendingPathComponent("out")
        try ZipArchive.extract(Data(contentsOf: folder.appendingPathComponent("Hello.ipa")), to: out)
        XCTAssertTrue(files.fileExists(atPath: out.appendingPathComponent("Payload/HelloSwift.app/note.txt").path))

        try write("Hello/Top/Top.swift", "public func broken() -> Int { \"text\" }")
        log = try build()
        XCTAssertTrue(log.contains("Hello/Top/Top.swift:1:31: error"), log)
        XCTAssertTrue(log.contains("FAILED: The framework Top didn't compile"), log)

        try write("Hello/Kit/Sources/Kit/Kit.swift", "public func broken() -> Int { \"text\" }")
        log = try build()
        XCTAssertTrue(log.contains("Hello/Kit/Sources/Kit/Kit.swift:1:31: error"), log)
        XCTAssertTrue(log.contains("FAILED: The package Kit didn't compile"), log)
    }

    /// Needs the engine built for this computer: see Engine/build-local.sh.
    func testBuildsAProjectFromStartToFinish() async throws {
        guard let path = ProcessInfo.processInfo.environment["BUILD_ENGINE"] else { throw XCTSkip("BUILD_ENGINE isn't set") }
        let builder = ProjectBuilder(engine: try BuildEngine(library: URL(fileURLWithPath: path)), sdk: miniSDK,
                                     swiftResources: miniSDK, moduleCache: self.folder)
        let folder = self.folder!, output = folder.appendingPathComponent("Hello.ipa"), scratch = folder.appendingPathComponent("scratch")
        let source = folder.appendingPathComponent("Hello/HelloPhone/main.c"), good = try Data(contentsOf: source)
        final class Text: @unchecked Sendable { var value = "" }

        func build() async throws -> String {
            let plan = try plan(), text = Text()
            do {
                try await ProjectBuilder.runWithLargeStack {
                    try builder.build(plan, importedFolder: folder, scratch: scratch, output: output) { text.value += $0 }
                }
            } catch { text.value += "FAILED: \(error)" }
            return text.value
        }
        // Two files that share a header, in different folders.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Hello/HelloPhone/More"), withIntermediateDirectories: true)
        try Data("int more(void);".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/More/more.h"))
        try Data("#include \"more.h\"\nint more(void) { return 1; }".utf8).write(to: folder.appendingPathComponent("Hello/HelloPhone/More/main.c"))
        try (Data("#include \"more.h\"\n".utf8) + good).write(to: source)
        var log = try await build()
        XCTAssertTrue(log.contains("Done in"), log)
        let out = folder.appendingPathComponent("out")
        try ZipArchive.extract(Data(contentsOf: output), to: out)
        for file in ["HelloPhone", "message.txt", "Info.plist"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("Payload/HelloPhone.app/\(file)").path), file)
        }

        try Data("int main(void) { return missing; }".utf8).write(to: source)
        log = try await build()
        XCTAssertTrue(log.contains("Hello/HelloPhone/main.c:1:25: error"), log)
        XCTAssertTrue(log.contains("FAILED: main.c didn't compile"), log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path)) // An old IPA must not look like a new one.

        try good.write(to: source)
        log = try await build()
        XCTAssertTrue(log.contains("Done in"), log)
    }
}
