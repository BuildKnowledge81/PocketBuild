import BackgroundTasks
import ProjectImporter
import SwiftUI
import UserNotifications

/// Tells about new versions while PocketBuild is closed. iOS opens it in the background now and then, and decides when.
@MainActor
final class UpdateNotices: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateNotices()
    /// Also in Info.plist. iOS refuses names that aren't there.
    private nonisolated static let identifier = "com.pocketbuild.app.updates"
    nonisolated static let ownKey = "notifiesAboutPocketBuild", projectsKey = "notifiesAboutProjects"
    /// What was already shown, so that nobody hears about the same update twice.
    private static let ownShownKey = "notifiedVersion", projectsShownKey = "notifiedCommits"
    private static let projectInfo = "project"

    /// What to open after a tap on a notification: the name of a project, or nothing for the list.
    @Published var tapped: String?

    private static var settings: UserDefaults { .standard }
    private static var isOn: Bool { settings.bool(forKey: ownKey) || settings.bool(forKey: projectsKey) }
    nonisolated static var includesProjects: Bool { UserDefaults.standard.bool(forKey: projectsKey) }

    /// iOS wants to know this while the app opens.
    static func register() {
        UNUserNotificationCenter.current().delegate = shared
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { shared.run(task) }
        }
    }

    /// Asks iOS to open PocketBuild later. There's only ever one of these requests.
    func schedule() {
        guard Self.isOn else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier) }
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Returns what stops notifications, if anything does.
    func allow() async -> String? {
        let isAllowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        return isAllowed ? nil : "Notifications are turned off for PocketBuild. Allow them in the Settings app under Apps, PocketBuild, and try again."
    }

    /// Updates that PocketBuild already shows on the screen don't need a notification later.
    func leave() {
        let update = SelfUpdate.shared
        if update.state == .available { Self.settings.set(update.newest, forKey: Self.ownShownKey) }
        remember(ProjectUpdates.shared.available)
        schedule()
    }

    private func run(_ task: BGTask) {
        // The next one, also if this one doesn't get to finish.
        schedule()
        let work = Task { await look() }
        task.expirationHandler = { work.cancel() }
        Task {
            await work.value
            task.setTaskCompleted(success: !work.isCancelled)
        }
    }

    private func look() async {
        // While it's on the screen, it shows updates by itself.
        guard UIApplication.shared.applicationState != .active else { return }
        if Self.settings.bool(forKey: Self.ownKey) {
            let update = SelfUpdate.shared
            await update.check(isQuiet: true)
            if update.state == .available, !update.isWorking, Self.settings.string(forKey: Self.ownShownKey) != update.newest, !Task.isCancelled {
                if await show("PocketBuild \(update.newest) is out", "Open PocketBuild to see what's new and update.", id: "PocketBuild", project: "") { Self.settings.set(update.newest, forKey: Self.ownShownKey) }
            }
        }
        guard Self.includesProjects, !Task.isCancelled else { return }
        let projects = ProjectLibrary().projects, updates = ProjectUpdates.shared
        await updates.check(projects, isForced: true)
        let shown = Self.settings.dictionary(forKey: Self.projectsShownKey) as? [String: String] ?? [:]
        let new = projects.filter { project in updates.available[project.name].map { $0 != shown[project.name] } ?? false }
        guard let first = new.first, !Task.isCancelled else { return }
        let worked = new.count == 1 ? await show("\(first.title) has an update", "There's a newer version on GitHub.", id: "Projects", project: first.name)
            : await show("\(new.count) projects have updates", new.map(\.title).formatted(.list(type: .and)), id: "Projects", project: "")
        if worked { remember(updates.available) }
    }

    private func remember(_ commits: [String: String]) {
        guard !commits.isEmpty else { return }
        let shown = Self.settings.dictionary(forKey: Self.projectsShownKey) as? [String: String] ?? [:]
        Self.settings.set(shown.merging(commits) { $1 }, forKey: Self.projectsShownKey)
    }

    /// - Parameter id: a newer notification takes the place of an older one with the same name.
    private func show(_ title: String, _ text: String, id: String, project: String) async -> Bool {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, text, .default)
        content.userInfo = [Self.projectInfo: project]
        return (try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))) != nil
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler finish: @escaping () -> Void) {
        let project = response.notification.request.content.userInfo["project"] as? String ?? ""
        Task { @MainActor in
            UpdateNotices.shared.tapped = project
            finish()
        }
    }
}

/// The switches in Settings.
struct NotificationSection: View {
    @AppStorage(UpdateNotices.ownKey) private var own = false
    @AppStorage(UpdateNotices.projectsKey) private var projects = false
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("New Versions of PocketBuild", isOn: Binding(get: { own }, set: { own = $0; changed($0) }))
            Toggle("Updates to Projects", isOn: Binding(get: { projects }, set: { projects = $0; ProjectKey.allowInBackground($0); changed($0) }))
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        } header: { Text("Notifications") } footer: {
            Text("PocketBuild looks for updates in the background. iOS decides when, so it can take a day or more. Swiping PocketBuild away in the app switcher stops this until you open it again.")
        }
    }

    private func changed(_ isOn: Bool) {
        problem = nil
        guard isOn else { return UpdateNotices.shared.schedule() }
        Task {
            if let found = await UpdateNotices.shared.allow() {
                (own, projects, problem) = (false, false, found)
                ProjectKey.allowInBackground(false)
            } else if UIApplication.shared.backgroundRefreshStatus != .available {
                problem = "Background App Refresh is turned off, so PocketBuild can't look for updates while it's closed. Turn it on in the Settings app under General, Background App Refresh."
            }
            UpdateNotices.shared.schedule()
        }
    }
}
