//
//  PrivacyNavigationControllerTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import UIKit
import XCTest

@testable import StripeIdentity

final class PrivacyNavigationControllerTest: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    private let sheetController = VerificationSheetControllerMock()

    func testCoversOnlySensitiveScreensInBackground() throws {
        let content = try VerificationPageMock.response200.make()
        let flow = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
        let sensitiveScreens = [
            flow.makeDocumentCaptureViewController(
                documentScannerResult: .success(.init(DocumentScannerMock())),
                staticContent: content,
                sheetController: sheetController
            ),
            flow.makeDocumentFileUploadViewController(staticContent: content, sheetController: sheetController),
            flow.makeSelfieCaptureViewController(
                faceScannerResult: .success(.init(FaceScannerMock())),
                staticContent: content,
                sheetController: sheetController
            ),
            flow.makeIndividualViewController(staticContent: content, sheetController: sheetController),
            PhoneOtpViewController(phoneOtpContent: PhoneOtpPageMock.default, sheetController: sheetController),
            flow.makeWebViewController(staticContent: content, sheetController: sheetController),
        ]
        let otherScreens = [
            flow.makeBiometricConsentViewController(staticContent: content, sheetController: sheetController),
            flow.makeDocumentWarmupViewController(sheetController: sheetController, staticContent: content),
            flow.makeSelfieWarmupViewController(staticContent: content, sheetController: sheetController),
            SuccessViewController(successContent: content.success, sheetController: sheetController),
        ]

        for screen in sensitiveScreens + otherScreens {
            // Given a screen of the flow
            let navigationController = IdentityFlowNavigationController(rootViewController: screen)
            window.addSubview(navigationController.view)
            defer { navigationController.view.removeFromSuperview() }

            // When the app goes to the background
            post(UIScene.willDeactivateNotification)
            post(UIScene.didEnterBackgroundNotification)

            // Then one opaque cover hides the window if the screen is sensitive
            let isCovered = window.subviews.last !== navigationController.view
            XCTAssertEqual(isCovered, sensitiveScreens.contains(screen), "\(type(of: screen))")
            XCTAssertEqual(window.subviews.count, isCovered ? 2 : 1, "\(type(of: screen))")
            if isCovered {
                XCTAssertEqual(window.subviews.last?.backgroundColor, .systemBackground)
                XCTAssertEqual(window.subviews.last?.frame, window.bounds)
            }

            // ...and the cover goes away when the user is back in the app
            post(UIScene.willEnterForegroundNotification)
            post(UIScene.didActivateNotification)
            XCTAssertTrue(window.subviews.last === navigationController.view, "\(type(of: screen))")
        }
    }

    func testCoverGoesAwayWhenTheFlowEndsInBackground() {
        // Given a covered web flow
        let navigationController = makeWebNavigationController()
        window.addSubview(navigationController.view)
        post(UIScene.didEnterBackgroundNotification)
        XCTAssertEqual(window.subviews.count, 2)

        // When the host removes the flow and gives the window to another scene before the app returns
        navigationController.view.removeFromSuperview()
        window.windowScene = nil
        post(UIScene.didActivateNotification)

        // Then no cover stays on the host's window
        XCTAssertTrue(window.subviews.isEmpty)
    }

    func testCoversSensitiveScreenThatSlidesOut() {
        // Given a push from a sensitive screen to another screen
        let navigationController = IdentityFlowNavigationController(
            rootViewController: PhoneOtpViewController(phoneOtpContent: PhoneOtpPageMock.default, sheetController: sheetController)
        )
        window.rootViewController = navigationController
        window.isHidden = false
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) // The first screen must appear
        navigationController.pushViewController(UIViewController(), animated: true)

        // When the app goes to the background before the push ends
        let subviewCount = window.subviews.count
        post(UIScene.didEnterBackgroundNotification)

        // Then a cover hides the window
        XCTAssertEqual(window.subviews.count, subviewCount + 1)
    }

    func testCoversWhenTheAppSwitcherOpensFromTheApp() {
        let form = PhoneOtpViewController(phoneOtpContent: PhoneOtpPageMock.default, sheetController: sheetController)
        for (screen, isCameraPermissionUndecided) in [(makeWebViewController(), false), (form, true)] {
            // Given a sensitive screen that can't show the camera permission alert
            let navigationController = TestNavigationController(rootViewController: screen)
            navigationController.mockIsCameraPermissionUndecided = isCameraPermissionUndecided
            window.addSubview(navigationController.view)
            defer { navigationController.view.removeFromSuperview() }

            // When the app becomes inactive, but doesn't go to the background
            post(UIScene.willDeactivateNotification)

            // Then a cover hides the window until the app is active again
            XCTAssertEqual(window.subviews.count, 2)
            post(UIScene.didActivateNotification)
            XCTAssertEqual(window.subviews, [navigationController.view])
        }
    }

    func testDoesNotCoverForCameraPermissionAlertOrOtherScenes() {
        // Given a screen that asks for the camera permission
        let navigationController = TestNavigationController(rootViewController: makeWebViewController())
        navigationController.mockIsCameraPermissionUndecided = true
        window.addSubview(navigationController.view)

        // When the alert makes the scene inactive, or another scene goes to the background
        post(UIScene.willDeactivateNotification)
        // (`nil` instead of a fake scene, because UIKit also observes this notification)
        NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: nil)

        // Then the screen stays visible
        XCTAssertEqual(window.subviews, [navigationController.view])
    }

    func testCoversFullScreenPicker() {
        // Given a full screen picker that took the flow out of the window
        let picker = UIViewController()
        window.addSubview(picker.view)
        let navigationController = TestNavigationController(rootViewController: makeWebViewController())
        navigationController.mockPresentedViewController = picker
        navigationController.loadViewIfNeeded()

        // When the app goes to the background
        post(UIScene.didEnterBackgroundNotification)

        // Then the cover is on top of the picker
        XCTAssertEqual(window.subviews.count, 2)
        XCTAssertTrue(window.subviews.first === picker.view)
    }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: window.windowScene)
    }

    private func makeWebNavigationController() -> UINavigationController {
        return VerificationFlowWebViewController.makeInNavigationController(
            clientSecret: .init(verificationSessionId: "", urlToken: "123"),
            delegate: nil
        )
    }

    private func makeWebViewController() -> UIViewController {
        return VerificationFlowWebViewController(
            startUrl: VerifyWebURLHelper.startURL(fromToken: ""),
            delegate: nil
        )
    }

    private final class TestNavigationController: PrivacyNavigationController {
        /// `presentedViewController` is not updated without a host app
        var mockPresentedViewController: UIViewController?
        override var presentedViewController: UIViewController? { mockPresentedViewController }

        var mockIsCameraPermissionUndecided = false
        override var isCameraPermissionUndecided: Bool { mockIsCameraPermissionUndecided }
    }
}
