//
//  CheckoutClearPaymentOptionTests.swift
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

    /// After the merchant clears Payment Element's selection, a later session update shouldn't
    /// reselect the customer's saved card. The selection stays empty until the customer picks a
    /// payment method, so confirming can't charge the card the merchant cleared.
    func testLiveClearedPaymentOptionStaysClearedAfterShippingUpdate() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a fresh Customer with one saved Visa 4242, so no default is remembered for them
        let (customerID, savedCardID) = try await createCustomerWithSavedVisa()
        // ...and a card-only Checkout Session for that Customer that collects a shipping address
        // without automatic tax, so a shipping update doesn't call the server
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            customerID: customerID,
            allowedShippingCountries: ["US"]
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        // No Apple Pay merchant identifier, so Apple Pay is off and the saved card is the default
        configuration.paymentElement = .init()
        // Passive hCaptcha needs a key window so confirmation can send a token
        let window = makeClearPaymentOptionKeyWindow()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        XCTAssertFalse(
            checkout.session.shouldSendTaxRegion(for: "shipping"),
            "Precondition: shipping updates are local-only"
        )

        // ...and Payment Element lists the saved card and selects it on load
        XCTAssertEqual(
            embedded.savedPaymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: Payment Element lists exactly the saved card"
        )
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "card",
            "Precondition: the saved card is the session's payment option on load"
        )
        guard case .saved(let initialCard, _) = embedded._paymentOption else {
            return XCTFail("Precondition: expected the saved card to be selected on load, got \(String(describing: embedded._paymentOption))")
        }
        XCTAssertEqual(initialCard.stripeId, savedCardID, "Precondition: the saved card is selected on load")

        // When the merchant clears the selection
        try await checkout.clearPaymentOption()
        // ...which empties the session's payment option and Payment Element's selected row
        XCTAssertNil(checkout.session.paymentOption, "Precondition: clearPaymentOption cleared the session's payment option")
        XCTAssertNil(embedded._paymentOption, "Precondition: clearPaymentOption cleared Payment Element's selection")
        XCTAssertNil(
            embedded.embeddedPaymentMethodsView.selectedRowButton?.type,
            "Precondition: clearPaymentOption deselected the saved card row"
        )

        // ...and the merchant then makes a local-only shipping update, which rebuilds Payment Element
        try await checkout.updateShippingAddress(
            name: "Jane Doe",
            address: .init(
                country: "US",
                line1: "510 Townsend St",
                city: "San Francisco",
                state: "CA",
                postalCode: "94103"
            )
        )
        XCTAssertEqual(
            checkout.session.shippingAddress?.address.postalCode,
            "94103",
            "Precondition: the shipping update was committed"
        )

        // Then the selection is still cleared. Options are described briefly to keep failures readable.
        XCTAssertNil(
            checkout.session.paymentOption.map { "\($0.paymentMethodType) \($0.label) \($0.sublabel ?? "")" },
            "The saved card was reselected as the session's payment option after the merchant cleared it"
        )
        XCTAssertNil(
            embedded._paymentOption.map { describeRow(RowButtonType(paymentOption: $0)) },
            "Payment Element reselected a payment option after the merchant cleared saved card \(savedCardID)"
        )
        XCTAssertNil(
            embedded.embeddedPaymentMethodsView.selectedRowButton.map { describeRow($0.type) },
            "Payment Element reselected a row after the merchant cleared it"
        )

        // ...and confirming doesn't charge the card the merchant cleared
        let presentingViewController = try XCTUnwrap(window.rootViewController)
        let result = await checkout.confirm(from: presentingViewController)
        if case .completed(let paymentStatus) = result {
            XCTFail("Confirm charged the saved card the merchant cleared (payment status \(paymentStatus))")
        }
    }

    // MARK: - Helpers

    /// Describes a Payment Element row by its type, plus the payment method ID for saved payment methods.
    private func describeRow(_ rowType: RowButtonType) -> String {
        guard let savedPaymentMethod = rowType.savedPaymentMethod else {
            return rowType.analyticsIdentifier
        }
        return "saved \(savedPaymentMethod.stripeId)"
    }

    /// Makes a key window in the app's scene, which passive hCaptcha needs for its web view during confirmation.
    private func makeClearPaymentOptionKeyWindow() -> UIWindow {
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

    /// Creates a Customer on the US playground merchant with one attached Visa 4242 that can be
    /// redisplayed, and returns the Customer and card IDs.
    private func createCustomerWithSavedVisa() async throws -> (customerID: String, paymentMethodID: String) {
        // Create the Customer
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "clear-payment-option@example.com"
        )

        // ...and create a card with the merchant's publishable key
        let keyResponse = try await clearPaymentOptionPlaygroundRequest(endpoint: "publishable_key?merchant=US")
        let publishableKey = try XCTUnwrap(keyResponse["publishable_key"] as? String)
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2040
        cardParams.cvc = "123"
        let paymentMethod = try await STPAPIClient(publishableKey: publishableKey).createPaymentMethod(
            with: .init(card: cardParams, billingDetails: nil, allowRedisplay: .always, metadata: nil)
        )

        // ...and attach it to the Customer
        _ = try await clearPaymentOptionPlaygroundRequest(
            endpoint: "attach_payment_method",
            parameters: [
                "merchant": "US",
                "payment_method_id": paymentMethod.stripeId,
                "request_params": ["customer": customerID],
            ]
        )
        return (customerID, paymentMethod.stripeId)
    }

    /// Sends a request to the playground backend and returns its JSON response. Sends a GET when
    /// `parameters` is nil and a JSON POST otherwise.
    private func clearPaymentOptionPlaygroundRequest(
        endpoint: String,
        parameters: [String: Any]? = nil
    ) async throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + endpoint))
        var request = URLRequest(url: url)
        request.httpMethod = parameters == nil ? "GET" : "POST"
        if let parameters {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        }
        let session = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let (data, response) = try await session.data(for: request)
        let statusCode = try XCTUnwrap(response as? HTTPURLResponse).statusCode
        XCTAssertTrue(
            (200..<300).contains(statusCode),
            "Playground \(endpoint) failed: \(String(data: data, encoding: .utf8) ?? "")"
        )
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
