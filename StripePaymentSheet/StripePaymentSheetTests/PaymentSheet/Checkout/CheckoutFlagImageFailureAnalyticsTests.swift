//
//  CheckoutFlagImageFailureAnalyticsTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import XCTest

@MainActor
final class CheckoutFlagImageFailureAnalyticsTests: XCTestCase {

    func testFlagImageLoadFailureEventsIncludeCheckoutSessionId() async throws {
        // Record this test's analytics on their own and restore the shared history afterwards
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given a Checkout Session where Adaptive Pricing offers GBP alongside the merchant's USD,
        // with the Currency Selector Element configured
        let configuration = CheckoutTestHelpers.makeCurrencySelectorConfiguration(
            apiResponse: CheckoutTestHelpers.makeAdaptivePricingSession()
        )
        // ...and the flag image CDN answering with a server error page instead of an image.
        // Stubs are matched newest first, so this one takes precedence over the helper's generic flag stub.
        let flagCDNStub = stub(condition: isHost("img.stripecdn.com")) { _ in
            HTTPStubsResponse(
                data: Data("<html><body>500 Internal Server Error</body></html>".utf8),
                statusCode: 500,
                headers: ["Content-Type": "text/html"]
            )
        }
        defer { HTTPStubs.removeStub(flagCDNStub) }

        // When the merchant initializes Checkout, which creates the Currency Selector Element and
        // waits for it to prefetch both currencies' flag images
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Then (preconditions) Adaptive Pricing is active and the Currency Selector Element exists
        let checkoutSessionId = checkout.session.id
        XCTAssertFalse(checkoutSessionId.isEmpty, "Precondition: the Checkout Session has an ID")
        XCTAssertTrue(checkout.session.adaptivePricingActive, "Precondition: Adaptive Pricing is active")
        XCTAssertNotNil(
            checkout.getCurrencySelectorElement(),
            "Precondition: the Currency Selector Element was created"
        )

        // ...and the Currency Selector Element's own init event carries the Checkout Session ID,
        // which shows the key name the other Currency Selector Element events use
        let initEvents = analyticsClient._testLogHistory.filter {
            $0["event"] as? String == STPAnalyticEvent.adaptivePricingCurrencySelectorInit.rawValue
        }
        XCTAssertEqual(initEvents.count, 1, "Precondition: the Currency Selector Element logged its init event once")
        XCTAssertEqual(
            initEvents.first?["checkout_session_id"] as? String,
            checkoutSessionId,
            "Precondition: the Currency Selector Element's init event includes checkout_session_id"
        )

        // ...and both flag downloads failed against the stubbed CDN, logging one failure event per currency
        let flagFailureEvents = analyticsClient._testLogHistory.filter {
            $0["event"] as? String == STPAnalyticEvent.adaptivePricingFlagImageLoadFailed.rawValue
        }
        XCTAssertEqual(
            flagFailureEvents.compactMap { $0["country_code"] as? String }.sorted(),
            ["GB", "US"],
            "Precondition: a flag image failure event is logged for both the GBP and USD flags"
        )
        for event in flagFailureEvents {
            let url = try XCTUnwrap(event["url"] as? String, "Precondition: the failure event includes the flag URL")
            XCTAssertTrue(
                url.hasPrefix("https://img.stripecdn.com/"),
                "Precondition: the failed download went to the flag image CDN, got \(url)"
            )
        }

        // Then each flag image failure event identifies the Checkout Session it belongs to,
        // as the Adaptive Pricing metrics spec lists checkout_session_id for this event
        for event in flagFailureEvents {
            let countryCode = event["country_code"] as? String ?? "unknown"
            XCTAssertEqual(
                event["checkout_session_id"] as? String,
                checkoutSessionId,
                "The flag image load failure event for \(countryCode) has no checkout_session_id; it only adds "
                    + "country_code and url, so the failure can't be tied back to its Checkout Session"
            )
        }
    }
}
