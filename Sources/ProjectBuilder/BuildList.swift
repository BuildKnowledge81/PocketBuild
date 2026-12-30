import Foundation
import ProjectImporter

/// One of the apps in the queue.
public struct QueuedApp: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case waiting, working, done, failed }
    public let id: UUID
    /// The name of the project's folder.
    public let project: String
    public let target: String
    public let platform: Platform
    public fileprivate(set) var state = State.waiting
    /// Why it failed.
    public fileprivate(set) var note = ""
    /// The build that came out of it, in Build History.
    public fileprivate(set) var record: UUID?

    func isSame(_ project: String, _ target: String, _ platform: Platform) -> Bool { (self.project, self.target, self.platform) == (project, target, platform) }
    var isOpen: Bool { state == .waiting || state == .working }
}

/// Apps that are built one after another. Finished ones stay in it until the next start.
public struct BuildList: Codable, Equatable, Sendable {
    public private(set) var apps: [QueuedApp] = []

    public init() {}

    public var waiting: [QueuedApp] { apps.filter { $0.state == .waiting } }
    public var finished: [QueuedApp] { apps.filter { !$0.isOpen } }
    public var working: QueuedApp? { apps.first { $0.state == .working } }
    /// How many still have to be built.
    public var open: Int { apps.filter(\.isOpen).count }

    public func state(of project: String, _ target: String, _ platform: Platform) -> QueuedApp.State? {
        apps.first { $0.isOpen && $0.isSame(project, target, platform) }?.state
    }

    /// Adds an app, unless it's already waiting or being built.
    /// - Parameter isNext: puts it in front of the others that are waiting, also if it was already there.
    public mutating func add(_ project: String, _ target: String, _ platform: Platform, isNext: Bool = false) {
        var app = QueuedApp(id: UUID(), project: project, target: target, platform: platform)
        if let index = apps.firstIndex(where: { $0.isOpen && $0.isSame(project, target, platform) }) {
            guard isNext, apps[index].state == .waiting else { return }
            app = apps.remove(at: index)
        }
        if isNext, let first = apps.firstIndex(where: { $0.state == .waiting }) { apps.insert(app, at: first) } else { apps.append(app) }
    }

    /// Starts with the next one.
    public mutating func begin() -> QueuedApp? {
        guard working == nil, let index = apps.firstIndex(where: { $0.state == .waiting }) else { return nil }
        apps[index].state = .working
        return apps[index]
    }

    /// - Parameter problem: why it didn't work, if it didn't.
    public mutating func finish(_ id: UUID, record: UUID?, problem: String?) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        (apps[index].state, apps[index].note, apps[index].record) = (problem == nil ? .done : .failed, problem ?? "", record)
    }

    /// Lets one that was stopped wait again.
    public mutating func putBack(_ id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].state = .waiting
    }

    /// Puts one that failed at the end of the line again.
    public mutating func retry(_ id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id && $0.state == .failed }) else { return }
        let old = apps.remove(at: index)
        add(old.project, old.target, old.platform)
    }

    /// The one that's being built can't be removed. It has to be stopped first.
    public mutating func remove(_ ids: Set<UUID>) { apps.removeAll { ids.contains($0.id) && $0.state != .working } }
    public mutating func cancelled(_ id: UUID) { apps.removeAll { $0.id == id } }
    public mutating func remove(projects: Set<String>) { apps.removeAll { projects.contains($0.project) && $0.state != .working } }
    public mutating func removeFinished() { apps.removeAll { !$0.isOpen } }

    /// Changes the order of the ones that are waiting. The numbers only count those.
    public mutating func moveWaiting(from places: IndexSet, to place: Int) {
        let old = waiting, moved = places.filter(old.indices.contains).map { old[$0] }
        var new = old.enumerated().filter { !places.contains($0.offset) }.map(\.element)
        new.insert(contentsOf: moved, at: min(new.count, max(0, place - places.filter { $0 < place }.count)))
        var next = new.makeIterator()
        for index in apps.indices where apps[index].state == .waiting { if let app = next.next() { apps[index] = app } }
    }

    /// Reads what was saved. A build that was still running then can't be running anymore.
    public init(saved data: Data?) {
        guard let data, let saved = try? JSONDecoder().decode(BuildList.self, from: data) else { return }
        // The ones that worked are under IPAs.
        apps = saved.apps.filter { $0.state != .done }
        for index in apps.indices where apps[index].state == .working { (apps[index].state, apps[index].note) = (.failed, "PocketBuild closed during this build") }
    }
}
