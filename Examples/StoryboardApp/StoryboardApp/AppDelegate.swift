import UIKit

/// Where the reason for a crash is kept, so that the next launch can show it.
let crashFile = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("crash.txt")

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    static var crash: String?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Self.crash = try? String(contentsOf: crashFile, encoding: .utf8)
        try? FileManager.default.removeItem(at: crashFile)
        NSSetUncaughtExceptionHandler { problem in
            let text = "\(problem.name.rawValue)\n\n\(problem.reason ?? "No reason given")\n\n" + problem.callStackSymbols.prefix(25).joined(separator: "\n")
            try? text.write(to: crashFile, atomically: true, encoding: .utf8)
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        if Self.crash == nil { configuration.storyboard = UIStoryboard(name: "Main", bundle: nil) }
        return configuration
    }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let crash = AppDelegate.crash, let scene = scene as? UIWindowScene else { return }
        let text = UITextView()
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.text = "The last launch crashed. Please send a screenshot of this.\n\n" + crash
        let controller = UIViewController()
        controller.view = text
        window = UIWindow(windowScene: scene)
        window?.rootViewController = controller
        window?.makeKeyAndVisible()
    }
}
