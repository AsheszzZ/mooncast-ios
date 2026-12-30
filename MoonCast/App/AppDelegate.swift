import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = Theme.darkBackgroundUIColor
        window.rootViewController = RootViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    /// UIKit asks the app delegate (when implemented) for the allowed orientations.
    /// Forward the query to the topmost presented controller so the native player can
    /// switch between portrait and landscape even when the root shell locks portrait.
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        guard let root = window?.rootViewController ?? self.window?.rootViewController else {
            return .portrait
        }
        return Self.topmost(from: root).supportedInterfaceOrientations
    }

    private static func topmost(from vc: UIViewController) -> UIViewController {
        if let presented = vc.presentedViewController, !presented.isBeingDismissed {
            return topmost(from: presented)
        }
        if let nav = vc as? UINavigationController, let top = nav.topViewController {
            return topmost(from: top)
        }
        if let tab = vc as? UITabBarController, let selected = tab.selectedViewController {
            return topmost(from: selected)
        }
        return vc
    }
}
