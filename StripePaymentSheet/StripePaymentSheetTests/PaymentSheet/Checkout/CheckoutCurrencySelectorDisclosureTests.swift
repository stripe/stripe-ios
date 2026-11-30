//
//  CheckoutCurrencySelectorDisclosureTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

extension CheckoutTests {

    func testLiveCurrencySelectorHidesLocalFeeDetailsForMerchantCurrency() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()
        // Loading the Checkout Session populates Link with the session's email, which can leak into other tests
        addTeardownBlock { @MainActor in LinkAccountContext.shared.account = nil }

        // Given a live us_tax Checkout Session in USD for a customer located in Canada
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            customerEmailLocation: "CA"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.currencySelectorElement = .init()
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // ...and preconditions that Adaptive Pricing localized the session to CAD, whose disclosure has fee details
        XCTAssertEqual(checkout.session.currency, "usd")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "cad")
        let cadDetails = try XCTUnwrap(
            checkout.session.exchangeRateMeta?.details,
            "Precondition: the CAD disclosure includes fee details"
        )

        // ...and the currency selector is on screen
        let element = try XCTUnwrap(checkout.getCurrencySelectorElement())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        let currencyView = element.uiView
        currencyView.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(currencyView)
        NSLayoutConstraint.activate([
            currencyView.topAnchor.constraint(equalTo: host.view.topAnchor),
            currencyView.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            currencyView.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
        ])
        window.layoutIfNeeded()

        // The selector is the TwoOptionSelectorView inside the element's container stack view
        let selector = try XCTUnwrap(
            currencyView.subviews
                .compactMap { ($0 as? UIStackView)?.arrangedSubviews.compactMap { $0 as? TwoOptionSelectorView }.first }
                .first,
            "Couldn't find the currency selector"
        )
        // ExpandableDetailView has a tappable caption label and a separate label for the expanded details
        let detailSubviews = selector.expandableDetailView.subviews
        let captionLabel = try XCTUnwrap(
            detailSubviews.compactMap { $0 as? TappableAttributedLabel }.first,
            "Couldn't find the caption label"
        )
        let detailLabel = try XCTUnwrap(
            detailSubviews.compactMap { $0 as? UILabel }.first { !($0 is TappableAttributedLabel) },
            "Couldn't find the detail label"
        )

        // ...and precondition that the details toggle is offered while CAD is selected
        XCTAssertTrue(
            captionLabel.text?.hasSuffix(String.Localized.showDetails) == true,
            "Precondition: CAD caption offers details, got \(captionLabel.text ?? "nil")"
        )

        // When the customer taps USD in the currency selector, which updates the live session
        selector.select("usd", notifyDelegate: true)
        try await waitForCurrencySelectorCondition {
            checkout.session.presentmentDetails?.presentmentCurrency == "usd" && !checkout.isUpdating
        }
        let meta = try XCTUnwrap(checkout.session.exchangeRateMeta)
        let expectedCaption = CurrencySelectorUtilities.caption(forSelectedCurrency: "usd", exchangeRateMeta: meta)
        // ...and the selector receives the updated session, which it does on a later main-queue hop
        try await waitForCurrencySelectorCondition {
            captionLabel.text?.hasPrefix(expectedCaption) == true
        }

        // ...and precondition that the server still sends the CAD fee details while USD is selected
        XCTAssertEqual(expectedCaption, String.Localized.bankExchangeRateDisclaimer)
        XCTAssertEqual(meta.details, cadDetails)

        // Then the caption is only the merchant-currency disclosure
        XCTAssertEqual(captionLabel.text, expectedCaption, "Merchant-currency caption should not offer details")

        // When the customer taps "Show details"
        UIView.performWithoutAnimation {
            selector.expandableDetailView.toggleExpansion()
        }
        window.layoutIfNeeded()

        // Then no conversion-fee details are shown for USD
        XCTAssertFalse(
            captionLabel.text?.contains(String.Localized.hideDetails) ?? false,
            "Caption after tapping: \(captionLabel.text ?? "nil")"
        )
        XCTAssertTrue(detailLabel.isHidden, "Fee details shown for USD: \(detailLabel.text ?? "nil")")
        XCTAssertNil(detailLabel.text)
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitForCurrencySelectorCondition(
        timeout: TimeInterval = 20,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Condition not met within \(timeout) seconds", file: file, line: line)
                throw CheckoutError.timedOut
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
