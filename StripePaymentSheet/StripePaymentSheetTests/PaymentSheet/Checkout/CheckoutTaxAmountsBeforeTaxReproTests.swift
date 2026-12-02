//
//  CheckoutTaxAmountsBeforeTaxReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// `Session.taxAmounts` is documented as `nil` until tax has been computed, i.e. until the
    /// customer's address has been collected. A session whose automatic tax waits for a shipping
    /// address should therefore report `nil` before any shipping address is set.
    func testLiveTaxAmountsIsNilWhileTaxWaitsForShippingAddress() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a live session with automatic tax that collects a US shipping address
        let configuration = try await makeTaxAmountsReproConfiguration(allowedShippingCountries: ["US"])

        // When the controller loads, before any address has been provided
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let session = checkout.session

        // ...precondition: automatic tax is on and calculated from the shipping address
        XCTAssertTrue(session.automaticTaxEnabled, "Precondition: automatic tax is enabled")
        XCTAssertEqual(session.automaticTaxAddressSource, "shipping", "Precondition: tax uses the shipping address")
        XCTAssertNil(session.shippingAddress, "Precondition: no shipping address has been provided")
        // ...precondition: the server reports that tax hasn't been computed yet
        XCTAssertEqual(
            session.tax?.status,
            .requiresShippingAddress,
            "Precondition: tax is waiting for a shipping address"
        )
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 2000, "Precondition: the subtotal is $20.00")
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 0, "Precondition: no exclusive tax is applied yet")
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 2000, "Precondition: the total is the pre-tax subtotal")

        // Then taxAmounts is nil, signaling that tax hasn't been computed yet
        XCTAssertNil(
            session.taxAmounts,
            "session.taxAmounts is \(describeTaxAmountsForRepro(session.taxAmounts)) instead of nil while tax is "
                + "still waiting for a shipping address, so the documented nil check can't tell "
                + "\"not calculated yet\" apart from \"calculated, no tax due\""
        )
    }

    /// Same as above, but for a session whose automatic tax uses the billing address. Before a
    /// payment method (and therefore a billing address) has been provided, tax hasn't been computed,
    /// so `taxAmounts` should be `nil`.
    func testLiveTaxAmountsIsNilWhileTaxWaitsForBillingAddress() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a live session with automatic tax that doesn't collect a shipping address
        let configuration = try await makeTaxAmountsReproConfiguration(allowedShippingCountries: nil)

        // When the controller loads, before any payment method or billing address has been provided
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let session = checkout.session

        // ...precondition: automatic tax is on and calculated from the billing address
        XCTAssertTrue(session.automaticTaxEnabled, "Precondition: automatic tax is enabled")
        XCTAssertEqual(session.automaticTaxAddressSource, "billing", "Precondition: tax uses the billing address")
        XCTAssertNil(session.paymentOption, "Precondition: no payment method has been provided")
        // ...precondition: the server reports that tax hasn't been computed yet
        XCTAssertEqual(
            session.tax?.status,
            .requiresBillingAddress,
            "Precondition: tax is waiting for a billing address"
        )
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 2000, "Precondition: the subtotal is $20.00")
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 0, "Precondition: no exclusive tax is applied yet")
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 2000, "Precondition: the total is the pre-tax subtotal")

        // Then taxAmounts is nil, signaling that tax hasn't been computed yet
        XCTAssertNil(
            session.taxAmounts,
            "session.taxAmounts is \(describeTaxAmountsForRepro(session.taxAmounts)) instead of nil while tax is "
                + "still waiting for a billing address, so the documented nil check can't tell "
                + "\"not calculated yet\" apart from \"calculated, no tax due\""
        )
    }

    // MARK: - Helpers

    /// Describes `taxAmounts` in plain English for failure messages.
    private func describeTaxAmountsForRepro(_ taxAmounts: [CheckoutElementsController.Session.TaxAmount]?) -> String {
        guard let taxAmounts else {
            return "nil"
        }
        return taxAmounts.isEmpty ? "an empty array" : "an array with \(taxAmounts.count) entries"
    }

    /// Creates a live, card-only $20 us_tax Checkout Session with automatic tax and returns a
    /// configuration for it. This mirrors `STPTestingAPIClient.createCheckoutSession(merchantCountry: "us_tax",
    /// automaticTax: true, allowedShippingCountries:)`, plus `invoice_creation`, which the backend
    /// requires for one-time sessions with automatic tax.
    private func makeTaxAmountsReproConfiguration(
        allowedShippingCountries: [String]?
    ) async throws -> CheckoutElementsController.Configuration {
        let merchant = "us_tax"
        var sessionParameters: [String: Any] = [
            "ui_mode": "mobile_elements",
            "currency": "usd",
            "allowed_payment_method_types": ["card"],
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
            "automatic_tax": ["enabled": true],
            "invoice_creation": ["enabled": true],
        ]
        // Collecting a shipping address makes automatic tax use it instead of the billing address.
        if let allowedShippingCountries {
            sessionParameters["shipping_address_collection"] = ["allowed_countries": allowedShippingCountries]
        }

        let urlSession = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)

        // Create the session through the playground backend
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
        XCTAssertEqual(
            (createResponse as? HTTPURLResponse)?.statusCode,
            200,
            "Precondition: create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"
        )
        let sessionJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: createData) as? [String: Any])
        let clientSecret = try XCTUnwrap(sessionJSON["client_secret"] as? String, "Precondition: the session has a client secret")

        // ...and fetch the merchant's publishable key
        let keyURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)"))
        let (keyData, _) = try await urlSession.data(from: keyURL)
        let keyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: keyData) as? [String: Any])
        let publishableKey = try XCTUnwrap(keyJSON["publishable_key"] as? String, "Precondition: the merchant has a publishable key")

        var configuration = CheckoutElementsController.Configuration(
            clientSecret: clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: publishableKey)
        return configuration
    }
}
