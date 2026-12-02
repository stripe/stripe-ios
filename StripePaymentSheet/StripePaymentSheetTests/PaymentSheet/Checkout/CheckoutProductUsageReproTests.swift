//
//  CheckoutProductUsageReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

@MainActor
final class CheckoutProductUsageReproTests: XCTestCase {

    func testLiveCheckoutInitAnalyticsReportCheckoutElementsProductUsage() async throws {
        // Go to the live test backend; earlier tests in the process may have left stubs behind
        HTTPStubs.removeAllStubs()

        // Given a fresh process-wide product usage set and an empty analytics log, as in an app
        // that hasn't shown any other Stripe UI yet. Both are restored afterwards so other tests aren't affected.
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousProductUsage = analyticsClient.productUsage
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient.productUsage = Set()
        analyticsClient._testLogHistory = []
        defer {
            analyticsClient.productUsage = previousProductUsage
            analyticsClient._testLogHistory = previousLogHistory
        }

        // ...and a live Checkout Session
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession()
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)
        // ...with only the Payment Element configured
        configuration.paymentElement = .init()

        // When the merchant initializes CheckoutElementsController
        let checkout = try await CheckoutElementsController(configuration: configuration)
        XCTAssertEqual(checkout.session.id, sessionResponse.id, "Precondition: Checkout loaded the live session")

        // ...and we collect the Checkout SDK init events for this session
        let initStarted = try XCTUnwrap(
            singleEvent(named: "checkout_elements.init.started", sessionID: sessionResponse.id),
            "Precondition: Checkout logged exactly one checkout_elements.init.started for this session"
        )
        let initSucceeded = try XCTUnwrap(
            singleEvent(named: "checkout_elements.init.succeeded", sessionID: sessionResponse.id),
            "Precondition: Checkout logged exactly one checkout_elements.init.succeeded for this session"
        )
        // ...and the init events from the FlowController and EmbeddedPaymentElement that back Checkout's Payment Element.
        // They carry this session's checkout_session_id, so they can only come from Checkout's Payment Element.
        let flowControllerInit = try XCTUnwrap(
            singleEvent(namePrefix: "mc_custom_init_", sessionID: sessionResponse.id),
            "Precondition: Checkout's Payment Element logged exactly one mc_custom_init_* event for this session"
        )
        let embeddedInit = try XCTUnwrap(
            singleEvent(named: "mc_embedded_init", sessionID: sessionResponse.id),
            "Precondition: Checkout's Payment Element logged exactly one mc_embedded_init event for this session"
        )

        // Then the Checkout SDK events report the checkout_elements product
        for (eventName, payload) in [
            ("checkout_elements.init.started", initStarted),
            ("checkout_elements.init.succeeded", initSucceeded),
        ] {
            let productUsage = try XCTUnwrap(
                payload["product_usage"] as? [String],
                "Precondition: \(eventName) has a product_usage array"
            )
            XCTAssertTrue(
                productUsage.contains("checkout_elements"),
                "\(eventName) should report product_usage checkout_elements, but it reports \(productUsage), "
                    + "which is just whatever Stripe UI classes have registered in the process so far"
            )
        }

        // ...and the Payment Element's init events don't carry the standalone FlowController/EmbeddedPaymentElement
        // product usage tokens, so standalone integrations can be told apart from Checkout's Payment Element
        let standaloneIntegrationProductUsageTokens = ["PaymentSheet.FlowController", "EmbeddedPaymentElement"]
        for payload in [flowControllerInit, embeddedInit] {
            let eventName = payload["event"] as? String ?? "unknown event"
            let productUsage = try XCTUnwrap(
                payload["product_usage"] as? [String],
                "Precondition: \(eventName) has a product_usage array"
            )
            let standaloneTokens = productUsage.filter { standaloneIntegrationProductUsageTokens.contains($0) }
            XCTAssertTrue(
                standaloneTokens.isEmpty,
                "\(eventName) from Checkout's Payment Element should not report the standalone integration "
                    + "product usage \(standaloneTokens), but its product_usage is \(productUsage), "
                    + "the same tokens a standalone FlowController or EmbeddedPaymentElement integration reports"
            )
        }
    }

    // MARK: - Helpers

    /// Returns the only logged analytics payload with the given event name and checkout_session_id, or nil if there isn't exactly one.
    private func singleEvent(named eventName: String, sessionID: String) -> [String: Any]? {
        let matches = STPAnalyticsClient.sharedClient._testLogHistory.filter {
            $0["event"] as? String == eventName && $0["checkout_session_id"] as? String == sessionID
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Returns the only logged analytics payload whose event name starts with the given prefix and that has the given
    /// checkout_session_id, or nil if there isn't exactly one. FlowController's init event name varies with its configuration.
    private func singleEvent(namePrefix: String, sessionID: String) -> [String: Any]? {
        let matches = STPAnalyticsClient.sharedClient._testLogHistory.filter {
            ($0["event"] as? String)?.hasPrefix(namePrefix) == true && $0["checkout_session_id"] as? String == sessionID
        }
        return matches.count == 1 ? matches.first : nil
    }
}
