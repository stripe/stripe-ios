//
//  CheckoutShippingAddressBackButtonTintReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@_spi(InternalOnlyAPI) @testable import StripeCore
@_spi(InternalOnlyAPI) @testable @_spi(CheckoutSessionPreview) import StripePaymentSheet
@_spi(InternalOnlyAPI) @testable import StripeUICore
import UIKit
import XCTest

@MainActor
final class CheckoutShippingAddressBackButtonTintReproTests: XCTestCase {

    /// `ShippingAddressElement.Configuration.Appearance.Colors.icon` is documented as "The color used
    /// for navigation icons". The Shipping Address Element sheet has two navigation icons: the close
    /// button on the address form, and the back button on the address autocomplete screen that the
    /// form pushes when the customer taps the address line. Both should use `colors.icon`, the same
    /// way Payment Element tints its close and back buttons.
    func testAutocompleteBackButtonUsesConfiguredIconColor() async throws {
        // Given a Checkout Session that collects US shipping addresses and has no shipping address yet
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )

        // ...and a Shipping Address Element whose navigation icons are red
        var shippingAddressElementConfiguration = ShippingAddressElement.Configuration()
        shippingAddressElementConfiguration.appearance.colors.icon = .systemRed
        configuration.shippingAddressElement = shippingAddressElementConfiguration
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: CheckoutTestHelpers.makeOpenSession(allowedCountries: ["US"]),
                configuration: configuration,
                paymentElementConfiguration: nil,
                expressCheckoutElementConfiguration: nil
            )
        )
        addTeardownBlock { @MainActor in
            HTTPStubs.removeAllStubs()
        }
        XCTAssertNil(checkout.session.shippingAddress, "Precondition: the session has no shipping address")
        let shippingAddressElement = checkout.getShippingAddressElement()
        let addressViewController = try XCTUnwrap(shippingAddressElement.addressViewController)

        // ...and a key window to present from, with animations off so transitions finish quickly
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
            window.frame = windowScene.coordinateSpace.bounds
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        let presentingViewController = UIViewController()
        window.rootViewController = presentingViewController
        window.makeKeyAndVisible()
        let animationsWereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        addTeardownBlock { @MainActor in
            presentingViewController.dismiss(animated: false)
            window.isHidden = true
            UIView.setAnimationsEnabled(animationsWereEnabled)
        }

        // ...and the app's own tint, read before presenting because UIKit dims views behind a modal
        let appTintColor = try XCTUnwrap(
            presentingViewController.view.tintColor?.resolvedColor(with: presentingViewController.traitCollection),
            "Precondition: the presenting screen has an inherited tint color"
        )

        // When the customer opens the shipping address sheet
        shippingAddressElement.present(from: presentingViewController, completion: nil)
        let navigationController = try XCTUnwrap(
            presentingViewController.presentedViewController as? UINavigationController,
            "Precondition: the sheet is presented in a navigation controller"
        )
        XCTAssertTrue(
            navigationController.viewControllers.first === addressViewController,
            "Precondition: the address form is the sheet's first screen"
        )
        _ = await addressViewController.initialAddressDetails()
        await waitForBackButtonTintReproCondition("the address form is on screen with its fields loaded") {
            addressViewController.viewIfLoaded?.window != nil && addressViewController.addressSection != nil
        }

        // ...and the form shows the collapsed US autocomplete address line
        let addressSection = try XCTUnwrap(addressViewController.addressSection, "Precondition: the address fields loaded")
        XCTAssertEqual(addressSection.selectedCountryCode, "US", "Precondition: the form defaults to the US")
        let autoCompleteLine = try XCTUnwrap(
            addressSection.autoCompleteLine,
            "Precondition: with no saved address, a US form shows the collapsed autocomplete address line"
        )

        // ...and the form's close button already uses colors.icon
        let traits = navigationController.navigationBar.traitCollection
        let expectedIconColor = UIColor.systemRed.resolvedColor(with: traits)
        let closeButton = try XCTUnwrap(
            addressViewController.navigationItem.leftBarButtonItem?.customView,
            "Precondition: the address form shows a close button"
        )
        XCTAssertEqual(
            closeButton.tintColor?.resolvedColor(with: traits),
            expectedIconColor,
            "Precondition: the close button uses colors.icon"
        )

        // ...and the app's own tint is something other than colors.icon, so inheriting it can't pass by accident
        XCTAssertNotEqual(appTintColor, expectedIconColor, "Precondition: the app's tint differs from colors.icon")

        // ...and the customer taps the address line, which pushes the autocomplete screen
        autoCompleteLine.didTap()
        await waitForBackButtonTintReproCondition("the autocomplete screen is pushed with a back button") {
            navigationController.topViewController is AutoCompleteViewController
                && navigationController.navigationBar.backItem === addressViewController.navigationItem
        }
        let autoCompleteViewController = try XCTUnwrap(
            navigationController.topViewController as? AutoCompleteViewController,
            "Precondition: the autocomplete screen is on top"
        )
        XCTAssertFalse(navigationController.isNavigationBarHidden, "Precondition: the navigation bar is visible")
        XCTAssertFalse(
            autoCompleteViewController.navigationItem.hidesBackButton,
            "Precondition: the autocomplete screen shows the system back button"
        )

        // Then the autocomplete screen's back button uses colors.icon, matching the close button.
        // The system back button takes its color from the navigation bar's tint.
        let backButtonColor = navigationController.navigationBar.tintColor?.resolvedColor(with: traits)
        XCTAssertEqual(
            backButtonColor,
            expectedIconColor,
            "The autocomplete screen's back button is tinted \(String(describing: backButtonColor)), inherited from the app's tint (\(appTintColor)), instead of colors.icon (\(expectedIconColor)). Only the close button on the address form uses colors.icon."
        )
    }

    // MARK: - Helpers

    /// Waits for UIKit to finish a presentation or push, failing with a precondition message on timeout.
    private func waitForBackButtonTintReproCondition(
        _ description: String,
        timeout: TimeInterval = 5,
        condition: @escaping () -> Bool
    ) async {
        let conditionMet = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            condition()
        }, object: nil)
        conditionMet.expectationDescription = "Precondition: \(description)"
        await fulfillment(of: [conditionMet], timeout: timeout)
    }
}
