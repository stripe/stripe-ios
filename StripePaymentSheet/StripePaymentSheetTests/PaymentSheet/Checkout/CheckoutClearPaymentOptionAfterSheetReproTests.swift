//
//  CheckoutClearPaymentOptionAfterSheetReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class CheckoutClearPaymentOptionAfterSheetReproTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // Match PaymentElementTest: the sheet's forms need address specs, and a remembered
        // default payment method from another test could change which saved card is selected.
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
    }

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        super.tearDown()
    }

    /// `clearPaymentOption()` is documented to clear the selected payment option, with no
    /// restriction on how the customer picked it. After the customer has continued from the
    /// Payment Element sheet even once, the clear should still empty the session's payment
    /// option and Payment Element's selection, and reset the billing tax region.
    ///
    /// In Debug builds (including this test target) the clear traps on an `assertionFailure`
    /// inside `PaymentElement.clearPaymentOption()`, so the test host crashes at the clear call.
    /// In Release builds the clear returns normally, and the Then assertions catch the stale state.
    func testClearPaymentOptionAfterContinuingFromSheetClearsSelectionAndTaxRegion() async throws {
        // Given a Checkout Session whose customer has a saved Visa 4242 with a billing address,
        // and whose automatic tax uses the billing address
        var sessionJSON = try XCTUnwrap(STPTestUtils.jsonNamed("CheckoutSession"))
        sessionJSON["automatic_tax"] = ["enabled": true, "status": "requires_address", "address_source": "billing"]
        let sessionResponse = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON)
        let configuration = CheckoutTestHelpers.makeConfiguration(apiResponse: sessionResponse)
        // ...and recording init and update endpoints that answer with that same session. These are
        // added after makeConfiguration's own stubs so they take precedence over them.
        let requestRecorder = CheckoutSessionRequestRecorder()
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: sessionResponse.sessionId,
            requestRecorder: requestRecorder,
            sessionJSON: { sessionJSON }
        )
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let paymentElement = checkout.getPaymentElement()
        let flowController = paymentElement.paymentSheetFlowController
        let embeddedPaymentElement = paymentElement.embeddedPaymentElement
        XCTAssertTrue(
            checkout.session.shouldSendTaxRegion(for: "billing"),
            "Precondition: the billing address is the session's tax source"
        )
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "card",
            "Precondition: the saved card is selected when Checkout loads"
        )

        // When the customer opens the Payment Element sheet and taps Continue with the saved card
        presentAndContinue(paymentElement)
        XCTAssertTrue(
            flowController.didPresentAndContinue,
            "Precondition: the customer continued from the Payment Element sheet"
        )
        XCTAssertTrue(
            paymentElement.paymentOptionSourceOfTruthIsFlowController,
            "Precondition: the sheet's selection is now the session's payment option"
        )
        XCTAssertFalse(
            paymentElement.isPresentingPaymentUI,
            "Precondition: the sheet has closed, so no payment flow is presented when the merchant clears"
        )
        XCTAssertFalse(checkout.isUpdating, "Precondition: no Checkout Session update is in flight")
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "card",
            "Precondition: the session's payment option is the card the customer continued with"
        )
        XCTAssertNotNil(flowController.paymentOption, "Precondition: the sheet has the card selected")
        XCTAssertNotNil(embeddedPaymentElement.paymentOption, "Precondition: the embedded view has the card selected")
        // Remember how many updates were sent so far, so only the ones sent by the clear are checked below
        let updateCountBeforeClear = requestRecorder.requests.filter { $0.kind == .updateSession }.count

        // ...and the merchant later clears the payment option, e.g. from a "remove" button.
        // This is where Debug builds currently trap ("Clearing the payment option after presenting
        // PaymentElement is not implemented...").
        try await checkout.clearPaymentOption()

        // Then the session no longer has a payment option
        XCTAssertNil(
            checkout.session.paymentOption.map { "\($0.label) \($0.sublabel ?? "")" },
            "clearPaymentOption() returned without an error, but the session still holds the card the customer continued with in the sheet"
        )
        // ...and neither the sheet nor the embedded view still has the card selected
        XCTAssertNil(
            flowController.paymentOption?.label,
            "The Payment Element sheet still has the card selected after clearPaymentOption()"
        )
        XCTAssertNil(
            embeddedPaymentElement.paymentOption?.label,
            "The embedded Payment Element still has the card selected after clearPaymentOption()"
        )
        // ...and Checkout asked the backend to reset the tax region that came from the card's billing address
        let updatesSentByClear = requestRecorder.requests
            .filter { $0.kind == .updateSession }
            .dropFirst(updateCountBeforeClear)
        XCTAssertEqual(
            updatesSentByClear.count,
            1,
            "clearPaymentOption() sent no Checkout Session update, so tax is still computed from the cleared card's billing address"
        )
        XCTAssertEqual(
            updatesSentByClear.first?.params["tax_region"],
            "",
            "clearPaymentOption() did not send an empty tax_region to reset the billing tax region"
        )
    }
}
