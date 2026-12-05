import Darwin
import UIKit

@main
final class InstallControlApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = InstallControlScene.self
        return config
    }
}

final class InstallControlScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = InstallControlViewController()
        // A distinct capture marker, independent of any navigation or glass rendering.
        controller.view.backgroundColor = UIColor(red: 0.70, green: 0.16, blue: 0.76, alpha: 1)
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
    }
}

private final class InstallControlViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        print("CONTROL_VIEW_DID_APPEAR")
        fflush(nil)
    }
}
