import UIKit

/// Controls interface orientation on iOS 15+ (compatible with iPhone 7 / iOS 15.8.x).
final class OrientationManager {
    static let shared = OrientationManager()

    var mask: UIInterfaceOrientationMask = .portrait

    private init() {}

    func lockPortrait() {
        guard mask != .portrait else { return }
        mask = .portrait
        apply(orientation: .portrait)
    }

    func unlockForVideo() {
        guard mask != [.landscapeLeft, .landscapeRight] else { return }
        mask = [.landscapeLeft, .landscapeRight]
        apply(orientation: .landscapeRight)
    }

    func toggleLandscape() {
        if mask == .portrait {
            unlockForVideo()
        } else {
            lockPortrait()
        }
    }

    private func apply(orientation: UIInterfaceOrientation) {
        DispatchQueue.main.async {
            UIDevice.current.setValue(orientation.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationManager.shared.mask
    }
}
