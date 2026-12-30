import Foundation
import ProjectImporter

/// How far a build is. The compiler doesn't say how far it is with a file, so in between this goes by how long such an amount of code usually takes.
public final class BuildProgress: @unchecked Sendable {
    private let lock = NSLock()
    /// All in seconds, on an iPhone 16 Pro.
    private var total = 0.0, done = 0.0, current = 0.0
    private var started = Date.distantPast
    private var highest = 0.0
    private var isFinished = false, isStopped = false

    static let finishing = 4.0
    /// Everything before the end leaves a bit of room.
    private static let limit = 0.99

    public init() {}

    /// From 0 to 1. It never goes back, and always goes on a little, even when something takes much longer than usual.
    public var fraction: Double { fraction(at: Date()) }

    func fraction(at date: Date) -> Double {
        lock.withLock {
            guard !isFinished else { return 1 }
            guard total > 0 else { return 0 }
            var part = 0.0
            if current > 0 {
                let time = max(0, date.timeIntervalSince(started)) / current
                part = time < 1 ? time * 0.85 : 1 - 0.15 / time
            }
            // Generated files aren't known at the start, so the parts can be a little more than the total.
            highest = max(highest, min(1, (done + part * current) / total) * Self.limit)
            return highest
        }
    }

    func begin(_ plan: BuildPlan, url: (String) -> URL) {
        var seconds = Self.finishing, names: Set<String> = []
        func add(_ swift: [String], _ clang: [String]) {
            seconds += Self.swift(swift.map { url($0).path })
            for file in clang { seconds += Self.clang(url(file).path) }
        }
        // Packages and frameworks that an extension shares with the app are compiled once.
        for program in [plan] + plan.extensions {
            for macro in program.packageMacros where names.insert("Macro " + macro.name).inserted { seconds += ProjectBuilder.seconds(for: macro, url: url) }
            for module in program.packageModules where names.insert("Package " + module.name).inserted { add(module.swiftFiles, module.clangFiles) }
            for framework in program.frameworks where names.insert("Framework " + framework.target).inserted { add(framework.swiftFiles, framework.clangFiles) }
            add(program.swiftFiles, program.clangFiles)
        }
        lock.withLock { (total, done, current, highest, isFinished) = (seconds, 0, 0, 0, false) }
    }

    func run<Result>(_ seconds: Double, at date: Date = Date(), _ work: () throws -> Result) rethrows -> Result {
        lock.withLock { (current, started) = (seconds, date) }
        defer { lock.withLock { (done, current) = (done + seconds, 0) } }
        return try work()
    }

    /// Asks the build to stop. The compiler can't be stopped halfway, so it finishes the part it's working on first.
    public func cancel() { lock.withLock { isStopped = true } }
    public var isCancelled: Bool { lock.withLock { isStopped } }
    func checkCancellation() throws { if isCancelled { throw CancellationError() } }

    func finish() { lock.withLock { isFinished = true } }

    static func swift(_ files: [String]) -> Double { files.isEmpty ? 0 : 0.5 + Double(files.map(size).reduce(0, +)) / 18_000 }
    static func clang(_ file: String) -> Double { 0.15 + Double(size(file)) / 150_000 }

    private static func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0
    }
}
