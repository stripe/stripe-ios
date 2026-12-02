//
//  CheckoutUpdateEmailWhitespaceTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
import PassKit
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

extension CheckoutTests {

    /// An email with surrounding whitespace (for example the trailing space QuickType adds) should be
    /// trimmed by `updateEmail`, so the session, /confirm, and the payment all use the clean address.
    /// Android trims and validates here, and the React Native API, which calls this method on iOS,
    /// promises that leading and trailing whitespace is trimmed.
    func testLivePaddedUpdateEmailIsTrimmedAndCardConfirmCompletes() async throws {
        // Talk to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live card-only guest Checkout Session with no server email
        let (checkout, rootViewController) = try await makeEmailWhitespaceCheckout()
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertNil(checkout.session.serverEmail, "Precondition: the session has no server email")
        XCTAssertNil(checkout.session.email, "Precondition: the session has no email")

        // When the merchant passes the email field's text with surrounding whitespace
        let trimmedEmail = "checkout-email-trim@example.com"
        let paddedEmail = "  \(trimmedEmail) "
        try await checkout.updateEmail(paddedEmail)
        XCTAssertNotNil(checkout.session.localState.email, "Precondition: updateEmail stored a local email")

        // Then the session's email is trimmed
        XCTAssertEqual(
            checkout.session.email,
            trimmedEmail,
            "updateEmail kept the surrounding whitespace: session.email is \"\(checkout.session.email ?? "nil")\""
        )

        // When the customer enters a card without a billing email
        let cardConfirmParams = selectCardForEmailWhitespaceTest(on: checkout)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card", "Precondition: card is selected")
        // ...so the session email reaches /confirm only through collected_information
        XCTAssertNil(
            cardConfirmParams.paymentMethodParams.billingDetails?.email,
            "Precondition: the card has no billing email"
        )

        // ...and the /confirm request bodies are recorded as they're sent. Returning false lets
        // every request go to the live backend.
        let sessionID = checkout.session.id
        let confirmBodies = EmailWhitespaceConfirmBodies()
        stub { request in
            if request.httpMethod == "POST",
               request.url?.path == "/v1/checkout_client/\(sessionID)/confirm",
               // Read the copy of the body that OHHTTPStubs keeps, so the request's stream isn't consumed
               let body = request.ohhttpStubs_httpBody.flatMap({ String(data: $0, encoding: .utf8) }) {
                confirmBodies.append(body)
            }
            return false
        } response: { _ in
            HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorUnknown))
        }

        // ...and the merchant confirms
        let result = await checkout.confirm(from: rootViewController)

        // Then /confirm sent the trimmed email
        let bodies = confirmBodies.all
        XCTAssertEqual(bodies.count, 1, "Precondition: the controller sent one /confirm request, got \(bodies)")
        let sentEmail = Self.emailWhitespaceFormParameters(bodies.first ?? "")["collected_information[email]"]
        XCTAssertEqual(
            sentEmail,
            trimmedEmail,
            "/confirm sent collected_information[email] as \"\(sentEmail ?? "nil")\" instead of the trimmed email"
        )
        // ...and the card payment completed
        switch result {
        case .completed(let paymentStatus):
            XCTAssertEqual(paymentStatus, .paid)
            XCTAssertEqual(checkout.session.status, .complete(.paid))
        case .failed(let error):
            XCTFail(
                "The card payment failed because of the untrimmed email. /confirm returned error code "
                + "\(error._stp_error_code ?? "nil"): \(error)"
            )
        case .canceled:
            XCTFail("Expected the card payment to complete, but confirmation was canceled")
        }
    }

    /// A blank email, such as the text of a cleared email field, isn't an email. It should clear the
    /// session's email (or be rejected, as on Android) so Apple Pay still asks the customer for one.
    func testLiveBlankUpdateEmailKeepsApplePayAskingForEmail() async throws {
        // Talk to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live card-only guest Checkout Session with no server email
        let (checkout, _) = try await makeEmailWhitespaceCheckout()
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertNil(checkout.session.serverEmail, "Precondition: the session has no server email")
        XCTAssertNil(checkout.session.email, "Precondition: the session has no email")
        // ...and Apple Pay asks for an email while the session has none
        let applePayParameters = CheckoutElementsController.ApplePayConfirmationParameters.makeMock(
            apiClient: checkout.apiClient
        )
        let requestBeforeUpdate = CheckoutApplePayContext.makePaymentRequest(
            checkoutSession: checkout.session,
            applePayConfirmationParameters: applePayParameters
        )
        XCTAssertTrue(
            requestBeforeUpdate.requiredShippingContactFields.contains(.emailAddress),
            "Precondition: Apple Pay asks for an email while the session has none"
        )

        // When the merchant passes the text of a cleared email field
        do {
            try await checkout.updateEmail("")
        } catch {
            // Rejecting a blank email, as Android does, is also acceptable. What matters is that the
            // session doesn't treat it as an email.
        }

        // Then the session still has no email
        XCTAssertNil(
            checkout.session.email,
            "updateEmail(\"\") stored a blank email, so session.email is \"\(checkout.session.email ?? "nil")\" instead of nil"
        )
        // ...and Apple Pay still asks the customer for an email
        let requestAfterUpdate = CheckoutApplePayContext.makePaymentRequest(
            checkoutSession: checkout.session,
            applePayConfirmationParameters: applePayParameters
        )
        XCTAssertTrue(
            requestAfterUpdate.requiredShippingContactFields.contains(.emailAddress),
            "After updateEmail(\"\"), Apple Pay no longer asks the customer for an email, although the session has no usable email"
        )
    }

    // MARK: - Helpers

    /// Creates a live card-only guest Checkout Session without an email, loads it into a controller
    /// with Payment Element, and returns the controller and a view controller in a key window.
    private func makeEmailWhitespaceCheckout() async throws -> (CheckoutElementsController, UIViewController) {
        // Passive captcha needs a key window for its web view, so make one before loading. It's
        // hidden when the test ends.
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        let rootViewController = UIViewController()
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        // updateEmail looks the email up in Link, which replaces the shared Link account, so put the
        // previous account back when the test ends
        let previousLinkAccount = LinkAccountContext.shared.account
        addTeardownBlock { @MainActor in
            LinkAccountContext.shared.account = previousLinkAccount
        }

        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["card"],
            merchantCountry: "us",
            returnURL: "stripe-ios-test://checkout-return"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.paymentElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        return (checkout, rootViewController)
    }

    /// Selects a new test card in the Payment Element, as if the customer had filled in the card form,
    /// and returns the card's confirm params.
    private func selectCardForEmailWhitespaceTest(on checkout: CheckoutElementsController) -> IntentConfirmParams {
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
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
        return confirmParams
    }

    /// Decodes a form-encoded request body into its parameters, keyed by their decoded names.
    private static func emailWhitespaceFormParameters(_ body: String) -> [String: String] {
        // Split the body into name=value pairs and percent-decode each side. The body leaves
        // brackets unescaped, which URLComponents would re-escape.
        var parameters: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
            parameters[name] = value
        }
        return parameters
    }
}

/// The /confirm request bodies a test has seen. OHHTTPStubs checks requests off the main thread, so
/// access is locked.
private final class EmailWhitespaceConfirmBodies: @unchecked Sendable {

    private let lock = NSLock()
    private var bodies: [String] = []

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }

    func append(_ body: String) {
        lock.lock()
        defer { lock.unlock() }
        bodies.append(body)
    }
}
