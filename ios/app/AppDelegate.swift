import UIKit

private let cOrientationCallback: TmlIosOrientationCallback = { landscape in
    let apply: () -> Void = {
        AppDelegate.orientationLock = (landscape != 0) ? .landscape : .allButUpsideDown
    }
    if Thread.isMainThread {
        apply()
    } else {
        DispatchQueue.main.async(execute: apply)
    }
}

/// Request landscape before entering the blocking SDL/CoreCLR loop. A timer
/// runs on the main run loop (not inside the main dispatch queue), so UIKit
/// can finish the geometry transition before the game creates its drawable.
func prepareGameLandscape(completion: @escaping (Bool) -> Void) {
    precondition(Thread.isMainThread)
    _ = tml_pocket_bridge_set_orientation(1)
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    var stableSamples = 0
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.windows.contains { $0.isKeyWindow } }
        let bounds = scene?.coordinateSpace.bounds ?? .zero
        let ready = scene?.interfaceOrientation.isLandscape == true && bounds.width > bounds.height
        stableSamples = ready ? stableSamples + 1 : 0
        if stableSamples >= 2 {
            timer.invalidate()
            NSLog("[iOS orientation] Landscape stable: %.0fx%.0f", bounds.width, bounds.height)
            completion(true)
        } else if ProcessInfo.processInfo.systemUptime >= deadline {
            timer.invalidate()
            NSLog("[iOS orientation] Landscape request timed out; game not started")
            _ = tml_pocket_bridge_set_orientation(0)
            completion(false)
        }
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        tml_ios_set_orientation_callback(cOrientationCallback)
        let win = UIWindow(frame: UIScreen.main.bounds)
        let uiIndex = Bundle.main.resourceURL?.appendingPathComponent("ui/index.html")
        if let uiIndex = uiIndex, FileManager.default.fileExists(atPath: uiIndex.path) {
            win.rootViewController = WebLauncherViewController()
        } else {
            let nav = UINavigationController(rootViewController: LauncherViewController())
            nav.navigationBar.prefersLargeTitles = false
            win.rootViewController = nav
        }
        win.makeKeyAndVisible()
        self.window = win
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        return AppDelegate.orientationLock
    }
}
