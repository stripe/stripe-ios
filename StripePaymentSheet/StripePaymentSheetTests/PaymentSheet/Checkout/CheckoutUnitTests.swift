//
//  CheckoutUnitTests.swift
//  StripePaymentSheetTests
//
//  Created by Nick Porter on 2/25/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(AppearanceAPIAdditionsPreview) @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

@MainActor
final class CheckoutUnitTests: XCTestCase {

    func testExtractSessionId() {
        XCTAssertEqual(
            CheckoutElementsController.extractSessionId(from: "cs_test_abc123_secret_xyz789"),
            "cs_test_abc123"
        )
        XCTAssertEqual(
            CheckoutElementsController.extractSessionId(from: "cs_live_def456_secret_uvw012"),
            "cs_live_def456"
        )
        // No _secret_ separator returns original
        XCTAssertEqual(
            CheckoutElementsController.extractSessionId(from: "cs_test_nosecret"),
            "cs_test_nosecret"
        )
    }

    func testInitSetsLoadedState() async throws {
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        XCTAssertFalse(checkout.isUpdating)
        XCTAssertEqual(checkout.session.status, .open)

        // Both Payment Element integrations receive the Checkout Session ID at initialization.
        let loadStartedEvents = analyticsClient._testLogHistory.filter { $0["event"] as? String == "mc_load_started" }
        XCTAssertTrue(loadStartedEvents.isEmpty)
        let initEvents = analyticsClient._testLogHistory.filter {
            ["mc_custom_init_default", "mc_embedded_init"].contains($0["event"] as? String ?? "")
        }
        XCTAssertEqual(initEvents.count, 2)
        for payload in initEvents {
            XCTAssertEqual(payload["checkout_session_id"] as? String, checkout.session.id)
        }
    }

    func testInitAnalyticsReportCheckoutElementsProductUsage() async throws {
        // Given an app that hasn't shown any other Stripe UI yet. Product usage and the analytics log
        // are process-wide, so both are restored afterwards.
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousProductUsage = analyticsClient.productUsage
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient.productUsage = Set()
        analyticsClient._testLogHistory = []
        defer {
            analyticsClient.productUsage = previousProductUsage
            analyticsClient._testLogHistory = previousLogHistory
        }

        // When the merchant initializes CheckoutElementsController with only Payment Element configured
        _ = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(expressCheckoutElementConfiguration: nil)
        )

        let events = analyticsClient._testLogHistory
        func productUsage(of eventName: String) throws -> [String] {
            let payload = try XCTUnwrap(events.first { $0["event"] as? String == eventName }, "\(eventName) wasn't logged")
            return try XCTUnwrap(payload["product_usage"] as? [String])
        }
        // Then init.started, which is logged before any element exists, reports the Checkout SDK
        XCTAssertEqual(try productUsage(of: "checkout_elements.init.started"), ["checkout_elements"])
        // ...and the init events from Payment Element's internal FlowController and EmbeddedPaymentElement report
        // Payment Element and the Checkout SDK instead of the standalone FlowController and EmbeddedPaymentElement products
        XCTAssertEqual(try productUsage(of: "mc_custom_init_default"), ["PaymentElement", "checkout_elements"])
        XCTAssertEqual(try productUsage(of: "mc_embedded_init"), ["PaymentElement", "checkout_elements"])
        // ...and init.succeeded reports the same products
        XCTAssertEqual(try productUsage(of: "checkout_elements.init.succeeded"), ["PaymentElement", "checkout_elements"])
    }

    func testPaymentElementConfigurationsUseCheckoutReturnURL() async throws {
        // Given a Checkout configuration with a return URL
        let returnURL = "stripe-ios-test://custom-checkout-return"
        let baseConfiguration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: returnURL
        )

        // When Checkout creates Payment Element's sheet and embedded integrations
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(configuration: baseConfiguration)
        )
        let paymentElement = checkout.getPaymentElement()

        // Then both integrations use the Checkout return URL
        XCTAssertEqual(paymentElement.paymentSheetFlowController.configuration.returnURL, returnURL)
        XCTAssertEqual(paymentElement.embeddedPaymentElement.configuration.returnURL, returnURL)
    }

    func testPaymentElementConfigurationDefaultsToNil() {
        let configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )

        XCTAssertNil(configuration.paymentElement)
    }

    func testPaymentElementUpdatePreservesNativeSheetPresentation() async throws {
        // Given a loaded Checkout with both sheet and embedded integrations
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let element = checkout.getPaymentElement()
        let flowControllerPresentation = element.paymentSheetFlowController.nativeSheetPresentation
        let embeddedPresentation = element.embeddedPaymentElement.nativeSheetPresentation

        // When updating Checkout rebuilds both configurations
        checkout.updateForSessionChange()

        // Then each integration retains its original native-sheet feature flag
        XCTAssertIdentical(element.paymentSheetFlowController.nativeSheetPresentation, flowControllerPresentation)
        XCTAssertIdentical(element.embeddedPaymentElement.nativeSheetPresentation, embeddedPresentation)
    }

    func testLinkConfirmationSharesPresentationWithSelectedIntegration() async throws {
        // Given both integrations have selected Link
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let element = checkout.getPaymentElement()
        let confirmOption = PaymentSheet.LinkConfirmOption.wallet(brand: .link)
        element.paymentSheetFlowController.viewController.linkConfirmOption = confirmOption
        element.embeddedPaymentElement._test_paymentOption = .link(option: confirmOption)
        element.embeddedPaymentElementDidUpdatePaymentOption(embeddedPaymentElement: element.embeddedPaymentElement)

        for usesFlowController in [false, true] {
            // When Checkout builds Link confirmation from the selected integration
            element.paymentOptionSourceOfTruthIsFlowController = usesFlowController
            let flow = try XCTUnwrap(checkout.makeConfirmationFlow(
                for: element,
                presentingViewController: UIViewController()
            ))

            // Then Link shares that integration's original presentation state
            guard case .link(let parameters) = flow else {
                XCTFail("Expected Link confirmation")
                return
            }
            let expectedPresentation = usesFlowController
                ? element.paymentSheetFlowController.nativeSheetPresentation
                : element.embeddedPaymentElement.nativeSheetPresentation
            XCTAssertIdentical(parameters.nativeSheetPresentation, expectedPresentation)
            XCTAssertEqual(parameters.analyticsHelper.checkoutSessionID, checkout.session.id)
            XCTAssertNotNil(parameters.confirmationChallenge)
        }
    }

    func testPaymentElementIsNotCreatedWhenNotConfigured() async throws {
        // Given a Checkout configuration without Payment Element configuration
        let configuration = CheckoutTestHelpers.makeConfiguration(paymentElementConfiguration: nil)

        // When Checkout loads the session
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Then Payment Element is not created
        XCTAssertNil(checkout.paymentElement)
    }

    func testGetPaymentElementReturnsStableInstanceWhenConfigured() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())

        let firstElement = checkout.getPaymentElement()
        let secondElement = checkout.getPaymentElement()
        XCTAssertTrue(firstElement === secondElement)
    }

    func testCurrencySelectorElementConfigurationDefaultsToNil() {
        let configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )

        XCTAssertNil(configuration.currencySelectorElement)
    }

    func testGetCurrencySelectorElementReturnsStableInstanceWhenConfigured() async throws {
        let session = CheckoutTestHelpers.makeAdaptivePricingSession()
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeCurrencySelectorConfiguration(apiResponse: session)
        )

        let firstElement = try XCTUnwrap(checkout.getCurrencySelectorElement())
        let secondElement = try XCTUnwrap(checkout.getCurrencySelectorElement())
        XCTAssertTrue(firstElement === secondElement)
    }

    func testInlineElementsUseCheckoutUserInterfaceStyle() async throws {
        let cases: [(style: PaymentSheet.UserInterfaceStyle, host: UIUserInterfaceStyle, expected: UIUserInterfaceStyle)] = [
            (.alwaysDark, .light, .dark),
            (.alwaysLight, .dark, .light),
            (.automatic, .dark, .dark),
        ]
        for testCase in cases {
            // Given a Checkout style and a host appearance
            let session = CheckoutTestHelpers.makeAdaptivePricingSession()
            var configuration = CheckoutTestHelpers.makeCurrencySelectorConfiguration(apiResponse: session)
            configuration.userInterfaceStyle = testCase.style
            var selectorConfiguration = CurrencySelectorElement.Configuration()
            selectorConfiguration.appearance.background = UIColor { traits in
                traits.userInterfaceStyle == .dark ? .black : .white
            }
            configuration.currencySelectorElement = selectorConfiguration

            // When Checkout's inline views are attached to the host
            let checkout = try await CheckoutElementsController(configuration: configuration)
            let paymentView = checkout.getPaymentElement().uiView
            let currencyView = try XCTUnwrap(checkout.getCurrencySelectorElement()).uiView
            let expressView = checkout.getExpressCheckoutElement().uiView
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
            let host = UIViewController()
            host.overrideUserInterfaceStyle = testCase.host
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true }

            // Then all three views use Checkout's style, including the selector's dynamic colors
            let overrideStyle: UIUserInterfaceStyle = testCase.style == .automatic ? .unspecified : testCase.expected
            let views: [UIView] = [paymentView, currencyView, expressView]
            for view in views {
                host.view.addSubview(view)
                XCTAssertEqual(view.overrideUserInterfaceStyle, overrideStyle)
                XCTAssertEqual(view.traitCollection.userInterfaceStyle, testCase.expected)
            }
            XCTAssertEqual(paymentView.subviews.first?.traitCollection.userInterfaceStyle, testCase.expected)
            XCTAssertEqual(currencyView.subviews.first?.traitCollection.userInterfaceStyle, testCase.expected)
            XCTAssertEqual(
                selectorConfiguration.appearance.background.resolvedColor(with: currencyView.traitCollection),
                testCase.expected == .dark ? UIColor.black : UIColor.white
            )
        }
    }

    func testCurrencySelectorElementLogsInitializationOnce() async throws {
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        let session = CheckoutTestHelpers.makeAdaptivePricingSession()
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeCurrencySelectorConfiguration(apiResponse: session)
        )

        XCTAssertEqual(currencySelectorInitEvents(in: analyticsClient).count, 1)

        _ = checkout.getCurrencySelectorElement()
        _ = checkout.getCurrencySelectorElement()

        let events = currencySelectorInitEvents(in: analyticsClient)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?["checkout_session_id"] as? String, "cs_test_123")
    }

    func testCurrencySelectorFlagImageLoadFailuresIncludeCheckoutSessionId() async throws {
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given an Adaptive Pricing session offering GBP alongside USD, where the stubbed
        // flag image CDN returns 404s so both flag downloads fail
        let session = CheckoutTestHelpers.makeAdaptivePricingSession()

        // When Checkout initializes the Currency Selector Element, which prefetches both flags
        _ = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeCurrencySelectorConfiguration(apiResponse: session)
        )

        // Then one failure event is logged per flag, each tied to the Checkout Session
        let events = analyticsClient._testLogHistory.filter {
            $0["event"] as? String == STPAnalyticEvent.adaptivePricingFlagImageLoadFailed.rawValue
        }
        XCTAssertEqual(events.compactMap { $0["country_code"] as? String }.sorted(), ["GB", "US"])
        for event in events {
            XCTAssertEqual(event["checkout_session_id"] as? String, "cs_test_123")
        }
    }

    func testSessionPaymentOptionUpdatesAndClears() async throws {
        // Given a Checkout with a PaymentElement and valid card payment option
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
        confirmParams.paymentMethodParams.card?.expMonth = NSNumber(value: 12)
        confirmParams.paymentMethodParams.card?.expYear = NSNumber(value: 2040)
        confirmParams.paymentMethodParams.card?.cvc = "123"
        confirmParams.setDefaultBillingDetailsIfNecessary(for: paymentElement.embeddedPaymentElement.configuration)

        // When the embedded PaymentElement reports the selected payment option
        paymentElement.embeddedPaymentElement._test_paymentOption = .new(confirmParams: confirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(
            embeddedPaymentElement: paymentElement.embeddedPaymentElement
        )

        // Then the Checkout session mirrors the selected payment option
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card")
        XCTAssertEqual(checkout.session.paymentOption?.label, "Visa")
        XCTAssertEqual(checkout.session.paymentOption?.sublabel, "•••• 4242")

        // ...and confirmation carries the embedded flow's presentation state for any required sheet
        let flow = try XCTUnwrap(checkout.makeConfirmationFlow(
            for: paymentElement,
            presentingViewController: UIViewController()
        ))
        guard case .paymentMethod(let parameters, _) = flow else {
            XCTFail("Expected payment method confirmation")
            return
        }
        XCTAssertIdentical(parameters.nativeSheetPresentation, paymentElement.embeddedPaymentElement.nativeSheetPresentation)

        // When the Checkout payment option is cleared
        try await checkout.clearPaymentOption()

        // Then the Checkout session payment option is cleared
        XCTAssertNil(checkout.session.paymentOption)
    }

    // MARK: - runServerUpdate Tests

    func testRunServerUpdateWrapsClosureError() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let expectedMessage = "Server returned 500"

        do {
            try await checkout.runServerUpdate {
                throw NSError(domain: "test", code: 500, userInfo: [NSLocalizedDescriptionKey: expectedMessage])
            }
            XCTFail("Expected CheckoutError.apiError")
        } catch let error as CheckoutError {
            guard case .apiError(let message, _) = error else {
                XCTFail("Expected .apiError, got \(error)")
                return
            }
            XCTAssertEqual(message, expectedMessage)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testRunServerUpdateWrapsTimeoutError() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())

        do {
            try await checkout.runServerUpdate {
                throw TimeoutError()
            }
            XCTFail("Expected CheckoutError.timedOut")
        } catch let error as CheckoutError {
            guard case .timedOut = error else {
                XCTFail("Expected .timedOut, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testRunServerUpdateWrapsGenericError() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())

        do {
            try await checkout.runServerUpdate {
                throw URLError(.notConnectedToInternet)
            }
            XCTFail("Expected CheckoutError.apiError")
        } catch let error as CheckoutError {
            guard case .apiError(let message, _) = error else {
                XCTFail("Expected .apiError, got \(error)")
                return
            }
            XCTAssertEqual(message, URLError(.notConnectedToInternet).localizedDescription)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - Promotion Code Tests

    func testApplyPromotionCodeSendsCodeAndCommitsReturnedSession() async throws {
        // Given an open Checkout Session whose update response contains a promotion code
        let initialSessionJSON = CheckoutTestHelpers.openSessionJSON
        let updatedSessionJSON = sessionJSONWithPromotionCode("SAVE25")
        let (checkout, requestRecorder) = try await makeCheckoutForPromotionCodeUpdate(
            initialSessionJSON: initialSessionJSON,
            updatedSessionJSON: updatedSessionJSON
        )
        let emissionRecorder = CheckoutEmissionRecorder(checkout)

        // When the merchant applies the promotion code with surrounding whitespace
        try await checkout.applyPromotionCode("  SAVE25\n")

        // Then Checkout sends the trimmed code and publishes the server-backed Session while loading
        XCTAssertEqual(requestRecorder.requests.map(\.kind), [.initSession, .updateSession])
        let params = try XCTUnwrap(requestRecorder.requests.last?.params)
        XCTAssertEqual(params["promotion_code[operation]"], "apply")
        XCTAssertEqual(params["promotion_code[code]"], "SAVE25")
        // ...and no captcha token, because this session has no passive captcha
        XCTAssertNil(params["promotion_code[passive_captcha_token]"])
        XCTAssertEqual(checkout.session.totals.discount.minorUnitsAmount, 250)
        XCTAssertEqual(checkout.session.discountAmounts.first?.promotionCode, "SAVE25")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 750)
        XCTAssertEqual(emissionRecorder.loading, [true, false])
    }

    func testRemovePromotionCodeSendsRemoveOperationAndCommitsReturnedSession() async throws {
        // Given a Checkout Session with an applied promotion code
        let initialSessionJSON = sessionJSONWithPromotionCode("SAVE25")
        let updatedSessionJSON = CheckoutTestHelpers.openSessionJSON
        let (checkout, requestRecorder) = try await makeCheckoutForPromotionCodeUpdate(
            initialSessionJSON: initialSessionJSON,
            updatedSessionJSON: updatedSessionJSON
        )
        XCTAssertEqual(checkout.session.discountAmounts.first?.promotionCode, "SAVE25")

        // When the merchant removes the promotion code
        try await checkout.removePromotionCode()

        // Then Checkout clears the code on the server and publishes the returned Session
        XCTAssertEqual(requestRecorder.requests.map(\.kind), [.initSession, .updateSession])
        let params = try XCTUnwrap(requestRecorder.requests.last?.params)
        XCTAssertEqual(params["promotion_code[operation]"], "remove")
        XCTAssertNil(params["promotion_code[code]"])
        XCTAssertNil(params["promotion_code[passive_captcha_token]"])
        XCTAssertTrue(checkout.session.discountAmounts.isEmpty)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 1000)
    }

    func testApplyPromotionCodeFailurePreservesSessionAndEndsLoading() async throws {
        // Given an open Checkout Session whose update request will fail
        var initialSessionJSON = CheckoutTestHelpers.openSessionJSON
        initialSessionJSON["customer_email"] = "customer@example.com"
        let (checkout, requestRecorder) = try await makeCheckoutForPromotionCodeUpdate(
            initialSessionJSON: initialSessionJSON,
            updatedSessionJSON: sessionJSONWithPromotionCode("SAVE25"),
            updateStatusCode: 500
        )
        let emissionRecorder = CheckoutEmissionRecorder(checkout)

        // When the merchant applies the promotion code
        do {
            try await checkout.applyPromotionCode("SAVE25")
            XCTFail("Expected CheckoutError.apiError")
        } catch CheckoutError.apiError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Then Checkout keeps the previous Session and exits its loading state
        XCTAssertEqual(requestRecorder.requests.last?.params["promotion_code[code]"], "SAVE25")
        XCTAssertEqual(checkout.session.email, "customer@example.com")
        XCTAssertTrue(checkout.session.discountAmounts.isEmpty)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 1000)
        XCTAssertTrue(emissionRecorder.sessions.isEmpty)
        XCTAssertEqual(emissionRecorder.loading, [true, false])
    }

    func testApplyPromotionCodeSendsPassiveCaptchaTokenWhenSessionHasPassiveCaptcha() async throws {
        // Given an open Checkout Session with passive captcha on
        let window = CheckoutTestHelpers.makeKeyWindow()
        defer { window.isHidden = true }
        var initialSessionJSON = CheckoutTestHelpers.openSessionJSON
        // OCS mobile test key from https://dashboard.hcaptcha.com/sites/edit/143aadb6-fb60-4ab6-b128-f7fe53426d4a
        initialSessionJSON["flags"] = ["elements_enable_passive_captcha": true]
        initialSessionJSON["passive_captcha"] = ["site_key": "143aadb6-fb60-4ab6-b128-f7fe53426d4a"]
        let (checkout, requestRecorder) = try await makeCheckoutForPromotionCodeUpdate(
            initialSessionJSON: initialSessionJSON,
            updatedSessionJSON: sessionJSONWithPromotionCode("SAVE25")
        )
        XCTAssertNotNil(checkout.session.elementsSession.passiveCaptchaData)
        // ...and a timeout long enough that the first hCaptcha run in the test process, which loads WebKit, still
        // returns a token. This test checks that the token is sent, not how fast it is minted.
        await checkout.confirmationChallenge?.setTimeout(timeout: 30)

        // When the merchant applies a promotion code
        try await checkout.applyPromotionCode("SAVE25")

        // Then the apply request carries a passive captcha token
        let params = try XCTUnwrap(requestRecorder.requests.last?.params)
        XCTAssertEqual(params["promotion_code[operation]"], "apply")
        XCTAssertFalse((params["promotion_code[passive_captcha_token]"] ?? "").isEmpty)
    }

    // MARK: - Email Updates

    func testUpdateEmailSetsEmailLocally() async throws {
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = previousLogHistory }

        // Given a Checkout Session without a server email
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                paymentElementConfiguration: nil,
                expressCheckoutElementConfiguration: nil
            )
        )
        let recorder = CheckoutEmissionRecorder(checkout)

        // When the merchant updates the email
        try await checkout.updateEmail("local@example.com")

        // Then Checkout publishes the local email
        XCTAssertEqual(checkout.session.localState.email, "local@example.com")
        XCTAssertEqual(checkout.session.email, "local@example.com")
        XCTAssertEqual(recorder.sessions.count, 1)
        XCTAssertEqual(recorder.loading, [true, false])

        let events = analyticsClient._testLogHistory.filter {
            ($0["event"] as? String)?.hasPrefix("checkout_elements.update_email.") == true
        }
        XCTAssertEqual(events.compactMap { $0["event"] as? String }, [
            "checkout_elements.update_email.started",
            "checkout_elements.update_email.succeeded",
        ])
        XCTAssertNil(try XCTUnwrap(events.last)["request_id"])
    }

    func testUpdateEmailClearsEmailLocally() async throws {
        // Given a Checkout Session with a local email
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                paymentElementConfiguration: nil,
                expressCheckoutElementConfiguration: nil
            )
        )
        try await checkout.updateEmail("local@example.com")
        let recorder = CheckoutEmissionRecorder(checkout)

        // When the merchant clears the email
        try await checkout.updateEmail(nil)

        // Then Checkout publishes a Session without an email
        XCTAssertNil(checkout.session.localState.email)
        XCTAssertNil(checkout.session.email)
        XCTAssertEqual(recorder.sessions.count, 1)
        XCTAssertEqual(recorder.loading, [true, false])
    }

    func testUpdateEmailLooksUpNewEmailInLink() async throws {
        // Given Link is enabled, the session has no server email, and the previous email's Link account is loaded
        var json = CheckoutTestHelpers.openSessionJSON
        json["ordered_payment_method_types_and_wallets"] = ["card", "link"]
        json["merchant_info"] = ["country": "US", "display_name": NSNull()]
        let response = try CheckoutClientAPIResponse.decode(fromAPIResponse: json)
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: response))
        LinkAccountContext.shared.account = PaymentSheetLinkAccount(
            email: "previous@example.com",
            session: nil,
            publishableKey: nil,
            displayablePaymentDetails: nil,
            apiClient: checkout.apiClient,
            useMobileEndpoints: false,
            canSyncAttestationState: false
        )
        var lookedUpEmails: [String?] = []
        let lookupStub = HTTPStubs.stubRequests(passingTest: { $0.url?.path.hasSuffix("/sessions/lookup") == true }) { request in
            let email = RequestBodyTestHelpers.formEncodedBodyParams(from: request)["email_address"]
            lookedUpEmails.append(email)
            // A Link consumer for the looked-up email
            return HTTPStubsResponse(jsonObject: [
                "exists": true,
                "publishable_key": "pk_test_abc123",
                "consumer_session": [
                    "client_secret": "pscs_abc123",
                    "email_address": email ?? "",
                    "redacted_formatted_phone_number": "(***) *** **12",
                    "verification_sessions": [],
                ],
            ], statusCode: 200, headers: nil)
        }
        defer { HTTPStubs.removeStub(lookupStub) }

        // When the merchant updates the email
        try await checkout.updateEmail("new@example.com")

        // Then Link looks up the new email, and its account replaces the previous email's account
        XCTAssertEqual(lookedUpEmails, ["new@example.com"])
        XCTAssertEqual(LinkAccountContext.shared.account?.email, "new@example.com")
    }

    // MARK: - Address Override Tests

    func testUpdateShippingAddress_noTax_setsLocallyAndEmitsUpdates() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let recorder = CheckoutEmissionRecorder(checkout)

        try await checkout.updateShippingAddress(
            name: "John Smith",
            address: .init(country: "US", line1: "456 Oak Ave", city: "LA", state: "CA", postalCode: "90001")
        )

        let stored = checkout.session.shippingAddress
        XCTAssertEqual(stored?.name, "John Smith")
        XCTAssertEqual(stored?.address.country, "US")
        XCTAssertEqual(recorder.sessions.count, 2)
        XCTAssertEqual(recorder.loading, [true, false])
    }

    func testUpdateShippingAddress_noTax_clearsLocallyAndEmitsUpdates() async throws {
        // Given a Checkout with a locally stored shipping address
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        try await checkout.updateShippingAddress(
            name: "John Smith",
            address: .init(country: "US", line1: "456 Oak Ave", city: "LA", state: "CA", postalCode: "90001")
        )
        let recorder = CheckoutEmissionRecorder(checkout)

        // When the shipping address is cleared
        try await checkout.updateShippingAddress(name: nil, address: nil)

        // Then Checkout clears its local shipping address
        XCTAssertNil(checkout.session.shippingAddress)
        XCTAssertEqual(recorder.sessions.count, 2)
        XCTAssertEqual(recorder.loading, [true, false])
    }

    func testUpdateShippingAddress_clearSendsEmptyTaxRegion() async throws {
        // Given a Checkout that computes automatic tax from a stored shipping address
        let (checkout, _, requestRecorder) = try await makeCheckoutWithShippingTax()

        // When the shipping address is cleared
        try await checkout.updateShippingAddress(name: nil, address: nil)

        // Then Checkout clears local state and lets the backend select the default tax country
        XCTAssertNil(checkout.session.shippingAddress)
        XCTAssertEqual(requestRecorder.requests.map(\.kind), [.initSession, .updateSession])
        let updateParameters = try XCTUnwrap(requestRecorder.requests.last?.params)
        XCTAssertEqual(updateParameters["tax_region"], "")
        XCTAssertNil(updateParameters["tax_region[country]"])
        XCTAssertNil(updateParameters["tax_region[line1]"])
        XCTAssertNil(updateParameters["tax_region[line2]"])
        XCTAssertNil(updateParameters["tax_region[city]"])
        XCTAssertNil(updateParameters["tax_region[state]"])
        XCTAssertNil(updateParameters["tax_region[postal_code]"])
    }

    func testUpdateShippingAddress_clearFailurePreservesPreviousAddress() async throws {
        // Given a Checkout whose automatic tax update will fail
        let (checkout, previousAddress, _) = try await makeCheckoutWithShippingTax(
            updateStatusCode: { _ in 500 }
        )

        // When the shipping address is cleared
        do {
            try await checkout.updateShippingAddress(name: nil, address: nil)
            XCTFail("Expected CheckoutError.apiError")
        } catch CheckoutError.apiError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Then Checkout keeps the previous local address
        XCTAssertEqual(checkout.session.shippingAddress, previousAddress)
    }

    func testShippingAddressElementSaveUpdatesCheckoutSession() async throws {
        // Given a ShippingAddressElement connected to its Checkout
        var configuration = CheckoutTestHelpers.makeConfiguration()
        configuration.shippingAddressElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let shippingAddressElement = checkout.getShippingAddressElement()

        // When the element saves a collected address
        try await shippingAddressElement.save(
            addressDetails: .init(
                address: .init(
                    city: "Seattle",
                    country: "US",
                    line1: "123 Main St.",
                    line2: "Apt. 4",
                    postalCode: "98101",
                    state: "WA"
                ),
                name: "Jane Doe"
            )
        )

        // Then the Checkout Session is the source of truth
        XCTAssertEqual(checkout.session.shippingAddress?.name, "Jane Doe")
        XCTAssertEqual(checkout.session.shippingAddress?.address.line1, "123 Main St.")
        XCTAssertEqual(checkout.session.shippingAddress?.address.line2, "Apt. 4")
        XCTAssertEqual(checkout.session.shippingAddress?.address.city, "Seattle")
        XCTAssertEqual(checkout.session.shippingAddress?.address.state, "WA")
        XCTAssertEqual(checkout.session.shippingAddress?.address.postalCode, "98101")
        XCTAssertEqual(checkout.session.shippingAddress?.address.country, "US")
    }

    func testShippingAddressElementDisplaysCheckoutUpdateError() async throws {
        // Given a Checkout Session that updates tax from the shipping address
        var json = CheckoutTestHelpers.openSessionJSON
        json["shipping_address_collection"] = ["allowed_countries": ["US"]]
        json["automatic_tax"] = [
            "enabled": true,
            "status": "requires_address",
            "address_source": "shipping",
        ]
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: json)
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.shippingAddressElement = .init()
        var shippingDetails = CheckoutElementsController.Configuration.Defaults.ShippingDetails()
        shippingDetails.name = "Jane Doe"
        shippingDetails.address = .init(
            country: "US",
            line1: "123 Main St.",
            city: "Seattle",
            state: "WA",
            postalCode: "98101"
        )
        configuration.defaults.shippingDetails = shippingDetails
        configuration = CheckoutTestHelpers.makeConfiguration(
            apiResponse: session,
            configuration: configuration
        )
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let addressViewController = try XCTUnwrap(
            checkout.getShippingAddressElement().addressViewController
        )
        addressViewController.addressSection?.line1?.setText("456 Oak Ave.")

        // ...and the Checkout update API request fails
        stub(condition: { request in
            request.httpMethod == "POST"
                && request.url?.path == "/v1/checkout_client/cs_test_123/update"
        }) { _ in
            HTTPStubsResponse(
                jsonObject: [
                    "error": [
                        "type": "api_error",
                        "message": "Tax update failed",
                    ],
                ],
                statusCode: 500,
                headers: nil
            )
        }
        let errorDisplayedExpectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let label = object as? UILabel else { return false }
                return !label.isHidden
            },
            object: addressViewController.errorLabel
        )

        // When the customer saves the shipping address
        addressViewController.didContinue()
        await fulfillment(of: [errorDisplayedExpectation], timeout: 2)

        // Then the SAE form displays the user-facing API error
        XCTAssertFalse(addressViewController.errorLabel.isHidden)
        XCTAssertEqual(addressViewController.errorLabel.text, "Tax update failed")
    }

    func testUpdateShippingAddress_disallowedCountry_throws() async throws {
        let session = CheckoutTestHelpers.makeOpenSession(allowedCountries: ["US", "CA"])
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: session))

        do {
            try await checkout.updateShippingAddress(
                name: nil,
                address: .init(country: "DE")
            )
            XCTFail("Expected invalidShippingCountry error")
        } catch let error as CheckoutError {
            guard case .invalidShippingCountry("DE") = error else {
                XCTFail("Wrong error case: \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testUpdateShippingAddress_allowedCountry_succeeds() async throws {
        let session = CheckoutTestHelpers.makeOpenSession(allowedCountries: ["US", "CA", "GB"])
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: session))

        try await checkout.updateShippingAddress(
            name: nil,
            address: .init(country: "CA", line1: "80 Spadina Ave", city: "Toronto", state: "ON", postalCode: "M5V 2J4")
        )

        XCTAssertEqual(checkout.session.shippingAddress?.address.country, "CA")
    }

    func testUpdateShippingAddress_taxUpdateFailurePreservesPreviousAddress() async throws {
        // Given a Checkout Session using shipping address for automatic tax calculation
        var json = CheckoutTestHelpers.openSessionJSON
        json["automatic_tax"] = [
            "enabled": true,
            "status": "requires_address",
            "address_source": "shipping",
        ]
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: json)
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: session)
        )

        // ...and a previously stored local shipping address
        let previousAddress = CheckoutElementsController.Session.ShippingAddress(
            name: "Jane Doe",
            address: .init(
                country: "US",
                line1: "123 Main St",
                city: "San Francisco",
                state: "CA",
                postalCode: "94105"
            )
        )
        var sessionWithPreviousAddress = checkout.session
        sessionWithPreviousAddress.localState.shippingAddress = previousAddress
        checkout.dangerouslySetSessionDirectly(sessionWithPreviousAddress)

        // ...and the server tax update fails
        stub(condition: { request in
            request.httpMethod == "POST"
                && request.url?.path == "/v1/checkout_client/cs_test_123/update"
        }) { _ in
            HTTPStubsResponse(
                jsonObject: [
                    "error": [
                        "type": "invalid_request_error",
                        "message": "Tax update failed",
                    ],
                ],
                statusCode: 500,
                headers: nil
            )
        }

        // When the customer updates their shipping address
        do {
            try await checkout.updateShippingAddress(
                name: "John Smith",
                address: .init(
                    country: "US",
                    line1: "456 Oak Ave",
                    city: "Los Angeles",
                    state: "CA",
                    postalCode: "90001"
                )
            )
            XCTFail("Expected CheckoutError.apiError")
        } catch let error as CheckoutError {
            guard case .apiError = error else {
                XCTFail("Expected .apiError, got \(error)")
                return
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Then the previous local shipping address is preserved
        XCTAssertEqual(checkout.session.shippingAddress, previousAddress)
    }

    // MARK: - Address Collection Decoding Tests

    func testBillingAddressCollection_whenRequired() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["billing_address_collection"] = "required"
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertEqual(session.billingAddressCollection, .required)
    }

    func testBillingAddressCollection_whenAutoOrNil() {
        // "auto" should decode as automatic
        var jsonAuto = CheckoutTestHelpers.openSessionJSON
        jsonAuto["billing_address_collection"] = "auto"
        let sessionAuto = try! CheckoutClientAPIResponse.decode(fromAPIResponse: jsonAuto).makePublicSession()
        XCTAssertEqual(sessionAuto.billingAddressCollection, .automatic)

        // absent field should default to automatic
        let jsonNil = CheckoutTestHelpers.openSessionJSON
        let sessionNil = try! CheckoutClientAPIResponse.decode(fromAPIResponse: jsonNil).makePublicSession()
        XCTAssertEqual(sessionNil.billingAddressCollection, .automatic)
    }

    func testAllowedShippingCountries_whenPresent() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["shipping_address_collection"] = ["allowed_countries": ["US", "CA", "IE", "GB"]]
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertEqual(session.allowedShippingCountries, ["US", "CA", "IE", "GB"])
    }

    func testAllowedShippingCountries_whenNil() {
        let json = CheckoutTestHelpers.openSessionJSON
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertNil(session.allowedShippingCountries)
    }

    // MARK: - Tax Amount Tests

    func testTotalTaxExclusive_singleAmount() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            subtotal: 12000,
            taxExclusive: 1185,
            totalTaxAmounts: [
                [
                    "amount": 1185,
                    "inclusive": false,
                    "display_name": "Sales Tax",
                    "percentage": 9.875,
                ],
            ]
        )
        setOneTimePriceAmounts(
            in: &json,
            subtotal: 12000,
            taxExclusive: 1185,
            total: 13185
        )
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 1185)
        XCTAssertEqual(session.taxAmounts?.count, 1)
    }

    func testTotalTaxExclusive_multipleAmounts() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            subtotal: 10000,
            taxExclusive: 700,
            totalTaxAmounts: [
                [
                    "amount": 500,
                    "inclusive": false,
                    "display_name": "State Tax",
                    "percentage": 5.0,
                ],
                [
                    "amount": 200,
                    "inclusive": false,
                    "display_name": "County Tax",
                    "percentage": 2.0,
                ],
            ]
        )
        setOneTimePriceAmounts(
            in: &json,
            subtotal: 10000,
            taxExclusive: 700,
            total: 10700
        )
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 700)
        XCTAssertEqual(session.taxAmounts?.count, 2)
    }

    func testTotalTaxAmounts_presentButEmpty_isEmpty() {
        // Given a response with an explicitly empty session-level total_tax_amounts array
        var json = CheckoutTestHelpers.openSessionJSON
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON()

        // When decoding the public Session
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()

        // Then taxAmounts remains an empty, non-nil array
        XCTAssertNotNil(session.taxAmounts)
        XCTAssertTrue(session.taxAmounts?.isEmpty == true)
    }

    func testTotalTaxAmounts_usesTopLevelTotalSummary() throws {
        // Given a response with session-level tax amounts
        var json = CheckoutTestHelpers.openSessionJSON
        let totalTaxAmount: [String: Any] = [
            "amount": 195,
            "inclusive": false,
            "display_name": "Sales Tax",
            "percentage": 9.75,
            "rate_type": "percentage",
        ]
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            taxExclusive: 195,
            totalTaxAmounts: [totalTaxAmount]
        )

        // When decoding the public Session
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()

        // Then session tax amounts use the session-level aggregate
        let taxAmount = try XCTUnwrap(session.taxAmounts?.first)
        XCTAssertEqual(session.taxAmounts?.count, 1)
        XCTAssertEqual(taxAmount.minorUnitsAmount, 195)
        XCTAssertEqual(taxAmount.displayName, "Sales Tax")
        XCTAssertEqual(taxAmount.percentage, 9.75)
    }

    func testAutomaticTaxComplete_zeroTaxableAmount_preservesComputedZeroTax() throws {
        // Given an automatic-tax response observed for an IE shipping address
        let zeroTaxAmount: [String: Any] = [
            "amount": 0,
            "inclusive": false,
            "display_name": "Sales Tax",
            "percentage": 8.625,
            "rate_type": "percentage",
        ]
        var json = CheckoutTestHelpers.openSessionJSON
        json["automatic_tax"] = ["enabled": true, "status": "ready", "address_source": "shipping"]
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            subtotal: 12000,
            totalTaxAmounts: [zeroTaxAmount]
        )
        setOneTimePriceAmounts(
            in: &json,
            subtotal: 12000,
            taxExclusive: 0,
            total: 12000
        )

        // When decoding the response into the public Session
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        let taxAmount = try XCTUnwrap(session.taxAmounts?.first)

        // Then the completed computation and its present zero-valued tax entry are preserved
        XCTAssertEqual(session.tax?.status, .ready)
        XCTAssertEqual(session.taxAmounts?.count, 1)
        XCTAssertEqual(taxAmount.minorUnitsAmount, 0)
        XCTAssertFalse(taxAmount.inclusive)
        XCTAssertEqual(taxAmount.displayName, "Sales Tax")
        XCTAssertEqual(taxAmount.percentage, 8.625)
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 12000)
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 0)
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 12000)
    }

    func testSessionDebugDescription_isReadableAndMasksCustomerInformation() {
        // Given a session containing customer information
        var sessionJSON = CheckoutTestHelpers.openSessionJSON
        sessionJSON["customer_email"] = "jenny@example.com"
        sessionJSON["presentment_currency"] = "gbp"
        sessionJSON["items"] = CheckoutTestHelpers.makeOneTimePriceCheckoutItems(currency: "gbp")
        let localCurrencyOption: [String: Any] = [
            "currency": "gbp",
            "amount": 800,
        ]
        sessionJSON["adaptive_pricing_info"] = [
            "local_currency_options": [localCurrencyOption],
            "integration_currency_option": [
                "amount": 1000,
                "currency": "usd",
            ],
        ]
        sessionJSON["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON()
        var session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON)
            .makePublicSession()
        session.localState.shippingAddress = .init(
            name: "Jenny Rosen",
            address: .init(
                country: "US",
                line1: "510 Townsend Street",
                city: "San Francisco",
                state: "CA",
                postalCode: "94103"
            )
        )
        session.localState.paymentOption = .init(
            image: UIImage(),
            label: "Visa",
            sublabel: "•••• 4242",
            billingDetails: .init(
                address: .init(
                    city: "San Francisco",
                    country: "US",
                    line1: "510 Townsend Street",
                    line2: nil,
                    postalCode: "94103",
                    state: "CA"
                ),
                email: "jenny@example.com",
                name: "Jenny Rosen",
                phone: "+14155550123"
            ),
            paymentMethodType: "card",
            mandateText: NSAttributedString(string: "Mandate text")
        )

        // When generating its debug description
        let description = session.debugDescription

        // Then it preserves useful context and masks customer information
        XCTAssertEqual(
            description,
            """
            CheckoutElementsController.Session {
              id: "cs_test_123"
              status: .open
              livemode: false
              businessName: nil
              currency: "usd"
              presentmentDetails: {
                presentmentCurrency: "gbp"
              }
              discountAmounts: []
              email: "j***y@example.com"
              minorUnitsAmountDivisor: 100
              paymentOption: {
                paymentMethodType: "card"
                label: "Visa"
                sublabel: <redacted>
                billingDetails: {
                  country: "US"
                }
                mandateText: <redacted>
              }
              shippingAddress: {
                country: "US"
              }
              orderSummaryItems: [
                [0] oneTimePrice {
                  key: "checkout_item_test"
                  items: [
                    [0] {
                      key: "checkout_item_inner_test"
                      quantity: 1
                      unitAmount: "£10.00"
                      unitAmountDecimal: "£10.00"
                      adjustableQuantity: nil
                      subtotal: "£10.00"
                      discount: "£0.00"
                      taxExclusive: "£0.00"
                      taxInclusive: "£0.00"
                      taxAmountCount: nil
                      total: "£10.00"
                    }
                  ]
                }
              ]
              taxStatus: nil
              taxAmountCount: 0
              totals: {
                subtotal: "£10.00"
                taxExclusive: "£0.00"
                taxInclusive: "£0.00"
                discount: "£0.00"
                total: "£10.00"
              }
            }
            """
        )
    }

    func testSessionDebugDescriptionRedactsLinkNickname() {
        // Given a Link payment option with a customer's bank account nickname
        let paymentOption = PaymentSheet.PaymentOption.link(option: .withPaymentDetails(
            brand: .link,
            account: PaymentSheetLinkAccount._testValue(email: "patrick@example.com", isRegistered: true),
            paymentDetails: LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.bankAccount],
            confirmationExtras: nil,
            shippingAddress: nil
        ))
        var session = CheckoutTestHelpers.makeOpenSession().makePublicSession()
        session.localState.paymentOption = .init(EmbeddedPaymentElement.PaymentOptionDisplayData(
            paymentOption: paymentOption, mandateText: nil, currency: "usd", iconStyle: .filled
        ))
        XCTAssertEqual(session.paymentOption?.sublabel, "Patrick's bank •••• 1234")

        // When describing the session, the nickname is redacted
        XCTAssertFalse(session.debugDescription.contains("Patrick"))
        XCTAssertTrue(session.debugDescription.contains("sublabel: <redacted>"))

        // Then payment methods without additional details still show nil
        session.localState.paymentOption = .init(EmbeddedPaymentElement.PaymentOptionDisplayData(
            paymentOption: .applePay, mandateText: nil, currency: "usd", iconStyle: .filled
        ))
        XCTAssertTrue(session.debugDescription.contains("sublabel: nil"))
    }

    func testSessionDebugDescription_includesEmptyTaxAmountCount() {
        // Given a session with empty tax amounts
        let session = CheckoutTestHelpers.makeOpenSession().makePublicSession()

        // Then its debug description reports zero tax amounts
        XCTAssertTrue(session.debugDescription.contains("taxAmountCount: 0"))
    }

    // MARK: - Session Hashable Tests

    func testSessionEqualityAndHashing_usePublicPropertiesOnly() {
        // Given two sessions decoded separately from the same response, so they have the same public
        // values but different internal state: different client secrets and elements session instances
        let session = CheckoutTestHelpers.makeOpenSession().makePublicSession(clientSecret: "cs_test_123_secret_a")
        let sameSession = CheckoutTestHelpers.makeOpenSession().makePublicSession(clientSecret: "cs_test_123_secret_b")
        XCTAssertFalse(session.elementsSession === sameSession.elementsSession)

        // Then they're equal and hash the same
        XCTAssertEqual(session, sameSession)
        XCTAssertEqual(session.hashValue, sameSession.hashValue)

        // When a public property backed by local state changes
        var changedSession = sameSession
        changedSession.localState.paymentOption = .init(EmbeddedPaymentElement.PaymentOptionDisplayData(
            paymentOption: .applePay, mandateText: nil, currency: "usd", iconStyle: .filled
        ))

        // Then the sessions are no longer equal
        XCTAssertNotEqual(session, changedSession)
    }

    // MARK: - Requires Shipping Address Tests

    func testRequiresShippingAddress_whenCountriesPresent() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["shipping_address_collection"] = ["allowed_countries": ["US", "CA"]]
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertTrue(session.requiresShippingAddress)
    }

    func testRequiresShippingAddress_whenNil() {
        let json = CheckoutTestHelpers.openSessionJSON
        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()
        XCTAssertFalse(session.requiresShippingAddress)
    }

    // MARK: - Full Session Decoding with Tax Amounts

    func testFullSessionDecodingWithTaxAmounts() {
        var json = CheckoutTestHelpers.openSessionJSON
        json["billing_address_collection"] = "required"
        json["shipping_address_collection"] = ["allowed_countries": ["US", "CA", "GB"]]
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            subtotal: 20000,
            taxExclusive: 1000,
            totalTaxAmounts: [
                [
                    "amount": 1000,
                    "inclusive": false,
                    "display_name": "Sales Tax",
                    "percentage": 5.0,
                ],
            ]
        )
        setOneTimePriceAmounts(
            in: &json,
            subtotal: 20000,
            taxExclusive: 1000,
            total: 21000
        )

        let session = try! CheckoutClientAPIResponse.decode(fromAPIResponse: json).makePublicSession()

        // Verify tax amounts
        XCTAssertEqual(session.taxAmounts?.count, 1)
        XCTAssertEqual(session.taxAmounts?.first?.minorUnitsAmount, 1000)
        XCTAssertEqual(session.taxAmounts?.first?.displayName, "Sales Tax")

        // Verify address collection settings
        XCTAssertEqual(session.billingAddressCollection, .required)
        XCTAssertTrue(session.requiresShippingAddress)
        XCTAssertEqual(session.allowedShippingCountries, ["US", "CA", "GB"])

        // Verify totals
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 20000)
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 21000)
        XCTAssertEqual(session.totals.taxExclusive.minorUnitsAmount, 1000)
    }

    // MARK: - commitSession Tests

    func testUpdateSessionEmitsSessionUpdates() async throws {
        // Given a Checkout with a session recorder
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let recorder = CheckoutEmissionRecorder(checkout)

        var updatedJSON = CheckoutTestHelpers.openSessionJSON
        updatedJSON["status"] = "complete"
        updatedJSON["payment_status"] = "paid"
        let confirmResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: updatedJSON)

        // When the confirmed session is committed
        checkout.commitSession(confirmResponse)

        // Then storing the session emits once, without updating elements
        XCTAssertEqual(checkout.session.status, .complete(.paid))
        XCTAssertEqual(recorder.sessions.count, 1)

        // Processing a terminal session does nothing and emits no additional session update
        checkout.updateForSessionChange()
        XCTAssertEqual(recorder.sessions.count, 1)
    }

    func testUpdateSessionCarriesOverAddressOverrides() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())

        // Set address overrides on the initial session
        let shippingUpdate = CheckoutElementsController.Session.ShippingAddress(
            name: "Jane Doe",
            address: .init(country: "US")
        )
        var sessionWithShippingAddress = checkout.session
        sessionWithShippingAddress.localState.shippingAddress = shippingUpdate
        checkout.dangerouslySetSessionDirectly(sessionWithShippingAddress)

        // Simulate a confirm response
        var updatedJSON = CheckoutTestHelpers.openSessionJSON
        updatedJSON["status"] = "complete"
        updatedJSON["payment_status"] = "paid"
        let confirmResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: updatedJSON)

        checkout.commitSession(confirmResponse)

        // Address overrides should be carried over to the new session
        XCTAssertEqual(checkout.session.shippingAddress?.name, "Jane Doe")
        XCTAssertEqual(checkout.session.shippingAddress?.address.country, "US")
    }

    func testUpdateSessionCarriesOverAndClearsLocalPaymentOption() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
        confirmParams.paymentMethodParams.card?.expMonth = NSNumber(value: 12)
        confirmParams.paymentMethodParams.card?.expYear = NSNumber(value: 2040)
        confirmParams.paymentMethodParams.card?.cvc = "123"
        confirmParams.setDefaultBillingDetailsIfNecessary(
            for: paymentElement.embeddedPaymentElement.configuration
        )
        paymentElement.embeddedPaymentElement._test_paymentOption = .new(confirmParams: confirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(
            embeddedPaymentElement: paymentElement.embeddedPaymentElement
        )

        var updatedJSON = CheckoutTestHelpers.openSessionJSON
        updatedJSON["status"] = "complete"
        let confirmResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: updatedJSON)

        checkout.commitSession(confirmResponse)

        XCTAssertEqual(checkout.session.paymentOption?.label, "Visa")
        XCTAssertEqual(checkout.session.paymentOption?.sublabel, "•••• 4242")
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card")

        try await checkout.clearPaymentOption()

        XCTAssertNil(checkout.session.paymentOption)
    }

    func testUpdateSessionCanBeCalledMultipleTimes() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let recorder = CheckoutEmissionRecorder(checkout)

        var firstResponse = CheckoutTestHelpers.openSessionJSON
        firstResponse["status"] = "complete"
        firstResponse["payment_status"] = "paid"
        let firstConfirm = try CheckoutClientAPIResponse.decode(fromAPIResponse: firstResponse)

        checkout.commitSession(firstConfirm)
        XCTAssertEqual(checkout.session.status, .complete(.paid))

        var secondResponse = CheckoutTestHelpers.openSessionJSON
        secondResponse["status"] = "open"
        let secondSession = try CheckoutClientAPIResponse.decode(fromAPIResponse: secondResponse)

        checkout.commitSession(secondSession)
        XCTAssertEqual(checkout.session.status, .open)
        XCTAssertEqual(recorder.sessions.count, 2)
    }

    // MARK: - State Convenience Tests

    func testSessionAvailableAfterInit() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        XCTAssertEqual(checkout.session.status, .open)
    }

    func testIsLoadingFalseAfterInit() async throws {
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        XCTAssertFalse(checkout.isUpdating)
    }

    // MARK: - Confirmation Result Tests

    func testMapCompletedConfirmationResultUsesResponsePaymentStatus() async throws {
        // Given a completed Checkout Session response
        var responseJSON = CheckoutTestHelpers.openSessionJSON
        responseJSON["status"] = "complete"
        responseJSON["payment_status"] = "paid"
        let response = try CheckoutClientAPIResponse.decode(fromAPIResponse: responseJSON)

        // When the internal result is mapped to the public result
        let result = CheckoutElementsController.mapConfirmationResult(.completed(response))

        // Then success preserves the Checkout Session payment status
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Expected confirmation to complete")
        }
        XCTAssertEqual(paymentStatus, .paid)
    }

    func testMapCanceledConfirmationResult() async throws {
        // When the internal result is mapped to the public result
        let result = CheckoutElementsController.mapConfirmationResult(.canceled())

        // Then cancellation is preserved
        guard case .canceled = result else {
            return XCTFail("Expected confirmation to be canceled")
        }
    }

    // MARK: - updatePaymentMethod Parameter Encoding Tests

    func testUpdatePaymentMethodParameters_expiryOnly() {
        let params = STPAPIClient.updatePaymentMethodParameters(
            paymentMethodId: "pm_123",
            billingDetails: nil,
            expiryDetails: CheckoutElementsController.PaymentMethodExpiryDetails(expMonth: 12, expYear: 2028)
        )

        XCTAssertEqual(params["payment_method_to_update[payment_method_id]"] as? String, "pm_123")
        XCTAssertEqual(params["payment_method_to_update[expiry_details][exp_month]"] as? Int, 12)
        XCTAssertEqual(params["payment_method_to_update[expiry_details][exp_year]"] as? Int, 2028)
        XCTAssertNil(params["payment_method_to_update[billing_details][name]"])
        XCTAssertEqual(params.count, 3)
    }

    func testUpdatePaymentMethodParameters_billingDetailsOnly() {
        let billing = CheckoutElementsController.PaymentMethodBillingDetails(
            name: "Jane Doe",
            email: "jane@example.com",
            phone: "+15551234567",
            address: CheckoutElementsController.PaymentMethodBillingAddress(
                line1: "123 Main St",
                line2: "Apt 4",
                city: "San Francisco",
                state: "CA",
                postalCode: "94105",
                country: "US"
            )
        )
        let params = STPAPIClient.updatePaymentMethodParameters(
            paymentMethodId: "pm_456",
            billingDetails: billing,
            expiryDetails: nil
        )

        XCTAssertEqual(params["payment_method_to_update[payment_method_id]"] as? String, "pm_456")
        XCTAssertEqual(params["payment_method_to_update[billing_details][name]"] as? String, "Jane Doe")
        XCTAssertEqual(params["payment_method_to_update[billing_details][email]"] as? String, "jane@example.com")
        XCTAssertEqual(params["payment_method_to_update[billing_details][phone]"] as? String, "+15551234567")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][line1]"] as? String, "123 Main St")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][line2]"] as? String, "Apt 4")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][city]"] as? String, "San Francisco")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][state]"] as? String, "CA")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][postal_code]"] as? String, "94105")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][country]"] as? String, "US")
        XCTAssertNil(params["payment_method_to_update[expiry_details][exp_month]"])
        XCTAssertEqual(params.count, 10)
    }

    func testUpdatePaymentMethodParameters_billingAndExpiry() {
        let billing = CheckoutElementsController.PaymentMethodBillingDetails(
            name: "John Smith",
            address: nil
        )
        let expiry = CheckoutElementsController.PaymentMethodExpiryDetails(expMonth: 3, expYear: 2026)
        let params = STPAPIClient.updatePaymentMethodParameters(
            paymentMethodId: "pm_789",
            billingDetails: billing,
            expiryDetails: expiry
        )

        XCTAssertEqual(params["payment_method_to_update[payment_method_id]"] as? String, "pm_789")
        XCTAssertEqual(params["payment_method_to_update[billing_details][name]"] as? String, "John Smith")
        XCTAssertEqual(params["payment_method_to_update[expiry_details][exp_month]"] as? Int, 3)
        XCTAssertEqual(params["payment_method_to_update[expiry_details][exp_year]"] as? Int, 2026)
        XCTAssertNil(params["payment_method_to_update[billing_details][email]"])
        XCTAssertNil(params["payment_method_to_update[billing_details][address][line1]"])
        XCTAssertEqual(params.count, 4)
    }

    func testUpdatePaymentMethodParameters_partialBillingAddress() {
        let billing = CheckoutElementsController.PaymentMethodBillingDetails(
            address: CheckoutElementsController.PaymentMethodBillingAddress(
                postalCode: "94105",
                country: "US"
            )
        )
        let params = STPAPIClient.updatePaymentMethodParameters(
            paymentMethodId: "pm_abc",
            billingDetails: billing,
            expiryDetails: nil
        )

        XCTAssertEqual(params["payment_method_to_update[payment_method_id]"] as? String, "pm_abc")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][postal_code]"] as? String, "94105")
        XCTAssertEqual(params["payment_method_to_update[billing_details][address][country]"] as? String, "US")
        XCTAssertNil(params["payment_method_to_update[billing_details][name]"])
        XCTAssertNil(params["payment_method_to_update[billing_details][address][line1]"])
        XCTAssertNil(params["payment_method_to_update[billing_details][address][city]"])
        XCTAssertEqual(params.count, 3)
    }

    private func makeCheckoutWithShippingTax(
        updateStatusCode: @escaping (_ requestNumber: Int) -> Int32 = { _ in 200 }
    ) async throws -> (
        CheckoutElementsController,
        CheckoutElementsController.Session.ShippingAddress,
        CheckoutSessionRequestRecorder
    ) {
        var json = CheckoutTestHelpers.openSessionJSON
        json["automatic_tax"] = [
            "enabled": true,
            "status": "requires_address",
            "address_source": "shipping",
        ]
        let requestRecorder = CheckoutSessionRequestRecorder()
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: "cs_test_123",
            requestRecorder: requestRecorder,
            sessionJSON: { json },
            updateStatusCode: updateStatusCode
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let shippingAddress = CheckoutElementsController.Session.ShippingAddress(
            name: "John Smith",
            address: .init(
                country: "US",
                line1: "456 Oak Ave",
                city: "Los Angeles",
                state: "CA",
                postalCode: "90001"
            )
        )
        var sessionWithShippingAddress = checkout.session
        sessionWithShippingAddress.localState.shippingAddress = shippingAddress
        checkout.dangerouslySetSessionDirectly(sessionWithShippingAddress)
        return (checkout, shippingAddress, requestRecorder)
    }

    private func makeCheckoutForPromotionCodeUpdate(
        initialSessionJSON: [AnyHashable: Any],
        updatedSessionJSON: [AnyHashable: Any],
        updateStatusCode: Int32 = 200
    ) async throws -> (CheckoutElementsController, CheckoutSessionRequestRecorder) {
        let requestRecorder = CheckoutSessionRequestRecorder()
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: "cs_test_123",
            requestRecorder: requestRecorder,
            sessionJSON: {
                requestRecorder.requests.last?.kind == .updateSession
                    ? updatedSessionJSON
                    : initialSessionJSON
            },
            updateStatusCode: { _ in updateStatusCode }
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        return (try await CheckoutElementsController(configuration: configuration), requestRecorder)
    }

    private func sessionJSONWithPromotionCode(_ promotionCode: String) -> [AnyHashable: Any] {
        var json = CheckoutTestHelpers.openSessionJSON
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(
            subtotal: 1000,
            total: 750,
            totalDiscountAmounts: [
                [
                    "amount": 250,
                    "display_name": promotionCode,
                    "promotion_code": promotionCode,
                    "percent_off": 25.0,
                ],
            ]
        )
        setOneTimePriceAmounts(
            in: &json,
            subtotal: 1000,
            taxExclusive: 0,
            total: 750
        )
        return json
    }

    private func setOneTimePriceAmounts(
        in json: inout [AnyHashable: Any],
        subtotal: Int,
        taxExclusive: Int,
        taxInclusive: Int = 0,
        total: Int
    ) {
        var checkoutItems = json["items"] as! [[String: Any]]
        var checkoutItem = checkoutItems[0]
        var oneTimePrice = checkoutItem["one_time_price"] as! [String: Any]
        var items = oneTimePrice["items"] as! [[String: Any]]
        var item = items[0]
        var amountDetails = item["amount_details"] as! [String: Any]
        amountDetails["subtotal"] = subtotal
        amountDetails["tax_exclusive"] = taxExclusive
        amountDetails["tax_inclusive"] = taxInclusive
        amountDetails["total"] = total
        item["amount_details"] = amountDetails
        items[0] = item
        oneTimePrice["items"] = items
        oneTimePrice["subtotal"] = subtotal
        oneTimePrice["total"] = total
        checkoutItem["one_time_price"] = oneTimePrice
        checkoutItems[0] = checkoutItem
        json["items"] = checkoutItems
    }

    // MARK: - SessionUpdate

    func testPromotionCodeUpdateParameters() {
        // Then apply sends the operation, the code, and the captcha token when there is one
        XCTAssertEqual(
            CheckoutElementsController.SessionUpdate
                .applyPromotionCode(code: "SAVE25", passiveCaptchaToken: "captcha_token").parameters as? [String: String],
            [
                "promotion_code[operation]": "apply",
                "promotion_code[code]": "SAVE25",
                "promotion_code[passive_captcha_token]": "captcha_token",
            ]
        )
        // ...omits the token when the session has no passive captcha or the token couldn't be minted
        XCTAssertEqual(
            CheckoutElementsController.SessionUpdate
                .applyPromotionCode(code: "SAVE25", passiveCaptchaToken: nil).parameters as? [String: String],
            ["promotion_code[operation]": "apply", "promotion_code[code]": "SAVE25"]
        )
        // ...and remove sends only the operation, because the server rejects a code or token on remove
        XCTAssertEqual(
            CheckoutElementsController.SessionUpdate.removePromotionCode.parameters as? [String: String],
            ["promotion_code[operation]": "remove"]
        )
    }

    func testSetTaxRegionOmitsEmptyAndNilAddressFields() {
        // Given an address that mixes populated, empty-string, and nil optional fields,
        // such as a customer who left the apartment (line2) field blank.
        let address = CheckoutElementsController.Address(
            country: "US",
            line1: "510 Townsend St",
            line2: "",
            city: nil,
            state: "CA",
            postalCode: "94103"
        )

        // When building the tax region update that gets sent to the server.
        let parameters = CheckoutElementsController.SessionUpdate.setTaxRegion(address).parameters

        // Then empty-string and nil fields are omitted, so the server doesn't reject the
        // update with parameter_invalid_empty, matching how the SDK's other address sources
        // already treat empty fields as absent.
        XCTAssertNil(parameters["tax_region[line2]"])
        XCTAssertNil(parameters["tax_region[city]"])
        // ...and the populated fields are sent unchanged.
        XCTAssertEqual(parameters["tax_region[country]"] as? String, "US")
        XCTAssertEqual(parameters["tax_region[line1]"] as? String, "510 Townsend St")
        XCTAssertEqual(parameters["tax_region[state]"] as? String, "CA")
        XCTAssertEqual(parameters["tax_region[postal_code]"] as? String, "94103")
    }

}

private func currencySelectorInitEvents(in analyticsClient: STPAnalyticsClient) -> [[String: Any]] {
    analyticsClient._testLogHistory.filter {
        $0["event"] as? String == STPAnalyticEvent.adaptivePricingCurrencySelectorInit.rawValue
    }
}
