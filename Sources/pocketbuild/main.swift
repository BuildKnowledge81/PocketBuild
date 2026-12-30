import Foundation
import ProjectImporter

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }
let downloading = arguments.contains("--download")
arguments.removeAll { $0 == "--download" }
if arguments.first == "interface", arguments.count == 4 {
    do {
        let file = URL(fileURLWithPath: arguments[1]), folder = URL(fileURLWithPath: arguments[3])
        let isLocalized = file.deletingLastPathComponent().pathExtension == "lproj"
        let compiled = try CompiledInterface(file, module: arguments[2], isLocalized: isLocalized)
        for (path, data) in compiled.files {
            let place = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: place)
        }
        for problem in compiled.unsupported { print("  Not supported: \(problem)") }
        exit(0)
    } catch { fail("\(error)") }
}
let packaging = arguments.first == "package"
if packaging { arguments.removeFirst() }
guard arguments.count == (packaging ? 3 : 1) else {
    fail("""
    Usage:
      pocketbuild [--json] [--download] <project.zip or folder>
      pocketbuild interface <file.storyboard or .xib> <module> <output folder>
      pocketbuild package <project.zip or folder> <compiled program> <output.ipa>
    """)
}

let input = URL(fileURLWithPath: arguments[0]).standardizedFileURL
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory) else { fail("No such file: \(input.path)") }

var folder = input
var temporary: URL?
func cleanUp() { if let temporary { try? FileManager.default.removeItem(at: temporary) } }

MacroKit.folder = ProcessInfo.processInfo.environment["POCKETBUILD_MACROS"].map { URL(fileURLWithPath: $0) }

do {
    if !isDirectory.boolValue {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pocketbuild-" + UUID().uuidString)
        temporary = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ZipArchive.extract(Data(contentsOf: input), to: folder)
    }
    guard let project = ProjectImporter.findProjects(in: folder).first else { throw ImportError("No .xcodeproj or project.yml found in there") }
    if downloading {
        try await PackageDownloader.run(importedFolder: folder, log: { print($0, terminator: "") }, progress: { print("  \($0)") }) {
            try ProjectImporter.plans(for: project, importedFolder: folder).flatMap(\.downloads)
        }
    }
    let plans = try ProjectImporter.plans(for: project, importedFolder: folder)
    if packaging {
        let output = URL(fileURLWithPath: arguments[2])
        let skipped = try IPAPackager.package(plans[0], importedFolder: folder, executable: URL(fileURLWithPath: arguments[1]), to: output)
        print("Made \(output.path)")
        for file in skipped { print("  Left out, needs converting first: \(file)") }
    } else if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(plans), as: UTF8.self))
    } else {
        for plan in plans {
            print("\(plan.target)  (\(plan.bundleID), \(plan.platform.system) \(plan.minimumOS)+, Swift \(plan.swiftVersion))")
            print("  \(plan.swiftFiles.count) Swift files, \(plan.clangFiles.count) C/Objective-C files, \(plan.resources.count) resources")
            print("  Uses: \(plan.imports.joined(separator: ", "))")
            switch plan.worst {
            case .blocked: print("  Result: can't build on the phone yet")
            case .risky: print("  Result: might build on the phone")
            default: print("  Result: nothing found that would stop a phone build")
            }
            for issue in plan.issues { print("  [\(issue.level.rawValue)] \(issue.title): \(issue.detail)") }
            print("")
        }
    }
    cleanUp()
} catch {
    cleanUp()
    fail("Import failed: \(error)")
}
