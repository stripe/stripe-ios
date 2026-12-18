//
//  STPPaymentHandlerStubbedMockedFilesTests.swift
//  StripeiOS Tests
//
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//
import OHHTTPStubs
import OHHTTPStubsSwift
import StripeCoreTestUtils
import XCTest

@testable@_spi(InternalOnlyAPI) import Stripe
@testable@_spi(InternalOnlyAPI) import StripeApplePay
@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsUI

class STPPaymentHandlerStubbedMockedFilesTests: APIStubbedTestCase, STPAuthenticationContext {
    func testCallConfirmAlipayRedirectUsesConfirmTimeReturnURL() {
        assertAlipayRedirectReturnURL(
            confirmTimeReturnURL: "payments-example://stripe-redirect",
            expectedReturnURL: "payments-example://stripe-redirect"
        )
    }

    func testCallConfirmAlipayRedirectWithoutConfirmTimeReturnURLUsesNextActionReturnURL() {
        assertAlipayRedirectReturnURL(
            confirmTimeReturnURL: nil,
            expectedReturnURL: "https://pm-redirects.stripe.com/return/acct_123/pa_nonce_456"
        )
    }

    func testCallConfirmAfterpay_Redirect_thenCanceled() {
        let nextActionData = """
              {
                "redirect_to_url": {
                  "return_url": "payments-example://stripe-redirect",
                  "url": "https://hooks.stripe.com/afterpay_clearpay/acct_123/pa_nonce_321/redirect"
                },
                "type": "redirect_to_url"
              }
            """
        let paymentMethod = """
              {
                "id": "pm_123123123123123",
                "object": "payment_method",
                "afterpay_clearpay": {},
                "billing_details": {
                  "address": {
                    "city": "San Francisco",
                    "country": "AT",
                    "line1": "510 Townsend St.",
                    "line2": "",
                    "postal_code": "94102",
                    "state": null
                  },
                  "email": "foo@bar.com",
                  "name": "Jane Doe",
                  "phone": null
                },
                "created": 1658187899,
                "customer": null,
                "livemode": false,
                "type": "afterpay_clearpay"
              }
            """
        let paymentHandler = stubbedPaymentHandler()
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethod,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = "payments-example://stripe-redirect"
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            afterpayClearpay: STPPaymentMethodAfterpayClearpayParams(),
            billingDetails: STPPaymentMethodBillingDetails(),
            metadata: nil
        )
        paymentIntentParams.paymentMethodParams?.afterpayClearpay =
            STPPaymentMethodAfterpayClearpayParams()
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { redirectTo, returnToURL, isStandardRedirect in
            XCTAssertEqual(
                redirectTo.absoluteString,
                "https://hooks.stripe.com/afterpay_clearpay/acct_123/pa_nonce_321/redirect"
            )
            XCTAssertEqual(returnToURL?.absoluteString, "payments-example://stripe-redirect")
            XCTAssert(isStandardRedirect)
            didRedirect.fulfill()
        }
        let expectConfirmWasCanceled = expectation(description: "didCancel")
        paymentHandler.confirmPaymentIntent(params: paymentIntentParams, authenticationContext: self) {
            status,
            _,
            _ in
            if case .canceled = status {
                expectConfirmWasCanceled.fulfill()
            }
        }
        guard XCTWaiter.wait(for: [didRedirect], timeout: 2.0) != .timedOut else {
            XCTFail("Unable to redirect")
            return
        }

        // Test the cancel case
        stubRetrievePaymentIntent(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethod,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )
        paymentHandler._retrieveAndCheckIntentForCurrentAction()
        wait(for: [expectConfirmWasCanceled], timeout: 2.0)
    }

    func testCallConfirmAfterpay_Redirect_thenSucceeded() {
        let nextActionData = """
              {
                "redirect_to_url": {
                  "return_url": "payments-example://stripe-redirect",
                  "url": "https://hooks.stripe.com/afterpay_clearpay/acct_123/pa_nonce_321/redirect"
                },
                "type": "redirect_to_url"
              }
            """
        let paymentMethodData = """
              {
                "id": "pm_123123123123123",
                "object": "payment_method",
                "afterpay_clearpay": {},
                "billing_details": {
                  "address": {
                    "city": "San Francisco",
                    "country": "AT",
                    "line1": "510 Townsend St.",
                    "line2": "",
                    "postal_code": "94102",
                    "state": null
                  },
                  "email": "foo@bar.com",
                  "name": "Jane Doe",
                  "phone": null
                },
                "created": 1658187899,
                "customer": null,
                "livemode": false,
                "type": "afterpay_clearpay"
              }
            """
        let paymentHandler = stubbedPaymentHandler()
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethodData,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = "payments-example://stripe-redirect"
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            afterpayClearpay: STPPaymentMethodAfterpayClearpayParams(),
            billingDetails: STPPaymentMethodBillingDetails(),
            metadata: nil
        )
        paymentIntentParams.paymentMethodParams?.afterpayClearpay =
            STPPaymentMethodAfterpayClearpayParams()
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { redirectTo, returnToURL, isStandardRedirect in
            XCTAssertEqual(
                redirectTo.absoluteString,
                "https://hooks.stripe.com/afterpay_clearpay/acct_123/pa_nonce_321/redirect"
            )
            XCTAssertEqual(returnToURL?.absoluteString, "payments-example://stripe-redirect")
            XCTAssert(isStandardRedirect)
            didRedirect.fulfill()
        }
        confirmPaymentWithSucceed(nextActionData: nextActionData,
                                  paymentMethodData: paymentMethodData,
                                  didRedirect: didRedirect,
                                  paymentHandler: paymentHandler,
                                  paymentIntentParams: paymentIntentParams)
    }

    func testCallConfirmAfterpay_Redirect() {
        let paymentHandler = stubbedPaymentHandler()

        let nextActionData = """
              {
                "redirect_to_url": {
                  "return_url": "payments-example://stripe-redirect",
                  "url": "https://hooks.stripe.com/affirm/acct_123/pa_nonce_321/redirect"
                },
                "type": "redirect_to_url"
              }
            """
        let paymentMethodData = """
              {
                "id": "pm_123123123123123",
                "object": "payment_method",
                "afterpay_clearpay": {},
                "billing_details": {
                  "address": {
                    "city": "San Francisco",
                    "country": "AT",
                    "line1": "510 Townsend St.",
                    "line2": "",
                    "postal_code": "94102",
                    "state": null
                  },
                  "email": "foo@bar.com",
                  "name": "Jane Doe",
                  "phone": null
                },
                "created": 1658187899,
                "customer": null,
                "livemode": false,
                "type": "afterpay_clearpay"
              }
            """
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethodData,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = "payments-example://stripe-redirect"
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            afterpayClearpay: STPPaymentMethodAfterpayClearpayParams(),
            billingDetails: STPPaymentMethodBillingDetails(),
            metadata: nil
        )
        paymentIntentParams.paymentMethodParams?.afterpayClearpay =
            STPPaymentMethodAfterpayClearpayParams()
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { redirectTo, returnToURL, isStandardRedirect in
            XCTAssertEqual(
                redirectTo.absoluteString,
                "https://hooks.stripe.com/affirm/acct_123/pa_nonce_321/redirect"
            )
            XCTAssertEqual(returnToURL?.absoluteString, "payments-example://stripe-redirect")
            XCTAssert(isStandardRedirect)
            didRedirect.fulfill()
        }
        confirmPaymentWithSucceed(nextActionData: nextActionData,
                                  paymentMethodData: paymentMethodData,
                                  didRedirect: didRedirect,
                                  paymentHandler: paymentHandler,
                                  paymentIntentParams: paymentIntentParams)
    }

    func testCallConfirmBlikSucceeds() {
        let nextActionData = """
              {
                "type": "blik_authorize"
              }
            """
        let paymentMethodData = """
              {
                "id": "pm_123123123123123",
                "object": "payment_method",
                "billing_details": {
                  "address": {
                    "city": null,
                    "country": null,
                    "line1": null,
                    "line2": null,
                    "postal_code": null,
                    "state": null
                  },
                  "email": null,
                  "name": null,
                  "phone": null
                },
                "blik": {},
                "created": 1658187899,
                "customer": null,
                "livemode": false,
                "type": "blik"
              }
            """
        let paymentHandler = stubbedPaymentHandler()
        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = "payments-example://stripe-redirect"
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            blik: STPPaymentMethodBLIKParams(),
            billingDetails: nil,
            metadata: nil
        )

        stubRetrievePaymentIntent(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethodData,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let expectConfirmSucceeded = expectation(description: "didSucceed")
        paymentHandler.confirmPaymentIntent(
            params: paymentIntentParams,
            authenticationContext: self) { status, _, _ in
                if case .succeeded = status {
                    expectConfirmSucceeded.fulfill()
                }
            }
        waitForExpectations(timeout: 2.0)
    }

    /// When the user manually closes the Safari VC during 3DS2 and the card PI is still
    /// `.processing`, we should poll instead of immediately reporting success.
    func testCardProcessing_safariViewControllerDismissedManually_polls() {
        let nextActionData = """
              {
                "redirect_to_url": {
                  "return_url": "payments-example://stripe-redirect",
                  "url": "https://hooks.stripe.com/3d_secure_2/acct_123/pa_nonce_321/redirect"
                },
                "type": "redirect_to_url"
              }
            """
        let cardPaymentMethod = """
              {
                "id": "pm_123123123123123",
                "object": "payment_method",
                "card": {
                  "brand": "visa",
                  "last4": "4242"
                },
                "billing_details": {
                  "address": {
                    "city": null,
                    "country": null,
                    "line1": null,
                    "line2": null,
                    "postal_code": null,
                    "state": null
                  },
                  "email": null,
                  "name": null,
                  "phone": null
                },
                "created": 1658187899,
                "customer": null,
                "livemode": false,
                "type": "card"
              }
            """
        let paymentHandler = stubbedPaymentHandler()
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": cardPaymentMethod,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = "payments-example://stripe-redirect"
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            card: STPPaymentMethodCardParams(),
            billingDetails: nil,
            metadata: nil
        )
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { _, _, _ in
            didRedirect.fulfill()
        }

        var retrieveCount = 0
        let expectConfirmFailed = expectation(description: "didFail")
        paymentHandler.confirmPaymentIntent(params: paymentIntentParams, authenticationContext: self) {
            status,
            _,
            _ in
            if case .failed = status {
                expectConfirmFailed.fulfill()
            }
        }
        guard XCTWaiter.wait(for: [didRedirect], timeout: 2.0) != .timedOut else {
            XCTFail("Unable to redirect")
            return
        }

        // Simulate the user manually closing the Safari VC.
        // First retrieve returns `.processing` (should trigger polling), second returns failure.
        paymentHandler.safariViewControllerDismissedManually = true
        stubRetrievePaymentIntent(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                retrieveCount += 1
                if retrieveCount <= 1 {
                    // First retrieve: still processing → should trigger polling
                    return self.replaceData(
                        data: data,
                        variables: [
                            "<next_action>": "null",
                            "<payment_method>": cardPaymentMethod,
                            "<status>": "\"processing\"",
                        ]
                    )
                } else {
                    // Subsequent retrieves: server has processed the failure
                    return self.replaceData(
                        data: data,
                        variables: [
                            "<next_action>": "null",
                            "<payment_method>": cardPaymentMethod,
                            "<status>": "\"requires_payment_method\"",
                        ]
                    )
                }
            }
        )
        paymentHandler._retrieveAndCheckIntentForCurrentAction()
        wait(for: [expectConfirmFailed], timeout: 40.0)
        // Verify that polling occurred (at least 2 retrieves: the initial + at least one poll)
        XCTAssertGreaterThanOrEqual(retrieveCount, 2, "Should have polled at least once after initial processing status")
    }

    func testCallConfirmCard_IntentConfirmationChallenge() {
        let nextActionData = """
              {
                "type": "use_stripe_sdk",
                "use_stripe_sdk": {
                  "type": "intent_confirmation_challenge",
                  "stripe_js": {"captcha_vendor_name": "arkose"}
                }
              }
            """
        let cardPaymentMethod = """
              {
                "id": "pm_123",
                "object": "payment_method",
                "billing_details": {},
                "card": {"brand": "visa", "last4": "4242", "exp_month": 1, "exp_year": 2040},
                "created": 1658187899,
                "livemode": false,
                "type": "card"
              }
            """
        let apiClient = stubbedAPIClient()
        apiClient.publishableKey = "pk_test_abc123"
        let paymentHandler = STPPaymentHandler(apiClient: apiClient)
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": cardPaymentMethod,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.cvc = "123"
        cardParams.expYear = 2040
        cardParams.expMonth = 1
        let params = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        params.paymentMethodParams = STPPaymentMethodParams(card: cardParams, billingDetails: nil, metadata: nil)

        let mockPresenter = StubbedCaptchaPresentingViewController()
        let presentedExpectation = expectation(description: "IntentConfirmationChallengeViewController presented")
        mockPresenter.onPresent = { vc in
            if vc is IntentConfirmationChallengeViewController {
                presentedExpectation.fulfill()
            }
        }

        paymentHandler.confirmPaymentIntent(params: params, authenticationContext: mockPresenter) { _, _, _ in }
        wait(for: [presentedExpectation], timeout: 5.0)
    }

    /// Verifies that deallocating an STPPaymentHandler mid-flow resets the static `anyHandlerInProgress` flag.
    /// Regression test: PaymentSheet/FlowController create their own STPPaymentHandler instances.
    /// If deallocated mid-flow, deinit must release the global lock to avoid permanently blocking
    /// all future payment attempts with noConcurrentActionsErrorCode.
    func testInProgressResetAfterHandlerDeallocated() {
        // Verify we start clean
        XCTAssertFalse(STPPaymentHandler(apiClient: stubbedAPIClient()).isInProgress)

        // Create a handler and simulate it being mid-flow
        var handler: STPPaymentHandler? = STPPaymentHandler(apiClient: stubbedAPIClient())
        handler!.isHandlingAction = true
        XCTAssertTrue(handler!.isInProgress)

        // Deallocate the handler (simulates FlowController being dropped mid-3DS)
        handler = nil

        // deinit should have reset the global flag
        let freshHandler = STPPaymentHandler(apiClient: stubbedAPIClient())
        XCTAssertFalse(freshHandler.isInProgress, "inProgress should be reset when handler is deallocated mid-flow")
    }

    private func assertAlipayRedirectReturnURL(
        confirmTimeReturnURL: String?,
        expectedReturnURL: String
    ) {
        // Given an EVO Alipay next action whose return URL is an intermediate Stripe trampoline
        let nextActionData = """
              {
                "alipay_handle_redirect": {
                  "native_url": "https://pm-redirects.stripe.com/authorize/acct_123/pa_nonce_123",
                  "return_url": "https://pm-redirects.stripe.com/return/acct_123/pa_nonce_456",
                  "url": "https://pm-redirects.stripe.com/authorize/acct_123/pa_nonce_123"
                },
                "type": "alipay_handle_redirect"
              }
            """
        let paymentMethodData = """
              {
                "id": "pm_123",
                "object": "payment_method",
                "alipay": {},
                "billing_details": {},
                "created": 1658187899,
                "livemode": false,
                "type": "alipay"
              }
            """
        let paymentHandler = STPPaymentHandler(apiClient: stubbedAPIClient())
        stubConfirm(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethodData,
                        "<status>": "\"requires_action\"",
                    ]
                )
            }
        )

        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        paymentIntentParams.returnURL = confirmTimeReturnURL
        paymentIntentParams.paymentMethodParams = STPPaymentMethodParams(
            alipay: STPPaymentMethodAlipayParams(),
            billingDetails: nil,
            metadata: nil
        )

        // When confirmation starts the Alipay redirect
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { _, returnToURL, _ in
            // Then the handler uses the confirm-time URL when available and preserves
            // the legacy fallback otherwise
            XCTAssertEqual(returnToURL?.absoluteString, expectedReturnURL)
            didRedirect.fulfill()
        }

        confirmPaymentWithSucceed(
            nextActionData: nextActionData,
            paymentMethodData: paymentMethodData,
            didRedirect: didRedirect,
            paymentHandler: paymentHandler,
            paymentIntentParams: paymentIntentParams
        )
    }

    private func confirmPaymentWithSucceed(
        nextActionData: String,
        paymentMethodData: String,
        didRedirect: XCTestExpectation,
        paymentHandler: STPPaymentHandler,
        paymentIntentParams: STPPaymentIntentConfirmParams
    ) {
        let expectConfirmSucceeded = expectation(description: "didSucceed")
        paymentHandler.confirmPaymentIntent(params: paymentIntentParams, authenticationContext: self) {
            status,
            _,
            _ in
            if case .succeeded = status {
                expectConfirmSucceeded.fulfill()
            }
        }

        guard XCTWaiter.wait(for: [didRedirect], timeout: 2.0) != .timedOut else {
            XCTFail("Unable to redirect")
            return
        }

        // Test status as succeeded
        stubRetrievePaymentIntent(
            fileMock: .paymentIntentResponse,
            responseCallback: { data in
                self.replaceData(
                    data: data,
                    variables: [
                        "<next_action>": nextActionData,
                        "<payment_method>": paymentMethodData,
                        "<status>": "\"succeeded\"",
                    ]
                )
            }
        )
        paymentHandler._retrieveAndCheckIntentForCurrentAction()
        wait(for: [expectConfirmSucceeded], timeout: 2.0)
    }

    // MARK: - Intent fetch failure after a redirect (stripe-ios#6335)

    private let afterpayNextAction = """
          {
            "redirect_to_url": {
              "return_url": "payments-example://stripe-redirect",
              "url": "https://hooks.stripe.com/afterpay_clearpay/acct_123/pa_nonce_321/redirect"
            },
            "type": "redirect_to_url"
          }
        """
    private let afterpayPaymentMethod = """
          {
            "id": "pm_123123123123123",
            "object": "payment_method",
            "afterpay_clearpay": {},
            "billing_details": { "address": null, "email": null, "name": null, "phone": null },
            "created": 1658187899,
            "customer": null,
            "livemode": false,
            "type": "afterpay_clearpay"
          }
        """

    /// Confirms an Afterpay PaymentIntent through the public API, waits for the redirect, then returns from it
    /// via app foregrounding while every intent fetch is answered by `retrieveResponse`.
    private func confirmAfterpayThenForeground(
        retrieveResponse: @escaping (Int) -> HTTPStubsResponse
    ) -> (STPPaymentHandler, XCTestExpectation, () -> (STPPaymentHandlerActionStatus?, NSError?, Int)) {
        let paymentHandler = stubbedPaymentHandler()
        stubConfirm(fileMock: .paymentIntentResponse) { data in
            self.replaceData(data: data, variables: [
                "<next_action>": self.afterpayNextAction,
                "<payment_method>": self.afterpayPaymentMethod,
                "<status>": "\"requires_action\"",
            ])
        }
        let params = STPPaymentIntentConfirmParams(clientSecret: "pi_123456_secret_654321")
        params.returnURL = "payments-example://stripe-redirect"
        params.paymentMethodParams = STPPaymentMethodParams(
            afterpayClearpay: STPPaymentMethodAfterpayClearpayParams(),
            billingDetails: STPPaymentMethodBillingDetails(),
            metadata: nil
        )
        let didRedirect = expectation(description: "didRedirect")
        paymentHandler._redirectShim = { _, _, _ in didRedirect.fulfill() }
        let completed = expectation(description: "completed")
        completed.assertForOverFulfill = true
        var status: STPPaymentHandlerActionStatus?
        var error: NSError?
        var retrieveCount = 0
        paymentHandler.confirmPaymentIntent(params: params, authenticationContext: self) { s, _, e in
            status = s
            error = e as NSError?
            completed.fulfill()
        }
        wait(for: [didRedirect], timeout: 2.0)
        stub { $0.url?.absoluteString.contains("/payment_intents/pi_123456") ?? false } response: { _ in
            retrieveCount += 1
            return retrieveResponse(retrieveCount)
        }
        // When the customer returns to the app
        paymentHandler._handleWillForegroundNotification()
        return (paymentHandler, completed, { (status, error, retrieveCount) })
    }

    func testRedirectReturnWithPersistentNetworkErrorFailsAndReleasesLock() {
        // Given every intent fetch after the redirect fails with "not connected"
        let (paymentHandler, completed, result) = confirmAfterpayThenForeground { _ in
            HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
        }
        // Then the merchant's completion fires once with .failed after the retry budget runs out
        wait(for: [completed], timeout: STPPaymentHandler.fetchErrorRetryDuration + 5)
        let (status, error, retrieveCount) = result()
        XCTAssertEqual(status, .failed)
        XCTAssertGreaterThan(retrieveCount, 2)
        // ...with the raw network error, so the merchant can tell "outcome unknown" apart from a decline
        XCTAssertEqual(error?.domain, NSURLErrorDomain, "\(String(describing: error))")
        XCTAssertEqual(error?.code, NSURLErrorNotConnectedToInternet)
        // ...and the global lock is released so the next payment isn't rejected with noConcurrentActionsErrorCode
        XCTAssertFalse(paymentHandler.isInProgress)
    }

    func testRedirectReturnWithOneNetworkErrorThenSucceededCompletesSucceeded() {
        // Given the first intent fetch after the redirect fails and the retry returns a succeeded intent
        let (paymentHandler, completed, result) = confirmAfterpayThenForeground { count in
            if count == 1 {
                return HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost))
            }
            let data = self.replaceData(data: try! FileMock.paymentIntentResponse.data(), variables: [
                "<next_action>": "null",
                "<payment_method>": self.afterpayPaymentMethod,
                "<status>": "\"succeeded\"",
            ])
            return HTTPStubsResponse(data: data, statusCode: 200, headers: nil)
        }
        // Then the action succeeds after one retry
        wait(for: [completed], timeout: 5.0)
        let (status, _, retrieveCount) = result()
        XCTAssertEqual(status, .succeeded)
        XCTAssertEqual(retrieveCount, 2)
        XCTAssertFalse(paymentHandler.isInProgress)
    }

    /// A network outage of a few seconds (e.g. the radio reconnecting as the app foregrounds) shouldn't make a payment
    /// that actually succeeded report `.failed` to the merchant.
    func testRedirectReturnWithThreeSecondOutageThenSucceeded() {
        // Given intent fetches fail for the first 3 seconds after the redirect, then return a succeeded intent
        let start = Date()
        let (_, completed, result) = confirmAfterpayThenForeground { _ in
            if Date().timeIntervalSince(start) < 3 {
                return HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
            }
            let data = self.replaceData(data: try! FileMock.paymentIntentResponse.data(), variables: [
                "<next_action>": "null",
                "<payment_method>": self.afterpayPaymentMethod,
                "<status>": "\"succeeded\"",
            ])
            return HTTPStubsResponse(data: data, statusCode: 200, headers: nil)
        }
        // Then the action succeeds once the network is back
        wait(for: [completed], timeout: 10.0)
        let (status, _, retrieveCount) = result()
        XCTAssertGreaterThan(retrieveCount, 2)
        XCTAssertEqual(status, .succeeded, "Payment succeeded server-side but was reported as failed")
    }

    private func stubbedPaymentHandler() -> STPPaymentHandler {
        return STPPaymentHandler(apiClient: stubbedAPIClient())
    }

    private func replaceData(data: Data, variables: [String: String]) -> Data {
        var template = String(data: data, encoding: .utf8)!
        for (templateKey, templateValue) in variables {
            let translated = template.replacingOccurrences(of: templateKey, with: templateValue)
            template = translated
        }
        return template.data(using: .utf8)!
    }

    private func stubConfirm(fileMock: FileMock, responseCallback: ((Data) -> Data)? = nil) {
        stub { urlRequest in
            return urlRequest.url?.absoluteString.contains("/confirm") ?? false
        } response: { _ in
            let mockResponseData = try! fileMock.data()
            let data = responseCallback?(mockResponseData) ?? mockResponseData
            return HTTPStubsResponse(data: data, statusCode: 200, headers: nil)
        }
    }
    private func stubRetrievePaymentIntent(
        fileMock: FileMock,
        responseCallback: ((Data) -> Data)? = nil
    ) {
        stub { urlRequest in
            return urlRequest.url?.absoluteString.contains("/payment_intents") ?? false
        } response: { _ in
            let mockResponseData = try! fileMock.data()
            let data = responseCallback?(mockResponseData) ?? mockResponseData
            return HTTPStubsResponse(data: data, statusCode: 200, headers: nil)
        }
    }
}
extension STPPaymentHandlerStubbedMockedFilesTests {
    func authenticationPresentingViewController() -> UIViewController {
        return UIViewController()
    }
}

private class StubbedCaptchaPresentingViewController: UIViewController, STPAuthenticationContext {
    var onPresent: ((UIViewController) -> Void)?

    func authenticationPresentingViewController() -> UIViewController { self }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated: Bool,
        completion: (() -> Void)? = nil
    ) {
        onPresent?(viewControllerToPresent)
        completion?()
    }
}

public class ClassForBundle {}
@_spi(InternalOnlyAPI) public enum FileMock: String, MockData {
    public typealias ResponseType = StripeFile
    public var bundle: Bundle { return Bundle(for: ClassForBundle.self) }

    case paymentIntentResponse = "MockFiles/paymentIntentResponse"
}
