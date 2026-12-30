import Foundation

/// How much a build does at once. That doesn't change how much memory iOS allows, only how much of it a build is likely to need.
public enum BuildSpeed: String, CaseIterable, Sendable {
    case automatic = "Automatic", steady = "Steady", fast = "Fast"

    /// How many of the chip's cores compile Swift together.
    /// - Parameter memory: how much the device has, in bytes.
    public func cores(memory: UInt64, all: Int) -> Int {
        switch self {
        // Older iPhones don't have the memory to do several things at once.
        case .automatic: memory > 5 << 30 ? 4 : 1
        case .steady: 1
        case .fast: min(6, max(2, all))
        }
    }
}

/// Follows how much memory a build uses.
final class MemoryWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "memory"), timer: DispatchSourceTimer
    private var most = 0, last = 0

    /// Nothing if the system doesn't say.
    init?(_ log: @escaping (String) -> Void) {
        guard let start = ProjectBuilder.memoryUse() else { return nil }
        timer = DispatchSource.makeTimerSource(queue: queue)
        (most, last) = (start.used, start.used)
        func report(_ use: (used: Int, left: Int)) { log("  Memory: \(use.used >> 20) MB used, \(use.left >> 20) MB left\n") }
        report(start)
        timer.schedule(deadline: .now() + 0.2, repeating: 0.2)
        timer.setEventHandler { [weak self] in
            guard let self, let now = ProjectBuilder.memoryUse() else { return }
            most = max(most, now.used)
            // Only when it has grown a lot, so that it's clear how close iOS is to closing the app.
            guard now.used - last >= 200 << 20 else { return }
            last = now.used
            report(now)
        }
        timer.resume()
    }

    /// The most that was used at once, in bytes.
    var peak: Int { queue.sync { most } }
    func stop() { timer.cancel() }
}
