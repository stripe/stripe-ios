//
//  CheckoutCardBrandAcceptanceAnalyticsReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import XCTest

@MainActor
final class CheckoutCardBrandAcceptanceAnalyticsReproTests: XCTestCase {

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        super.tearDown()
    }

    /// The Metrics design says `payment_element` in the Checkout init events is a serialized
    /// `PaymentElement.Configuration`, recording safe enums and lists of safe enums by value.
    /// `cardBrandAcceptance` is a public field of that configuration, so it should be recorded too.
    func testInitConfigurationAnalyticsRecordPaymentElementCardBrandAcceptance() async throws {
        // Capture analytics in memory, and restore the shared history when the test ends
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given a Payment Element configuration that disallows Amex cards
        let expectedCardBrandAcceptance: PaymentElement.CardBrandAcceptance = .disallowed(brands: [.amex])
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.cardBrandAcceptance = expectedCardBrandAcceptance
        // ...and an offline Checkout configuration that only configures Payment Element
        let configuration = CheckoutTestHelpers.makeConfiguration(
            paymentElementConfiguration: paymentElementConfiguration,
            expressCheckoutElementConfiguration: nil
        )

        // When the merchant initializes CheckoutElementsController
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let events = analyticsClient._testLogHistory

        // Then (preconditions) the setting reached both of Payment Element's internal integrations
        let paymentElement = checkout.getPaymentElement()
        XCTAssertEqual(
            paymentElement.paymentSheetFlowController.configuration.cardBrandAcceptance,
            expectedCardBrandAcceptance,
            "Precondition: the sheet integration uses the configured card brand acceptance"
        )
        XCTAssertEqual(
            paymentElement.embeddedPaymentElement.configuration.cardBrandAcceptance,
            expectedCardBrandAcceptance,
            "Precondition: the embedded integration uses the configured card brand acceptance"
        )
        // ...and the internal embedded init event already flags that filtering is on (as a Bool only)
        let embeddedInitEvent = try XCTUnwrap(
            events.first { $0["event"] as? String == STPAnalyticEvent.mcInitEmbedded.rawValue },
            "Precondition: the internal embedded init event was logged during Checkout init"
        )
        let mpeConfiguration = try XCTUnwrap(
            embeddedInitEvent["mpe_config"] as? [String: Any],
            "Precondition: the internal embedded init event includes mpe_config"
        )
        XCTAssertEqual(
            mpeConfiguration["card_brand_acceptance"] as? Bool,
            true,
            "Precondition: the internal embedded init event records that card brand filtering is on"
        )

        let checkoutInitEventNames = [
            STPAnalyticEvent.checkoutElementsInitStarted.rawValue,
            STPAnalyticEvent.checkoutElementsInitSucceeded.rawValue,
        ]
        for eventName in checkoutInitEventNames {
            // ...and each Checkout init event carries a serialized Payment Element configuration
            let event = try XCTUnwrap(
                events.first { $0["event"] as? String == eventName },
                "Precondition: \(eventName) was logged"
            )
            let paymentElementPayload = try XCTUnwrap(
                event["payment_element"] as? [String: Any],
                "Precondition: \(eventName) includes a payment_element configuration payload"
            )
            XCTAssertEqual(
                paymentElementPayload["save_payment_method_opt_in_behavior"] as? String,
                "automatic",
                "Precondition: \(eventName) payment_element is the Payment Element configuration serializer's output"
            )

            // Then the Payment Element payload records card brand acceptance
            guard let cardBrandAcceptance = paymentElementPayload["card_brand_acceptance"] else {
                XCTFail(
                    "\(eventName) payment_element omits card_brand_acceptance, so Checkout init analytics don't show that "
                        + "the merchant disallowed Amex. Recorded keys: \(paymentElementPayload.keys.sorted())"
                )
                continue
            }
            // ...and records it by value, so both the disallow mode and the Amex brand can be recovered
            let serializedValue = String(describing: cardBrandAcceptance).lowercased()
            XCTAssertTrue(
                serializedValue.contains("disallowed") && serializedValue.contains("amex"),
                "\(eventName) payment_element records card_brand_acceptance as \(cardBrandAcceptance), "
                    + "which doesn't say that Amex is disallowed"
            )
        }
    }
}
