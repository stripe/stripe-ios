//
//  CheckoutECELinkShippingReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

/// Express Checkout Element's Link confirmation should send the Checkout Session's shipping address to /confirm,
/// the same way Payment Element, Apple Pay, and no-payment-method confirmations do.
@MainActor
final class CheckoutECELinkShippingReproTests: APIStubbedTestCase {

    func testExpressCheckoutLinkConfirmationSendsSessionShippingAddress() async throws {
        // Given an open Checkout Session that offers Link, has no shipping_address_collection, and has no automatic tax
        let sessionJSON = CheckoutTestHelpers.makeSessionJSON([
            "ordered_payment_method_types_and_wallets": ["card", "link"],
        ])
        let apiResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON)
        // ...and a Checkout integration with Express Checkout Element. Payment Element is configured too, only so
        // the test can show that its configuration does carry the shipping address.
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: apiResponse,
            expressCheckoutElementConfiguration: ExpressCheckoutElement.Configuration(completion: { _ in })
        ))
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertNil(checkout.session.allowedShippingCountries, "Precondition: the session doesn't set shipping_address_collection")
        XCTAssertFalse(checkout.session.automaticTaxEnabled, "Precondition: the session doesn't use automatic tax")
        XCTAssertTrue(
            checkout.session.availableExpressCheckoutPaymentMethods.contains(.link),
            "Precondition: Express Checkout Element shows the Link button"
        )

        // When the merchant sets the customer's shipping address (stored locally; nothing is sent to the server yet)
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
        XCTAssertNotNil(
            checkout.session.shippingAddress?.shippingDetailsParams,
            "Precondition: the session's shipping address has the name and line 1 that /confirm shipping needs"
        )
        XCTAssertEqual(
            STPPaymentIntentShippingDetailsParams(
                paymentSheetConfiguration: checkout.getPaymentElement().embeddedPaymentElement.configuration
            )?.name,
            "Jane Doe",
            "Precondition: Payment Element's configuration carries the shipping address, so a Payment Element confirmation would send it"
        )

        // ...and the customer taps Express Checkout Element's Link button, which builds this confirmation flow
        let window = UIWindow()
        window.rootViewController = UIViewController()
        let expressCheckoutFlow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)
        guard case .link(let expressCheckoutParameters) = expressCheckoutFlow else {
            return XCTFail("Precondition: Express Checkout Element builds a Link confirmation flow, got \(expressCheckoutFlow)")
        }
        guard case .wallet = expressCheckoutParameters.confirmOption else {
            return XCTFail("Precondition: Express Checkout Element starts Link as a wallet flow")
        }

        // ...and the customer picks a card in the Link wallet. The wallet returns that choice as `.withPaymentDetails`
        // and calls Link confirmation again with the same parameters, so the test starts from that choice instead
        // of driving the wallet UI. Everything else comes from Express Checkout Element's flow unchanged.
        let linkSelectionFlow = CheckoutElementsController.CheckoutConfirmationFlow.link(.init(
            confirmOption: CheckoutTestHelpers.makeLinkConfirmOption(),
            canContinueWithoutLink: expressCheckoutParameters.canContinueWithoutLink,
            configuration: expressCheckoutParameters.configuration,
            returnURL: expressCheckoutParameters.returnURL,
            nativeSheetPresentation: expressCheckoutParameters.nativeSheetPresentation,
            confirmationChallenge: expressCheckoutParameters.confirmationChallenge,
            analyticsHelper: expressCheckoutParameters.analyticsHelper,
            authenticationContext: expressCheckoutParameters.authenticationContext,
            paymentHandler: expressCheckoutParameters.paymentHandler,
            attribution: expressCheckoutParameters.attribution
        ))

        // ...and the /confirm request is recorded and completes the session
        let sessionId = checkout.session.id
        let completedSessionJSON = sessionJSON.merging(["status": "complete", "payment_status": "paid"]) { _, new in new }
        let confirmRecorder = CheckoutECELinkShippingConfirmRecorder()
        let confirmRequested = expectation(description: "Checkout Session /confirm requested")
        stub { request in
            request.url?.path == "/v1/checkout_client/\(sessionId)/confirm"
        } response: { request in
            confirmRecorder.record(RequestBodyTestHelpers.formEncodedBodyParams(from: request, omittingEmptyValues: true))
            confirmRequested.fulfill()
            return HTTPStubsResponse(jsonObject: completedSessionJSON, statusCode: 200, headers: nil)
        }
        // ...and Link's logout after a successful payment is answered locally so it never reaches the network
        let linkLogoutRequested = expectation(description: "Link logout requested")
        linkLogoutRequested.assertForOverFulfill = false
        stub { request in
            request.url?.path.hasSuffix("/log_out") == true
        } response: { _ in
            linkLogoutRequested.fulfill()
            return HTTPStubsResponse(jsonObject: [String: Any](), statusCode: 200, headers: nil)
        }

        // ...and Express Checkout Element confirms the Link payment
        let result = await checkout.confirm(source: .expressCheckoutElement) { linkSelectionFlow }
        await fulfillment(of: [confirmRequested, linkLogoutRequested], timeout: 10)

        // Then the request is Express Checkout Element's Link /confirm
        guard case .completed = result else {
            return XCTFail("Precondition: the stubbed Link confirmation completes, got \(result)")
        }
        let params = try XCTUnwrap(confirmRecorder.params, "Precondition: the /confirm request body was recorded")
        XCTAssertEqual(params["payment_method_data[type]"], "link", "Precondition: /confirm pays with Link")
        XCTAssertEqual(
            params["client_attribution_metadata[merchant_integration_subtype]"],
            "mobile-express-checkout-element",
            "Precondition: /confirm is attributed to Express Checkout Element"
        )

        // ...and it sends the session's shipping address as top-level shipping
        let expectedShipping = [
            "shipping[name]": "Jane Doe",
            "shipping[address][line1]": "510 Townsend St",
            "shipping[address][city]": "San Francisco",
            "shipping[address][state]": "CA",
            "shipping[address][postal_code]": "94103",
            "shipping[address][country]": "US",
        ]
        let sentShipping = params.filter { expectedShipping[$0.key] != nil }
        let allSentShippingKeys = params.keys.filter { $0.hasPrefix("shipping") }.sorted()
        let actualShippingDescription = allSentShippingKeys.isEmpty
            ? "it sent no shipping params at all"
            : "it sent only \(allSentShippingKeys)"
        XCTAssertEqual(
            sentShipping,
            expectedShipping,
            "Express Checkout Element's Link /confirm should send the session's shipping address (as Payment Element, Apple Pay, and no-payment-method confirmations do), but \(actualShippingDescription). The Checkout Session completes without the address the merchant set."
        )
    }
}

/// Holds the form-encoded body of the /confirm request, which the stub records on a background thread.
private final class CheckoutECELinkShippingConfirmRecorder: @unchecked Sendable {

    private let lock = NSLock()
    private var recordedParams: [String: String]?

    var params: [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        return recordedParams
    }

    func record(_ params: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        recordedParams = params
    }
}
