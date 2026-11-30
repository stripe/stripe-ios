//
//  CheckoutSavedSEPAMandateLiveTests.swift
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

    func testLiveSavedSEPAShowsMandateAfterMandateTextIsReadWithoutShowingPaymentElement() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a new DE customer and a live EUR Checkout Session for them that only offers SEPA Debit
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "sepa-mandate-\(UUID().uuidString.lowercased())@example.com",
            merchantCountry: "de"
        )
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["sepa_debit"],
            currency: "eur",
            amount: 1_000,
            merchantCountry: "de",
            customerID: customerID,
            savedPaymentMethodAllowRedisplayFilters: ["always"],
            returnURL: "stripe-ios-test://checkout-return"
        )
        let apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)

        // ...and the customer's only saved payment method is a redisplayable SEPA Debit account ending in 3000
        let paymentMethod = try await createRedisplayableSEPAPaymentMethod(apiClient: apiClient)
        try await attachSavedSEPAPaymentMethod(paymentMethod.stripeId, toCustomer: customerID)

        // ...and a key window, which passive captcha and the SDK's mandate sheet need
        let presenter = UIViewController()
        let window = makeSavedSEPAMandateKeyWindow(rootViewController: presenter)
        addTeardownBlock { @MainActor in
            presenter.dismiss(animated: false)
            window.isHidden = true
        }

        // ...and Payment Element is configured with the default displaysMandateText (true),
        // so Checkout, not the merchant, is responsible for showing the mandate
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = apiClient
        configuration.merchantDisplayName = "Checkout E2E"
        configuration.paymentElement = PaymentElement.Configuration()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let paymentElement = checkout.getPaymentElement()

        // ...precondition: the live session is the open EUR session with the saved SEPA method preselected
        XCTAssertEqual(checkout.session.currency, "eur", "Precondition: the session is in EUR")
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "sepa_debit",
            "Precondition: the saved SEPA Debit method is preselected"
        )
        // ...precondition: the selection behind that option is the attached saved method, not a new SEPA form
        guard case .saved(let preselectedPaymentMethod, _) = paymentElement.embeddedPaymentElement._paymentOption else {
            return XCTFail(
                "Precondition: expected the saved SEPA method to be preselected, got "
                    + String(describing: paymentElement.embeddedPaymentElement._paymentOption)
            )
        }
        XCTAssertEqual(preselectedPaymentMethod.stripeId, paymentMethod.stripeId, "Precondition: the attached SEPA method is preselected")
        XCTAssertEqual(preselectedPaymentMethod.sepaDebit?.last4, "3000", "Precondition: the saved IBAN ends in 3000")
        XCTAssertEqual(
            configuration.paymentElement?.displaysMandateText,
            true,
            "Precondition: displaysMandateText is left at its default"
        )
        // ...precondition: the merchant never showed Payment Element, either embedded or as a sheet
        XCTAssertFalse(paymentElement.uiView.hasBeenAttachedToWindow, "Precondition: the Payment Element view was never in a window")
        XCTAssertFalse(
            paymentElement.paymentSheetFlowController.didPresentAndContinue,
            "Precondition: the Payment Element sheet was never presented and continued"
        )

        // When the merchant reads the mandate text without displaying it
        let mandateText = try XCTUnwrap(
            checkout.session.paymentOption?.mandateText,
            "Precondition: the saved SEPA payment option has mandate text"
        )
        XCTAssertTrue(
            mandateText.string.contains("Checkout E2E"),
            "Precondition: the mandate text is the SEPA mandate for this merchant, got \(mandateText.string)"
        )

        // ...and confirms from its own Buy button
        var didComplete = false
        let confirmation = Task {
            let result = await checkout.confirm(from: presenter)
            didComplete = true
            return result
        }

        // ...and waits for either the SDK's SEPA mandate sheet or the end of confirmation
        try await waitUntilSavedSEPAMandateCondition(timeout: 15) {
            didComplete || presenter.presentedViewController?.children.first is SepaMandateViewController
        }
        let mandate = presenter.presentedViewController?.children.first as? SepaMandateViewController
        let sawMandate = mandate != nil
        if let mandate {
            // ...and no /confirm has completed while the mandate is showing
            XCTAssertEqual(checkout.session.status, .open, "The session should not be confirmed before the mandate is accepted")
            // ...and the customer accepts the mandate once the sheet finishes presenting
            try await waitUntilSavedSEPAMandateCondition {
                presenter.presentedViewController?.isBeingPresented == false
            }
            mandate.completion(true)
        }

        // Then the SEPA payment is submitted and stays processing (unpaid)
        let result = await confirmation.value
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Expected confirmation to complete, got \(result)")
        }
        XCTAssertEqual(paymentStatus, .unpaid, "A SEPA Debit payment should be processing after confirmation")
        XCTAssertEqual(checkout.session.status, .complete(.unpaid), "The live session should be complete after /confirm")
        // ...and Checkout showed its SEPA mandate before /confirm, even though the merchant read mandateText
        XCTAssertTrue(
            sawMandate,
            "Expected the SDK SEPA mandate before /confirm when Payment Element was never shown and displaysMandateText "
                + "is the default, even though mandateText was read; confirmation finished with \(result) and no mandate"
        )
    }

    /// Creates a SEPA Debit PaymentMethod for a German test IBAN that the customer has allowed to be redisplayed.
    private func createRedisplayableSEPAPaymentMethod(apiClient: STPAPIClient) async throws -> STPPaymentMethod {
        let sepaDebit = STPPaymentMethodSEPADebitParams()
        sepaDebit.iban = "DE89370400440532013000"

        let address = STPPaymentMethodAddress()
        address.line1 = "Invalidenstraße 117"
        address.city = "Berlin"
        address.postalCode = "10115"
        address.country = "DE"

        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.name = "Jenny Rosen"
        billingDetails.email = "jenny.rosen@example.com"
        billingDetails.address = address

        let params = STPPaymentMethodParams(sepaDebit: sepaDebit, billingDetails: billingDetails, metadata: nil)
        // Saved methods are only shown to the customer again if they allow redisplay
        params.allowRedisplay = .always
        return try await apiClient.createPaymentMethod(with: params)
    }

    /// Attaches a PaymentMethod to a Customer of the DE playground merchant through the playground backend's
    /// `attach_payment_method` endpoint, the same endpoint the Checkout Playground uses for returning customers.
    private func attachSavedSEPAPaymentMethod(_ paymentMethodID: String, toCustomer customerID: String) async throws {
        let url = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "attach_payment_method"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "merchant": "DE",
            "request_params": ["customer": customerID],
            "payment_method_id": paymentMethodID,
        ])
        let session = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let (data, response) = try await session.data(for: request)
        // Only success matters; the attached PaymentMethod's shape isn't relied on
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw SavedSEPAMandateTestError(
                message: "Precondition: attaching the SEPA method failed with \(statusCode): \(String(data: data, encoding: .utf8) ?? "")"
            )
        }
    }

    /// Makes a key window in the app's scene so passive captcha's web view and presented sheets work.
    private func makeSavedSEPAMandateKeyWindow(rootViewController: UIViewController) -> UIWindow {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        return window
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitUntilSavedSEPAMandateCondition(
        timeout: TimeInterval = 5,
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

/// A setup failure that carries the backend's response for the test log.
private struct SavedSEPAMandateTestError: LocalizedError {

    let message: String
    var errorDescription: String? { message }
}
