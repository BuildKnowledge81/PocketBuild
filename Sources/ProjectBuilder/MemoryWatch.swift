import Foundation

extension ProjectBuilder {
    /// How many of the chip's cores compile Swift together. With six instead of four, builds were hardly faster and needed much more memory.
    /// - Parameter memory: how much the device has, in bytes. Older iPhones don't have enough to do several things at once.
    public static func cores(memory: UInt64) -> Int { memory > 5 << 30 ? 4 : 1 }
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
