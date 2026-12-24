//
//  ScreenCaptureCoverViewTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import UIKit
import XCTest

@testable import StripeIdentity

final class ScreenCaptureCoverViewTest: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
    private let sheetController = VerificationSheetControllerMock()

    override func setUp() {
        super.setUp()
        window.isHidden = false
    }

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    func testCoversOnlySensitiveScreensDuringCapture() throws {
        let content = try VerificationPageMock.response200.make()

        // Given a sensitive screen
        let phoneOtp = PhoneOtpViewController(phoneOtpContent: PhoneOtpPageMock.default, sheetController: sheetController)
        let cover = try XCTUnwrap(openAndFindCover(phoneOtp))
        XCTAssertTrue(cover.isHidden)

        // When a capture starts
        mockScreenCapture(true)

        // Then the cover hides the screen
        XCTAssertFalse(cover.isHidden)
        XCTAssertEqual(cover.frame, phoneOtp.view.bounds)

        // ...and also sensitive screens that open now, but no other screens
        let web = VerificationFlowWebViewController(startUrl: URL(string: "about:blank")!, delegate: nil)
        XCTAssertEqual(openAndFindCover(web)?.isHidden, false)
        let success = SuccessViewController(successContent: content.success, sheetController: sheetController)
        XCTAssertNil(openAndFindCover(success))

        // When the capture stops
        mockScreenCapture(false)

        // Then the cover goes away
        XCTAssertTrue(cover.isHidden)
    }

    func testClosesKeyboardDuringCapture() {
        // Given a screen with a cover
        let screen = EndEditingSpy()
        screen.addSubview(ScreenCaptureCoverView())

        // When a capture starts, and then the screen focuses a field again
        mockScreenCapture(true)
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)

        // Then the keyboard closes each time
        XCTAssertEqual(screen.endEditingCount, 2)
    }

    func testClosesUploadPickerDuringCapture() throws {
        // Given a photo picker over the upload screen
        let screen = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
            .makeDocumentFileUploadViewController(
                staticContent: try VerificationPageMock.response200.make(),
                sheetController: sheetController
            )
        let picker = PickerSpy()
        // The pickers do not open in a test target without an app
        let presentedViewController: @convention(block) (UIViewController) -> UIViewController? = { $0 === picker ? nil : picker }
        mockGetter(#selector(getter: UIViewController.presentedViewController), of: UIViewController.self, with: presentedViewController)

        // When a capture starts, and then the user taps on "Photo Library" in an open action sheet
        mockScreenCapture(true)
        screen.selectPhotoFromLibrary()

        // Then the picker closes, and no picker opens
        XCTAssertTrue(picker.didDismiss)
        XCTAssertNil(screen.test_presentedViewController)
    }

    private func openAndFindCover(_ screen: UIViewController) -> ScreenCaptureCoverView? {
        window.rootViewController = UINavigationController(rootViewController: screen)
        window.layoutIfNeeded()
        return screen.view.subviews.last as? ScreenCaptureCoverView
    }

    private final class EndEditingSpy: UIView {
        private(set) var endEditingCount = 0
        override func endEditing(_ force: Bool) -> Bool {
            endEditingCount += 1
            return super.endEditing(force)
        }
    }

    private final class PickerSpy: UIImagePickerController {
        private(set) var didDismiss = false
        override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) { didDismiss = true }
    }
}

extension XCTestCase {
    func mockScreenCapture(_ isCaptured: Bool) {
        let getter: @convention(block) (UIScreen) -> Bool = { _ in isCaptured }
        mockGetter(#selector(getter: UIScreen.isCaptured), of: UIScreen.self, with: getter)
        NotificationCenter.default.post(name: UIScreen.capturedDidChangeNotification, object: UIScreen.main)
    }

    /// Replaces the getter of a read-only UIKit property until the test ends
    fileprivate func mockGetter(_ selector: Selector, of type: AnyClass, with block: Any) {
        let method = class_getInstanceMethod(type, selector)!
        let original = method_setImplementation(method, imp_implementationWithBlock(block))
        addTeardownBlock { method_setImplementation(method, original) }
    }
}
