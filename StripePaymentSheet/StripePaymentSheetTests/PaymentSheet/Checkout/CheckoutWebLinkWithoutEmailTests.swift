//
//  CheckoutWebLinkWithoutEmailTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

extension CheckoutTests {

    func testLiveWebLinkPaymentMethodCompletesGuestCheckoutWithoutEmail() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given web Link, whatever the merchant's attestation setting
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = false
        addTeardownBlock { @MainActor in
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = nil
        }

        // ...and a live guest, card-only USD Checkout Session with no customer_email and no Customer
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["card"],
            amount: 1_000,
            returnURL: "stripe-ios-test://checkout-return"
        )
        let apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)

        // ...and a key window, which passive captcha's web view needs
        let window = makeWebLinkWithoutEmailKeyWindow()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }

        // ...and Payment Element plus Express Checkout Element, with Link display left at automatic and no defaults.email
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = apiClient
        configuration.merchantDisplayName = "Checkout E2E"
        configuration.paymentElement = PaymentElement.Configuration()
        configuration.expressCheckoutElement = ExpressCheckoutElement.Configuration(completion: { _ in })
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let paymentElement = checkout.getPaymentElement()
        let embeddedPaymentElement = paymentElement.embeddedPaymentElement

        // ...precondition: the live session is open and Checkout has no email from the server or the merchant
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertNil(checkout.session.email, "Precondition: the session has no email")
        XCTAssertNil(checkout.session.localState.email, "Precondition: the merchant has not set an email")
        XCTAssertNil(configuration.defaults.email, "Precondition: defaults.email is not set")
        // ...precondition: the session is in Link passthrough mode and the device uses web Link
        XCTAssertTrue(
            checkout.session.elementsSession.linkPassthroughModeEnabled,
            "Precondition: the card-only guest session uses Link passthrough mode"
        )
        XCTAssertFalse(
            deviceCanUseNativeLink(elementsSession: checkout.session.elementsSession, configuration: embeddedPaymentElement.configuration),
            "Precondition: Link uses the web flow"
        )
        // ...precondition: both elements offer Link without an email
        XCTAssertTrue(
            checkout.session.availableExpressCheckoutPaymentMethods.contains(.link),
            "Precondition: Express Checkout offers Link, got \(checkout.session.availableExpressCheckoutPaymentMethods)"
        )
        XCTAssertTrue(
            embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.contains { $0.type == .link },
            "Precondition: Payment Element shows a Link row, got \(embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.map(\.type))"
        )
        // ...precondition: the server needs an email for this session, so a plain card without one is rejected
        let cardConfirmParams = IntentConfirmParams(type: .stripe(.card))
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2040
        cardParams.cvc = "123"
        cardConfirmParams.paymentMethodParams.card = cardParams
        embeddedPaymentElement._test_paymentOption = .new(confirmParams: cardConfirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(embeddedPaymentElement: embeddedPaymentElement)
        let cardResult = await checkout.confirm(from: UIViewController())
        guard case .failed(let cardError) = cardResult else {
            return XCTFail("Precondition: expected a plain card without an email to be rejected, got \(cardResult)")
        }
        XCTAssertEqual(cardError._stp_error_code, "checkout_email_missing", "Precondition: the card is rejected for its missing email")
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session stays open after the rejected card")

        // When a new Link consumer saves a card, the way the web Link popup does before handing back a PaymentMethod
        let consumerEmail = "mobile-payments-sdk-ci+\(UUID().uuidString)@stripe.com"
        let consumerSession = try await signUpWebLinkWithoutEmailConsumer(email: consumerEmail, apiClient: apiClient)
        let paymentDetails = try await createWebLinkWithoutEmailCardDetails(consumerSession: consumerSession, apiClient: apiClient)

        // ...and shares it with the merchant, which is the share call web Link makes in passthrough mode
        let sharedPaymentMethod = try await shareWebLinkWithoutEmailPaymentDetails(
            paymentDetails,
            consumerSession: consumerSession,
            apiClient: apiClient
        )
        XCTAssertEqual(sharedPaymentMethod.type, .card, "Passthrough mode shares a card PaymentMethod")
        // ...and the shared PaymentMethod carries the Link account's email as its billing email
        XCTAssertEqual(
            sharedPaymentMethod.billingDetails?.email,
            consumerEmail.lowercased(),
            "The Link-shared PaymentMethod should carry the Link account's email"
        )

        // ...and web Link's result is handed to Checkout through Payment Element
        embeddedPaymentElement._test_paymentOption = .link(
            option: .withPaymentMethod(brand: .link, paymentMethod: sharedPaymentMethod)
        )
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(embeddedPaymentElement: embeddedPaymentElement)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "link", "Precondition: Checkout has the Link payment option")
        XCTAssertNil(checkout.session.email, "Precondition: Checkout still has no email before confirming")

        // ...and the merchant confirms from its own Buy button
        let result = await checkout.confirm(from: UIViewController())

        // Then the guest session completes as paid with only the Link PaymentMethod's billing email
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Expected web Link confirmation without a checkout email to complete, got \(result)")
        }
        XCTAssertEqual(paymentStatus, .paid)
        XCTAssertEqual(checkout.session.status, .complete(.paid))
    }

    /// Signs up a new Link consumer for the merchant's publishable key.
    private func signUpWebLinkWithoutEmailConsumer(email: String, apiClient: STPAPIClient) async throws -> ConsumerSession {
        let response = try await withCheckedThrowingContinuation { continuation in
            ConsumerSession.signUp(
                email: email,
                phoneNumber: "+13105551234",
                legalName: nil,
                countryCode: "US",
                consentAction: PaymentSheetLinkAccount.ConsentAction.checkbox_v0.rawValue,
                useMobileEndpoints: false,
                canSyncAttestationState: false,
                with: apiClient
            ) { result in
                continuation.resume(with: result)
            }
        }
        return response.consumerSession
    }

    /// Saves a Visa test card to the consumer's Link account, without a billing email on the card.
    private func createWebLinkWithoutEmailCardDetails(
        consumerSession: ConsumerSession,
        apiClient: STPAPIClient
    ) async throws -> ConsumerPaymentDetails {
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2040
        cardParams.cvc = "123"

        let address = STPPaymentMethodAddress()
        address.country = "US"
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.address = address

        let paymentMethodParams = STPPaymentMethodParams(card: cardParams, billingDetails: billingDetails, metadata: nil)
        return try await withCheckedThrowingContinuation { continuation in
            consumerSession.createPaymentDetails(paymentMethodParams: paymentMethodParams, with: apiClient) { result in
                continuation.resume(with: result)
            }
        }
    }

    /// Shares the consumer's saved card with the merchant as a card PaymentMethod.
    private func shareWebLinkWithoutEmailPaymentDetails(
        _ paymentDetails: ConsumerPaymentDetails,
        consumerSession: ConsumerSession,
        apiClient: STPAPIClient
    ) async throws -> STPPaymentMethod {
        let response = try await withCheckedThrowingContinuation { continuation in
            consumerSession.sharePaymentDetails(
                with: apiClient,
                id: paymentDetails.stripeID,
                cvc: "123",
                allowRedisplay: nil,
                expectedPaymentMethodType: "card",
                billingPhoneNumber: nil,
                clientAttributionMetadata: nil
            ) { result in
                continuation.resume(with: result)
            }
        }
        return response.paymentMethod
    }

    /// Makes a key window in the app's scene so passive captcha's web view works.
    private func makeWebLinkWithoutEmailKeyWindow() -> UIWindow {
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
}
