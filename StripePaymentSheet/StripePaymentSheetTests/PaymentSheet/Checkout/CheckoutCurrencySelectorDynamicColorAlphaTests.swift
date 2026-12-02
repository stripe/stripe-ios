//
//  CheckoutCurrencySelectorDynamicColorAlphaTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import UIKit
import XCTest

@MainActor
final class CheckoutCurrencySelectorDynamicColorAlphaTests: XCTestCase {

    func testDarkModeDisclosureTextKeepsMinimumAlphaWhenTextSecondaryIsDynamic() async throws {
        // The stubbed Checkout helpers register global network stubs, so clear them when the test ends
        addTeardownBlock { @MainActor in HTTPStubs.removeAllStubs() }

        // Given a merchant secondary text color that's 80% opaque in light mode but only 20% opaque in dark mode,
        // like an asset catalog color or the dynamic color the React Native SDK builds from light and dark palettes
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lowAlphaInDarkMode = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.2)
                : UIColor.black.withAlphaComponent(0.8)
        }
        XCTAssertEqual(
            lowAlphaInDarkMode.resolvedColor(with: lightTraits).cgColor.alpha,
            0.8,
            accuracy: 0.01,
            "Precondition: the merchant color is 80% opaque in light mode"
        )
        XCTAssertEqual(
            lowAlphaInDarkMode.resolvedColor(with: darkTraits).cgColor.alpha,
            0.2,
            accuracy: 0.01,
            "Precondition: the merchant color is 20% opaque in dark mode"
        )

        // ...that the merchant assigns to the Currency Selector Element's appearance while the app is in light mode
        var appearance = CurrencySelectorElement.Configuration.Appearance()
        lightTraits.performAsCurrent {
            appearance.textSecondary = lowAlphaInDarkMode
        }

        // ...and an integration that always shows Checkout UI in dark mode
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.userInterfaceStyle = .alwaysDark
        var currencySelectorConfiguration = CurrencySelectorElement.Configuration()
        currencySelectorConfiguration.appearance = appearance
        configuration.currencySelectorElement = currencySelectorConfiguration

        // When Checkout loads an Adaptive Pricing session localized to GBP, which has an exchange-rate disclosure
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeCurrencySelectorConfiguration(
                apiResponse: CheckoutTestHelpers.makeAdaptivePricingSession(currency: "gbp"),
                configuration: configuration
            )
        )
        let currencySelectorView = try XCTUnwrap(
            checkout.getCurrencySelectorElement()?.uiView,
            "Precondition: Currency Selector Element is available for an Adaptive Pricing session"
        )

        // ...and the Currency Selector Element is shown in a window that follows the system's light mode
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        window.overrideUserInterfaceStyle = .light
        window.isHidden = false
        window.addSubview(currencySelectorView)
        currencySelectorView.frame = window.bounds
        window.layoutIfNeeded()

        // ...find the disclosure caption label and the expandable details label
        let selectorView = try XCTUnwrap(
            currencySelectorView.subviews
                .compactMap { ($0 as? UIStackView)?.arrangedSubviews.compactMap { $0 as? TwoOptionSelectorView }.first }
                .first,
            "Precondition: Currency Selector Element contains a two-option selector"
        )
        let detailView = selectorView.expandableDetailView
        let captionLabel = try XCTUnwrap(
            detailView.subviews.compactMap { $0 as? TappableAttributedLabel }.first,
            "Precondition: the disclosure caption label exists"
        )
        let detailsLabel = try XCTUnwrap(
            detailView.subviews.first { $0 is UILabel && !($0 is TappableAttributedLabel) } as? UILabel,
            "Precondition: the disclosure details label exists"
        )
        XCTAssertTrue(
            captionLabel.attributedText?.string.contains("1 GBP = 1.2871 USD") ?? false,
            "Precondition: the caption label shows the exchange-rate disclosure"
        )
        XCTAssertEqual(
            detailsLabel.text,
            "This string will come from the translation layer in the future",
            "Precondition: the details label shows the disclosure details"
        )
        XCTAssertEqual(
            captionLabel.traitCollection.userInterfaceStyle,
            .dark,
            "Precondition: the caption label is drawn in dark mode because of userInterfaceStyle = .alwaysDark"
        )
        XCTAssertEqual(
            detailsLabel.traitCollection.userInterfaceStyle,
            .dark,
            "Precondition: the details label is drawn in dark mode because of userInterfaceStyle = .alwaysDark"
        )

        // Resolve each label's text color the way UIKit does when drawing, using the label's own traits.
        // The details label is collapsed here, but its color is set once at setup and is what shows when expanded.
        let captionColor = try XCTUnwrap(
            captionLabel.attributedText?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
            "Precondition: the caption text has a foreground color"
        )
        let detailsColor = try XCTUnwrap(detailsLabel.textColor, "Precondition: the details label has a text color")
        let captionAlpha = captionColor.resolvedColor(with: captionLabel.traitCollection).cgColor.alpha
        let detailsAlpha = detailsColor.resolvedColor(with: detailsLabel.traitCollection).cgColor.alpha

        // Then the exchange-rate disclosure is drawn with at least the documented minimum alpha of 0.5
        XCTAssertGreaterThanOrEqual(
            captionAlpha,
            0.5,
            "The dark-mode disclosure caption is drawn at \(captionAlpha) alpha, below the documented 0.5 minimum. "
                + "The clamp only checked the light-mode color that was current when textSecondary was assigned."
        )
        XCTAssertGreaterThanOrEqual(
            detailsAlpha,
            0.5,
            "The dark-mode disclosure details are drawn at \(detailsAlpha) alpha, below the documented 0.5 minimum. "
                + "The clamp only checked the light-mode color that was current when textSecondary was assigned."
        )
    }

}
