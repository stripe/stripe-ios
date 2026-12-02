//
//  CheckoutNonJSONErrorMessageReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import UIKit
import XCTest

/// When a Checkout Client API request fails with a body that isn't JSON (for example an HTML 502 page from a load
/// balancer or proxy), the server provides no message. Checkout should then give merchants and customers the SDK's
/// generic message rather than a diagnostic about the response.
@MainActor
final class CheckoutNonJSONErrorMessageReproTests: APIStubbedTestCase {

    func testInitWithNonJSONErrorBodyUsesGenericMessage() async throws {
        // Given a Checkout configuration whose /init request fails with an HTML 502 page instead of a JSON error
        let configuration = CheckoutTestHelpers.makeConfiguration(
            paymentElementConfiguration: nil,
            expressCheckoutElementConfiguration: nil
        )
        let recorder = CheckoutSessionRequestRecorder()
        // Stubs added later take precedence, so this replaces the helper's successful /init stub
        stubBadGatewayHTML(path: "/v1/checkout_client/cs_test_123/init", kind: .initSession, recorder: recorder)

        // When the merchant initializes Checkout
        let thrownError: Error
        do {
            _ = try await CheckoutElementsController(configuration: configuration)
            XCTFail("Precondition: expected Checkout initialization to fail")
            return
        } catch {
            thrownError = error
        }

        // Then (preconditions) the failure came from the HTML 502 response
        XCTAssertEqual(recorder.requests.map(\.kind), [.initSession], "Precondition: Checkout sent one /init request")
        let checkoutError = try XCTUnwrap(thrownError as? CheckoutError, "Precondition: Checkout throws a CheckoutError")
        guard case .apiError(_, let underlyingError?) = checkoutError else {
            return XCTFail("Precondition: expected CheckoutError.apiError with an underlying error, got \(String(reflecting: checkoutError))")
        }
        let underlyingNSError = underlyingError as NSError
        XCTAssertEqual(
            underlyingNSError.userInfo[STPError.errorMessageKey] as? String,
            Self.parseFailureDiagnostic,
            "Precondition: the underlying error is StripeCore's failed-to-parse-response error"
        )
        // ...and that underlying error already carries the generic message as its own localizedDescription
        XCTAssertEqual(
            underlyingNSError.localizedDescription,
            NSError.stp_unexpectedErrorMessage(),
            "Precondition: the underlying error's localizedDescription is the generic message"
        )

        // Then merchants, who display localizedDescription to customers, get the generic message
        XCTAssertEqual(
            thrownError.localizedDescription,
            NSError.stp_unexpectedErrorMessage(),
            "Checkout initialization failed with localizedDescription \"\(thrownError.localizedDescription)\", a diagnostic about JSON parsing, instead of the generic message"
        )
    }

    func testCurrencySelectorShowsGenericMessageWhenUpdateReturnsNonJSONErrorBody() async throws {
        // Given a loaded Adaptive Pricing Checkout Session in USD with the Currency Selector Element
        var baseConfiguration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        baseConfiguration.currencySelectorElement = .init()
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: CheckoutTestHelpers.makeAdaptivePricingSession(),
            configuration: baseConfiguration,
            paymentElementConfiguration: nil,
            expressCheckoutElementConfiguration: nil
        ))
        try await checkout.awaitPendingOperations()
        XCTAssertFalse(checkout.isUpdating, "Precondition: Checkout is idle")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "usd", "Precondition: the session starts in USD")
        let currencySelectorView = try XCTUnwrap(
            checkout.getCurrencySelectorElement()?.uiView,
            "Precondition: the Currency Selector Element is available"
        )
        let gbpButton = try XCTUnwrap(
            currencyOptionButton("gbp", in: currencySelectorView),
            "Precondition: the Currency Selector Element shows a GBP option"
        )
        XCTAssertTrue(gbpButton.isEnabled, "Precondition: the GBP option is enabled")
        XCTAssertNil(visibleErrorText(in: currencySelectorView), "Precondition: no error is shown before the tap")

        // ...and the /update endpoint now fails with an HTML 502 page instead of a JSON error
        let recorder = CheckoutSessionRequestRecorder()
        stubBadGatewayHTML(path: "/v1/checkout_client/cs_test_123/update", kind: .updateSession, recorder: recorder)

        // When the customer taps GBP
        gbpButton.sendActions(for: .touchUpInside)
        // ...and the Currency Selector Element finishes handling the failed update
        let errorAppeared = await waitUntil { self.visibleErrorText(in: currencySelectorView) != nil }

        // Then (preconditions) the currency change failed because of the HTML 502 response
        XCTAssertEqual(recorder.requests.map(\.kind), [.updateSession], "Precondition: the tap sent one /update request")
        XCTAssertTrue(errorAppeared, "Precondition: the Currency Selector Element shows an error after the failed update")
        XCTAssertEqual(checkout.session.presentmentDetails?.presentmentCurrency, "usd", "Precondition: the session keeps USD")
        let shownErrorText = try XCTUnwrap(visibleErrorText(in: currencySelectorView))

        // Then the error the SDK shows the customer is the generic message
        XCTAssertEqual(
            shownErrorText,
            NSError.stp_unexpectedErrorMessage(),
            "The Currency Selector Element shows customers \"\(shownErrorText)\", a diagnostic about JSON parsing, instead of the generic message"
        )
    }

    // MARK: - Helpers

    /// StripeCore's developer-facing explanation for a response body that isn't valid JSON.
    private static var parseFailureDiagnostic: String? {
        NSError.stp_genericFailedToParseResponseError().userInfo[STPError.errorMessageKey] as? String
    }

    /// Stubs `path` with the kind of HTML 502 page a load balancer or proxy returns, recording each request.
    private func stubBadGatewayHTML(
        path: String,
        kind: CheckoutSessionRequestKind,
        recorder: CheckoutSessionRequestRecorder
    ) {
        stub { request in
            request.url?.path == path
        } response: { _ in
            recorder.append(.init(kind: kind, params: [:]))
            return HTTPStubsResponse(
                data: Data("<html><body><h1>502 Bad Gateway</h1></body></html>".utf8),
                statusCode: 502,
                headers: ["Content-Type": "text/html"]
            )
        }
    }

    /// Finds the selector option button for a currency, identified as `currency_option_<code>`.
    private func currencyOptionButton(_ currency: String, in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityIdentifier == "currency_option_\(currency)" {
            return button
        }
        for subview in view.subviews {
            if let button = currencyOptionButton(currency, in: subview) {
                return button
            }
        }
        return nil
    }

    /// Returns the text of the Currency Selector Element's error label when it's visible. The option and caption
    /// labels live in the TwoOptionSelectorView, so that subtree is skipped.
    private func visibleErrorText(in view: UIView) -> String? {
        if view is TwoOptionSelectorView || view.isHidden {
            return nil
        }
        if let label = view as? UILabel, let text = label.text, !text.isEmpty {
            return text
        }
        for subview in view.subviews {
            if let text = visibleErrorText(in: subview) {
                return text
            }
        }
        return nil
    }

    /// Polls on the main actor until `condition` is true, returning false if it takes longer than `timeout`.
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }
}
