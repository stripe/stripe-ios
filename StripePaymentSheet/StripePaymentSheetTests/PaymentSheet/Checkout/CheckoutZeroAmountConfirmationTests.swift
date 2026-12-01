//
//  CheckoutZeroAmountConfirmationTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

extension CheckoutTests {

    /// A $0 Checkout Session that has an email can be confirmed while no payment method is
    /// selected. The controller confirms it without a payment method, and the session completes
    /// with no payment required.
    func testLiveZeroAmountConfirmWithoutPaymentMethodCompletes() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a card-only $0 guest Checkout Session with a server email
        let email = "checkout-e2e@example.com"
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["card"],
            amount: 0,
            merchantCountry: "us",
            returnURL: "stripe-ios-test://checkout-return",
            customerEmail: email
        )
        // ...and a controller with Payment Element. No Apple Pay merchant ID is set, so Apple Pay
        // can't be preselected.
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.paymentElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        // ...and a key window to present from, which is hidden when the test ends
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

        // Then, as preconditions, the session is open, totals $0 and needs no payment
        XCTAssertEqual(checkout.session.status, .open, "Precondition: session status")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 0, "Precondition: session total")
        XCTAssertEqual(checkout.session.paymentStatus, .noPaymentRequired, "Precondition: session payment status")
        // ...and it has the server email
        XCTAssertEqual(checkout.session.email, email, "Precondition: session email")
        // ...and no payment option is selected
        XCTAssertNil(checkout.session.paymentOption, "Precondition: no payment option is selected")

        // ...and the /confirm request bodies are recorded as they're sent. Returning false lets
        // every request go to the live backend.
        let sessionID = checkout.session.id
        let confirmBodies = ConfirmRequestBodies()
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

        // When the merchant confirms without the customer selecting anything
        let result = await checkout.confirm(from: rootViewController)

        // Then the controller sent one /confirm with the session email and a $0 expected amount
        let bodies = confirmBodies.all
        XCTAssertEqual(bodies.count, 1, "Expected one /confirm request, got \(bodies)")
        let confirmParameters = Self.formParameters(bodies.first ?? "")
        XCTAssertEqual(confirmParameters["customer_data[email]"], email, "/confirm body: \(bodies)")
        XCTAssertEqual(confirmParameters["expected_amount"], "0", "/confirm body: \(bodies)")
        // ...and no payment method
        XCTAssertFalse(
            confirmParameters.keys.contains { $0.hasPrefix("payment_method") },
            "/confirm sent a payment method: \(bodies)"
        )
        // ...and confirmation completed with no payment required
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Expected confirm without a payment method to complete the $0 session, got \(result)")
        }
        XCTAssertEqual(paymentStatus, .noPaymentRequired)
        // ...and the session is complete
        XCTAssertEqual(checkout.session.status, .complete(.noPaymentRequired))
    }

    // MARK: - Helpers

    /// Decodes a form-encoded request body into its parameters, keyed by their decoded names.
    private static func formParameters(_ body: String) -> [String: String] {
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
private final class ConfirmRequestBodies: @unchecked Sendable {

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
