//
//  CheckoutCurrencySelectorWhileUpdatingTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

extension CheckoutTests {

    func testLiveCurrencySelectorTapDuringConfirmationShowsNoErrorAfterPayment() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()
        // Loading the Checkout Session populates Link with the session's email, which can leak into other tests
        addTeardownBlock { @MainActor in LinkAccountContext.shared.account = nil }

        // Given a live USD Checkout Session that Adaptive Pricing localizes to EUR for a customer in Germany,
        // with the Currency Selector Element on screen as the integration guide adds it
        let (checkout, window, currencySelector) = try await makeLiveAdaptivePricingCheckout(includePaymentElement: true)
        XCTAssertTrue(checkout.session.adaptivePricingActive, "Precondition: Adaptive Pricing is active")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "eur", "Precondition: the session is localized to EUR")
        let usdButton = try XCTUnwrap(currencyOptionButton("usd", in: currencySelector.uiView), "Couldn't find the USD option")
        // ...and precondition that the USD option accepts touches while Checkout is idle, so the tap helper can deliver taps
        XCTAssertTrue(currencyOptionAcceptsTouches(usdButton, in: window), "Precondition: USD option accepts touches while idle")
        XCTAssertNil(visibleCurrencySelectorErrorText(in: currencySelector.uiView), "Precondition: no error is shown")

        // ...and a selected 4242 card
        selectTestCard(on: checkout)
        try await checkout.awaitPendingOperations()
        XCTAssertFalse(checkout.isUpdating, "Precondition: Checkout is idle before confirming")
        STPAnalyticsClient.sharedClient._testLogHistory = []

        // When the merchant confirms the Checkout Session
        let confirmTask = Task { await checkout.confirm(from: window.rootViewController) }
        // ...and the customer taps USD while confirmation is in progress
        try await pollUntil { checkout.isUpdating }
        let tapWasDelivered = tapCurrencyOptionIfItAcceptsTouches(usdButton, in: window)
        let result = await confirmTask.value

        // Then (preconditions) the payment succeeds in EUR and completes the session
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Precondition: expected confirmation to complete, got \(result)")
        }
        XCTAssertEqual(paymentStatus, .paid, "Precondition: the payment succeeded")
        XCTAssertEqual(checkout.session.status, .complete(.paid), "Precondition: the session is complete")
        // ...wait for any queued currency change to finish and the Currency Selector Element to report its outcome
        _ = try? await checkout.awaitPendingOperations()
        try await pollUntil(timeout: 15) {
            let events = STPAnalyticsClient.sharedClient._testLogHistory.compactMap { $0["event"] as? String }
            let currencyChangeFinished = events.contains(STPAnalyticEvent.adaptivePricingCurrencyToggled.rawValue)
                || events.contains(STPAnalyticEvent.adaptivePricingCurrencyToggledFailed.rawValue)
            return !checkout.isUpdating && (!tapWasDelivered || currencyChangeFinished)
        }

        // Then the Currency Selector Element ignored the tap while confirmation was in progress
        XCTAssertFalse(tapWasDelivered, "Currency Selector Element should ignore taps while confirmation is in progress")
        // ...and no error appears under it after the successful payment
        XCTAssertNil(
            visibleCurrencySelectorErrorText(in: currencySelector.uiView),
            "No error should appear under the Currency Selector Element after a successful payment"
        )
    }

    func testLiveCurrencySelectorTapDuringServerUpdateIsIgnored() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()
        // Loading the Checkout Session populates Link with the session's email, which can leak into other tests
        addTeardownBlock { @MainActor in LinkAccountContext.shared.account = nil }

        // Given a live USD Checkout Session that Adaptive Pricing localizes to EUR for a customer in Germany,
        // with the Currency Selector Element on screen as the integration guide adds it
        let (checkout, window, currencySelector) = try await makeLiveAdaptivePricingCheckout(includePaymentElement: false)
        XCTAssertTrue(checkout.session.adaptivePricingActive, "Precondition: Adaptive Pricing is active")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "eur", "Precondition: the session is localized to EUR")
        let usdButton = try XCTUnwrap(currencyOptionButton("usd", in: currencySelector.uiView), "Couldn't find the USD option")
        // ...and precondition that the USD option accepts touches while Checkout is idle, so the tap helper can deliver taps
        XCTAssertTrue(currencyOptionAcceptsTouches(usdButton, in: window), "Precondition: USD option accepts touches while idle")

        // ...and a merchant server update that is still running
        let gate = CurrencySelectorServerUpdateGate()
        let serverUpdateTask = Task {
            try await checkout.runServerUpdate {
                await gate.wait()
            }
        }
        try await pollUntil { checkout.isUpdating && gate.isWaiting }

        // When the customer taps USD while the server update is running
        let tapWasDelivered = tapCurrencyOptionIfItAcceptsTouches(usdButton, in: window)
        if tapWasDelivered {
            // ...make sure the currency change is queued behind the server update before it finishes
            try await pollUntil { checkout.pendingOperations.count == 2 }
        }
        // ...and the merchant's server update finishes, after which Checkout re-fetches the session
        gate.release()
        try await serverUpdateTask.value
        _ = try? await checkout.awaitPendingOperations()
        try await pollUntil(timeout: 15) { !checkout.isUpdating }

        // Then the Currency Selector Element ignored the tap while the update was in progress
        XCTAssertFalse(tapWasDelivered, "Currency Selector Element should ignore taps while a Checkout update is in progress")
        // ...and the session keeps EUR
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "eur")
    }

    // MARK: - Helpers

    /// Loads a live us_tax Checkout Session for a customer located in Germany and hosts its Currency Selector Element's
    /// UIKit view in a key window, as a UIKit integration following the guide would.
    private func makeLiveAdaptivePricingCheckout(
        includePaymentElement: Bool
    ) async throws -> (CheckoutElementsController, UIWindow, CurrencySelectorElement) {
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            customerEmailLocation: "DE"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.currencySelectorElement = .init()
        if includePaymentElement {
            configuration.paymentElement = .init()
        }
        // Passive hCaptcha needs a key window in the app's scene for its web view, so make it before loading
        let window = makeCurrencySelectorKeyWindow()
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Pin the Currency Selector Element's view to the top of the window without disabling it
        let currencySelector = try XCTUnwrap(checkout.getCurrencySelectorElement(), "Currency Selector Element wasn't created")
        let hostView = try XCTUnwrap(window.rootViewController?.view)
        let currencyView = currencySelector.uiView
        currencyView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(currencyView)
        NSLayoutConstraint.activate([
            currencyView.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor),
            currencyView.leadingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.leadingAnchor),
            currencyView.trailingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.trailingAnchor),
        ])
        window.layoutIfNeeded()
        return (checkout, window, currencySelector)
    }

    /// Makes a key window in the app's scene and hides it when the test ends.
    private func makeCurrencySelectorKeyWindow() -> UIWindow {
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
    private func selectTestCard(on checkout: CheckoutElementsController) {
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

    /// Finds the selector option button for a currency, identified as `currency_option_<code>`.
    private func currencyOptionButton(_ currency: String, in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityIdentifier == "currency_option_\(currency)" {
            return button
        }
        for subview in view.subviews {
            if let button = currencyOptionButton(currency, in: subview) {
                return button
            }
        }
        return nil
    }

    /// Models UIKit touch delivery to the center of `button`. Hit-testing honors `isUserInteractionEnabled`, `isHidden`,
    /// and `alpha` on the button and its ancestors, and a disabled UIControl ignores touches.
    private func currencyOptionAcceptsTouches(_ button: UIButton, in window: UIWindow) -> Bool {
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
        guard let hitView = window.hitTest(center, with: nil), hitView.isDescendant(of: button) else {
            return false
        }
        return button.isEnabled
    }

    /// Taps `button` the way a customer would, returning whether UIKit would have delivered the tap.
    private func tapCurrencyOptionIfItAcceptsTouches(_ button: UIButton, in window: UIWindow) -> Bool {
        guard currencyOptionAcceptsTouches(button, in: window) else {
            return false
        }
        button.sendActions(for: .touchUpInside)
        return true
    }

    /// Returns the text of the Currency Selector Element's error label when it's visible. The option and caption labels
    /// live in the TwoOptionSelectorView, so that subtree is skipped.
    private func visibleCurrencySelectorErrorText(in view: UIView) -> String? {
        if view is TwoOptionSelectorView || view.isHidden {
            return nil
        }
        if let label = view as? UILabel, let text = label.text, !text.isEmpty {
            return text
        }
        for subview in view.subviews {
            if let text = visibleCurrencySelectorErrorText(in: subview) {
                return text
            }
        }
        return nil
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func pollUntil(
        timeout: TimeInterval = 10,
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
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Holds a merchant server update open until the test releases it.
@MainActor
private final class CurrencySelectorServerUpdateGate {

    private var continuation: CheckedContinuation<Void, Never>?

    var isWaiting: Bool {
        continuation != nil
    }

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
