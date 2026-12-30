import Foundation

/// Follows a build by its log, in the few large steps that a person wants to know about.
public struct BuildSteps: Equatable, Sendable {
    public enum Step: Int, CaseIterable, Sendable { case read, packages, app, ipa }

    public private(set) var current = Step.read
    /// What it's doing now, in the words of the log.
    public private(set) var text = "Starting"

    public init() {}

    public mutating func add(_ line: String) {
        let found: Step
        switch line {
        case _ where ["Package ", "Macro "].contains(where: line.hasPrefix): found = .packages
        case _ where ["Framework ", "Extension ", "Compiling ", "Linking"].contains(where: line.hasPrefix): found = .app
        case _ where line.hasPrefix("Packaging"): found = .ipa
        // Lines that start with a space are about the step before them.
        default: return
        }
        text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        // Extensions can have packages of their own, which are compiled later.
        if found.rawValue > current.rawValue { current = found }
    }

    /// How long it still takes, going by how long it took until now. Nothing at the start, when that says little.
    public static func timeLeft(after seconds: Double, fraction: Double) -> String? {
        guard seconds >= 4, fraction >= 0.08, fraction < 1 else { return nil }
        let left = seconds * (1 - fraction) / fraction
        if left < 20 { return "A few seconds left" }
        let minutes = max(1, Int((left / 60).rounded()))
        return "About \(minutes) \(minutes == 1 ? "minute" : "minutes") left"
    }
}

/// Why a build stopped, in short.
public struct BuildProblem: Equatable, Sendable {
    /// Such as "HomeView.swift, line 42".
    public let place: String?
    public let message: String

    /// Finds the first error. If there's none, the last line says what went wrong.
    public init?(log: String) {
        let lines = log.split(whereSeparator: \.isNewline)
        for line in lines {
            guard let mark = line.range(of: "error: ") else { continue }
            let message = String(line[mark.upperBound...])
            let parts = line[..<mark.lowerBound].split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let name = parts.first.map { ($0 as NSString).lastPathComponent } ?? "", number = parts.dropFirst().first.flatMap { Int($0) }
            // Tools such as the linker also put their name in front, but without a line.
            self.init(place: number.map { "\(name), line \($0)" }, message: message)
            return
        }
        guard let last = lines.last(where: { !$0.hasPrefix(" ") }) else { return nil }
        self.init(place: nil, message: String(last))
    }

    private init(place: String?, message: String) { (self.place, self.message) = (place, message) }
}
