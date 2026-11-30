//
//  CheckoutShippingDefaultsLiveTests.swift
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
import XCTest

extension CheckoutTests {

    func testLivePartialShippingDefaultUpdatesTaxWhenShippingAddressElementIsConfigured() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a partial shipping default with only a country and postal code, and no name or street
        var shippingDetails = CheckoutElementsController.Configuration.Defaults.ShippingDetails()
        shippingDetails.address = .init(country: "US", postalCode: "94105")

        // ...and a reference Checkout loaded with that default but without the Shipping Address Element
        let referenceConfiguration = try await makeLiveShippingTaxConfiguration(shippingDetails: shippingDetails)
        let referenceCheckout = try await CheckoutElementsController(configuration: referenceConfiguration)
        let referenceSession = referenceCheckout.session

        // ...precondition: the session calculates automatic tax from the shipping address
        XCTAssertTrue(referenceSession.automaticTaxEnabled, "Precondition: automatic tax is enabled")
        XCTAssertEqual(referenceSession.automaticTaxAddressSource, "shipping", "Precondition: tax uses the shipping address")
        XCTAssertEqual(referenceSession.allowedShippingCountries, ["US"], "Precondition: shipping is collected for US")
        XCTAssertEqual(referenceSession.totals.subtotal.minorUnitsAmount, 2000, "Precondition: the subtotal is $20.00")
        // ...precondition: without the element, the backend calculates tax from the partial default and iOS publishes it
        XCTAssertEqual(referenceSession.tax?.status, .ready, "Precondition: tax is ready without the Shipping Address Element")
        let referenceTax = referenceSession.totals.taxExclusive.minorUnitsAmount
        XCTAssertGreaterThan(referenceTax, 0, "Precondition: tax is added without the Shipping Address Element")
        XCTAssertEqual(
            referenceSession.shippingAddress?.address.postalCode,
            "94105",
            "Precondition: the default is published without the Shipping Address Element"
        )
        XCTAssertNil(referenceSession.shippingAddress?.name, "Precondition: the published default has no name")

        // When a second session with the same params loads with the Shipping Address Element and the same default
        var configuration = try await makeLiveShippingTaxConfiguration(shippingDetails: shippingDetails)
        configuration.shippingAddressElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let session = checkout.session

        // ...precondition: the second session has the same tax setup and subtotal
        XCTAssertTrue(session.automaticTaxEnabled, "Precondition: automatic tax is enabled")
        XCTAssertEqual(session.automaticTaxAddressSource, "shipping", "Precondition: tax uses the shipping address")
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 2000, "Precondition: the subtotal is $20.00")
        // ...precondition: the Shipping Address Element's form is prefilled with the default
        let formDefaults = checkout.getShippingAddressElement().addressViewController.configuration.defaultValues
        XCTAssertEqual(formDefaults.address.country, "US", "Precondition: the form is prefilled with the default country")
        XCTAssertEqual(formDefaults.address.postalCode, "94105", "Precondition: the form is prefilled with the default postal code")

        // Then the default is published on the session, as when the element isn't configured
        XCTAssertEqual(
            session.shippingAddress?.address.postalCode,
            "94105",
            "The partial shipping default should be published as session.shippingAddress"
        )
        // ...and sent to the server as the tax region, so tax is calculated
        XCTAssertEqual(session.tax?.status, .ready, "Tax should be calculated from the partial shipping default")
        XCTAssertEqual(
            session.totals.taxExclusive.minorUnitsAmount,
            referenceTax,
            "Tax should match the session loaded without the Shipping Address Element"
        )
        XCTAssertEqual(
            session.totals.total.minorUnitsAmount,
            2000 + referenceTax,
            "The total should include tax calculated from the partial shipping default"
        )
    }

    /// Creates a live us_tax Checkout Session that calculates automatic tax from a US shipping address,
    /// and returns a configuration for it with the given shipping default.
    private func makeLiveShippingTaxConfiguration(
        shippingDetails: CheckoutElementsController.Configuration.Defaults.ShippingDetails
    ) async throws -> CheckoutElementsController.Configuration {
        let merchant = "us_tax"
        // Same session as `STPTestingAPIClient.createCheckoutSession(merchantCountry: "us_tax", automaticTax: true,
        // allowedShippingCountries: ["US"])`, plus invoice creation, which Checkout requires for one-time-only
        // sessions with automatic tax.
        let sessionParameters: [String: Any] = [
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
            // Collecting a shipping address makes automatic tax use it instead of the billing address.
            "shipping_address_collection": ["allowed_countries": ["US"]],
        ]

        let urlSession = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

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
            "create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"
        )
        let checkoutSession = try decoder.decode(ShippingDefaultsPlaygroundSession.self, from: createData)

        // ...and fetch the merchant's publishable key
        let keyURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)"))
        let (keyData, _) = try await urlSession.data(from: keyURL)
        let publishableKey = try decoder.decode(ShippingDefaultsPlaygroundPublishableKey.self, from: keyData)

        var configuration = CheckoutElementsController.Configuration(
            clientSecret: checkoutSession.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: publishableKey.publishableKey)
        configuration.defaults.shippingDetails = shippingDetails
        return configuration
    }
}

/// The fields of the playground backend's `create_checkout_session` response that these tests use.
private struct ShippingDefaultsPlaygroundSession: Decodable {

    let clientSecret: String
}

/// The playground backend's `publishable_key` response.
private struct ShippingDefaultsPlaygroundPublishableKey: Decodable {

    let publishableKey: String
}
