//
//  PaymentSheet+ConfirmationTokenAnalyticsTests.swift
//  StripePaymentSheetTests
//

import Foundation
import OHHTTPStubs
import OHHTTPStubsSwift
@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

/// Confirming an intent with a ConfirmationToken (used by PaymentSheet, FlowController, and EmbeddedPaymentElement) should report the payment method type in analytics.
@MainActor
final class PaymentSheet_ConfirmationTokenAnalyticsTests: APIStubbedTestCase {

    override func setUp() {
        super.setUp()
        STPAnalyticsClient.sharedClient._testLogHistory = []
    }

    // MARK: - End-to-end

    func testPaymentIntentConfirm_reportsPaymentMethodTypeFromConfirmationToken() async {
        // Given a deferred PaymentIntent confirmed client-side with a PayPal ConfirmationToken
        stubConfirmationToken(previewType: "paypal")
        stubIntent(path: "/v1/payment_intents/pi_123", json: paymentIntentJSON(status: "requires_payment_method"))
        stubIntent(path: "/v1/payment_intents/pi_123/confirm", json: paymentIntentJSON(status: "succeeded"))

        // When
        let (result, confirmationType) = await confirm(
            mode: .payment(amount: 1000, currency: "usd", captureMethod: .automatic),
            clientSecret: "pi_123_secret_abc",
            params: STPPaymentMethodParams(payPal: .init(), billingDetails: nil, metadata: nil)
        )

        // Then
        guard case .completed = result else {
            XCTFail("Expected completed, got \(result)")
            return
        }
        XCTAssertEqual(confirmationType, STPAnalyticsClient.DeferredIntentConfirmationType.client)
        assertConfirmAnalytics(expectedType: "paypal", intentConfirmationEvent: "stripeios.payment_intent_confirmation")
    }

    func testSetupIntentConfirm_reportsPaymentMethodTypeFromConfirmationToken() async {
        // Given a deferred SetupIntent confirmed client-side with a PayPal ConfirmationToken
        stubConfirmationToken(previewType: "paypal")
        stubIntent(path: "/v1/setup_intents/seti_123", json: setupIntentJSON(status: "requires_payment_method"))
        stubIntent(path: "/v1/setup_intents/seti_123/confirm", json: setupIntentJSON(status: "succeeded"))

        // When
        let (result, confirmationType) = await confirm(
            mode: .setup(currency: "usd", setupFutureUsage: .offSession),
            clientSecret: "seti_123_secret_abc",
            params: STPPaymentMethodParams(payPal: .init(), billingDetails: nil, metadata: nil)
        )

        // Then
        guard case .completed = result else {
            XCTFail("Expected completed, got \(result)")
            return
        }
        XCTAssertEqual(confirmationType, STPAnalyticsClient.DeferredIntentConfirmationType.client)
        assertConfirmAnalytics(expectedType: "paypal", intentConfirmationEvent: "stripeios.setup_intent_confirmation")
    }

    func testPaymentIntentConfirm_reportsServerDescribedPaymentMethodType() async {
        // Given a ConfirmationToken for a payment method type the SDK doesn't model
        stubConfirmationToken(previewType: "some_new_pm")
        stubIntent(path: "/v1/payment_intents/pi_123", json: paymentIntentJSON(status: "requires_payment_method"))
        stubIntent(path: "/v1/payment_intents/pi_123/confirm", json: paymentIntentJSON(status: "succeeded"))
        let params = STPPaymentMethodParams()
        params.rawTypeString = "some_new_pm"

        // When
        _ = await confirm(mode: .payment(amount: 1000, currency: "usd", captureMethod: .automatic), clientSecret: "pi_123_secret_abc", params: params)

        // Then the raw type string is reported rather than "unknown"
        assertConfirmAnalytics(expectedType: "some_new_pm", intentConfirmationEvent: "stripeios.payment_intent_confirmation")
    }

    // MARK: - analyticsPaymentMethodType

    func testAnalyticsPaymentMethodType_prefersPaymentMethodPreview() {
        // Given a ConfirmationToken whose preview has a server-described type
        let confirmationToken = makeConfirmationToken(previewType: "some_new_pm")
        let confirmType = PaymentSheet.ConfirmPaymentMethodType.new(
            params: STPPaymentMethodParams(payPal: .init(), billingDetails: nil, metadata: nil),
            paymentOptions: STPConfirmPaymentMethodOptions(),
            paymentMethod: nil,
            saveForFutureUseCheckboxState: .hidden
        )

        // When / Then
        XCTAssertEqual(PaymentSheet.analyticsPaymentMethodType(confirmationToken: confirmationToken, confirmType: confirmType), "some_new_pm")
    }

    func testAnalyticsPaymentMethodType_fallsBackToSelectedPaymentMethod() {
        // Given a ConfirmationToken without a payment_method_preview
        let confirmationToken = makeConfirmationToken(previewType: nil)
        let newConfirmType = PaymentSheet.ConfirmPaymentMethodType.new(
            params: STPPaymentMethodParams(payPal: .init(), billingDetails: nil, metadata: nil),
            paymentOptions: STPConfirmPaymentMethodOptions(),
            paymentMethod: nil,
            saveForFutureUseCheckboxState: .hidden
        )
        let savedConfirmType = PaymentSheet.ConfirmPaymentMethodType.saved(
            STPPaymentMethod.decodedObject(fromAPIResponse: ["id": "pm_123", "type": "card", "created": 1652736692])!,
            paymentOptions: nil,
            clientAttributionMetadata: nil,
            radarOptions: nil
        )

        // When / Then
        XCTAssertEqual(PaymentSheet.analyticsPaymentMethodType(confirmationToken: confirmationToken, confirmType: newConfirmType), "paypal")
        XCTAssertEqual(PaymentSheet.analyticsPaymentMethodType(confirmationToken: confirmationToken, confirmType: savedConfirmType), "card")
    }

    // MARK: - Helpers

    private func confirm(
        mode: PaymentSheet.IntentConfiguration.Mode,
        clientSecret: String,
        params: STPPaymentMethodParams
    ) async -> (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) {
        let apiClient = stubbedAPIClient()
        apiClient.publishableKey = STPTestingDefaultPublishableKey
        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = apiClient
        configuration.returnURL = "test://stripe-redirect"
        let confirmHandler: PaymentSheet.IntentConfiguration.ConfirmationTokenConfirmHandler = { _ in clientSecret }
        let intentConfig = PaymentSheet.IntentConfiguration(mode: mode, confirmationTokenConfirmHandler: confirmHandler)
        return await PaymentSheet.handleDeferredIntentConfirmation_confirmationToken(
            confirmType: .new(
                params: params,
                paymentOptions: STPConfirmPaymentMethodOptions(),
                paymentMethod: nil,
                saveForFutureUseCheckboxState: .hidden
            ),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: nil),
            intentConfig: intentConfig,
            authenticationContext: self,
            paymentHandler: STPPaymentHandler(apiClient: apiClient),
            isFlowController: false,
            elementsSession: .emptyElementsSession,
            confirmHandler: confirmHandler
        )
    }

    private func assertConfirmAnalytics(expectedType: String, intentConfirmationEvent: String, file: StaticString = #filePath, line: UInt = #line) {
        let log = STPAnalyticsClient.sharedClient._testLogHistory
        let confirmStarted = log.filter { $0["event"] as? String == "stripeios.paymenthandler.confirm.started" }
        let confirmFinished = log.filter { $0["event"] as? String == "stripeios.paymenthandler.confirm.finished" }
        let intentConfirmation = log.filter { $0["event"] as? String == intentConfirmationEvent }
        XCTAssertEqual(confirmStarted.count, 1, file: file, line: line)
        XCTAssertEqual(confirmFinished.count, 1, file: file, line: line)
        XCTAssertEqual(intentConfirmation.count, 1, file: file, line: line)
        XCTAssertEqual(confirmStarted.first?["payment_method_type"] as? String, expectedType, file: file, line: line)
        XCTAssertEqual(confirmFinished.first?["payment_method_type"] as? String, expectedType, file: file, line: line)
        XCTAssertEqual(confirmFinished.first?["status"] as? String, "succeeded", file: file, line: line)
        XCTAssertEqual(intentConfirmation.first?["source_type"] as? String, expectedType, file: file, line: line)
    }

    private func makeConfirmationToken(previewType: String?) -> STPConfirmationToken {
        return STPConfirmationToken.decodedObject(fromAPIResponse: confirmationTokenJSON(previewType: previewType))!
    }

    private func confirmationTokenJSON(previewType: String?) -> [String: Any] {
        var json: [String: Any] = ["id": "ctoken_123", "object": "confirmation_token", "created": 1652736692, "livemode": false]
        if let previewType {
            json["payment_method_preview"] = ["type": previewType]
        }
        return json
    }

    private func stubConfirmationToken(previewType: String) {
        stub(condition: isPath("/v1/confirmation_tokens")) { [confirmationTokenJSON = confirmationTokenJSON(previewType: previewType)] _ in
            HTTPStubsResponse(jsonObject: confirmationTokenJSON, statusCode: 200, headers: nil)
        }
    }

    private func stubIntent(path: String, json: [String: Any]) {
        stub(condition: isPath(path)) { _ in
            HTTPStubsResponse(jsonObject: json, statusCode: 200, headers: nil)
        }
    }

    private func paymentIntentJSON(status: String) -> [String: Any] {
        return [
            "id": "pi_123",
            "object": "payment_intent",
            "client_secret": "pi_123_secret_abc",
            "amount": 1000,
            "currency": "usd",
            "status": status,
            "livemode": false,
            "created": 1652736692,
            "payment_method_types": ["paypal"],
        ]
    }

    private func setupIntentJSON(status: String) -> [String: Any] {
        return [
            "id": "seti_123",
            "object": "setup_intent",
            "client_secret": "seti_123_secret_abc",
            "status": status,
            "livemode": false,
            "created": 1652736692,
            "payment_method_types": ["paypal"],
        ]
    }
}

extension PaymentSheet_ConfirmationTokenAnalyticsTests: STPAuthenticationContext {
    func authenticationPresentingViewController() -> UIViewController {
        return UIViewController()
    }
}
