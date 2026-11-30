//
//  CheckoutEmptyAddressFieldTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// A blank optional address field, such as an empty apartment text field, arrives from the
    /// merchant as `""`. Checkout should treat it as absent, so a shipping address with
    /// `line2: ""` calculates the same tax as the same address with `line2: nil`.
    func testLiveUpdateShippingAddressWithEmptyLine2CalculatesTax() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a reference session whose automatic tax uses the shipping address
        let referenceResponse = try await createAutomaticTaxCheckoutSession(allowedShippingCountries: ["US"])
        let referenceCheckout = try await CheckoutElementsController(
            configuration: makeLiveCheckoutConfiguration(for: referenceResponse)
        )
        XCTAssertTrue(
            referenceCheckout.session.shouldSendTaxRegion(for: "shipping"),
            "Precondition: automatic tax uses the shipping address"
        )

        // ...and the reference shipping address has no line2, which calculates tax
        try await referenceCheckout.updateShippingAddress(
            name: "Jenny Rosen",
            address: .init(
                country: "US",
                line1: "510 Townsend St",
                line2: nil,
                city: "San Francisco",
                state: "CA",
                postalCode: "94103"
            )
        )
        let referenceTax = try XCTUnwrap(
            referenceCheckout.session.taxAmounts?.first?.minorUnitsAmount,
            "Precondition: the reference address calculates tax"
        )
        XCTAssertGreaterThan(referenceTax, 0, "Precondition: the reference address calculates tax")
        let referenceTotal = referenceCheckout.session.totals.total.minorUnitsAmount

        // ...and a second session created with the same parameters, before any address is set
        let response = try await createAutomaticTaxCheckoutSession(allowedShippingCountries: ["US"])
        let checkout = try await CheckoutElementsController(
            configuration: makeLiveCheckoutConfiguration(for: response)
        )
        XCTAssertTrue(
            checkout.session.shouldSendTaxRegion(for: "shipping"),
            "Precondition: automatic tax uses the shipping address"
        )
        XCTAssertNil(checkout.session.shippingAddress, "Precondition: no shipping address yet")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 2000, "Precondition: pre-tax total")

        // When the merchant sets the same address with line2 left blank
        var updateError: Error?
        do {
            try await checkout.updateShippingAddress(
                name: "Jenny Rosen",
                address: .init(
                    country: "US",
                    line1: "510 Townsend St",
                    line2: "",
                    city: "San Francisco",
                    state: "CA",
                    postalCode: "94103"
                )
            )
        } catch {
            updateError = error
        }

        // Then the blank field is treated as absent, so the update succeeds
        XCTAssertNil(updateError, "updateShippingAddress threw: \(describeCheckoutAPIError(updateError))")

        // ...and the address is stored and taxed like the reference session
        XCTAssertEqual(checkout.session.shippingAddress?.address.line1, "510 Townsend St")
        XCTAssertEqual(checkout.session.taxAmounts?.first?.minorUnitsAmount, referenceTax)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, referenceTotal)
    }

    /// A default billing address whose line2 is `""` should initialize the controller and calculate
    /// tax the same way as the same default with `line2: nil`.
    func testLiveInitWithEmptyLine2InDefaultBillingAddressCalculatesTax() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a reference session whose automatic tax uses the billing address, initialized with
        // a default billing address that has no line2
        let referenceResponse = try await createAutomaticTaxCheckoutSession(amount: 5050, collectBillingAddress: true)
        var referenceConfiguration = makeLiveCheckoutConfiguration(for: referenceResponse)
        referenceConfiguration.defaults.billingDetails = makeBillingDetails(line2: nil)
        let referenceCheckout = try await CheckoutElementsController(configuration: referenceConfiguration)
        XCTAssertTrue(
            referenceCheckout.session.shouldSendTaxRegion(for: "billing"),
            "Precondition: automatic tax uses the billing address"
        )
        XCTAssertEqual(referenceCheckout.session.totals.subtotal.minorUnitsAmount, 5050, "Precondition: subtotal")

        // ...and the default address calculated tax during init
        let referenceTotal = referenceCheckout.session.totals.total.minorUnitsAmount
        XCTAssertGreaterThan(referenceTotal, 5050, "Precondition: the reference default address calculates tax")

        // ...and a second session created with the same parameters, with the same default billing
        // address except that line2 is blank
        let response = try await createAutomaticTaxCheckoutSession(amount: 5050, collectBillingAddress: true)
        var configuration = makeLiveCheckoutConfiguration(for: response)
        configuration.defaults.billingDetails = makeBillingDetails(line2: "")

        // When initializing the controller
        var checkout: CheckoutElementsController?
        var initError: Error?
        do {
            checkout = try await CheckoutElementsController(configuration: configuration)
        } catch {
            initError = error
        }

        // Then the blank field is treated as absent, so init succeeds
        XCTAssertNil(initError, "CheckoutElementsController.init threw: \(describeCheckoutAPIError(initError))")

        // ...and tax is calculated like the reference session
        XCTAssertEqual(checkout?.session.totals.total.minorUnitsAmount, referenceTotal)
    }

    // MARK: - Helpers

    /// Creates a live us_tax Checkout Session with automatic tax through the same playground backend
    /// endpoints that `STPTestingAPIClient.createCheckoutSession` uses. That helper doesn't enable
    /// invoice creation, which the backend now requires for one-time sessions with automatic tax.
    private func createAutomaticTaxCheckoutSession(
        amount: Int = 2000,
        collectBillingAddress: Bool = false,
        allowedShippingCountries: [String]? = nil
    ) async throws -> STPTestingAPIClient.CreateCheckoutSessionResponse {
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
                                    "unit_amount": amount,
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
        if collectBillingAddress {
            sessionParameters["billing_address_collection"] = "required"
        }
        if let allowedShippingCountries {
            // Collecting a shipping address makes automatic tax use it instead of the billing address.
            sessionParameters["shipping_address_collection"] = ["allowed_countries": allowedShippingCountries]
        }

        let session = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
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
        let (createData, createResponse) = try await session.data(for: createRequest)
        XCTAssertEqual(
            (createResponse as? HTTPURLResponse)?.statusCode,
            200,
            "create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"
        )
        let checkoutSession = try decoder.decode(PlaygroundCheckoutSession.self, from: createData)

        // ...and fetch the merchant's publishable key
        let keyURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)"))
        let (keyData, _) = try await session.data(from: keyURL)
        let publishableKey = try decoder.decode(PlaygroundPublishableKey.self, from: keyData)

        return .init(
            id: checkoutSession.id,
            clientSecret: checkoutSession.clientSecret,
            publishableKey: publishableKey.publishableKey
        )
    }

    /// Builds a configuration that talks to the live session created by the playground backend.
    private func makeLiveCheckoutConfiguration(
        for response: STPTestingAPIClient.CreateCheckoutSessionResponse
    ) -> CheckoutElementsController.Configuration {
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        return configuration
    }

    /// Default billing details for a San Francisco address that the us_tax merchant taxes.
    private func makeBillingDetails(line2: String?) -> CheckoutElementsController.Configuration.Defaults.BillingDetails {
        var billingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        billingDetails.name = "Jenny Rosen"
        billingDetails.address = .init(
            country: "US",
            line1: "123 Main St",
            line2: line2,
            city: "San Francisco",
            state: "CA",
            postalCode: "94105"
        )
        return billingDetails
    }

    /// Describes a thrown Checkout error, including the Stripe API error code and param when present,
    /// so a failure shows which request parameter the server rejected.
    private func describeCheckoutAPIError(_ error: Error?) -> String {
        guard let error else {
            return "nil"
        }
        guard case CheckoutError.apiError(let message, let underlyingError) = error,
              let stripeError = underlyingError as? StripeError,
              case .apiError(let apiError) = stripeError else {
            return String(describing: error)
        }
        return "CheckoutError.apiError(message: \"\(message)\") "
            + "code=\(apiError.code ?? "nil") "
            + "param=\(apiError.param ?? "nil") "
            + "httpStatusCode=\(apiError.httpStatusCode.map(String.init) ?? "nil") "
            + "serverMessage=\(apiError.message ?? "nil")"
    }
}

/// The fields of the playground backend's `create_checkout_session` response that these tests use.
private struct PlaygroundCheckoutSession: Decodable {

    let id: String
    let clientSecret: String
}

/// The playground backend's `publishable_key` response.
private struct PlaygroundPublishableKey: Decodable {

    let publishableKey: String
}
