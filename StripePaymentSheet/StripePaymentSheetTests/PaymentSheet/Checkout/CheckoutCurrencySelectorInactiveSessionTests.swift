//
//  CheckoutCurrencySelectorInactiveSessionTests.swift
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

    func testLiveCurrencySelectorShowsServerMessageWhenSessionIsNoLongerActive() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()
        // Loading the Checkout Session populates Link with the session's email, which can leak into other tests
        addTeardownBlock { @MainActor in LinkAccountContext.shared.account = nil }

        // Given a live USD Checkout Session that Adaptive Pricing localizes to EUR for a customer in Germany
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            customerEmailLocation: "DE"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.currencySelectorElement = .init()
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        // Passive hCaptcha needs a key window in the app's scene for its web view, so make it before loading
        let window = makeInactiveSessionKeyWindow()
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // ...and preconditions that the session is open and localized to EUR
        XCTAssertTrue(checkout.session.adaptivePricingActive, "Precondition: Adaptive Pricing is active")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "eur", "Precondition: the session is in EUR")
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")

        // ...and the Currency Selector Element is on screen
        let currencySelector = try XCTUnwrap(checkout.getCurrencySelectorElement(), "Currency Selector Element wasn't created")
        let currencyView = currencySelector.uiView
        let hostView = try XCTUnwrap(window.rootViewController?.view)
        currencyView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(currencyView)
        NSLayoutConstraint.activate([
            currencyView.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor),
            currencyView.leadingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.leadingAnchor),
            currencyView.trailingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.trailingAnchor),
        ])
        window.layoutIfNeeded()

        // The element's container stack view arranges the TwoOptionSelectorView above the error label
        let containerStackView = try XCTUnwrap(
            currencyView.subviews.compactMap { $0 as? UIStackView }.first,
            "Couldn't find the Currency Selector Element's stack view"
        )
        let selector = try XCTUnwrap(
            containerStackView.arrangedSubviews.compactMap { $0 as? TwoOptionSelectorView }.first,
            "Couldn't find the currency selector"
        )
        let errorLabel = try XCTUnwrap(
            containerStackView.arrangedSubviews.compactMap { $0 as? UILabel }.first,
            "Couldn't find the error label"
        )
        XCTAssertEqual(selector.selectedItemId, "eur", "Precondition: EUR is selected")
        XCTAssertNil(errorLabel.text, "Precondition: no error is shown")

        // ...and another Checkout instance for the same session pays it, so the session is no longer active.
        // It keeps the Currency Selector Element configuration so it sees the same EUR presentment.
        var otherConfiguration = configuration
        otherConfiguration.paymentElement = .init()
        let otherCheckout = try await CheckoutElementsController(configuration: otherConfiguration)
        XCTAssertEqual(
            otherCheckout.session.presentmentDetails?.presentmentCurrency,
            "eur",
            "Precondition: the other instance sees the EUR presentment"
        )
        selectInactiveSessionTestCard(on: otherCheckout)
        let otherResult = await otherCheckout.confirm(from: window.rootViewController)
        guard case .completed(let paymentStatus) = otherResult else {
            return XCTFail("Precondition: expected the other instance to complete the session, got \(otherResult)")
        }
        XCTAssertEqual(paymentStatus, .paid, "Precondition: the other instance's payment succeeded")
        // ...while the first instance still shows the session as open, because it hasn't been refreshed
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the first instance still has an open session")

        // When the customer taps USD in the first instance's Currency Selector Element
        selector.select("usd", notifyDelegate: true)
        // ...and the failed update reaches the error label
        try await pollForInactiveSessionCondition(timeout: 15) { errorLabel.text != nil }

        // Then the error under the selector is the server's message, not a generic one
        XCTAssertFalse(errorLabel.isHidden, "The error label should be visible")
        let errorText = try XCTUnwrap(errorLabel.text)
        XCTAssertTrue(
            errorText.contains("no longer active"),
            "The error should be the server's inactive-session message, got \(errorText)"
        )
        XCTAssertNotEqual(errorText, NSError.stp_unexpectedErrorMessage(), "The error shouldn't be the generic message")
        // ...and the selector returns to the session's currency
        XCTAssertEqual(selector.selectedItemId, "eur", "The selector should return to EUR")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "eur")
    }

    // MARK: - Helpers

    /// Makes a key window in the app's scene and hides it when the test ends.
    private func makeInactiveSessionKeyWindow() -> UIWindow {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        return window
    }

    /// Selects a new 4242 card in Payment Element, as if the customer had filled in the card form.
    private func selectInactiveSessionTestCard(on checkout: CheckoutElementsController) {
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
        confirmParams.paymentMethodParams.card?.expMonth = 12
        confirmParams.paymentMethodParams.card?.expYear = 2040
        confirmParams.paymentMethodParams.card?.cvc = "123"
        confirmParams.setDefaultBillingDetailsIfNecessary(
            for: paymentElement.embeddedPaymentElement.configuration
        )
        paymentElement.embeddedPaymentElement._test_paymentOption = .new(confirmParams: confirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(
            embeddedPaymentElement: paymentElement.embeddedPaymentElement
        )
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card", "Precondition: a card is selected")
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func pollForInactiveSessionCondition(
        timeout: TimeInterval,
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
