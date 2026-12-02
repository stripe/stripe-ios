//
//  CheckoutShippingSaveDuringUpdateReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

/// The Shipping Address Element design lets other sources change the shipping address while the element is open,
/// and says the customer's saved address then wins: on save, the element overwrites changes from other sources.
/// This test checks that the customer's save still wins when it happens while a merchant shipping update is in flight.
@MainActor
final class CheckoutShippingSaveDuringUpdateReproTests: XCTestCase {

    func testLiveShippingAddressElementSaveOverwritesInFlightMerchantShippingUpdate() async throws {
        // Talk to the live test backend instead of stubbed or recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live Checkout Session that calculates automatic tax from a US shipping address
        var configuration = try await makeShippingSaveReproLiveConfiguration()
        // ...with the Shipping Address Element and a taxed San Francisco shipping default (address A)
        configuration.shippingAddressElement = .init()
        var shippingDetails = CheckoutElementsController.Configuration.Defaults.ShippingDetails()
        shippingDetails.name = "Jenny Rosen"
        shippingDetails.address = .init(
            country: "US",
            line1: "510 Townsend St",
            city: "San Francisco",
            state: "CA",
            postalCode: "94103"
        )
        configuration.defaults.shippingDetails = shippingDetails
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let shippingAddressElement = checkout.getShippingAddressElement()

        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertEqual(checkout.session.allowedShippingCountries, ["US"], "Precondition: the session collects a US shipping address")
        XCTAssertTrue(
            checkout.session.shouldSendTaxRegion(for: "shipping"),
            "Precondition: shipping address updates send the tax region to the server"
        )

        // ...and the element's unedited form holds A, which is also the session's committed shipping address
        let addressViewController = try XCTUnwrap(
            shippingAddressElement.addressViewController,
            "Precondition: the Shipping Address Element has a form"
        )
        let formAddressDetails = await addressViewController.initialAddressDetails()
        let unwrappedFormAddressDetails = try XCTUnwrap(
            formAddressDetails,
            "Precondition: the Shipping Address Element form holds a complete, valid address"
        )
        let normalizedFormAddress = await shippingAddressElement.normalizedInitialShippingAddress()
        let addressA = try XCTUnwrap(
            normalizedFormAddress,
            "Precondition: the Shipping Address Element form address can be read back"
        )
        XCTAssertEqual(addressA.address.city, "San Francisco", "Precondition: the form is prefilled with the San Francisco default")
        XCTAssertEqual(
            checkout.session.shippingAddress,
            addressA,
            "Precondition: the session's committed shipping address is exactly the form's address A"
        )
        XCTAssertEqual(checkout.currentTaxRegion, addressA.address, "Precondition: A is the tax region sent to the server")

        // ...and California tax for A is part of the total
        XCTAssertEqual(checkout.session.tax?.status, .ready, "Precondition: tax is calculated for A")
        let taxForA = checkout.session.totals.taxExclusive.minorUnitsAmount
        let totalForA = checkout.session.totals.total.minorUnitsAmount
        XCTAssertGreaterThan(taxForA, 0, "Precondition: A is taxed")
        XCTAssertFalse(checkout.isUpdating, "Precondition: no update is pending before the merchant's call")

        // When the merchant updates the shipping address to a Portland address B; Oregon has no sales tax
        let addressB = CheckoutElementsController.Address(
            country: "US",
            line1: "1120 SW 5th Ave",
            city: "Portland",
            state: "OR",
            postalCode: "97204"
        )
        let merchantUpdate = Task { @MainActor in
            try await checkout.updateShippingAddress(name: "Jenny Rosen", address: addressB)
        }

        // ...and B's tax update is queued or in flight but hasn't returned yet. The merchant's Task runs on the
        // main actor, so yielding lets it reach the update queue; the save below then runs before the main actor
        // can process B's network response.
        let deadline = Date().addingTimeInterval(5)
        while !checkout.isUpdating && Date() < deadline {
            await Task.yield()
        }
        guard checkout.isUpdating, checkout.session.shippingAddress == addressA else {
            return XCTFail("Precondition: the merchant's update to B should be pending and uncommitted when the customer saves")
        }

        // ...and the customer taps Save on the unedited Shipping Address Element form, saving A.
        // This is the call the form's Save button makes with the form's current address.
        try await shippingAddressElement.save(addressDetails: unwrappedFormAddressDetails)
        // Record whether the save returned before B finished. A save that queued behind B would only return after
        // B and the save itself had both finished.
        let saveReturnedWhileMerchantUpdatePending = checkout.isUpdating
        let saveTimingDescription = saveReturnedWhileMerchantUpdatePending
            ? "The save returned successfully while B was still pending, so it never queued behind B."
            : "The save returned after the pending updates finished."

        // ...and every update finishes
        try await merchantUpdate.value
        try await checkout.awaitPendingOperations()
        XCTAssertFalse(checkout.isUpdating, "Precondition: all updates finished")

        // Then the customer's save is the last write, so the session keeps A
        XCTAssertEqual(
            checkout.session.shippingAddress,
            addressA,
            "The customer's Shipping Address Element save of A should overwrite the merchant's in-flight update, but the "
                + "session ended with the merchant's address "
                + "(\(checkout.session.shippingAddress?.address.city ?? "nil"), \(checkout.session.shippingAddress?.address.state ?? "nil")). "
                + saveTimingDescription
        )
        // ...and tax is calculated for A, not B
        XCTAssertEqual(
            checkout.currentTaxRegion,
            addressA.address,
            "The tax region should be the saved address A, but it is the merchant's address "
                + "(\(checkout.currentTaxRegion?.city ?? "nil"), \(checkout.currentTaxRegion?.state ?? "nil"))"
        )
        XCTAssertEqual(
            checkout.session.totals.taxExclusive.minorUnitsAmount,
            taxForA,
            "Tax should be California tax for the saved address A, but it was calculated for the merchant's Oregon address B"
        )
        XCTAssertEqual(
            checkout.session.totals.total.minorUnitsAmount,
            totalForA,
            "The total should include tax for the saved address A, but it is the total for the merchant's Oregon address B"
        )
    }

    /// Creates a live us_tax Checkout Session that collects a US shipping address and calculates automatic tax from
    /// it, and returns a configuration that talks to it.
    ///
    /// This is the same session as `STPTestingAPIClient.createCheckoutSession(merchantCountry: "us_tax",
    /// automaticTax: true, allowedShippingCountries: ["US"])`, plus invoice creation, which the backend requires
    /// for one-time sessions with automatic tax.
    private func makeShippingSaveReproLiveConfiguration() async throws -> CheckoutElementsController.Configuration {
        let merchant = "us_tax"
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
            // Collecting a shipping address makes automatic tax use it instead of the billing address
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
            "Precondition: create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"
        )
        let checkoutSession = try decoder.decode(ShippingSaveReproPlaygroundSession.self, from: createData)

        // ...and fetch the merchant's publishable key
        let keyURL = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)"))
        let (keyData, _) = try await urlSession.data(from: keyURL)
        let publishableKey = try decoder.decode(ShippingSaveReproPlaygroundPublishableKey.self, from: keyData)

        var configuration = CheckoutElementsController.Configuration(
            clientSecret: checkoutSession.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: publishableKey.publishableKey)
        return configuration
    }
}

/// The field of the playground backend's `create_checkout_session` response that this test uses.
private struct ShippingSaveReproPlaygroundSession: Decodable {

    let clientSecret: String
}

/// The playground backend's `publishable_key` response.
private struct ShippingSaveReproPlaygroundPublishableKey: Decodable {

    let publishableKey: String
}
