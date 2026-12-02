//
//  CheckoutAddressUpdateStartedAnalyticsTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import XCTest

/// The Mobile Checkout Elements metrics design lists `did_request_tax_update` for the
/// updateShippingAddress and updateBillingAddress (internal) events (started, succeeded and failed).
/// Unlike keys such as `duration`, it isn't marked "terminal events only", so the `.started` events
/// should carry it too.
@MainActor
final class CheckoutAddressUpdateStartedAnalyticsTests: XCTestCase {

    private let addressAnalyticsSessionId = "cs_test_123"
    private let addressAnalyticsClientSecret = "cs_test_123_secret_abc"
    private let addressAnalyticsRequestRecorder = CheckoutSessionRequestRecorder()

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        addressAnalyticsRequestRecorder.removeAll()
        super.tearDown()
    }

    func testBillingDefaultAtInitLogsDidRequestTaxUpdateOnStartedEvent() async throws {
        // Capture only the analytics events logged by this test
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given a Checkout Session whose automatic tax uses the billing address
        stubAddressAnalyticsSessionRequests(taxAddressSource: "billing")
        // ...and a default billing address in the Checkout configuration
        var configuration = makeAddressAnalyticsConfiguration()
        var billingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        billingDetails.address = .init(
            country: "US",
            line1: "123 Billing St",
            city: "San Francisco",
            state: "CA",
            postalCode: "94105"
        )
        configuration.defaults.billingDetails = billingDetails

        // When Checkout initializes, which applies the billing default through a tax update
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Then, as preconditions, billing is the tax address source and init sent one billing tax update
        XCTAssertTrue(checkout.session.shouldSendTaxRegion(for: "billing"), "Precondition: billing is the tax address source")
        let requests = addressAnalyticsRequestRecorder.requests
        XCTAssertEqual(requests.map(\.kind), [.initSession, .updateSession], "Precondition: init sent exactly one session update")
        XCTAssertEqual(requests.last?.params["tax_region[country]"], "US", "Precondition: the update set the tax region from the billing default")
        // ...and the billing update logged a started and a succeeded event, with the succeeded one reporting the tax update
        let started = try XCTUnwrap(
            addressAnalyticsEvent(named: "checkout_elements.update_billing_address.started"),
            "Precondition: update_billing_address.started was logged"
        )
        XCTAssertEqual(started["invocation_source"] as? String, "merchant", "Precondition: the started event is for the merchant's default")
        let succeeded = try XCTUnwrap(
            addressAnalyticsEvent(named: "checkout_elements.update_billing_address.succeeded"),
            "Precondition: update_billing_address.succeeded was logged"
        )
        XCTAssertEqual(succeeded["did_request_tax_update"] as? Bool, true, "Precondition: the succeeded event reports that a tax update was sent")

        // Then the started event also reports that the operation sent a tax update
        XCTAssertEqual(
            started["did_request_tax_update"] as? Bool,
            true,
            "update_billing_address.started should include did_request_tax_update = true, but the key was "
                + "\(started["did_request_tax_update"].map { "\($0)" } ?? "missing"); only the succeeded and failed events include it"
        )
    }

    func testUpdateShippingAddressLogsDidRequestTaxUpdateOnStartedEvent() async throws {
        // Restore the shared analytics log history when this test finishes
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given a Checkout Session whose automatic tax uses the shipping address, with no shipping address yet
        stubAddressAnalyticsSessionRequests(taxAddressSource: "shipping")
        let checkout = try await CheckoutElementsController(configuration: makeAddressAnalyticsConfiguration())
        XCTAssertTrue(checkout.session.shouldSendTaxRegion(for: "shipping"), "Precondition: shipping is the tax address source")
        XCTAssertNil(checkout.session.shippingAddress, "Precondition: the session has no shipping address yet")
        XCTAssertEqual(addressAnalyticsRequestRecorder.requests.map(\.kind), [.initSession], "Precondition: init sent no session update")
        // ...and only the shipping update's events are captured
        analyticsClient._testLogHistory = []

        // When the merchant updates the shipping address through the public API
        try await checkout.updateShippingAddress(
            name: "Jane Doe",
            address: .init(country: "US", line1: "456 Oak Ave", city: "Los Angeles", state: "CA", postalCode: "90001")
        )

        // Then, as preconditions, the update sent a shipping tax update and stored the address
        let requests = addressAnalyticsRequestRecorder.requests
        XCTAssertEqual(requests.map(\.kind), [.initSession, .updateSession], "Precondition: the update sent exactly one session update")
        XCTAssertEqual(requests.last?.params["tax_region[country]"], "US", "Precondition: the update set the tax region from the shipping address")
        XCTAssertEqual(checkout.session.shippingAddress?.name, "Jane Doe", "Precondition: the shipping address was stored")
        // ...and the shipping update logged a started and a succeeded event, with the succeeded one reporting the tax update
        let started = try XCTUnwrap(
            addressAnalyticsEvent(named: "checkout_elements.update_shipping_address.started"),
            "Precondition: update_shipping_address.started was logged"
        )
        XCTAssertEqual(started["invocation_source"] as? String, "merchant", "Precondition: the started event is for the merchant's call")
        let succeeded = try XCTUnwrap(
            addressAnalyticsEvent(named: "checkout_elements.update_shipping_address.succeeded"),
            "Precondition: update_shipping_address.succeeded was logged"
        )
        XCTAssertEqual(succeeded["did_request_tax_update"] as? Bool, true, "Precondition: the succeeded event reports that a tax update was sent")

        // Then the started event also reports that the operation sent a tax update
        XCTAssertEqual(
            started["did_request_tax_update"] as? Bool,
            true,
            "update_shipping_address.started should include did_request_tax_update = true, but the key was "
                + "\(started["did_request_tax_update"].map { "\($0)" } ?? "missing"); only the succeeded and failed events include it"
        )
    }

    // MARK: - Helpers

    /// A Checkout configuration with no elements, using a real API client whose Checkout requests are stubbed.
    private func makeAddressAnalyticsConfiguration() -> CheckoutElementsController.Configuration {
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: addressAnalyticsClientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        return configuration
    }

    /// Stubs the Checkout Session init and update requests with an open session whose automatic tax
    /// uses the given address source, recording each request.
    private func stubAddressAnalyticsSessionRequests(taxAddressSource: String) {
        var json = CheckoutTestHelpers.openSessionJSON
        json["id"] = addressAnalyticsSessionId
        json["automatic_tax"] = [
            "enabled": true,
            "status": "requires_address",
            "address_source": taxAddressSource,
        ]
        json["shipping_address_collection"] = ["allowed_countries": ["US"]]
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: addressAnalyticsSessionId,
            requestRecorder: addressAnalyticsRequestRecorder,
            sessionJSON: { json }
        )
    }

    /// The first captured analytics event with the given name.
    private func addressAnalyticsEvent(named eventName: String) -> [String: Any]? {
        STPAnalyticsClient.sharedClient._testLogHistory.first { $0["event"] as? String == eventName }
    }
}
