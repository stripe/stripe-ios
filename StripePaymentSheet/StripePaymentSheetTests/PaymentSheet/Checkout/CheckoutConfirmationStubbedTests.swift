//
//  CheckoutConfirmationStubbedTests.swift
//  StripePaymentSheetTests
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

@MainActor
final class CheckoutConfirmationStubbedTests: APIStubbedTestCase {

    private var confirmationEvents: [[String: Any]] {
        STPAnalyticsClient.sharedClient._testLogHistory.filter {
            ($0["event"] as? String)?.hasPrefix("checkout_elements.confirm.") == true
        }
    }

    // MARK: - Coordinator

    func testConfirmWithoutPaymentMethodSendsShippingAddress() async throws {
        // Given a free Checkout Session with a locally updated shipping address
        let sessionJSON = CheckoutTestHelpers.makeSessionJSON([
            "items": CheckoutTestHelpers.makeOneTimePriceCheckoutItems(unitAmount: 0),
            "payment_status": "no_payment_required",
            "customer_email": "jane@example.com",
            "shipping_address_collection": ["allowed_countries": ["US"]],
        ])
        let checkout = try await makeCheckout(apiResponse: CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON))
        try await checkout.updateShippingAddress(
            name: "Jane Doe",
            address: .init(
                country: "US",
                line1: "510 Townsend St",
                line2: "Apt 2",
                city: "San Francisco",
                state: "CA",
                postalCode: "94103"
            )
        )
        XCTAssertNil(checkout.session.paymentOption)
        let confirmRequested = expectation(description: "Confirmation includes shipping without a payment method")
        let responseJSON = sessionJSON.merging(["status": "complete"]) { _, new in new }
        stub { request in
            request.url?.path.hasSuffix("/checkout_client/\(checkout.session.id)/confirm") == true
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(from: request)
            XCTAssertNil(params["payment_method"])
            XCTAssertFalse(params.keys.contains { $0.hasPrefix("payment_method_data[") })
            XCTAssertEqual(params["customer_data[email]"], "jane@example.com")
            XCTAssertEqual(params["shipping[name]"], "Jane Doe")
            XCTAssertEqual(params["shipping[address][line1]"], "510 Townsend St")
            XCTAssertEqual(params["shipping[address][line2]"], "Apt 2")
            XCTAssertEqual(params["shipping[address][city]"], "San Francisco")
            XCTAssertEqual(params["shipping[address][state]"], "CA")
            XCTAssertEqual(params["shipping[address][postal_code]"], "94103")
            XCTAssertEqual(params["shipping[address][country]"], "US")
            confirmRequested.fulfill()
            return HTTPStubsResponse(jsonObject: responseJSON, statusCode: 200, headers: nil)
        }

        // When confirming without selecting a payment method
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation sends the full shipping address and completes
        guard case .completed(.noPaymentRequired) = result else {
            return XCTFail("Expected confirmation to complete without payment, got \(result)")
        }
        await fulfillment(of: [confirmRequested], timeout: 5)
        XCTAssertEqual(checkout.session.status, .complete(.noPaymentRequired))
    }

    func testSavedSEPARequiresMandateBeforeConfirmingWithoutPresentingPaymentElement() async throws {
        try await assertSavedSEPAMandate(accept: true)
    }

    func testDismissingSavedSEPAMandateCancelsWithoutConfirming() async throws {
        try await assertSavedSEPAMandate(accept: false)
    }

    func testSavedSEPADoesNotRepeatMandateAfterContinuingFromSheet() async throws {
        // Given a saved SEPA method whose mandate was accepted in the sheet
        let checkout = try await makeSavedSEPACheckout()
        let flowController = checkout.getPaymentElement().paymentSheetFlowController
        presentAndContinue(checkout.getPaymentElement())
        XCTAssertTrue(flowController.didPresentAndContinue)
        XCTAssertTrue(checkout.getPaymentElement().paymentOptionSourceOfTruthIsFlowController)
        let confirmRequested = stubConfirmationExpecting(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            savePaymentMethod: nil,
            expectedPaymentMethodType: "sepa_debit",
            expectedPaymentMethodID: STPPaymentMethod._testSEPA().stripeId
        )

        // When the merchant confirms, no additional mandate UI is needed
        let result = await checkout.confirm(from: UIViewController())

        // Then Checkout confirms directly
        assertSucceeded(result)
        await fulfillment(of: [confirmRequested], timeout: 5)
    }

    func testSavedSEPAMandateTracksEmbeddedWindowAttachment() async throws {
        // Given the merchant obtains both public views and prepares an offscreen hierarchy
        let checkout = try await makeSavedSEPACheckout(displaysMandateText: true)
        let element = checkout.getPaymentElement()
        _ = element.view
        let embeddedView = element.uiView
        let presenter = UIViewController()
        guard case .paymentMethod(let parameters, _) = checkout.makeConfirmationFlow(
            for: element,
            presentingViewController: presenter
        ) else {
            return XCTFail("Expected a payment method confirmation flow")
        }
        XCTAssertTrue(checkout.requiresSEPAMandate(for: parameters.option))
        presenter.view.addSubview(embeddedView)
        XCTAssertNil(embeddedView.window)
        XCTAssertTrue(checkout.requiresSEPAMandate(for: parameters.option))

        // When the hierarchy reaches a window
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        XCTAssertNotNil(embeddedView.window)
        XCTAssertFalse(checkout.requiresSEPAMandate(for: parameters.option))

        // ...and the merchant removes the embedded view before confirming
        embeddedView.removeFromSuperview()
        XCTAssertNil(embeddedView.window)
        let confirmRequested = stubConfirmationExpecting(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            savePaymentMethod: nil,
            expectedPaymentMethodType: "sepa_debit",
            expectedPaymentMethodID: STPPaymentMethod._testSEPA().stripeId
        )
        let result = await checkout.confirm(from: presenter)

        // Then the earlier attachment still avoids an extra mandate sheet
        assertSucceeded(result)
        XCTAssertNil(presenter.presentedViewController)
        await fulfillment(of: [confirmRequested], timeout: 5)
    }

    func testDisablingMandateTextSkipsConfirmationMandate() async throws {
        // Given the merchant opts to display mandates themselves
        let checkout = try await makeSavedSEPACheckout(displaysMandateText: false)
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let flow = try XCTUnwrap(checkout.makeConfirmationFlow(
            for: checkout.getPaymentElement(),
            presentingViewController: presenter
        ))
        stubConfirmation()

        // When confirming without accessing the view, sheet, or mandate text
        var didComplete = false
        let confirmation = Task {
            let result = await checkout.confirm(flow)
            didComplete = true
            return result
        }

        // Then confirmation completes without a mandate sheet
        try await waitUntil { didComplete || presenter.presentedViewController != nil }
        if let mandate = presenter.presentedViewController?.children.first as? SepaMandateViewController {
            // Dismiss an unexpected mandate so a regression fails without leaving confirmation suspended.
            try await waitUntil { presenter.presentedViewController?.isBeingPresented == false }
            mandate.didTapOrSwipeToDismiss()
        }
        assertSucceeded(await confirmation.value)
        XCTAssertNil(presenter.presentedViewController)
    }

    private func makeSavedSEPACheckout(displaysMandateText: Bool? = nil) async throws -> CheckoutElementsController {
        let session = CheckoutTestHelpers.makeSession([
            "id": "cs_test_123",
            "integration_currency": "eur",
            "presentment_currency": "eur",
            "items": CheckoutTestHelpers.makeOneTimePriceCheckoutItems(currency: "eur"),
            "ordered_payment_method_types_and_wallets": ["sepa_debit"],
            // Checkout provides saved methods on its own customer object.
            "customer": [
                "id": "cus_saved_sepa",
                "payment_methods": [STPPaymentMethod._testSEPA().allResponseFields],
            ],
        ])
        var configuration = PaymentElement.Configuration()
        if let displaysMandateText {
            configuration.displaysMandateText = displaysMandateText
        }
        return try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: session,
            paymentElementConfiguration: configuration
        ))
    }

    private func assertSavedSEPAMandate(accept: Bool) async throws {
        // Given a default saved SEPA method and a merchant that hasn't presented PaymentElement
        let checkout = try await makeSavedSEPACheckout()
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "sepa_debit")
        XCTAssertFalse(checkout.getPaymentElement().paymentSheetFlowController.didPresentAndContinue)

        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let confirmRequested = expectation(description: "Confirm requested only after mandate acceptance")
        confirmRequested.isInverted = !accept
        var didAcceptMandate = false
        stub { $0.url?.path.hasSuffix("/confirm") == true } response: { _ in
            XCTAssertTrue(didAcceptMandate)
            confirmRequested.fulfill()
            return HTTPStubsResponse(jsonObject: Self.confirmedSessionJSON, statusCode: 200, headers: nil)
        }

        // When the merchant confirms without opening the sheet
        let confirmation = Task { await checkout.confirm(from: presenter) }

        // Then the mandate is shown before any confirmation request
        try await waitUntil { presenter.presentedViewController?.children.first is SepaMandateViewController }
        let mandate = try XCTUnwrap(presenter.presentedViewController?.children.first as? SepaMandateViewController)
        try await waitUntil { presenter.presentedViewController?.isBeingPresented == false }
        didAcceptMandate = accept
        if accept {
            mandate.completion(true)
        } else {
            mandate.didTapOrSwipeToDismiss()
        }
        let result = await confirmation.value
        if accept {
            assertSucceeded(result)
        } else {
            guard case .canceled = result else {
                return XCTFail("Expected cancellation, got \(result)")
            }
            XCTAssertEqual(checkout.session.status, .open)
        }
        XCTAssertNil(presenter.presentedViewController)
        await fulfillment(of: [confirmRequested], timeout: accept ? 5 : 0.1)
    }

    func testConfirmCommitsReturnedSessionAndMapsSuccess() async throws {
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }

        // Given an open Checkout Session and a saved payment method
        let checkout = try await makeCheckout()
        let paymentMethod = STPPaymentMethod._testCard()
        stub { request in
            request.url?.path.hasSuffix("/confirm") == true
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(from: request)
            XCTAssertEqual(params["payment_method"], paymentMethod.stripeId)
            XCTAssertFalse(params.keys.contains { $0.hasPrefix("payment_method_data[") })
            return HTTPStubsResponse(jsonObject: Self.confirmedSessionJSON, statusCode: 200, headers: ["Request-Id": "req_confirm_success"])
        }

        // When the coordinator confirms the saved payment method
        let result = await checkout.confirm(
            makePaymentMethodFlow(
                for: checkout,
                option: .saved(paymentMethod, nil)
            )
        )

        // Then it maps the result and commits the returned Checkout Session
        guard case .completed(let paymentStatus) = result else {
            XCTFail("Expected confirmation to complete, got \(result)")
            return
        }
        XCTAssertEqual(paymentStatus, .paid)
        XCTAssertEqual(checkout.session.status, .complete(.paid))

        // ...and analytics records the result, session, and source without a successful request ID
        let events = confirmationEvents
        XCTAssertEqual(events.compactMap { $0["event"] as? String }, [
            "checkout_elements.confirm.started",
            "checkout_elements.confirm.succeeded",
        ])
        let started = try XCTUnwrap(events.first)
        XCTAssertNil(started["duration"])
        XCTAssertNil(started["request_id"])
        let succeeded = try XCTUnwrap(events.last)
        XCTAssertEqual(succeeded["checkout_session_id"] as? String, checkout.session.id)
        XCTAssertEqual(succeeded["invocation_source"] as? String, "merchant")
        XCTAssertEqual(succeeded["selected_lpm"] as? String, "card")
        XCTAssertEqual(succeeded["is_saved_payment_method"] as? Bool, true)
        XCTAssertNil(succeeded["request_id"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(succeeded["duration"] as? TimeInterval), 0)
    }

    func testCanceledConfirmationCommitsReturnedSession() async throws {
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }

        // Given confirmation requires an action, but the returned PaymentIntent was canceled
        let checkout = try await makeCheckout()
        var intentJSON = STPTestUtils.jsonNamed("CheckoutPaymentIntent")!
        intentJSON["status"] = "canceled"
        stubConfirmation(responseJSON: makeConfirmedSessionJSON(paymentResponseStatus: "requires_action"), intentJSON: intentJSON)

        // When confirmation is canceled
        let result = await checkout.confirm(makePaymentMethodFlow(for: checkout))

        // Then the coordinator still commits the returned Checkout Session
        guard case .canceled = result else {
            XCTFail("Expected confirmation to be canceled, got \(result)")
            return
        }
        XCTAssertEqual(checkout.session.status, .complete(.paid))
        XCTAssertEqual(confirmationEvents.compactMap { $0["event"] as? String }, [
            "checkout_elements.confirm.started",
            "checkout_elements.confirm.canceled",
        ])
    }

    func testFailedConfirmationCommitsReturnedSession() async throws {
        // Given Stripe returns an updated session whose PaymentIntent failed
        let checkout = try await makeCheckout()
        var intentJSON = STPTestUtils.jsonNamed("CheckoutPaymentIntent")!
        intentJSON["status"] = "requires_payment_method"
        stubConfirmation(responseJSON: makeConfirmedSessionJSON(paymentResponseStatus: "requires_action"), intentJSON: intentJSON)

        // When confirmation fails
        let result = await checkout.confirm(makePaymentMethodFlow(for: checkout))

        // Then the coordinator still commits the returned Checkout Session
        guard case .failed(let error) = result else {
            XCTFail("Expected confirmation to fail, got \(result)")
            return
        }
        XCTAssertEqual((error as NSError).code, STPPaymentHandlerErrorCode.requiresPaymentMethodErrorCode.rawValue)
        XCTAssertEqual(checkout.session.status, .complete(.paid))
    }

    func testConfirmRejectsDuplicateConfirmation() async throws {
        // Given a confirmation that remains in progress long enough to start another
        let checkout = try await makeCheckout()
        stubConfirmation(responseTime: 0.5)
        let firstFlow = makePaymentMethodFlow(for: checkout)
        let firstConfirmation = Task { @MainActor in
            await checkout.confirm(firstFlow)
        }

        try await waitUntil {
            checkout.confirmationInProgress && checkout.pendingOperations.count == 1
        }

        // When another confirmation starts
        let duplicateResult = await checkout.confirm(makePaymentMethodFlow(for: checkout))

        // Then the duplicate fails without disturbing the first confirmation
        guard case .failed(let error) = duplicateResult else {
            XCTFail("Expected duplicate confirmation to fail, got \(duplicateResult)")
            return
        }
        XCTAssertTrue(error.nonGenericDescription.contains("second confirmation"))
        assertSucceeded(await firstConfirmation.value)
    }

    func testSessionUpdateQueuedDuringConfirmationWaitsForConfirmation() async throws {
        // Given an in-progress confirmation
        let checkout = try await makeCheckout()
        stubConfirmation(responseTime: 0.5)
        let flow = makePaymentMethodFlow(for: checkout)
        let confirmation = Task { @MainActor in
            await checkout.confirm(flow)
        }

        try await waitUntil {
            checkout.confirmationInProgress && checkout.pendingOperations.count == 1
        }

        // When a session update is queued behind it
        var updateExecuted = false
        let update = Task { @MainActor in
            try await checkout.enqueueSessionUpdate {
                updateExecuted = true
            }
        }
        try await waitUntil { checkout.pendingOperations.count == 2 }

        // Then the update waits until confirmation has finished
        XCTAssertFalse(updateExecuted)
        assertSucceeded(await confirmation.value)
        try await update.value
        XCTAssertTrue(updateExecuted)
        XCTAssertTrue(checkout.pendingOperations.isEmpty)
    }

    func testConfirmRejectsClosedSessionWithoutCallingConfirmAPI() async throws {
        // Given a Checkout Session that is already complete
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: CheckoutTestHelpers.makeClosedSession())
        )
        let confirmRequest = expectation(description: "Confirmation API is not called")
        confirmRequest.isInverted = true
        stub { request in
            request.url?.path.hasSuffix("/confirm") == true
        } response: { _ in
            confirmRequest.fulfill()
            return HTTPStubsResponse(jsonObject: Self.confirmedSessionJSON, statusCode: 200, headers: nil)
        }

        // When confirmation is attempted
        let result = await checkout.confirm(makePaymentMethodFlow(for: checkout))

        // Then it fails validation before making an API request
        guard case .failed(let error) = result else {
            XCTFail("Expected confirmation of a closed session to fail, got \(result)")
            return
        }
        XCTAssertTrue(error.nonGenericDescription.contains("no longer open"))
        await fulfillment(of: [confirmRequest], timeout: 0.1)
    }

    func testOpenConfirmResponseUsesPollSessionFields() async throws {
        // Given /confirm is still open; the poll response is authoritative even if it remains open or unpaid
        let checkout = try await makeCheckout()
        let responseJSON = makeConfirmedSessionJSON(paymentResponseStatus: "processing", status: "open", paymentStatus: "unpaid")
        for pollResponse in [
            Self.pollResponse(),
            Self.pollResponse(status: "open", paymentStatus: "unpaid"),
        ] {
            let poller = TestCheckoutSessionPoller(outcome: .succeeded(pollResponse))

            let result = await confirmCheckoutSession(checkout, responseJSON: responseJSON, poller: poller)

            guard case .completed(let response) = result else {
                return XCTFail("Expected confirmation to complete, got \(result)")
            }
            XCTAssertEqual(poller.checkoutSessionIds, [checkout.session.id])
            XCTAssertEqual(poller.clientSecrets, [checkout.clientSecret])
            XCTAssertEqual(response.status, pollResponse.status)
            XCTAssertEqual(response.paymentStatus, pollResponse.paymentStatus)
        }
    }

    func testTimedOutPollingPreservesLastServerStateAfterSuccessfulNextAction() async throws {
        // Given next-action handling succeeds, but polling times out with or without a valid response
        let checkout = try await makeCheckout()
        let lastResponses: [CheckoutClientPollResponse?] = [
            nil,
            Self.pollResponse(confirmationStatus: "pending", status: "complete", paymentStatus: "unpaid"),
        ]
        for lastResponse in lastResponses {
            let poller = TestCheckoutSessionPoller(outcome: .timedOut(lastResponse: lastResponse))
            let responseJSON = makeConfirmedSessionJSON(paymentResponseStatus: "requires_action", status: "open", paymentStatus: "unpaid")
            var intentJSON = STPTestUtils.jsonNamed("CheckoutPaymentIntent")!
            intentJSON["status"] = "succeeded"

            let result = await confirmCheckoutSession(checkout, responseJSON: responseJSON, intentJSON: intentJSON, poller: poller)

            // Then confirmation succeeds without deriving paid/complete from the succeeded Intent
            guard case .completed(let response) = result else {
                return XCTFail("Expected confirmation to complete, got \(result)")
            }
            XCTAssertEqual(poller.checkoutSessionIds, [checkout.session.id])
            XCTAssertEqual(response.status, lastResponse?.status ?? .open)
            XCTAssertEqual(response.paymentStatus, lastResponse?.paymentStatus ?? .unpaid)
        }
    }

    func testFailedPollReturnsRetrievedSessionAndError() async throws {
        // Given polling reports failure for an open Session
        let checkout = try await makeCheckout()
        let pollResponse = Self.pollResponse(confirmationStatus: "failed", status: "open", paymentStatus: "unpaid")
        let poller = TestCheckoutSessionPoller(outcome: .failed(pollResponse))
        let confirmJSON = makeConfirmedSessionJSON(status: "open", paymentStatus: "unpaid")
        // Retrieve supplies the updated payment response and its error details.
        var latestSessionJSON = makeConfirmedSessionJSON(paymentResponseStatus: "requires_payment_method", status: "open", paymentStatus: "unpaid")
        var paymentResponse = latestSessionJSON["payment_response"] as! [String: Any]
        paymentResponse["last_payment_error"] = [
            "type": "card_error",
            "code": "card_declined",
            "message": "Your card was declined.",
        ]
        latestSessionJSON["payment_response"] = paymentResponse
        let retrieve = stubRetrieveCheckoutSession(responseJSON: latestSessionJSON, clientSecret: checkout.clientSecret)

        let result = await confirmCheckoutSession(checkout, responseJSON: confirmJSON, poller: poller)

        guard case .failed(let error, let response) = result else {
            return XCTFail("Expected confirmation to fail, got \(result)")
        }
        XCTAssertEqual(error._stp_error_code, "card_declined")
        XCTAssertEqual(response?.status, pollResponse.status)
        XCTAssertEqual(response?.paymentStatus, .unpaid)
        XCTAssertEqual(response?.paymentResponse?.status, .requiresPaymentMethod)
        await fulfillment(of: [retrieve], timeout: 1)
    }

    func testFailedPollPreservesSessionWhenErrorDetailsAreUnavailable() async throws {
        let checkout = try await makeCheckout()
        let pollResponse = Self.pollResponse(confirmationStatus: "failed", status: "complete", paymentStatus: "unpaid")
        let poller = TestCheckoutSessionPoller(outcome: .failed(pollResponse))
        let retrieve = stubRetrieveCheckoutSession(
            responseJSON: ["error": ["type": "invalid_request_error", "message": "Rate limited."]],
            clientSecret: checkout.clientSecret,
            statusCode: 429,
            headers: ["Stripe-Should-Retry": "true"]
        )

        let result = await confirmCheckoutSession(
            checkout,
            responseJSON: makeConfirmedSessionJSON(status: "open", paymentStatus: "unpaid"),
            poller: poller
        )

        // The lookup is not retried; its failure preserves the polled fields and the fallback error.
        guard case .failed(let error, let response) = result else {
            return XCTFail("Expected confirmation to fail, got \(result)")
        }
        guard case .pollFailedAndSessionRetrievalFailed? = error as? CheckoutError else {
            return XCTFail("Expected a confirmation failure, got \(error)")
        }
        XCTAssertEqual(error.serializeForV1Analytics()["error_code"] as? String, "pollFailedAndSessionRetrievalFailed")
        XCTAssertEqual(response?.status, .complete(.unpaid))
        XCTAssertEqual(response?.paymentStatus, .unpaid)
        await fulfillment(of: [retrieve], timeout: 1)
    }

    func testNotStartedPollFailsAndLogsUnexpectedError() async throws {
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }
        let checkout = try await makeCheckout()
        let pollResponse = Self.pollResponse(confirmationStatus: "not_started", status: "open", paymentStatus: "no_payment_required")
        let poller = TestCheckoutSessionPoller(outcome: .notStarted(pollResponse))

        // Unexpected-error analytics assert in Stripe tests; capture the expected assertion.
        STPAssertTestUtil.shouldSuppressNextSTPAlert = true
        let result = await confirmCheckoutSession(
            checkout,
            responseJSON: makeConfirmedSessionJSON(status: "open", paymentStatus: "unpaid"),
            poller: poller
        )

        guard case .failed(let error, let response) = result else {
            return XCTFail("Expected confirmation to fail, got \(result)")
        }
        XCTAssertTrue(String(reflecting: error).contains("not_started"))
        XCTAssertEqual(response?.status, .open)
        XCTAssertEqual(response?.paymentStatus, .noPaymentRequired)
        let events = STPAnalyticsClient.sharedClient._testLogHistory.filter { $0["event"] as? String == "unexpected_error.checkout_elements" }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?["error_code"] as? String, "confirm_poll_not_started")
        XCTAssertTrue((events.first?["error_message"] as? String)?.contains("not_started") == true)
        XCTAssertFalse(STPAssertTestUtil.shouldSuppressNextSTPAlert)
        XCTAssertTrue(STPAssertTestUtil.lastAssertMessage.contains("not_started"))
    }

    func testMicrodepositNextActionUsesPollSessionFields() async throws {
        // Given a US bank account payment where the customer must verify microdeposits out of band
        let checkout = try await makeCheckout()
        let responseJSON = makeConfirmedSessionJSON(
            paymentResponseStatus: "requires_action",
            status: "open",
            paymentStatus: "unpaid"
        )
        var paymentIntentJSON = STPTestUtils.jsonNamed("CheckoutPaymentIntent")!
        paymentIntentJSON["status"] = "requires_action"
        paymentIntentJSON["next_action"] = [
            "type": "verify_with_microdeposits",
            "verify_with_microdeposits": [
                "arrival_date": 1_800_000_000,
                "hosted_verification_url": "https://payments.stripe.com/microdeposit/test",
                "microdeposit_type": "descriptor_code",
            ],
        ]

        // When the Checkout Session is confirmed
        let result = await confirmCheckoutSession(
            checkout,
            responseJSON: responseJSON,
            intentJSON: paymentIntentJSON,
            poller: TestCheckoutSessionPoller(outcome: .succeeded(Self.pollResponse(paymentStatus: "unpaid")))
        )

        // Then confirmation uses the complete but unpaid Session returned by polling
        guard case .completed(let response) = result else {
            return XCTFail("Expected confirmation to complete, got \(result)")
        }
        XCTAssertEqual(response.status, .complete(.unpaid))
        XCTAssertEqual(response.paymentStatus, .unpaid)
    }

    func testSuccessfulSetupIntentNextActionUsesPollSessionFields() async throws {
        // Given /confirm requires an action and the returned SetupIntent has succeeded
        let checkout = try await makeCheckout()
        var responseJSON = makeConfirmedSessionJSON(status: "open", paymentStatus: "no_payment_required")
        var setupIntentJSON = STPTestUtils.jsonNamed("SetupIntent")!
        setupIntentJSON["status"] = "succeeded"
        setupIntentJSON["payment_method"] = STPTestUtils.jsonNamed("CardPaymentMethod")!
        responseJSON["payment_response"] = [
            "status": "requires_action",
            "setup_intent": setupIntentJSON,
        ]

        // When the Checkout Session is confirmed
        let result = await confirmCheckoutSession(
            checkout,
            responseJSON: responseJSON,
            poller: TestCheckoutSessionPoller(outcome: .succeeded(Self.pollResponse(paymentStatus: "no_payment_required")))
        )

        // Then the Session is complete and still requires no payment
        guard case .completed(let response) = result else {
            return XCTFail("Expected confirmation to complete, got \(result)")
        }
        XCTAssertEqual(response.status, .complete(.noPaymentRequired))
        XCTAssertEqual(response.paymentStatus, .noPaymentRequired)
    }

    func testCompletedConfirmResponseSkipsPolling() async throws {
        let checkout = try await makeCheckout()
        let cases = [
            (key: "payment_intent", fixture: "CheckoutPaymentIntent", status: "requires_capture", paymentStatus: "unpaid"),
            (key: "setup_intent", fixture: "SetupIntent", status: "succeeded", paymentStatus: "no_payment_required"),
        ]
        for testCase in cases {
            let intentJSON = try XCTUnwrap(STPTestUtils.jsonNamed(testCase.fixture))
            var responseJSON = makeConfirmedSessionJSON(status: "complete", paymentStatus: testCase.paymentStatus)
            responseJSON["payment_response"] = [
                "status": testCase.status,
                testCase.key: intentJSON,
            ]
            let confirmedResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: responseJSON)
            let poller = TestCheckoutSessionPoller(outcome: .succeeded(Self.pollResponse()))

            let result = await confirmCheckoutSession(checkout, responseJSON: responseJSON, poller: poller)

            guard case .completed(let response) = result else {
                return XCTFail("Expected \(testCase.key) with \(testCase.status) to complete, got \(result)")
            }
            XCTAssertEqual(response.status, confirmedResponse.status)
            XCTAssertEqual(response.paymentStatus, confirmedResponse.paymentStatus)
            XCTAssertTrue(poller.checkoutSessionIds.isEmpty)
        }
    }

    func testRequiredActionWithoutIntentFailsWithoutPolling() async throws {
        // Given /confirm requires an action without an Intent the SDK can handle
        let checkout = try await makeCheckout()
        let poller = TestCheckoutSessionPoller(outcome: .succeeded(CheckoutConfirmationStubbedTests.pollResponse()))
        var responseJSON = makeConfirmedSessionJSON(status: "open", paymentStatus: "unpaid")
        responseJSON["payment_response"] = ["status": "requires_action"]
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }
        STPAssertTestUtil.shouldSuppressNextSTPAlert = true

        // When the Checkout Session is confirmed
        let result = await confirmCheckoutSession(
            checkout,
            responseJSON: responseJSON,
            poller: poller
        )

        // Then confirmation fails
        guard case .failed(let error, let response) = result else {
            return XCTFail("Expected confirmation to fail, got \(result)")
        }
        XCTAssertTrue(String(reflecting: error).contains("without a supported Intent"))
        XCTAssertEqual(response?.status, .open)
        XCTAssertEqual(response?.paymentStatus, .unpaid)
        XCTAssertTrue(poller.checkoutSessionIds.isEmpty)

        // ...and logs the unexpected error once
        let events = STPAnalyticsClient.sharedClient._testLogHistory.filter { $0["event"] as? String == "unexpected_error.checkout_elements" }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?["error_code"] as? String, "confirm_requires_action_without_intent")
        XCTAssertFalse(STPAssertTestUtil.shouldSuppressNextSTPAlert)
    }

    // MARK: - Payment Method

    func testNewPaymentMethodSelectedSendsSaveAndAlwaysAllowRedisplay() async throws {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .selected,
            expectedAllowRedisplay: "always",
            expectedSavePaymentMethod: true
        )
    }

    func testNewPaymentMethodDeselectedSendsSaveFalseAndUsesUnspecifiedAllowRedisplay() async throws {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .deselected,
            expectedAllowRedisplay: "unspecified",
            expectedSavePaymentMethod: false
        )
    }

    func testNewPaymentMethodHiddenCheckboxOmitsSaveAndUsesUnspecifiedAllowRedisplay() async throws {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .hidden,
            expectedAllowRedisplay: "unspecified",
            expectedSavePaymentMethod: nil
        )
    }

    func testNewPaymentMethodSendsPaymentElementPaymentUserAgentBuiltFreshOfProductUsage() async throws {
        // Given a global product usage set already polluted with the labels PaymentElement
        // wraps internally (simulating FlowController/EmbeddedPaymentElement self-registration)
        STPAnalyticsClient.sharedClient.productUsage.formUnion([
            "PaymentSheet.FlowController",
            "EmbeddedPaymentElement",
        ])
        // When confirming a new card PaymentMethod through Checkout's PaymentElement
        // Then payment_method_data[payment_user_agent] is built fresh for PaymentElement,
        // exactly, with no leftover labels from the polluted global product usage set
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .hidden,
            expectedAllowRedisplay: "unspecified",
            expectedSavePaymentMethod: nil,
            expectedPaymentUserAgent: CheckoutElementsController.ConfirmingElement.paymentElement.paymentUserAgent
        )
    }

    func testNewPaymentMethodWithPerMethodSetupFutureUsageDeselectedUsesLimitedAllowRedisplay() async throws {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession([
                "payment_method_options": ["card": ["setup_future_usage": "off_session"]],
                "setup_future_usage_for_payment_method_type": ["card": "off_session"],
            ]).withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .deselected,
            expectedAllowRedisplay: "limited",
            expectedSavePaymentMethod: false
        )
    }

    func testNewPaymentMethodWithPerMethodSetupFutureUsageAndOfferSaveDisabledOmitsSaveAndUsesLimitedAllowRedisplay()
        async throws
    {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession([
                "payment_method_options": ["card": ["setup_future_usage": "off_session"]],
                "setup_future_usage_for_payment_method_type": ["card": "off_session"],
                "saved_payment_method_options": [
                    "payment_method_save": "disabled"
                ],
            ]).withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .hidden,
            expectedAllowRedisplay: "limited",
            expectedSavePaymentMethod: nil
        )
    }

    func testNewNonCardPaymentMethodSelectedSendsSaveAndAlwaysAllowRedisplay() async throws {
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession([
                "ordered_payment_method_types_and_wallets": ["paypal"]
            ]).withCustomer(),
            paymentMethodType: .stripe(.payPal),
            checkboxState: .selected,
            expectedAllowRedisplay: "always",
            expectedSavePaymentMethod: true
        )
    }

    func testNewPaymentMethodDoesNotReceiveCheckoutEmail() async throws {
        // Given a local Checkout email and a new PaymentMethod without a form-collected email
        // When confirming the new PaymentMethod
        // Then inline payment method data omits billing_details[email]
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .hidden,
            expectedAllowRedisplay: "unspecified",
            expectedSavePaymentMethod: nil,
            checkoutEmail: "checkout@example.com",
            expectedBillingEmail: .omitted
        )
    }

    func testNewPaymentMethodPreservesFormCollectedEmail() async throws {
        // Given different Checkout and form-collected PaymentMethod emails
        // When confirming the new PaymentMethod
        // Then inline payment method data preserves the form-collected email
        try await assertNewPaymentMethodConfirmation(
            session: CheckoutTestHelpers.makeSession().withCustomer(),
            paymentMethodType: .stripe(.card),
            checkboxState: .hidden,
            expectedAllowRedisplay: "unspecified",
            expectedSavePaymentMethod: nil,
            checkoutEmail: "checkout@example.com",
            paymentMethodEmail: "payment-method@example.com",
            expectedBillingEmail: .value("payment-method@example.com")
        )
    }

    // MARK: - Express Checkout

    func testExpressCheckoutButtonsReenableAfterFailedOrCanceledConfirmation() async throws {
        for paymentIntentStatus in ["requires_payment_method", "canceled"] {
            // Given an open Checkout Session with an available Link button
            let session = CheckoutTestHelpers.makeSessionWithWalletTypes(["card", "link"], customerEmail: "jenny@example.com")
            let checkout = try await makeCheckout(apiResponse: session)
            let view = checkout.getExpressCheckoutElement().uiView
            let button = try XCTUnwrap(CheckoutTestHelpers.expressCheckoutButtons(in: view).first)
            var response = session.allResponseFields
            response["payment_response"] = makeConfirmedSessionJSON(paymentResponseStatus: "requires_action")["payment_response"]
            var intentJSON = STPTestUtils.jsonNamed("CheckoutPaymentIntent")!
            intentJSON["status"] = paymentIntentStatus
            stubConfirmation(responseJSON: response, intentJSON: intentJSON)

            // When confirmation fails or is canceled
            let result = await checkout.confirm(makePaymentMethodFlow(for: checkout))

            // Then the open checkout remains interactive
            XCTAssertEqual(checkout.session.status, .open)
            XCTAssertTrue(view.isUserInteractionEnabled)
            XCTAssertTrue(button.isEnabled)
            switch (paymentIntentStatus, result) {
            case ("requires_payment_method", .failed), ("canceled", .canceled):
                break
            default:
                XCTFail("Expected \(paymentIntentStatus) confirmation outcome, got \(result)")
            }
        }
    }

    func testExpressCheckoutApplePayRequiresShippingAddressWhenSessionCollectsShipping() async throws {
        // Given a Checkout Session that collects shipping addresses
        let apiResponse = CheckoutTestHelpers.makeSession([
            "shipping_address_collection": ["allowed_countries": ["US"]]
        ])
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        let eceConfiguration = ExpressCheckoutElement.Configuration(completion: { _ in })
        configuration.expressCheckoutElement = eceConfiguration
        configuration.applePayMerchantId = "merchant.com.test"
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: apiResponse,
                configuration: configuration
            )
        )

        // When ECE constructs its Apple Pay confirmation flow
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.applePay, presentationWindow: nil)

        // Then Apple Pay requires a shipping address
        guard case .applePay(let parameters) = flow else {
            XCTFail("Expected an Apple Pay confirmation flow")
            return
        }
        XCTAssertTrue(parameters.shippingAddressRequired)
    }

    // MARK: - Link

    func testExpressCheckoutLinkBuildsWalletConfirmationFlow() async throws {
        // Given Checkout and ECE configuration containing values needed by Link
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://custom-return"
        )
        configuration.merchantDisplayName = "Test ECE Merchant"
        configuration.userInterfaceStyle = .alwaysDark
        var billingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        billingDetails.name = "Jenny Rosen"
        billingDetails.address = .init(country: "US", postalCode: "94107")
        configuration.defaults.billingDetails = billingDetails
        configuration.expressCheckoutElement = ExpressCheckoutElement.Configuration(completion: { _ in })
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: CheckoutTestHelpers.makeSession(["customer_email": "jenny@example.com"]),
            configuration: configuration,
            paymentElementConfiguration: nil
        ))
        let presentingViewController = UIViewController()
        let window = UIWindow()
        window.rootViewController = presentingViewController

        // When ECE constructs its Link confirmation flow
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)

        // Then Link receives the ECE and Checkout configuration
        guard case .link(let parameters) = flow else {
            XCTFail("Expected a Link confirmation flow")
            return
        }
        if case .wallet = parameters.confirmOption {
            // Expected: ECE starts Link as a wallet flow.
        } else {
            XCTFail("Expected a Link wallet confirmation option")
        }
        XCTAssertFalse(parameters.canContinueWithoutLink)
        XCTAssertIdentical(parameters.configuration.apiClient, checkout.configuration.apiClient)
        XCTAssertEqual(parameters.configuration.returnURL, "stripe-ios-test://custom-return")
        XCTAssertEqual(parameters.configuration.merchantDisplayName, "Test ECE Merchant")
        XCTAssertEqual(parameters.configuration.style, .alwaysDark)
        XCTAssertEqual(parameters.configuration.defaultBillingDetails.name, "Jenny Rosen")
        XCTAssertEqual(parameters.configuration.defaultBillingDetails.address.country, "US")
        XCTAssertEqual(parameters.configuration.defaultBillingDetails.address.postalCode, "94107")
        XCTAssertEqual(parameters.configuration.defaultBillingDetails.email, "jenny@example.com")
        XCTAssertNil(parameters.nativeSheetPresentation)
        XCTAssertNil(checkout.paymentElement)
        XCTAssertEqual(parameters.analyticsHelper.checkoutSessionID, checkout.session.id)
        XCTAssertNotNil(parameters.confirmationChallenge)
    }

    func testExpressCheckoutLinkCollectsRequiredBillingAddress() async throws {
        // Given Checkout requires a full billing address and has no email
        var configuration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://custom-return")
        configuration.expressCheckoutElement = ExpressCheckoutElement.Configuration(completion: { _ in })
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: CheckoutTestHelpers.makeSession(["billing_address_collection": "required"]),
            configuration: configuration
        ))
        let presentingViewController = UIViewController()
        let window = UIWindow()
        window.rootViewController = presentingViewController

        // When ECE constructs the Link confirmation flow
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)

        // Then Link collects the address without forcing email collection
        guard case .link(let parameters) = flow else {
            XCTFail("Expected a Link confirmation flow")
            return
        }
        XCTAssertEqual(parameters.configuration.billingDetailsCollectionConfiguration.email, .automatic)
        XCTAssertEqual(parameters.configuration.billingDetailsCollectionConfiguration.address, .full)
    }

    func testExpressCheckoutLinkRequiresPresentingViewController() async throws {
        // Given an initialized Checkout controller
        let checkout = try await makeCheckout()
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }
        STPAssertTestUtil.shouldSuppressNextSTPAlert = true

        // When ECE cannot resolve a view controller from its presentation window
        // Then constructing the Link confirmation flow throws
        XCTAssertThrowsError(
            try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: nil)
        ) { error in
            XCTAssertTrue(String(reflecting: error).contains("Could not find a presenting view controller"))
        }

        // ...and logs the unexpected error once
        let events = STPAnalyticsClient.sharedClient._testLogHistory.filter { $0["event"] as? String == "unexpected_error.checkout_elements" }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?["error_code"] as? String, "express_checkout_element_link_presenting_view_controller_unavailable")
        XCTAssertFalse(STPAssertTestUtil.shouldSuppressNextSTPAlert)
    }

    func testLinkWalletDeclineThenCloseReturnsCanceledAndCommitsSession() async throws {
        try await assertLinkWalletAfterDecline(retry: false)
    }

    func testLinkWalletDeclineThenRetryReturnsCompletedAndCommitsLatestSession() async throws {
        try await assertLinkWalletAfterDecline(retry: true)
    }

    private func assertLinkWalletAfterDecline(retry: Bool) async throws {
        // Given a native Link wallet opened by Checkout confirmation
        let previousOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride
        let previousAccount = LinkAccountContext.shared.account
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        LinkAccountContext.shared.account = nil
        defer {
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = previousOverride
            LinkAccountContext.shared.account = previousAccount
        }
        let checkout = try await makeCheckout(apiResponse: CheckoutTestHelpers.makeOpenSession().withCustomer())
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)
        var finalCheckoutResult: CheckoutElementsController.ConfirmResult?
        let confirmation = Task {
            finalCheckoutResult = await checkout.confirm(flow)
        }
        try await waitUntil { presenter.presentedViewController != nil }
        try await waitUntil { presenter.presentedViewController?.isBeingPresented == false }
        let sheet = try XCTUnwrap(presenter.presentedViewController as? any PaymentSheetContainer)
        let content = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
        let wallet = try XCTUnwrap(content.coordinator as? PayWithLinkViewController)

        // Then Express Checkout hides alternate-payment actions but keeps the close button
        XCTAssertFalse(content.context.canContinueWithoutLink)
        XCTAssertFalse(content.navigationBar.closeButtonRight.isHidden)

        // When a payment attempt fails, the wallet stays open for another attempt
        var declinedResponse = makeConfirmedSessionJSON(paymentResponseStatus: "requires_payment_method", status: "open", paymentStatus: "unpaid")
        declinedResponse["customer_email"] = "after-decline@example.com"
        var paymentResponse = declinedResponse["payment_response"] as! [String: Any]
        paymentResponse["last_payment_error"] = [
            "type": "card_error",
            "code": "card_declined",
            "message": "Your card was declined.",
        ]
        declinedResponse["payment_response"] = paymentResponse
        stubConfirmation(responseJSON: declinedResponse)
        let poll = stubPollCheckoutSession(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            confirmationStatus: "failed",
            status: "open",
            paymentStatus: "unpaid"
        )
        let retrieve = stubRetrieveCheckoutSession(responseJSON: declinedResponse, clientSecret: checkout.clientSecret)
        let attemptResult = await confirmLinkWalletAttempt(wallet)
        guard case .failed(let error) = attemptResult else { return XCTFail("Expected the first attempt to fail") }
        XCTAssertEqual(error._stp_error_code, "card_declined")
        await fulfillment(of: [poll, retrieve], timeout: 5)
        XCTAssertNil(finalCheckoutResult)

        if retry {
            // ...and a second attempt succeeds before the wallet finishes
            var successfulResponse = makeConfirmedSessionJSON()
            successfulResponse["customer_email"] = "after-success@example.com"
            stubConfirmation(responseJSON: successfulResponse)
            let logout = stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
            let retryResult = await confirmLinkWalletAttempt(wallet)
            guard case .completed = retryResult else { return XCTFail("Expected the retry to succeed") }
            await fulfillment(of: [logout], timeout: 5)
            wallet.finish(withResult: retryResult, deferredIntentConfirmationType: nil)
        } else {
            // ...and the customer closes the wallet without retrying
            content.navigationBar.closeButtonRight.sendActions(for: .touchUpInside)
        }
        try await waitUntil { finalCheckoutResult != nil }
        await confirmation.value

        // Then Checkout reports the wallet's final outcome and retains its latest session response
        let result = try XCTUnwrap(finalCheckoutResult)
        if retry {
            assertSucceeded(result)
            XCTAssertEqual(checkout.session.email, "after-success@example.com")
            XCTAssertEqual(checkout.session.status, .complete(.paid))
        } else {
            guard case .canceled = result else { return XCTFail("Expected cancellation, got \(result)") }
            XCTAssertEqual(checkout.session.email, "after-decline@example.com")
        }
    }

    func testLinkWalletDeclineThenCloseWithAutomaticTaxRestoresInitialTotal() async throws {
        try await assertLinkWalletWithAutomaticTaxAfterDecline(switchesCardAfterDecline: false)
    }

    func testLinkWalletDeclineThenSwitchCardThenCloseWithAutomaticTaxRestoresInitialTotal() async throws {
        try await assertLinkWalletWithAutomaticTaxAfterDecline(switchesCardAfterDecline: true)
    }

    private func assertLinkWalletWithAutomaticTaxAfterDecline(switchesCardAfterDecline: Bool) async throws {
        // Given a native Link wallet opened by Checkout confirmation for a session that calculates tax from the billing address
        let previousOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride
        let previousAccount = LinkAccountContext.shared.account
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        LinkAccountContext.shared.account = nil
        defer {
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = previousOverride
            LinkAccountContext.shared.account = previousAccount
        }
        let automaticTax: [String: Any] = ["enabled": true, "status": "ready", "address_source": "billing"]
        let sessionJSON = { (taxExclusive: Int) -> [AnyHashable: Any] in
            var json = CheckoutTestHelpers.openSessionJSON
            json["automatic_tax"] = automaticTax
            json["customer"] = ["id": "cus_123"]
            json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(taxExclusive: taxExclusive)
            return json
        }
        let initialSession = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON(0))
        let checkout = try await makeCheckout(apiResponse: initialSession)
        let initialAmount = checkout.session.amount
        // ...and the server calculates tax from the tax region sent with each update
        stub { request in
            request.url?.path == "/v1/checkout_client/\(checkout.session.id)/update"
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(from: request)
            let taxExclusive = switch params["tax_region[country]"] {
            case "US": 100
            case "CA": 50
            default: 0
            }
            return HTTPStubsResponse(jsonObject: sessionJSON(taxExclusive), statusCode: 200, headers: nil)
        }
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)
        var finalCheckoutResult: CheckoutElementsController.ConfirmResult?
        let confirmation = Task {
            finalCheckoutResult = await checkout.confirm(flow)
        }
        try await waitUntil { presenter.presentedViewController != nil }
        try await waitUntil { presenter.presentedViewController?.isBeingPresented == false }
        let sheet = try XCTUnwrap(presenter.presentedViewController as? any PaymentSheetContainer)
        let content = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
        let wallet = try XCTUnwrap(content.coordinator as? PayWithLinkViewController)
        let totalUpdater = try XCTUnwrap(content.context.totalUpdater)

        // When the customer selects a card with a US billing address, the total includes US tax
        let usBillingAddress = BillingAddress(line1: "1 Main St", city: "South San Francisco", state: "CA", postalCode: "94080", countryCode: "US")
        try await totalUpdater.sync(billingAddress: STPPaymentMethodBillingDetails(billingAddress: usBillingAddress, email: nil)?.address)
        XCTAssertEqual(checkout.session.amount, initialAmount + 100)

        // ...and paying with it is declined, so the wallet stays open
        var declinedResponse = makeConfirmedSessionJSON(paymentResponseStatus: "requires_payment_method", status: "open", paymentStatus: "unpaid")
        declinedResponse["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(taxExclusive: 100)
        var paymentResponse = declinedResponse["payment_response"] as! [String: Any]
        paymentResponse["last_payment_error"] = [
            "type": "card_error",
            "code": "card_declined",
            "message": "Your card was declined.",
        ]
        declinedResponse["payment_response"] = paymentResponse
        stubConfirmation(responseJSON: declinedResponse)
        let poll = stubPollCheckoutSession(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            confirmationStatus: "failed",
            status: "open",
            paymentStatus: "unpaid"
        )
        let retrieve = stubRetrieveCheckoutSession(responseJSON: declinedResponse, clientSecret: checkout.clientSecret)
        let attemptResult = await confirmLinkWalletAttempt(wallet, billingAddress: usBillingAddress)
        guard case .failed = attemptResult else { return XCTFail("Expected the attempt to fail") }
        await fulfillment(of: [poll, retrieve], timeout: 5)

        if switchesCardAfterDecline {
            // ...and the customer then selects a card with a Canadian billing address
            let caBillingAddress = BillingAddress(postalCode: "M5A 0R8", countryCode: "CA")
            try await totalUpdater.sync(billingAddress: STPPaymentMethodBillingDetails(billingAddress: caBillingAddress, email: nil)?.address)
            XCTAssertEqual(checkout.session.amount, initialAmount + 50)
        }

        // ...and closes the wallet without paying
        content.navigationBar.closeButtonRight.sendActions(for: .touchUpInside)
        try await waitUntil { finalCheckoutResult != nil }
        await confirmation.value

        // Then Checkout reports cancellation and keeps the restored session instead of the declined attempt's
        let result = try XCTUnwrap(finalCheckoutResult)
        guard case .canceled = result else { return XCTFail("Expected cancellation, got \(result)") }
        XCTAssertNil(checkout.currentTaxRegion)
        XCTAssertEqual(checkout.session.amount, initialAmount)
    }

    func testLinkWalletSelectingPaymentDetailsWithoutBillingAddressClearsPreviousTax() async throws {
        // Given a native Link wallet opened by Checkout confirmation for a session that calculates tax from the billing address
        let previousOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride
        let previousAccount = LinkAccountContext.shared.account
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        LinkAccountContext.shared.account = nil
        defer {
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = previousOverride
            LinkAccountContext.shared.account = previousAccount
        }
        let sessionJSON = { (taxExclusive: Int) -> [AnyHashable: Any] in
            var json = CheckoutTestHelpers.openSessionJSON
            json["automatic_tax"] = ["enabled": true, "status": "ready", "address_source": "billing"]
            json["customer"] = ["id": "cus_123"]
            json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(taxExclusive: taxExclusive)
            return json
        }
        let initialSession = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON(0))
        let checkout = try await makeCheckout(apiResponse: initialSession)
        let initialAmount = checkout.session.amount
        // ...and the server calculates tax from the tax region sent with each update
        stub { request in
            request.url?.path == "/v1/checkout_client/\(checkout.session.id)/update"
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(from: request)
            let taxExclusive = params["tax_region[country]"] == "US" ? 100 : 0
            return HTTPStubsResponse(jsonObject: sessionJSON(taxExclusive), statusCode: 200, headers: nil)
        }
        let presenter = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
        }
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.link, presentationWindow: window)
        var finalCheckoutResult: CheckoutElementsController.ConfirmResult?
        let confirmation = Task {
            finalCheckoutResult = await checkout.confirm(flow)
        }
        try await waitUntil { presenter.presentedViewController != nil }
        try await waitUntil { presenter.presentedViewController?.isBeingPresented == false }
        let sheet = try XCTUnwrap(presenter.presentedViewController as? any PaymentSheetContainer)
        let content = try XCTUnwrap(sheet.contentStack.first as? PayWithLinkViewController.BaseViewController)
        let totalUpdater = try XCTUnwrap(content.context.totalUpdater)
        // ...and the customer selected a card with a US billing address, so the total includes US tax
        let usBillingAddress = BillingAddress(line1: "1 Main St", city: "South San Francisco", state: "CA", postalCode: "94080", countryCode: "US")
        try await totalUpdater.sync(billingAddress: STPPaymentMethodBillingDetails(billingAddress: usBillingAddress, email: nil)?.address)
        XCTAssertEqual(checkout.session.amount, initialAmount + 100)

        // When the customer selects payment details without a billing address, like a bank account
        let totalChanged = try await totalUpdater.sync(billingAddress: nil)

        // Then the tax region is cleared and the total no longer includes US tax
        XCTAssertTrue(totalChanged)
        XCTAssertNil(checkout.currentTaxRegion)
        XCTAssertEqual(checkout.session.amount, initialAmount)
        XCTAssertEqual(totalUpdater.amount, initialAmount)

        content.navigationBar.closeButtonRight.sendActions(for: .touchUpInside)
        try await waitUntil { finalCheckoutResult != nil }
        await confirmation.value
    }

    private func confirmLinkWalletAttempt(
        _ wallet: PayWithLinkViewController,
        billingAddress: BillingAddress? = nil
    ) async -> PaymentSheetResult {
        guard case let .withPaymentDetails(_, account, fixturePaymentDetails, confirmationExtras, _) = CheckoutTestHelpers.makeLinkConfirmOption() else {
            preconditionFailure("Expected Link payment details fixture")
        }
        let paymentDetails = ConsumerPaymentDetails(
            stripeID: fixturePaymentDetails.stripeID,
            details: fixturePaymentDetails.details,
            billingAddress: billingAddress ?? fixturePaymentDetails.billingAddress,
            billingEmailAddress: fixturePaymentDetails.billingEmailAddress,
            nickname: fixturePaymentDetails.nickname,
            isDefault: fixturePaymentDetails.isDefault
        )
        return await withCheckedContinuation { continuation in
            wallet.confirm(with: account, paymentDetails: paymentDetails, confirmationExtras: confirmationExtras) { result, _ in
                continuation.resume(returning: result)
            }
        }
    }

    func testLinkPaymentDetailsConfirmsCheckoutSessionWithPaymentMethodData() async throws {
        // Given Link payment details in non-passthrough mode
        // When Checkout confirms with Link
        // Then Link sends payment method data to Checkout confirmation and logs out
        try await assertLinkPaymentDetailsConfirmsCheckoutSession()
    }

    func testLinkConfirmationSendsPaymentElementPaymentUserAgent() async throws {
        try await assertLinkPaymentDetailsConfirmsCheckoutSession(confirmationSource: .paymentElement, checksPaymentUserAgent: true)
    }

    func testLinkConfirmationSendsExpressCheckoutElementPaymentUserAgent() async throws {
        try await assertLinkPaymentDetailsConfirmsCheckoutSession(confirmationSource: .expressCheckoutElement, checksPaymentUserAgent: true)
    }

    private func assertLinkPaymentDetailsConfirmsCheckoutSession(
        confirmationSource: CheckoutElementsController.ConfirmingElement = .paymentElement,
        checksPaymentUserAgent: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        if checksPaymentUserAgent {
            // Given a global product usage set already polluted with the labels PaymentElement
            // wraps internally (simulating FlowController/EmbeddedPaymentElement self-registration)
            STPAnalyticsClient.sharedClient.productUsage.formUnion([
                "PaymentSheet.FlowController",
                "EmbeddedPaymentElement",
            ])
        }
        let checkout = try await makeCheckout(apiResponse: CheckoutTestHelpers.makeSession().withCustomer())
        let confirm = stubConfirmationExpecting(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            savePaymentMethod: nil,
            expectedPaymentMethodType: "link",
            expectedBillingEmail: .value("test@example.com"),
            expectedPaymentUserAgent: checksPaymentUserAgent ? confirmationSource.paymentUserAgent : nil,
            expectedIntegrationSubtype: confirmationSource.rawValue,
            file: file,
            line: line
        )
        let logout = stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let configuration = checkout.getPaymentElement().embeddedPaymentElement.configuration
        let flow = CheckoutElementsController.CheckoutConfirmationFlow.link(.init(
            confirmOption: CheckoutTestHelpers.makeLinkConfirmOption(),
            canContinueWithoutLink: true,
            configuration: configuration,
            returnURL: checkout.configuration.returnURL,
            nativeSheetPresentation: checkout.getPaymentElement().embeddedPaymentElement.nativeSheetPresentation,
            confirmationChallenge: nil,
            analyticsHelper: ._testValue(),
            authenticationContext: self,
            paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
            attribution: .init(confirmingElement: confirmationSource, configuredElements: checkout.configuration.configuredElements)
        ))

        let result = await checkout.confirm(flow)

        assertSucceeded(result, file: file, line: line)
        await fulfillment(of: [confirm, logout], timeout: 10)
    }

    func testLinkConfirmationPollsOpenCheckoutSession() async throws {
        // Given Link confirmation returns an open Checkout Session
        let checkout = try await makeCheckout(apiResponse: CheckoutTestHelpers.makeSession().withCustomer())
        var confirmResponseJSON = makeConfirmedSessionJSON(status: "open")
        confirmResponseJSON["id"] = checkout.session.id
        let confirm = stubConfirmationExpecting(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            savePaymentMethod: nil,
            responseJSON: confirmResponseJSON,
            expectedPaymentMethodType: "link"
        )
        let poll = stubPollCheckoutSession(sessionId: checkout.session.id, clientSecret: checkout.clientSecret)
        let logout = stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let configuration = checkout.getPaymentElement().embeddedPaymentElement.configuration
        let flow = CheckoutElementsController.CheckoutConfirmationFlow.link(.init(
            confirmOption: CheckoutTestHelpers.makeLinkConfirmOption(),
            canContinueWithoutLink: true,
            configuration: configuration,
            returnURL: checkout.configuration.returnURL,
            nativeSheetPresentation: checkout.getPaymentElement().embeddedPaymentElement.nativeSheetPresentation,
            confirmationChallenge: nil,
            analyticsHelper: ._testValue(),
            authenticationContext: self,
            paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
            attribution: .init(confirmingElement: .paymentElement, configuredElements: checkout.configuration.configuredElements)
        ))

        // When Checkout confirms with Link
        let result = await checkout.confirm(flow)

        // Then Link polls until the Checkout Session confirmation is complete
        assertSucceeded(result)
        await fulfillment(of: [confirm, poll, logout], timeout: 10)
    }

    // MARK: - Inline payment method request and challenge lifecycle

    func testNewPaymentMethodSendsInlineDataAndCompletesChallengeAfterResponse() async throws {
        let fraudData = FraudDetectionData.shared
        let originalFraudData = (fraudData.guid, fraudData.muid, fraudData.sid, fraudData.sidCreationDate)
        fraudData.guid = "test_guid"
        fraudData.muid = "test_muid"
        fraudData.sid = "test_sid"
        fraudData.sidCreationDate = Date()
        defer {
            (fraudData.guid, fraudData.muid, fraudData.sid, fraudData.sidCreationDate) = originalFraudData
        }

        try await assertChallengeCompletesAfterConfirm(statusCode: 200) { params in
            XCTAssertNil(params["payment_method"])
            XCTAssertEqual(params["payment_method_data[type]"], "card")
            XCTAssertEqual(params["payment_method_data[card][number]"], "4242424242424242")
            XCTAssertNotNil(params["payment_method_data[payment_user_agent]"])
            XCTAssertEqual(params["payment_method_data[guid]"], "test_guid")
            XCTAssertEqual(params["payment_method_data[muid]"], "test_muid")
            XCTAssertEqual(params["payment_method_data[sid]"], "test_sid")
            XCTAssertEqual(params["payment_method_data[client_attribution_metadata][checkout_session_id]"], "cs_test_123")
            XCTAssertEqual(params["client_attribution_metadata[checkout_session_id]"], "cs_test_123")
        }
    }

    func testNewPaymentMethodCompletesChallengeAfterConfirmFailure() async throws {
        let previousHistory = STPAnalyticsClient.sharedClient._testLogHistory
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = previousHistory }

        try await assertChallengeCompletesAfterConfirm(statusCode: 400)

        // Confirmation analytics retains the API error fields and failing request ID.
        let events = confirmationEvents
        XCTAssertEqual(events.compactMap { $0["event"] as? String }, [
            "checkout_elements.confirm.started",
            "checkout_elements.confirm.failed",
        ])
        let failed = try XCTUnwrap(events.last)
        XCTAssertEqual(failed["error_type"] as? String, "card_error")
        XCTAssertEqual(failed["error_code"] as? String, "card_declined")
        XCTAssertEqual(failed["request_id"] as? String, "req_confirm_challenge")
    }

    private func assertChallengeCompletesAfterConfirm(
        statusCode: Int,
        inspectRequest: @escaping ([String: String]) -> Void = { _ in }
    ) async throws {
        // Given a new card whose confirmation has a Radar challenge
        let checkout = try await makeCheckout()
        let challenge = TestConfirmationChallenge()
        stub { request in
            request.url?.path.hasSuffix("/confirm") == true
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(from: request, omittingEmptyValues: true)
            XCTAssertEqual(params["passive_captcha_token"], "captcha_token")
            XCTAssertNil(params["payment_method_data[radar_options][hcaptcha_token]"])
            XCTAssertEqual(
                params["payment_method_data[radar_options][ios_verification_object][test_assertion]"],
                "assertion"
            )
            inspectRequest(params)
            // Check before supplying the response, without relying on a response delay.
            XCTAssertEqual(challenge.completions, 0)
            return HTTPStubsResponse(
                jsonObject: statusCode == 200 ? Self.confirmedSessionJSON : ["error": ["type": "card_error", "code": "card_declined", "message": "Declined"]],
                statusCode: Int32(statusCode),
                headers: ["Request-Id": "req_confirm_challenge"]
            )
        }

        // When confirming the new payment method
        let flow = makePaymentMethodFlow(
            for: checkout,
            option: .new(makeConfirmParams(type: .stripe(.card))),
            confirmationChallenge: challenge
        )
        let result = await checkout.confirm(flow)

        // Then cleanup runs once after success or failure, before confirm returns
        if statusCode == 200 {
            assertSucceeded(result)
        } else {
            guard case .failed = result else { return XCTFail("Expected failed confirmation") }
        }
        XCTAssertEqual(challenge.completions, 1)
    }

    private final class TestConfirmationChallenge: CheckoutConfirmationChallenge {
        private let lock = NSLock()
        private var completionCount = 0

        var completions: Int {
            lock.lock()
            defer { lock.unlock() }
            return completionCount
        }

        func makeRadarOptions(for paymentMethodType: STPPaymentMethodType) async -> STPRadarOptions? {
            XCTAssertEqual(paymentMethodType, .card)
            let options = STPRadarOptions(hcaptchaToken: "captcha_token")
            options.iosVerificationObject = ["test_assertion": "assertion"]
            return options
        }

        func complete() async {
            recordCompletion()
        }

        private func recordCompletion() {
            lock.lock()
            defer { lock.unlock() }
            completionCount += 1
        }
    }

    // MARK: - Passive captcha

    // These confirm through `confirm(from:)` with the `ConfirmationChallenge` Checkout builds from the session and a
    // real passive hCaptcha, so only Stripe API requests are stubbed.

    func testNewCardWithoutPassiveCaptchaSendsNoToken() async throws {
        let window = makeKeyWindow()
        defer { window.isHidden = true }
        // Given passive captcha is off and the customer entered a new card
        let checkout = try await makePassiveCaptchaCheckout(passiveCaptcha: false)
        select(.new(confirmParams: makeConfirmParams(type: .stripe(.card))), in: checkout)
        let confirm = stubConfirm { params in
            // Then /confirm sends no token
            XCTAssertNil(params["passive_captcha_token"])
            XCTAssertNil(params["payment_method_data[radar_options][hcaptcha_token]"])
        }

        // When the merchant confirms
        let result = await checkout.confirm(from: window.rootViewController)

        assertSucceeded(result)
        await fulfillment(of: [confirm], timeout: 10)
    }

    func testSavedCardSendsNoPassiveCaptchaToken() async throws {
        let window = makeKeyWindow()
        defer { window.isHidden = true }
        // Given passive captcha is on and the customer selected a previously saved card
        let checkout = try await makePassiveCaptchaCheckout()
        let paymentMethod = STPPaymentMethod._testCard()
        select(.saved(paymentMethod: paymentMethod, confirmParams: nil), in: checkout)
        let confirm = stubConfirm { params in
            // Then /confirm sends the saved card without a token
            XCTAssertEqual(params["payment_method"], paymentMethod.stripeId)
            XCTAssertNil(params["passive_captcha_token"])
        }

        // When the merchant confirms
        let result = await checkout.confirm(from: window.rootViewController)

        assertSucceeded(result)
        await fulfillment(of: [confirm], timeout: 10)
    }

    func testNewLinkPaymentMethodSendsTopLevelPassiveCaptchaToken() async throws {
        let window = makeKeyWindow()
        defer { window.isHidden = true }
        // Given passive captcha is on and the customer pays with a Link card outside passthrough mode
        let checkout = try await makePassiveCaptchaCheckout()
        select(.link(option: CheckoutTestHelpers.makeLinkConfirmOption()), in: checkout)
        let logout = stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let confirm = stubConfirm { params in
            // Then /confirm creates a Link payment method and sends the token at the top level only
            XCTAssertEqual(params["payment_method_data[type]"], "link")
            XCTAssertFalse((params["passive_captcha_token"] ?? "").isEmpty)
            XCTAssertNil(params["payment_method_data[radar_options][hcaptcha_token]"])
        }

        // When the merchant confirms
        let result = await checkout.confirm(from: window.rootViewController)

        assertSucceeded(result)
        await fulfillment(of: [confirm, logout], timeout: 10)
    }

    func testLinkSharedPaymentMethodSendsTopLevelPassiveCaptchaToken() async throws {
        let window = makeKeyWindow()
        defer { window.isHidden = true }
        // Given passive captcha and Link passthrough mode are on, and the customer pays with a Link card
        let checkout = try await makePassiveCaptchaCheckout(linkPassthrough: true)
        select(.link(option: CheckoutTestHelpers.makeLinkConfirmOption()), in: checkout)
        let logout = stubLinkLogout(consumerSessionClientSecret: "cs_xxx")
        let share = expectation(description: "Link payment details shared")
        stub { request in
            request.url?.path.hasSuffix("/consumers/payment_details/share") == true
        } response: { _ in
            share.fulfill()
            return HTTPStubsResponse(jsonObject: ["payment_method": STPPaymentMethod._testCardJSON], statusCode: 200, headers: nil)
        }
        let confirm = stubConfirm { params in
            // Then /confirm sends the payment method Link shared, by ID, with a top-level token
            XCTAssertEqual(params["payment_method"], "pm_123card")
            XCTAssertFalse((params["passive_captcha_token"] ?? "").isEmpty)
        }

        // When the merchant confirms
        let result = await checkout.confirm(from: window.rootViewController)

        assertSucceeded(result)
        await fulfillment(of: [share, confirm, logout], timeout: 10, enforceOrder: true)
    }

    /// HCaptcha's web view needs a key window in the app's scene.
    private func makeKeyWindow() -> UIWindow {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        return window
    }

    private func makePassiveCaptchaCheckout(
        passiveCaptcha: Bool = true,
        linkPassthrough: Bool = false
    ) async throws -> CheckoutElementsController {
        var json = CheckoutTestHelpers.openSessionJSON
        json["customer"] = ["id": "cus_123"]
        if passiveCaptcha {
            // OCS mobile test key from https://dashboard.hcaptcha.com/sites/edit/143aadb6-fb60-4ab6-b128-f7fe53426d4a
            json["flags"] = ["elements_enable_passive_captcha": true]
            json["passive_captcha"] = ["site_key": "143aadb6-fb60-4ab6-b128-f7fe53426d4a"]
        }
        if linkPassthrough {
            json["link_settings"] = [
                "link_funding_sources": ["CARD"],
                "link_passthrough_mode_enabled": true,
            ]
        }
        let checkout = try await makeCheckout(apiResponse: CheckoutClientAPIResponse.decode(fromAPIResponse: json))
        XCTAssertEqual(checkout.session.elementsSession.passiveCaptchaData != nil, passiveCaptcha)
        XCTAssertEqual(checkout.session.elementsSession.linkPassthroughModeEnabled, linkPassthrough)
        return checkout
    }

    private func select(_ paymentOption: PaymentOption, in checkout: CheckoutElementsController) {
        let element = checkout.getPaymentElement()
        element.embeddedPaymentElement._test_paymentOption = paymentOption
        element.embeddedPaymentElementDidUpdatePaymentOption(embeddedPaymentElement: element.embeddedPaymentElement)
        element.paymentOptionSourceOfTruthIsFlowController = false
    }

    private func stubConfirm(inspect: @escaping ([String: String]) -> Void) -> XCTestExpectation {
        let confirm = expectation(description: "Checkout Session confirmed")
        stub { request in
            request.url?.path.hasSuffix("/confirm") == true
        } response: { request in
            inspect(RequestBodyTestHelpers.formEncodedBodyParams(from: request, omittingEmptyValues: true))
            confirm.fulfill()
            return HTTPStubsResponse(jsonObject: Self.confirmedSessionJSON, statusCode: 200, headers: nil)
        }
        return confirm
    }

    // MARK: - Helpers

    private static var confirmedSessionJSON: [AnyHashable: Any] {
        var json = STPTestUtils.jsonNamed("CheckoutSessionConfirmed")!
        json["id"] = "cs_test_123"
        json["client_secret"] = "cs_test_123_secret_abc"
        return json
    }

    private func makeCheckout(
        apiResponse: CheckoutClientAPIResponse = CheckoutTestHelpers.makeOpenSession()
    ) async throws -> CheckoutElementsController {
        try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: apiResponse))
    }

    private func makePaymentMethodFlow(
        for checkout: CheckoutElementsController
    ) -> CheckoutElementsController.CheckoutConfirmationFlow {
        makePaymentMethodFlow(
            for: checkout,
            option: .saved(STPPaymentMethod._testCard(), nil)
        )
    }

    private func makePaymentMethodFlow(
        for checkout: CheckoutElementsController,
        option: CheckoutElementsController.PaymentMethodConfirmationParameters.Option,
        confirmationChallenge: (any CheckoutConfirmationChallenge)? = nil
    ) -> CheckoutElementsController.CheckoutConfirmationFlow {
        let configuration = checkout.getPaymentElement().embeddedPaymentElement.configuration
        let parameters = CheckoutElementsController.PaymentMethodConfirmationParameters(
            option: option,
            configuration: configuration,
            returnURL: checkout.configuration.returnURL,
            nativeSheetPresentation: checkout.getPaymentElement().embeddedPaymentElement.nativeSheetPresentation,
            confirmationChallenge: confirmationChallenge,
            authenticationContext: self,
            paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
            attribution: .init(confirmingElement: .paymentElement, configuredElements: checkout.configuration.configuredElements)
        )
        return .paymentMethod(parameters, preconfirmIntegrationShape: .embedded)
    }

    private func assertNewPaymentMethodConfirmation(
        session: CheckoutClientAPIResponse,
        paymentMethodType: PaymentSheet.PaymentMethodType,
        checkboxState: IntentConfirmParams.CheckboxState,
        expectedAllowRedisplay: String,
        expectedSavePaymentMethod: Bool?,
        checkoutEmail: String? = nil,
        paymentMethodEmail: String? = nil,
        expectedBillingEmail: BillingEmailExpectation? = nil,
        expectedPaymentUserAgent: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let checkout = try await makeCheckout(apiResponse: session)
        if let checkoutEmail {
            try await checkout.updateEmail(checkoutEmail)
        }
        let confirmParams = makeConfirmParams(type: paymentMethodType)
        confirmParams.paymentMethodParams.nonnil_billingDetails.email = paymentMethodEmail
        confirmParams.saveForFutureUseCheckboxState = checkboxState
        let confirm = stubConfirmationExpecting(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            savePaymentMethod: expectedSavePaymentMethod,
            expectedCollectedInformationEmail: checkoutEmail,
            expectedPaymentMethodType: try XCTUnwrap(confirmParams.paymentMethodParams.rawTypeString),
            expectedAllowRedisplay: expectedAllowRedisplay,
            expectedBillingEmail: expectedBillingEmail,
            expectedPaymentUserAgent: expectedPaymentUserAgent,
            file: file,
            line: line
        )

        let result = await checkout.confirm(
            makePaymentMethodFlow(for: checkout, option: .new(confirmParams))
        )

        assertSucceeded(result, file: file, line: line)
        await fulfillment(of: [confirm], timeout: 10)
    }

    private func makeConfirmParams(type: PaymentSheet.PaymentMethodType) -> IntentConfirmParams {
        let confirmParams = IntentConfirmParams(type: type)
        if type == .stripe(.card) {
            let card = STPPaymentMethodCardParams()
            card.number = "4242424242424242"
            card.cvc = "123"
            card.expMonth = 12
            card.expYear = 32
            confirmParams.paymentMethodParams.card = card
        }
        return confirmParams
    }

    nonisolated private static func pollResponse(
        confirmationStatus: String = "succeeded",
        status: String = "complete",
        paymentStatus: String = "paid"
    ) -> CheckoutClientPollResponse {
        let data = try! JSONSerialization.data(withJSONObject: [
            "id": "cs_test_123",
            "confirmation_status": confirmationStatus,
            "status": status,
            "payment_status": paymentStatus,
        ])
        return try! StripeJSONDecoder().decode(CheckoutClientPollResponse.self, from: data)
    }

    private func makeConfirmedSessionJSON(
        paymentResponseStatus: String? = nil,
        status: String? = nil,
        paymentStatus: String? = nil
    ) -> [AnyHashable: Any] {
        var responseJSON = Self.confirmedSessionJSON
        if let paymentResponseStatus {
            var paymentResponse = responseJSON["payment_response"] as! [String: Any]
            paymentResponse["status"] = paymentResponseStatus
            responseJSON["payment_response"] = paymentResponse
        }
        if let status {
            responseJSON["status"] = status
        }
        if let paymentStatus {
            responseJSON["payment_status"] = paymentStatus
        }
        return responseJSON
    }

    private func confirmCheckoutSession(
        _ checkout: CheckoutElementsController,
        responseJSON: [AnyHashable: Any],
        intentJSON: [AnyHashable: Any]? = nil,
        poller: any CheckoutSessionPolling = TestCheckoutSessionPoller(outcome: .succeeded(CheckoutConfirmationStubbedTests.pollResponse()))
    ) async -> CheckoutElementsController.InternalConfirmResult {
        stubConfirmation(responseJSON: responseJSON, intentJSON: intentJSON)
        let configuration = checkout.getPaymentElement().embeddedPaymentElement.configuration
        let requestParameters = CheckoutSessionConfirmationRequestParameters.createWithPaymentMethodID(
            sessionId: checkout.session.id,
            clientSecret: checkout.clientSecret,
            paymentMethodId: STPPaymentMethod._testCard().stripeId,
            confirmationSource: .paymentElement,
            expectedAmount: checkout.session.amount,
            expectedPaymentMethodType: "card",
            savePaymentMethod: nil,
            returnURL: checkout.configuration.returnURL,
            shipping: STPPaymentIntentShippingDetailsParams(paymentSheetConfiguration: configuration),
            paymentMethodOptions: nil,
            clientAttributionMetadata: .makeClientAttributionMetadata(
                checkoutSession: checkout.session,
                attribution: .init(confirmingElement: .paymentElement, configuredElements: checkout.configuration.configuredElements)
            ),
            collectedInformation: .init(email: checkout.session.localState.email),
            passiveCaptchaToken: nil
        )
        return await CheckoutElementsController.confirmCheckoutSession(
            with: requestParameters,
            apiClient: configuration.apiClient,
            authenticationContext: self,
            paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
            poller: poller
        )
    }

    private func stubConfirmation(
        responseJSON: [AnyHashable: Any]? = nil,
        responseTime: TimeInterval = 0,
        intentJSON: [AnyHashable: Any]? = nil
    ) {
        var responseJSON = responseJSON ?? Self.confirmedSessionJSON
        if let intentJSON {
            var paymentResponse = responseJSON["payment_response"] as! [String: Any]
            paymentResponse[paymentResponse["setup_intent"] != nil ? "setup_intent" : "payment_intent"] = intentJSON
            responseJSON["payment_response"] = paymentResponse
        }
        stub { request in
            request.url?.path.hasSuffix("/confirm") == true
        } response: { _ in
            HTTPStubsResponse(
                jsonObject: responseJSON,
                statusCode: 200,
                headers: nil
            ).responseTime(responseTime)
        }
    }

    private func stubRetrieveCheckoutSession(
        responseJSON: [AnyHashable: Any],
        clientSecret: String,
        statusCode: Int32 = 200,
        headers: [String: String]? = nil
    ) -> XCTestExpectation {
        let expectation = expectation(description: "Checkout Session retrieved")
        expectation.assertForOverFulfill = true
        stub { request in
            request.httpMethod == "GET"
                && request.url?.path.hasSuffix("/checkout_client/cs_test_123/retrieve") == true
        } response: { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            XCTAssertEqual(query?.first(where: { $0.name == "client_secret" })?.value, clientSecret)
            XCTAssertEqual(request.timeoutInterval, 5)
            expectation.fulfill()
            return HTTPStubsResponse(
                jsonObject: (responseJSON as? [String: Any] ?? [:]),
                statusCode: statusCode,
                headers: headers
            )
        }
        return expectation
    }

    private func stubConfirmationExpecting(
        sessionId: String,
        clientSecret: String,
        savePaymentMethod: Bool?,
        expectedCollectedInformationEmail: String? = nil,
        responseJSON: [AnyHashable: Any]? = nil,
        expectedPaymentMethodType: String,
        expectedPaymentMethodID: String? = nil,
        expectedAllowRedisplay: String? = nil,
        expectedBillingEmail: BillingEmailExpectation? = nil,
        expectedPaymentUserAgent: String? = nil,
        expectedIntegrationSubtype: String = "mobile-payment-element",
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCTestExpectation {
        let expectation = expectation(description: "Checkout Session confirm requested")
        stub { request in
            guard let pathComponents = request.url?.pathComponents else { return false }
            return pathComponents.contains("checkout_client")
                && pathComponents.contains(sessionId)
                && pathComponents.last == "confirm"
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(
                from: request,
                omittingEmptyValues: true,
                line: line
            )
            XCTAssertEqual(params["client_secret"], clientSecret, file: file, line: line)
            XCTAssertEqual(params["payment_method"], expectedPaymentMethodID, file: file, line: line)
            if expectedPaymentMethodID != nil {
                XCTAssertFalse(params.keys.contains { $0.hasPrefix("payment_method_data[") }, file: file, line: line)
            } else {
                XCTAssertEqual(params["payment_method_data[type]"], expectedPaymentMethodType, file: file, line: line)
                XCTAssertNotNil(params["payment_method_data[payment_user_agent]"], file: file, line: line)
                if let expectedPaymentUserAgent {
                    XCTAssertEqual(params["payment_method_data[payment_user_agent]"], expectedPaymentUserAgent, file: file, line: line)
                }
                XCTAssertEqual(params["payment_method_data[guid]"], FraudDetectionData.shared.guid, file: file, line: line)
                XCTAssertEqual(params["payment_method_data[muid]"], FraudDetectionData.shared.muid, file: file, line: line)
                XCTAssertEqual(params["payment_method_data[sid]"], FraudDetectionData.shared.sid, file: file, line: line)
                XCTAssertEqual(params["payment_method_data[client_attribution_metadata][checkout_session_id]"], sessionId, file: file, line: line)
                if expectedPaymentMethodType == "card" {
                    XCTAssertEqual(params["payment_method_data[card][number]"], "4242424242424242", file: file, line: line)
                }
            }
            XCTAssertEqual(params["expected_payment_method_type"], expectedPaymentMethodType, file: file, line: line)
            XCTAssertEqual(params["expand[0]"], "payment_response.payment_intent.payment_method", file: file, line: line)
            XCTAssertEqual(params["expand[1]"], "payment_response.setup_intent.payment_method", file: file, line: line)
            XCTAssertEqual(params["client_attribution_metadata[checkout_session_id]"], sessionId, file: file, line: line)
            let metadataPrefixes = expectedPaymentMethodID == nil
                ? ["client_attribution_metadata", "payment_method_data[client_attribution_metadata]"]
                : ["client_attribution_metadata"]
            for prefix in metadataPrefixes {
                XCTAssertEqual(params["\(prefix)[merchant_integration_source]"], "mobile-checkout", file: file, line: line)
                XCTAssertEqual(params["\(prefix)[merchant_integration_subtype]"], expectedIntegrationSubtype, file: file, line: line)
            }
            if let expectedAllowRedisplay {
                XCTAssertEqual(
                    params["payment_method_data[allow_redisplay]"],
                    expectedAllowRedisplay,
                    file: file,
                    line: line
                )
            }
            switch expectedBillingEmail {
            case .omitted:
                XCTAssertNil(params["payment_method_data[billing_details][email]"], file: file, line: line)
            case .value(let email):
                XCTAssertEqual(params["payment_method_data[billing_details][email]"], email, file: file, line: line)
            case nil:
                break
            }
            XCTAssertEqual(
                params["collected_information[save_payment_method]"],
                savePaymentMethod.map(String.init),
                file: file,
                line: line
            )
            if let expectedCollectedInformationEmail {
                XCTAssertEqual(
                    params["collected_information[email]"],
                    expectedCollectedInformationEmail,
                    file: file,
                    line: line
                )
                XCTAssertNil(params["customer_data[email]"], file: file, line: line)
            }
            expectation.fulfill()
            return HTTPStubsResponse(
                jsonObject: responseJSON ?? Self.confirmedSessionJSON,
                statusCode: 200,
                headers: nil
            )
        }
        return expectation
    }

    private func stubPollCheckoutSession(
        sessionId: String,
        clientSecret: String,
        confirmationStatus: String = "succeeded",
        status: String = "complete",
        paymentStatus: String = "paid"
    ) -> XCTestExpectation {
        let expectation = expectation(description: "Checkout Session polled")
        stub { request in
            request.httpMethod == "GET"
                && request.url?.path.hasSuffix("/checkout_client/\(sessionId)/poll") == true
        } response: { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            XCTAssertEqual(query?.first(where: { $0.name == "client_secret" })?.value, clientSecret)
            expectation.fulfill()
            return HTTPStubsResponse(
                jsonObject: [
                    "id": sessionId,
                    "confirmation_status": confirmationStatus,
                    "status": status,
                    "payment_status": paymentStatus,
                ],
                statusCode: 200,
                headers: nil
            )
        }
        return expectation
    }

    private enum BillingEmailExpectation {
        case omitted
        case value(String)
    }

    private func stubLinkLogout(
        consumerSessionClientSecret: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCTestExpectation {
        let expectation = expectation(description: "Link logout requested")
        stub { request in
            request.url?.path.hasSuffix("/log_out") == true
        } response: { request in
            let params = RequestBodyTestHelpers.formEncodedBodyParams(
                from: request,
                omittingEmptyValues: true,
                line: line
            )
            XCTAssertEqual(
                params["credentials[consumer_session_client_secret]"],
                consumerSessionClientSecret,
                file: file,
                line: line
            )
            XCTAssertEqual(params["request_surface"], "ios_payment_element", file: file, line: line)
            expectation.fulfill()
            return HTTPStubsResponse(jsonObject: [], statusCode: 200, headers: nil)
        }
        return expectation
    }

    private func assertSucceeded(
        _ result: CheckoutElementsController.ConfirmResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .completed(let paymentStatus) = result else {
            XCTFail("Expected confirmation to complete, got \(result)", file: file, line: line)
            return
        }
        XCTAssertEqual(paymentStatus, .paid, file: file, line: line)
    }

    private func waitUntil(
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Condition not met within \(timeout) seconds", file: file, line: line)
                throw CheckoutConfirmationTestTimeoutError()
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

extension CheckoutConfirmationStubbedTests: STPAuthenticationContext {
    func authenticationPresentingViewController() -> UIViewController {
        UIViewController()
    }
}

private struct CheckoutConfirmationTestTimeoutError: Error {}

private final class TestCheckoutSessionPoller: CheckoutSessionPolling {
    let outcome: CheckoutSessionPoller.Outcome
    private(set) var checkoutSessionIds: [String] = []
    private(set) var clientSecrets: [String] = []

    init(outcome: CheckoutSessionPoller.Outcome) {
        self.outcome = outcome
    }

    func poll(checkoutSessionId: String, clientSecret: String) async -> CheckoutSessionPoller.Outcome {
        checkoutSessionIds.append(checkoutSessionId)
        clientSecrets.append(clientSecret)
        return outcome
    }
}

private extension CheckoutElementsController {
    func confirm(_ flow: CheckoutConfirmationFlow) async -> ConfirmResult {
        return await confirm(source: .merchant) { flow }
    }
}
