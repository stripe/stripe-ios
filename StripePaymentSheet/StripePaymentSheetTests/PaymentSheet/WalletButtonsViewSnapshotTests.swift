//
//  WalletButtonsViewSnapshotTests.swift
//  StripePaymentSheetTests
//

import StripeCoreTestUtils
@_spi(InternalOnlyAPI)@testable import StripePaymentSheet
@_spi(InternalOnlyAPI)@testable import StripePaymentsTestUtils
import SwiftUI
import UIKit

@MainActor
class WalletButtonsViewSnapshotTests: STPSnapshotTestCase {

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
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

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
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 428, height: 926))
        window.rootViewController = vc
        window.makeKeyAndVisible()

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

        // Then the Apple Pay and Link buttons have matching corners, in light and dark mode
        verifyWalletButtons(configuration: config, identifier: "small_corner_radius_light")
        verifyWalletButtons(configuration: config, userInterfaceStyle: .dark, identifier: "small_corner_radius_dark")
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
        userInterfaceStyle: UIUserInterfaceStyle = .light,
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
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 220))
        window.overrideUserInterfaceStyle = userInterfaceStyle
        window.rootViewController = vc
        window.makeKeyAndVisible()

        STPSnapshotVerifyView(vc.view, identifier: identifier, file: file, line: line)
    }
}
