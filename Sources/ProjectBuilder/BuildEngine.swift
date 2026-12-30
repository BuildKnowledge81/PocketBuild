import Foundation
import ProjectImporter

/// The compiler and linker, loaded from a separate library while the app runs.
public final class BuildEngine: @unchecked Sendable {
    private typealias Log = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    private typealias Tool = @convention(c) (UnsafePointer<UnsafePointer<CChar>?>?, Int32, Log?, UnsafeMutableRawPointer?) -> Int32

    private let clangTool: Tool
    private let linkTool: Tool
    private let swiftTool: Tool?
    /// The linker for macros is a library of its own, next to the compiler.
    private let macroLinker: URL
    private typealias MacroLinker = @convention(c) (UnsafePointer<UnsafePointer<CChar>?>?, Int32, Int32) -> Int32
    /// Whether this engine includes the Swift compiler.
    public var hasSwift: Bool { swiftTool != nil }

    /// - Parameter library: `BuildEngine.framework/BuildEngine` on an iPhone.
    public init(library: URL) throws {
        guard let handle = dlopen(library.path, RTLD_NOW | RTLD_LOCAL) else {
            throw ImportError("The compiler couldn't be loaded: \(dlerror().map { String(cString: $0) } ?? "unknown reason")")
        }
        func find(_ name: String) throws -> Tool {
            guard let symbol = dlsym(handle, name) else { throw ImportError("The compiler library has no \(name)") }
            return unsafeBitCast(symbol, to: Tool.self)
        }
        macroLinker = library.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("libSwiftMacroLinker." + ProjectBuilder.libraryType)
        clangTool = try find("pb_clang")
        linkTool = try find("pb_link")
        swiftTool = try? find("pb_swift")
    }

    func clang(_ arguments: [String], log: @escaping (String) -> Void) -> Bool { run(clangTool, arguments, log) }
    func link(_ arguments: [String], log: @escaping (String) -> Void) -> Bool { run(linkTool, arguments, log) }

    func swift(_ arguments: [String], log: @escaping (String) -> Void) -> Bool { swiftTool.map { run($0, arguments, log) } ?? false }

    /// - Parameter messages: where the linker can write what it has to say.
    func linkMacro(_ arguments: [String], messages: URL, log: (String) -> Void) throws -> Bool {
        guard let handle = dlopen(macroLinker.path, RTLD_NOW | RTLD_LOCAL), let symbol = dlsym(handle, "pb_wasm_link") else {
            throw ImportError("This copy of PocketBuild can't make macros. Update it, and then build again")
        }
        let copies = (["wasm-ld"] + arguments).map { strdup($0) }
        defer { copies.forEach { free($0) } }
        FileManager.default.createFile(atPath: messages.path, contents: nil)
        let file = open(messages.path, O_WRONLY | O_TRUNC)
        let code = copies.map { UnsafePointer($0) }.withUnsafeBufferPointer { unsafeBitCast(symbol, to: MacroLinker.self)($0.baseAddress, Int32($0.count), file) }
        if file >= 0 { close(file) }
        if let text = try? String(contentsOf: messages, encoding: .utf8), !text.isEmpty { log(text) }
        if code < 0 { log("The linker crashed. Close and reopen PocketBuild before trying again.\n") }
        return code == 0
    }

    private final class Box {
        let log: (String) -> Void
        init(_ log: @escaping (String) -> Void) { self.log = log }
    }

    private func run(_ tool: Tool, _ arguments: [String], _ log: @escaping (String) -> Void) -> Bool {
        let copies = arguments.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        let box = Box(log)
        return withExtendedLifetime(box) {
            copies.map { UnsafePointer($0) }.withUnsafeBufferPointer { list in
                tool(list.baseAddress, Int32(list.count), { context, text in
                    guard let context, let text else { return }
                    Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().log(String(cString: text))
                }, Unmanaged.passUnretained(box).toOpaque()) == 1
            }
        }
    }
}
