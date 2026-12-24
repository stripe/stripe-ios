//
//  PrivacyNavigationController.swift
//  StripeIdentity
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import AVFoundation
import UIKit

/// Hides screens with sensitive content in the app switcher.
class PrivacyNavigationController: UINavigationController {
    private weak var cover: CoverView?

    var isCameraPermissionUndecided: Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // UIKit also posts these notifications in apps without scenes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sceneWillDeactivate),
            name: UIScene.willDeactivateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(coverSensitiveScreen),
            name: UIScene.didEnterBackgroundNotification,
            object: nil
        )
    }

    /// The app switcher shows the live screen until the app enters the background
    @objc private func sceneWillDeactivate(_ notification: Notification) {
        // The camera permission alert also deactivates the scene, and the screen must stay visible behind it.
        // The forms never ask for the camera.
        let isForm = topViewController is IndividualViewController || topViewController is PhoneOtpViewController
        if isForm || !isCameraPermissionUndecided {
            coverSensitiveScreen(notification)
        }
    }

    @objc private func coverSensitiveScreen(_ notification: Notification) {
        // The previous screen is still visible while the next one slides in
        let screens = [topViewController, transitionCoordinator?.viewController(forKey: .from)]
        // A full screen picker takes this controller's view out of the window
        guard screens.contains(where: { $0?.showsSensitiveContent == true }),
            let window = presentedViewController?.viewIfLoaded?.window ?? view.window,
            window.windowScene === notification.object as AnyObject?
        else {
            return
        }

        // A new cover is on top of a screen that opened while the app was inactive
        self.cover?.removeFromSuperview()
        let cover = CoverView(frame: window.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = .systemBackground
        window.addSubview(cover)
        self.cover = cover

        NotificationCenter.default.addObserver(
            cover,
            selector: #selector(CoverView.sceneDidActivate),
            name: UIScene.didActivateNotification,
            object: nil
        )
    }
}

/// Removes itself when the app is active again, because the flow can end before that
private final class CoverView: UIView {
    @objc func sceneDidActivate(_ notification: Notification) {
        if notification.object as AnyObject? === window?.windowScene {
            removeFromSuperview()
        }
    }
}

extension UIViewController {
    /// True for screens that show the camera, ID photos, selfies or personal data
    fileprivate var showsSensitiveContent: Bool {
        switch self {
        case is DocumentCaptureViewController,
            // Its camera and photo pickers open inside the app
            is DocumentFileUploadViewController,
            is IndividualViewController,
            is PhoneOtpViewController,
            is SelfieCaptureViewController,
            is VerificationFlowWebViewController:
            return true
        default:
            return false
        }
    }
}
