import Foundation
import ProjectImporter

/// How long each part of a project took to compile, so that the next build knows what to expect.
struct BuildTimes: Codable, Sendable {
    struct Time: Codable, Sendable {
        /// Changes with the code. If it's the same, the result of the last time is probably used again.
        var code: String
        var seconds: Double
    }
    var parts: [String: Time] = [:]

    static let prefix = "Times "
    static func file(for project: String, platform: String, in folder: URL) -> URL { folder.appendingPathComponent(prefix + project + " " + platform + ".json") }

    init(file: URL? = nil) {
        guard let data = file.flatMap({ try? Data(contentsOf: $0) }), let saved = try? JSONDecoder().decode(Self.self, from: data) else { return }
        self = saved
    }

    /// Without it, the next build only has to guess.
    func save(to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

/// How far a build is. The compiler doesn't say how far it is with a file, so in between this goes by how long that part took the last time,
/// or else by how long such an amount of code usually takes.
public final class BuildProgress: @unchecked Sendable {
    /// Something that's compiled at once. All times are in seconds.
    private struct Part {
        let key: String, code: String
        /// How long it takes to compile.
        var seconds: Double
        var isGuess: Bool
        var isReused: Bool
    }

    private let lock = NSLock()
    private var waiting: [String: [Part]] = [:]
    private var current: Part?
    private var started = Date.distantPast
    /// The bar's place when the current part started, and how much of the rest of the bar is for that part.
    private var base = 0.0, share = 0.0, highest = 0.0
    private var hasBegun = false, isFinished = false, isStopped = false
    /// Compiling can be slower than usual, for example in the background. It starts as if some of the usual speed was already seen.
    private var expected = 10.0, taken = 10.0
    private var guessed = 10.0, guessTaken = 10.0
    private var times = BuildTimes(), root = ""

    private static let reusing = 0.05
    /// Everything before the end leaves a bit of room.
    private static let limit = 0.99
    private static let packaging = "Packaging"

    public init() {}

    /// From 0 to 1. It never goes back, and always goes on a little, even when something takes much longer than usual.
    public var fraction: Double { fraction(at: Date()) }

    func fraction(at date: Date) -> Double { lock.withLock { isFinished ? 1 : place(at: date) * Self.limit } }

    private func place(at date: Date) -> Double {
        if let current {
            let time = max(0, date.timeIntervalSince(started)) / cost(of: current), part = time < 1 ? time * 0.85 : 1 - 0.15 / time
            highest = max(highest, base + (1 - base) * share * part)
        }
        return highest
    }

    /// How many seconds it still takes, or nil if that isn't known yet.
    public var secondsLeft: Double? { secondsLeft(at: Date()) }

    func secondsLeft(at date: Date) -> Double? {
        lock.withLock {
            guard hasBegun, !isFinished else { return nil }
            guard let current else { return rest }
            let time = max(0, date.timeIntervalSince(started))
            return rest + max(cost(of: current) - time, time * 0.1)
        }
    }

    private func cost(of part: Part) -> Double {
        part.isReused ? Self.reusing : max(0.01, part.seconds * (part.isGuess ? guessTaken / guessed : taken / expected))
    }
    private var rest: Double { waiting.values.reduce(0) { $1.reduce($0) { $0 + cost(of: $1) } } }

    /// Divides what's left of the bar between a part that starts now and everything after it.
    private func start(_ part: Part, at date: Date) {
        (base, current, started) = (highest, part, date)
        let cost = cost(of: part)
        share = cost / (cost + rest)
    }

    /// - Parameters:
    ///   - times: how long everything took before.
    ///   - tools: something that changes with the compiler or the SDK.
    ///   - reuses: whether results of earlier builds can be used.
    func begin(_ plan: BuildPlan, times: BuildTimes = BuildTimes(), tools: String = "", reuses: Bool = false, root: String = "", url: (String) -> URL) {
        var parts: [Part] = [], names: Set<String> = []
        func add(_ key: String, _ files: [String], guess: Double) {
            let code = BuildMemory.hash(([tools] + files.map { "\(($0 as NSString).lastPathComponent) \(Self.size($0))" }).joined(separator: "\n"))
            let last = times.parts[key]
            parts.append(Part(key: key, code: code, seconds: last?.seconds ?? guess, isGuess: last == nil, isReused: reuses && last?.code == code))
        }
        func add(_ module: String, _ swift: [String], _ clang: [String]) {
            let swift = swift.map { url($0).path }
            if !swift.isEmpty { add("Swift " + module, swift, guess: Self.swift(swift)) }
            for file in clang.map({ url($0).path }) { add(Self.key(file, in: root), [file], guess: Self.clang(file)) }
        }
        // Packages and frameworks that an extension shares with the app are compiled once.
        for program in [plan] + plan.extensions {
            for macro in program.packageMacros where names.insert("Macro " + macro.name).inserted {
                add("Macro " + macro.name, macro.modules.flatMap(\.swiftFiles).map { url($0).path }, guess: ProjectBuilder.seconds(for: macro, url: url))
            }
            for module in program.packageModules where names.insert("Package " + module.name).inserted { add(module.name, module.swiftFiles, module.clangFiles) }
            for framework in program.frameworks where names.insert("Framework " + framework.target).inserted { add(framework.moduleName, framework.swiftFiles, framework.clangFiles) }
            add(program.moduleName, program.swiftFiles, program.clangFiles)
        }
        let last = times.parts[Self.packaging]
        parts.append(Part(key: Self.packaging, code: "", seconds: last?.seconds ?? 3, isGuess: last == nil, isReused: false))
        lock.withLock {
            (waiting, current, self.times, self.root) = (Dictionary(grouping: parts, by: \.key), nil, times, root)
            (base, share, highest, hasBegun, isFinished) = (0, 0, 0, true, false)
            (expected, taken, guessed, guessTaken) = (10, 10, 10, 10)
        }
    }

    /// - Parameter worked: whether the time says how long this part takes. It doesn't if there was an error.
    private func run<Result>(_ key: String, guess: () -> Double, at date: Date = Date(), worked: (Result) -> Bool, _ work: () throws -> Result) rethrows -> Result {
        lock.withLock {
            var part = waiting[key]?.first
            if part != nil { waiting[key]?.removeFirst() }
            // Generated files aren't known at the start.
            if part == nil { part = Part(key: key, code: "", seconds: guess(), isGuess: true, isReused: false) }
            if let part { start(part, at: date) }
        }
        var isDone = false
        defer { end(worked: isDone) }
        let result = try work()
        isDone = worked(result)
        return result
    }

    func runSwift<Result>(_ module: String, _ files: [String], at date: Date = Date(), worked: (Result) -> Bool, _ work: () throws -> Result) rethrows -> Result {
        try run("Swift " + module, guess: { Self.swift(files) }, at: date, worked: worked, work)
    }
    func runClang(_ file: String, _ work: () -> Bool) -> Bool {
        run(Self.key(file, in: lock.withLock { root }), guess: { Self.clang(file) }, worked: { $0 }, work)
    }
    func runMacro<Result>(_ name: String, _ work: () throws -> Result) rethrows -> Result { try run("Macro " + name, guess: { 2 }, worked: { _ in true }, work) }
    func runPackaging<Result>(_ work: () throws -> Result) rethrows -> Result {
        try run(Self.packaging, guess: { 3 }, worked: { _ in true }) { compiles(); return try work() }
    }

    private var isCompiled = false

    /// The current part isn't reused after all, or it was already known that it wouldn't be.
    func compiles() {
        lock.withLock {
            isCompiled = true
            guard var part = current, part.isReused else { return }
            part.isReused = false
            _ = place(at: Date())
            // Something that it uses is different, so the code that comes after it probably has to be compiled too.
            for key in waiting.keys where key.hasPrefix("Swift ") { for index in waiting[key]!.indices { waiting[key]![index].isReused = false } }
            start(part, at: Date())
        }
    }

    private func end(worked: Bool) {
        lock.withLock {
            guard let part = current else { return }
            let seconds = Date().timeIntervalSince(started)
            highest = max(highest, base + (1 - base) * share)
            if worked, isCompiled {
                if part.isGuess { (guessed, guessTaken) = (guessed + part.seconds, guessTaken + seconds) } else { (expected, taken) = (expected + part.seconds, taken + seconds) }
                // It can take much longer while PocketBuild is in the background, but that says nothing about the next time.
                times.parts[part.key] = BuildTimes.Time(code: part.code, seconds: min(seconds, part.seconds * 2))
            } else if worked {
                times.parts[part.key] = BuildTimes.Time(code: part.code, seconds: part.seconds)
            }
            (current, isCompiled) = (nil, false)
        }
    }

    /// What was learned until now.
    var learned: BuildTimes { lock.withLock { times } }

    /// Asks the build to stop. The compiler can't be stopped halfway, so it finishes the part it's working on first.
    public func cancel() { lock.withLock { isStopped = true } }
    public var isCancelled: Bool { lock.withLock { isStopped } }
    func checkCancellation() throws { if isCancelled { throw CancellationError() } }

    func finish() { lock.withLock { isFinished = true } }

    /// The project can be in a different place the next time.
    private static func key(_ file: String, in root: String) -> String { !root.isEmpty && file.hasPrefix(root + "/") ? String(file.dropFirst(root.count + 1)) : file }

    /// On an iPhone 16 Pro. The more code there is, the less time each file takes.
    static func swift(_ files: [String]) -> Double { files.isEmpty ? 0 : 0.5 + 0.25 * pow(Double(files.map(size).reduce(0, +)) / 1000, 0.75) }
    static func clang(_ file: String) -> Double { 0.15 + Double(size(file)) / 150_000 }

    private static func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0
    }
}
