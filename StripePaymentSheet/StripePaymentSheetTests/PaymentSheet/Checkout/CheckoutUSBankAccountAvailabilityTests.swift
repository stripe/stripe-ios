//
//  CheckoutUSBankAccountAvailabilityTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// When a paid Checkout Session lists us_bank_account but doesn't set
    /// `payment_method_options.us_bank_account.verification_method`, the server uses its default
    /// verification method. Payment Element should still offer US bank account, as it does when the
    /// session sets `verification_method: automatic`.
    func testLiveCheckoutOffersUSBankAccountWithoutExplicitVerificationMethod() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given (control) a session that explicitly sets verification_method=automatic
        let controlCheckout = try await loadUSBankAccountCheckout(
            paymentMethodOptions: ["us_bank_account": ["verification_method": "automatic"]]
        )
        let controlPaymentElement = controlCheckout.getPaymentElement()

        // ...which offers US bank account. This shows that the merchant supports it, Financial
        // Connections is available and delayed payment methods are allowed.
        XCTAssertNotNil(
            controlCheckout.session.paymentMethodOptions?.usBankAccount,
            "Control precondition: init returns payment_method_options.us_bank_account"
        )
        XCTAssertTrue(
            controlPaymentElement.embeddedPaymentElement.loadResult.paymentMethodTypes.contains(.stripe(.USBankAccount)),
            "Control: with verification_method=automatic, US bank account should be offered. "
                + "Offered: \(controlPaymentElement.embeddedPaymentElement.loadResult.paymentMethodTypes)"
        )

        // Given a session created the same way but without payment_method_options
        let checkout = try await loadUSBankAccountCheckout(paymentMethodOptions: nil)
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        let session = checkout.session

        // ...which the backend offers us_bank_account for
        XCTAssertTrue(
            embedded.elementsSession.orderedPaymentMethodTypes.contains(.USBankAccount),
            "Precondition: init lists us_bank_account. "
                + "Ordered types: \(embedded.elementsSession.orderedPaymentMethodTypes.map(\.identifier))"
        )

        // ...and init now returns payment_method_options.us_bank_account populated with the
        // server's default verification method, even though the session set none. The server
        // previously omitted this, which is what dropped US bank account from Payment Element.
        let usBankOptions = try XCTUnwrap(
            session.paymentMethodOptions?.usBankAccount,
            "Precondition: init returns us_bank_account options with a default verification method"
        )
        XCTAssertTrue(
            usBankOptions.verificationMethod.isValidForPaymentSheet,
            "Precondition: the server's default verification method is valid for PaymentSheet. "
                + "Got \(usBankOptions.verificationMethod)"
        )

        // ...and the session collects a payment without setting up us_bank_account for future use
        XCTAssertFalse(session.noPaymentRequired, "Precondition: the session requires a payment")
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 2000, "Precondition: session total")
        XCTAssertNil(session.setupFutureUsage(for: .USBankAccount), "Precondition: no us_bank_account SFU")

        // When reading the payment methods that Payment Element offers in each presentation
        let embeddedTypes = embedded.loadResult.paymentMethodTypes
        let sheetTypes = paymentElement.paymentSheetFlowController.viewController.loadResult.paymentMethodTypes
        let rowTypes = embedded.embeddedPaymentMethodsView.rowButtons.map(\.type)

        // ...and why the SDK does or doesn't support adding a US bank account
        let availability = PaymentSheet.PaymentMethodType.supportsAdding(
            paymentMethod: .USBankAccount,
            configuration: embedded.configuration,
            intent: embedded.intent,
            elementsSession: embedded.elementsSession
        )
        let details = "supportsAdding(.USBankAccount) = \(availability); row types = \(rowTypes)"

        // Then the view presentation offers US bank account
        XCTAssertTrue(
            embeddedTypes.contains(.stripe(.USBankAccount)),
            "Embedded offered \(embeddedTypes), without US bank account. \(details)"
        )

        // ...and so does the sheet presentation
        XCTAssertTrue(
            sheetTypes.contains(.stripe(.USBankAccount)),
            "Sheet offered \(sheetTypes), without US bank account. \(details)"
        )

        // ...and the view shows a US bank account row
        XCTAssertNotNil(
            embedded.embeddedPaymentMethodsView.rowButtons.first {
                $0.type == .new(paymentMethodType: .stripe(.USBankAccount))
            },
            "No US bank account row. \(details)"
        )
    }

    // MARK: - Helpers

    /// Creates a live US-merchant Checkout Session for card and us_bank_account ($20, usd, guest)
    /// and loads it with a Payment Element.
    private func loadUSBankAccountCheckout(paymentMethodOptions: [String: Any]?) async throws -> CheckoutElementsController {
        let response = try await createUSBankAccountCheckoutSession(paymentMethodOptions: paymentMethodOptions)
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.paymentElement = PaymentElement.Configuration()
        return try await CheckoutElementsController(configuration: configuration)
    }

    /// Creates the session through the same playground backend endpoints that
    /// `STPTestingAPIClient.createCheckoutSession` uses, adding `payment_method_options`, which that
    /// helper doesn't support.
    private func createUSBankAccountCheckoutSession(
        paymentMethodOptions: [String: Any]?
    ) async throws -> STPTestingAPIClient.CreateCheckoutSessionResponse {
        let merchant = "US"
        var sessionParameters: [String: Any] = [
            "ui_mode": "mobile_elements",
            "currency": "usd",
            // Leave Link out so US bank account is the only bank payment method in play.
            "allowed_payment_method_types": ["card", "us_bank_account"],
            "items": [
                [
                    "type": "one_time_price",
                    "one_time_price": [
                        "items": [
                            [
                                "price_data": [
                                    "currency": "usd",
                                    "unit_amount": 2000,
                                    "product_data": [
                                        "name": "Test",
                                        "tax_code": "txcd_99999999",
                                    ],
                                    "tax_behavior": "exclusive",
                                ],
                                "quantity": 1,
                            ],
                        ],
                    ],
                ],
            ],
        ]
        if let paymentMethodOptions {
            sessionParameters["payment_method_options"] = paymentMethodOptions
        }

        let urlSession = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // Create the session
        let createURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "create_checkout_session"))
        var createRequest = URLRequest(url: createURL)
        createRequest.httpMethod = "POST"
        createRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "merchant": merchant,
            "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
            "request_params": sessionParameters,
        ] as [String: Any])
        let (createData, createResponse) = try await urlSession.data(for: createRequest)
        let statusCode = (createResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw NSError(
                domain: "CheckoutUSBankAccountAvailabilityTests",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"]
            )
        }
        let checkoutSession = try decoder.decode(USBankAccountPlaygroundCheckoutSession.self, from: createData)

        // ...and fetch the merchant's publishable key
        let keyURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)"))
        let (keyData, _) = try await urlSession.data(from: keyURL)
        let publishableKey = try decoder.decode(USBankAccountPlaygroundPublishableKey.self, from: keyData)

        return .init(
            id: checkoutSession.id,
            clientSecret: checkoutSession.clientSecret,
            publishableKey: publishableKey.publishableKey
        )
    }
}

/// The fields of the playground backend's `create_checkout_session` response that these tests use.
private struct USBankAccountPlaygroundCheckoutSession: Decodable {

    let id: String
    let clientSecret: String
}

/// The playground backend's `publishable_key` response.
private struct USBankAccountPlaygroundPublishableKey: Decodable {

    let publishableKey: String
}
