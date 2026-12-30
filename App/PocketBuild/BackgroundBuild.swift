import BackgroundTasks
import SwiftUI

/// Whether the app has to stay open during a build.
struct BackgroundNote: View {
    @ObservedObject private var background = BackgroundBuild.shared

    var body: some View {
        switch background.state {
        case .waiting: EmptyView()
        case .allowed: Text("You can leave PocketBuild, but the build is faster if you keep it open.")
        case .refused(let reason): Label("Keep PocketBuild open until it's done. \(reason).", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }
}

/// Lets a build go on after PocketBuild is closed. iOS shows it as a Live Activity, with its own progress bar and a way to stop it.
@MainActor
final class BackgroundBuild: ObservableObject {
    static let shared = BackgroundBuild()
    /// Also in Info.plist. iOS refuses names that aren't there.
    private nonisolated static let identifier = "com.pocketbuild.app.build"
    private static let units: Int64 = 1_000_000

    enum State: Equatable {
        case waiting, allowed
        /// Why it can't, or can't anymore.
        case refused(String)
    }

    @Published private(set) var state = State.waiting
    private var isBuilding = false
    private var title = "", step = "", shownStep = ""
    private var fraction = 0.0
    /// Which one of the queue it is. iOS sees the whole queue as one task, because it doesn't let an app start another one while it's closed.
    private var place: (done: Int, all: Int)?
    /// iOS wants progress to only go forward, also when something is added to the queue.
    private var shownFraction = 0.0
    /// A BGContinuedProcessingTask, which only exists on iOS 26 and later.
    private var task: BGTask?
    /// About half a minute, which every version of iOS allows.
    private var short = UIBackgroundTaskIdentifier.invalid

    /// iOS wants to know once, while the app opens, what to do when it starts such a task.
    static func register() {
        guard #available(iOS 26.0, *) else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { shared.begin(task) }
        }
    }

    /// Everything until `finishQueue` belongs together.
    func startQueue() { place = (0, 1) }
    func setPlace(_ done: Int, of all: Int) { if place != nil { (place, fraction) = ((done, max(1, all)), 0) } }

    func finishQueue(_ worked: Bool, isCancelled: Bool) {
        guard place != nil else { return }
        place = nil
        if isBuilding { finish(worked, isCancelled: isCancelled) }
    }

    func start(_ name: String) {
        let title = name + (place.map { $0.all > 1 ? " (\($0.done + 1) of \($0.all))" : "" } ?? "")
        if place != nil, isBuilding {
            (self.title, step, shownStep, fraction) = (title, "Starting", "", 0)
            // If iOS stopped the last one, it can be asked again, but only while the app is open.
            guard case .refused = state, task == nil, UIApplication.shared.applicationState == .active else { return report() }
        }
        endShort()
        (isBuilding, self.title, step, shownStep, fraction, shownFraction) = (true, title, "Starting", "Starting", 0, 0)
        state = .waiting
        short = UIApplication.shared.beginBackgroundTask(withName: title) {
            MainActor.assumeIsolated { BackgroundBuild.shared.endShort() }
        }
        guard #available(iOS 26.0, *) else {
            state = .refused("It needs iOS 26 or later")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: title, subtitle: step)
        // Otherwise it could wait in line without saying so.
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch {
            let error = error as NSError
            state = .refused("iOS didn't allow it (\(error.domain) \(error.code))")
        }
    }

    func update(_ fraction: Double, step: String) {
        guard isBuilding else { return }
        (self.fraction, self.step) = (fraction, step)
        report()
    }

    func finish(_ worked: Bool, isCancelled: Bool = false) {
        guard place == nil else { return }
        isBuilding = false
        if #available(iOS 26.0, *) {
            if let task = task as? BGContinuedProcessingTask {
                if worked { task.progress.completedUnitCount = task.progress.totalUnitCount }
                task.updateTitle(title, subtitle: worked ? "Finished" : isCancelled ? "Cancelled" : "Stopped with an error")
                task.setTaskCompleted(success: worked)
            } else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
            }
        }
        task = nil
        endShort()
    }

    private func begin(_ new: BGTask) {
        guard isBuilding, task == nil else { new.setTaskCompleted(success: true); return }
        new.expirationHandler = {
            // The compiler can't be stopped halfway. iOS pauses the whole app instead, until it's opened again.
            new.setTaskCompleted(success: false)
            Task { @MainActor in BackgroundBuild.shared.expire() }
        }
        task = new
        state = .allowed
        report()
        endShort()
    }

    private func expire() {
        guard isBuilding else { return }
        task = nil
        state = .refused("iOS or you stopped it")
    }

    private func report() {
        guard #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask else { return }
        shownFraction = max(shownFraction, place.map { (Double($0.done) + fraction) / Double($0.all) } ?? fraction)
        // iOS stops tasks that don't seem to get anywhere, so it hears about every small step.
        task.progress.totalUnitCount = Self.units
        task.progress.completedUnitCount = Int64(shownFraction * Double(Self.units))
        if step != shownStep {
            task.updateTitle(title, subtitle: step)
            shownStep = step
        }
    }

    private func endShort() {
        guard short != .invalid else { return }
        UIApplication.shared.endBackgroundTask(short)
        short = .invalid
    }
}
