//
//  CheckoutFixedEmailUpdateReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// An email set on the Checkout Session with `customer_email` can't be changed by the client SDK.
    /// The Checkout Elements docs say that trying to override it with `updateEmail` returns an error,
    /// and Android's `updateEmail` fails in this case. So iOS should throw an error the merchant can
    /// catch, and keep the server email.
    ///
    /// In Debug builds, the `updateEmail` call below stops at an `assertionFailure` inside the SDK, so
    /// the test crashes instead of getting an error it can catch. In Release builds that assertion is
    /// compiled out, `updateEmail` returns normally, and the final assertions run and fail.
    ///
    /// To see the Release behavior from the test target, compile only StripePaymentSheet without assertions
    /// by passing these build settings to `xcodebuild test`:
    /// `'OTHER_SWIFT_FLAGS=$(inherited) $(ASSERT_CONFIG_$(PRODUCT_NAME))'`
    /// `'ASSERT_CONFIG_StripePaymentSheet=-assert-config Release'`
    func testLiveUpdateEmailThrowsWhenSessionHasCustomerEmail() async throws {
        // Talk to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live Checkout Session created with customer_email
        let serverEmail = "fixed-email@example.com"
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(customerEmail: serverEmail)
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        // ...and no defaults.email, so initialization doesn't try to set a local email over the server email
        XCTAssertNil(configuration.defaults.email, "Precondition: no default email is configured")
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // ...and the backend returned customer_email, which becomes the session's server email
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertEqual(
            checkout.session.serverEmail,
            serverEmail,
            "Precondition: customer_email is the session's server email"
        )
        XCTAssertNil(checkout.session.localState.email, "Precondition: the session has no local email")
        XCTAssertEqual(checkout.session.email, serverEmail, "Precondition: the session's email is the server email")
        XCTAssertFalse(checkout.isUpdating, "Precondition: no session update is in progress")

        // When the merchant tries to change the email to a different address
        let newEmail = "different-email@example.com"
        var updateError: Error?
        do {
            try await checkout.updateEmail(newEmail)
        } catch {
            updateError = error
        }

        // Then updateEmail throws, so the merchant can tell the change wasn't applied
        XCTAssertNotNil(
            updateError,
            "updateEmail(\"\(newEmail)\") returned normally on a session created with customer_email, so the merchant "
                + "is told the change worked, but it was silently ignored and session.email is still "
                + "\(checkout.session.email ?? "nil")"
        )
        // ...and the session keeps the server email
        XCTAssertEqual(checkout.session.email, serverEmail, "updateEmail replaced the session's server email")
    }
}
