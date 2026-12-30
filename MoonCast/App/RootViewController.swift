import SwiftUI
import UIKit

/// Chooses between the first-launch server setup screen and the web shell.
final class RootViewController: UIViewController {
    private var currentChild: UIViewController?

    override var childForStatusBarStyle: UIViewController? { currentChild }
    override var childForStatusBarHidden: UIViewController? { currentChild }
    override var childForHomeIndicatorAutoHidden: UIViewController? { currentChild }
    override var childForSupportedInterfaceOrientations: UIViewController? { currentChild }

    /// The web shell stays portrait; a presented native player controls its own orientation.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if let presented = presentedViewController, !presented.isBeingDismissed {
            return presented.supportedInterfaceOrientations
        }
        return currentChild?.supportedInterfaceOrientations ?? .portrait
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.darkBackgroundUIColor
        if let origin = AppSettings.shared.serverURL {
            showShell(origin: origin)
        } else {
            showSetup()
        }
    }

    private func showSetup() {
        let view = ServerSetupView(
            initialURL: AppSettings.shared.serverURL ?? "",
            recentServers: AppSettings.shared.recentServers,
            onDone: { [weak self] origin in
                self?.showShell(origin: origin)
            }
        )
        let host = UIHostingController(rootView: view)
        host.view.backgroundColor = Theme.darkBackgroundUIColor
        host.overrideUserInterfaceStyle = .dark
        transition(to: host)
    }

    private func showShell(origin: String) {
        let shell = WebShellViewController(origin: origin)
        transition(to: shell)
    }

    private func transition(to vc: UIViewController) {
        addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(vc.view)
        NSLayoutConstraint.activate([
            vc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            vc.view.topAnchor.constraint(equalTo: view.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        vc.didMove(toParent: self)

        if let old = currentChild {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        currentChild = vc
        setNeedsStatusBarAppearanceUpdate()
    }
}
