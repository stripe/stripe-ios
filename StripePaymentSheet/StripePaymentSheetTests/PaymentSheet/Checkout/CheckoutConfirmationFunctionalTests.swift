//
//  CheckoutConfirmationFunctionalTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

@MainActor
final class CheckoutConfirmationFunctionalTests: STPNetworkStubbingTestCase {
    func test_confirm_zero_amount_with_no_payment_method_and_checkout_session_customer_email_completes_without_intent() async throws {
        // Given a $0 Checkout Session with a server email and no selected payment method
        let checkout = try await makeCheckout(
            amount: 0,
            serverEmailSource: .checkoutSession("test@example.com"),
            localDefaultEmail: nil
        )
        XCTAssertNil(checkout.session.paymentOption)

        // When the coordinator confirms the Checkout Session
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation completes without creating an Intent
        assertCompleted(result)
        XCTAssertEqual(checkout.session.status, .complete(.noPaymentRequired))
        XCTAssertEqual(checkout.session.paymentStatus, .noPaymentRequired)
    }

    func test_confirm_zero_amount_with_card_and_local_email_completes_with_setup_intent() async throws {
        // Given a $0 Checkout Session with a local email and a selected card
        let checkout = try await makeCheckout(
            amount: 0,
            serverEmailSource: nil,
            localDefaultEmail: "test@example.com"
        )
        selectCard(on: checkout)

        // When the coordinator confirms the Checkout Session
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation creates and completes a SetupIntent
        assertCompleted(result)
        XCTAssertEqual(checkout.session.status, .complete(.noPaymentRequired))
    }

    func test_confirm_with_card_and_checkout_session_customer_email_completes_with_payment_intent() async throws {
        // Given a Checkout Session with customer_email and a selected card without a billing email
        let checkout = try await makeCheckout(
            amount: 1_000,
            serverEmailSource: .checkoutSession("test@example.com"),
            localDefaultEmail: nil
        )
        selectCard(on: checkout)
        // ...and passive captcha on, so the recorded /confirm only matches with a top-level passive_captcha_token
        XCTAssertNotNil(checkout.session.elementsSession.passiveCaptchaData)

        // When the coordinator confirms the Checkout Session
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation creates and completes a PaymentIntent
        assertCompleted(result, paymentStatus: .paid)
        XCTAssertEqual(checkout.session.status, .complete(.paid))
    }

    func test_confirm_with_card_and_customer_object_email_completes_with_payment_intent() async throws {
        // Given a Checkout Session with Customer.email and a selected card without a billing email
        let checkout = try await makeCheckout(
            amount: 1_000,
            serverEmailSource: .customer("test@example.com"),
            localDefaultEmail: nil
        )
        selectCard(on: checkout)

        // When the coordinator confirms the Checkout Session
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation creates and completes a PaymentIntent
        assertCompleted(result, paymentStatus: .paid)
        XCTAssertEqual(checkout.session.status, .complete(.paid))
    }

    func test_confirm_with_declined_card_allows_retry_with_valid_card() async throws {
        // Given a Checkout Session with a card that will be declined
        let checkout = try await makeCheckout(
            amount: 1_000,
            serverEmailSource: .checkoutSession("test@example.com"),
            localDefaultEmail: nil
        )
        selectCard(on: checkout, cardNumber: "4000000000000002")

        // When confirming with payment method data
        let result = await checkout.confirm(from: UIViewController())

        // Then the decline is returned and the session remains open for another attempt
        guard case .failed(let error) = result else {
            return XCTFail("Expected a card decline, got \(result)")
        }
        XCTAssertEqual(error._stp_error_code, "card_declined")
        XCTAssertEqual(checkout.session.status, .open)

        // When selecting a valid card and retrying on the same controller and session
        let sessionID = checkout.session.id
        selectCard(on: checkout)
        let retryResult = await checkout.confirm(from: UIViewController())

        // Then the retry succeeds and completes the original session
        assertCompleted(retryResult, paymentStatus: .paid)
        XCTAssertEqual(checkout.session.id, sessionID)
        XCTAssertEqual(checkout.session.status, .complete(.paid))
    }

    func test_confirm_with_sepa_debit_and_different_payment_method_email_completes_with_payment_intent() async throws {
        try skipIfReachingTestBackends("Disabled: DE test key was deleted after the playground key leak (MOBILESDK-5218)")
        // Given a Checkout Session with customer_email and a SEPA Debit form requiring a different email
        var defaultBillingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        defaultBillingDetails.name = "Jenny Rosen"
        defaultBillingDetails.address = .init(
            country: "DE",
            line1: "Invalidenstraße 117",
            city: "Berlin",
            postalCode: "10115"
        )
        let checkout = try await makeCheckout(
            amount: 1_000,
            serverEmailSource: .checkoutSession("checkout@example.com"),
            localDefaultEmail: nil,
            types: ["sepa_debit"],
            currency: "eur",
            merchantCountry: "de",
            defaultBillingDetails: defaultBillingDetails
        )
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        let presentingViewController = UIViewController()
        embeddedPaymentElement.presentingViewController = presentingViewController
        let sepaDebitRow = try XCTUnwrap(
            embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first {
                $0.type == .new(paymentMethodType: .stripe(.SEPADebit))
            }
        )
        embeddedPaymentElement.embeddedPaymentMethodsView.didTap(rowButton: sepaDebitRow)
        let form = try XCTUnwrap(embeddedPaymentElement.formCache[.stripe(.SEPADebit)])
        form.getTextFieldElement("Full name").setText("Jenny Rosen")
        form.getTextFieldElement("Email").setText("payment-method@example.com")
        form.getTextFieldElement("IBAN").setText("DE89370400440532013000")
        sendEventToSubviews(.viewDidAppear, from: form.view)
        guard form.validationState.isValid else {
            return XCTFail("Expected the completed SEPA Debit form to be valid")
        }
        try XCTUnwrap(embeddedPaymentElement.selectedFormViewController).didTapPrimaryButton()
        try await waitUntil {
            checkout.session.paymentOption != nil
        }
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "sepa_debit")
        XCTAssertEqual(
            checkout.session.paymentOption?.billingDetails?.email,
            "payment-method@example.com"
        )

        // When the coordinator confirms the Checkout Session
        let result = await checkout.confirm(from: UIViewController())

        // Then confirmation creates and completes a PaymentIntent
        assertCompleted(result, paymentStatus: .unpaid)
        XCTAssertEqual(checkout.session.status, .complete(.unpaid))
    }

    private func makeCheckout(
        amount: Int,
        serverEmailSource: ServerEmailSource?,
        localDefaultEmail: String?,
        types: [String] = ["card"],
        currency: String = "usd",
        merchantCountry: String = "us",
        defaultBillingDetails: CheckoutElementsController.Configuration.Defaults.BillingDetails? = nil
    ) async throws -> CheckoutElementsController {
        var customerEmail: String?
        var customerID: String?
        switch serverEmailSource {
        case .checkoutSession(let email):
            customerEmail = email
        case .customer(let email):
            customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
                email: email,
                merchantCountry: merchantCountry
            )
        case nil:
            break
        }
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: types,
            currency: currency,
            amount: amount,
            merchantCountry: merchantCountry,
            customerID: customerID,
            returnURL: "stripe-ios-test://checkout-return",
            customerEmail: customerEmail
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)
        configuration.defaults.email = localDefaultEmail
        configuration.defaults.billingDetails = defaultBillingDetails
        configuration.paymentElement = .init()
        makeKeyWindow()
        return try await CheckoutElementsController(configuration: configuration)
    }

    /// Passive hCaptcha needs a key window in the app's scene for its web view, or confirmation sends no token.
    private func makeKeyWindow() {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
    }

    private func selectCard(on checkout: CheckoutElementsController, cardNumber: String = "4242424242424242") {
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = cardNumber
        confirmParams.paymentMethodParams.card?.expMonth = 12
        confirmParams.paymentMethodParams.card?.expYear = 2040
        confirmParams.paymentMethodParams.card?.cvc = "123"
        confirmParams.setDefaultBillingDetailsIfNecessary(
            for: paymentElement.embeddedPaymentElement.configuration
        )
        paymentElement.embeddedPaymentElement._test_paymentOption = .new(confirmParams: confirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(
            embeddedPaymentElement: paymentElement.embeddedPaymentElement
        )
        XCTAssertNil(confirmParams.paymentMethodParams.billingDetails?.email)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card")
    }

    private func assertCompleted(
        _ result: CheckoutElementsController.ConfirmResult,
        paymentStatus expectedPaymentStatus: CheckoutElementsController.Session.Status.PaymentStatus = .noPaymentRequired,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Expected confirmation to complete, got \(result)", file: file, line: line)
        }
        XCTAssertEqual(paymentStatus, expectedPaymentStatus, file: file, line: line)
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
                throw CheckoutConfirmationFunctionalTestTimeoutError()
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    private enum ServerEmailSource {
        case checkoutSession(String)
        case customer(String)
    }
}

private struct CheckoutConfirmationFunctionalTestTimeoutError: Error {}
