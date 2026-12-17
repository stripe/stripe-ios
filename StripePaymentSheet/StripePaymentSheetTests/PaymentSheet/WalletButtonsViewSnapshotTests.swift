//
//  WalletButtonsViewSnapshotTests.swift
//  StripePaymentSheetTests
//

import PassKit
import StripeCoreTestUtils
@_spi(InternalOnlyAPI)@testable import StripePaymentSheet
@_spi(InternalOnlyAPI)@testable import StripePaymentsTestUtils
import SwiftUI
import UIKit
import XCTest

@MainActor
class WalletButtonsViewSnapshotTests: STPSnapshotTestCase {

    override func setUp() {
        super.setUp()
        // On newer iOS versions, PKPaymentButton draws its content in a system-rendered slot view, which only shows up in snapshots taken with `drawHierarchy`.
        usesDrawViewHierarchyInRect = true
    }

    /// Makes a window that's attached to the app's window scene.
    /// On newer iOS versions, the system only renders the Apple Pay button's content in windows that are part of a scene.
    private func makeWindow(frame: CGRect) -> UIWindow {
        guard let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return UIWindow(frame: frame)
        }
        let window = UIWindow(windowScene: windowScene)
        window.frame = frame
        return window
    }

    /// On newer iOS versions, the system delivers the Apple Pay button's content asynchronously, so wait until it's drawn before taking a snapshot.
    /// - Note: This assumes light mode, where the Apple Pay button is black.
    private func waitForApplePayButtonToRender(in view: UIView, file: StaticString = #filePath, line: UInt = #line) {
        view.layoutIfNeeded()
        guard let button = view.firstDescendant(ofType: PKPaymentButton.self) else {
            XCTFail("Couldn't find the Apple Pay button", file: file, line: line)
            return
        }
        // A point inside the button's background, away from its corners and logo.
        let samplePoint = button.convert(CGPoint(x: 20, y: button.bounds.midY), to: view)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if view.isDark(at: samplePoint) {
                return
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("The Apple Pay button didn't render", file: file, line: line)
    }

    @available(iOS 16.0, *)
    func testWalletButtonsView() {
        let flowController = PaymentSheet.FlowController(configuration: ._testValue_MostPermissive(), loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: nil, file: #filePath, line: #line)
    }

    @available(iOS 16.0, *)
    func testWalletButtonsViewWithCustomHeight() {
        // Create a configuration with custom primary button height
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.height = 60

        let flowController = PaymentSheet.FlowController(configuration: config, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "custom_height_60", file: #filePath, line: #line)
    }

    @available(iOS 16.0, *)
    func testWalletButtonsViewWithTallHeight() {
        // Create a configuration with tall primary button height
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.height = 80

        let flowController = PaymentSheet.FlowController(configuration: config, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "custom_height_80", file: #filePath, line: #line)
    }

    @available(iOS 16.0, *)
    func testWalletButtonsViewWithLinkEmail() {
        // Set up a Link account with email
        let linkAccount = PaymentSheetLinkAccount._testValue(email: "user@example.com", isRegistered: true)
        LinkAccountContext.shared.account = linkAccount

        let flowController = PaymentSheet.FlowController(configuration: ._testValue_MostPermissive(), loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "link_with_email", file: #filePath, line: #line)

        // Clean up
        LinkAccountContext.shared.account = nil
    }

    @available(iOS 16.0, *)
    func testWalletButtonsViewWithLinkEmailTallHeight() {
        // Set up a Link account with email
        let linkAccount = PaymentSheetLinkAccount._testValue(email: "user@example.com", isRegistered: true)
        LinkAccountContext.shared.account = linkAccount

        // Create a configuration with tall primary button height
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.height = 80

        let flowController = PaymentSheet.FlowController(configuration: config, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "link_with_email_tall_height", file: #filePath, line: #line)

        // Clean up
        LinkAccountContext.shared.account = nil
    }

    @available(iOS 16.0, *)
    // @iOS26
    func testWalletButtonsViewWithCustomCornerRadius() {
        // Create a configuration with custom corner radius
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.cornerRadius = 12.0

        let flowController = PaymentSheet.FlowController(configuration: config, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = makeWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        waitForApplePayButtonToRender(in: vc.view)
        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "custom_corner_radius", file: #filePath, line: #line)
    }

    @available(iOS 16.0, *)
    // @iOS26
    func testWalletButtonsViewWithPrimaryButtonCornerRadius() {
        // Create a configuration with custom primary button corner radius (overrides general corner radius)
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.cornerRadius = 6.0
        config.appearance.primaryButton.cornerRadius = 16.0

        let flowController = PaymentSheet.FlowController(configuration: config, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let WalletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        let vc = UIHostingController(rootView: WalletButtonsView)

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = makeWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        waitForApplePayButtonToRender(in: vc.view)
        // Shadow rendering isn't deterministic enough, give a slightly larger perPixelTolerance
        STPSnapshotVerifyView(vc.view, identifier: "primary_button_corner_radius", file: #filePath, line: #line)
    }

    // The Apple Pay button should have the same nearly square corners as the Link button, not PassKit's default rounded corners.
    @available(iOS 16.0, *)
    // @iOS26
    func testWalletButtonsViewWithSmallPrimaryButtonCornerRadius() {
        // Given a small primary button corner radius on a taller than default button
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.cornerRadius = 4.0
        config.appearance.primaryButton.height = 48

        // Then the Apple Pay and Link buttons have matching corners
        verifyWalletButtons(configuration: config, identifier: "small_corner_radius")
    }

    @available(iOS 16.0, *)
    // @iOS26
    func testWalletButtonsViewWithSquarePrimaryButtonCorners() {
        // Given a primary button corner radius of zero
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.cornerRadius = 0

        // Then the Apple Pay and Link buttons both have square corners
        verifyWalletButtons(configuration: config, identifier: "square_corners")
    }

    // PKPaymentButton renders a capsule when its corner radius exceeds roughly a third of its height.
    // The Apple Pay button should still match the Link button rather than become a capsule.
    @available(iOS 16.0, *)
    // @iOS26
    func testWalletButtonsViewWithLargePrimaryButtonCornerRadius() {
        // Given a corner radius larger than a third of the button height, but smaller than a capsule
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.appearance.primaryButton.cornerRadius = 22.0
        config.appearance.primaryButton.height = 60

        // Then the Apple Pay and Link buttons have matching corners
        verifyWalletButtons(configuration: config, identifier: "large_corner_radius")
    }

    @available(iOS 16.0, *)
    private func verifyWalletButtons(
        configuration: PaymentSheet.Configuration,
        identifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let flowController = PaymentSheet.FlowController(configuration: configuration, loadResult: ._testValue(paymentMethodTypes: [], savedPaymentMethods: []), analyticsHelper: ._testValue())
        let walletButtonsView = WalletButtonsView(
            flowController: flowController,
            confirmHandler: { _ in },
            orderedWallets: [.applePay, .link]
        )
        // Pad the buttons so their corners aren't flush against the edge of the snapshot.
        let vc = UIHostingController(rootView: walletButtonsView.padding())

        // Need to host the SwiftUI view in a window for iOSSnapshotTestCase to work:
        let window = makeWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 220))
        window.rootViewController = vc
        window.makeKeyAndVisible()

        waitForApplePayButtonToRender(in: vc.view, file: file, line: line)
        STPSnapshotVerifyView(vc.view, identifier: identifier, file: file, line: line)
    }
}

private extension UIView {
    func firstDescendant<T: UIView>(ofType type: T.Type) -> T? {
        for subview in subviews {
            if let match = subview as? T ?? subview.firstDescendant(ofType: type) {
                return match
            }
        }
        return nil
    }

    /// Draws the view the same way snapshots do and returns whether the pixel at `point` is dark.
    func isDark(at point: CGPoint) -> Bool {
        var pixel = [UInt8](repeating: 255, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        // Flip to UIKit's coordinate system and move `point` onto the context's single pixel.
        context.translateBy(x: 0, y: 1)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -point.x, y: -point.y)
        UIGraphicsPushContext(context)
        drawHierarchy(in: bounds, afterScreenUpdates: true)
        UIGraphicsPopContext()
        return pixel[3] > 128 && pixel[0] < 128
    }
}
