//
//  CheckoutEmbeddedReselectAfterSheetTests.swift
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
import UIKit
import XCTest

@MainActor
final class CheckoutEmbeddedReselectAfterSheetReproTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // Payment method forms read address specs, so load them before building Payment Element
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

    func testTappingHighlightedEmbeddedRowAfterContinuingFromSheetSelectsIt() async throws {
        // Given a Checkout Session offering card, Alipay and PayNow. Alipay and PayNow don't need a form here,
        // because the session doesn't require a billing address and isn't saving the payment method.
        var sessionJSON = CheckoutTestHelpers.openSessionJSON
        sessionJSON["ordered_payment_method_types_and_wallets"] = ["card", "alipay", "paynow"]
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON)
        // ...and Payment Element uses the vertical layout, so its sheet shows a list of rows we can tap
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.paymentMethodLayout = .vertical
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: session,
            paymentElementConfiguration: paymentElementConfiguration
        ))
        // ...and the merchant uses the same Payment Element both embedded and as a sheet
        let paymentElement = checkout.getPaymentElement()
        let embeddedView = paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView
        XCTAssertNil(checkout.session.paymentOption, "Precondition: nothing is selected before the customer taps a row")

        // ...and the customer taps Alipay in the embedded view
        let alipayRow = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.alipay)) },
            "Precondition: the embedded view shows an Alipay row. Available rows: \(embeddedView.rowButtons.map(\.type))"
        )
        embeddedView.didTap(rowButton: alipayRow)
        XCTAssertNil(
            paymentElement.embeddedPaymentElement.selectedFormViewController,
            "Precondition: Alipay has no form, so tapping it selects it right away"
        )
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "alipay",
            "Precondition: tapping Alipay in the embedded view makes it Checkout's payment option"
        )
        XCTAssertFalse(
            paymentElement.paymentOptionSourceOfTruthIsFlowController,
            "Precondition: the embedded view is the source of Checkout's payment option after the tap"
        )

        // ...and the customer then opens Payment Element's sheet, picks PayNow and taps Continue
        let sheetViewController = try XCTUnwrap(
            paymentElement.paymentSheetFlowController.viewController as? PaymentSheetVerticalViewController,
            "Precondition: the sheet uses the vertical layout"
        )
        let sheetList = try XCTUnwrap(
            sheetViewController.paymentMethodListViewController,
            "Precondition: the sheet shows a list of payment methods"
        )
        let sheetPayNowRow = try XCTUnwrap(
            sheetList.rowButtons.first { $0.accessibilityIdentifier == "PayNow" },
            "Precondition: the sheet shows a PayNow row. Available rows: \(sheetList.rowButtons.compactMap(\.accessibilityIdentifier))"
        )
        presentAndContinue(paymentElement) {
            sheetList.didTap(rowButton: sheetPayNowRow, selection: .new(paymentMethodType: .stripe(.paynow)))
        }
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "paynow",
            "Precondition: continuing from the sheet makes PayNow Checkout's payment option"
        )
        XCTAssertTrue(
            paymentElement.paymentOptionSourceOfTruthIsFlowController,
            "Precondition: the sheet is the source of Checkout's payment option after Continue"
        )
        // Record what the embedded view highlights now. Today it isn't updated to match the sheet and still shows Alipay.
        let embeddedHighlightAfterSheet = embeddedView.selectedRowButton?.type

        // When the customer taps the Alipay row in the embedded view
        let alipayRowAfterSheet = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.alipay)) },
            "Precondition: the embedded view still shows an Alipay row after the sheet closes"
        )
        embeddedView.didTap(rowButton: alipayRowAfterSheet)

        // Then Alipay, the row the customer just tapped, is Checkout's payment option
        let paymentMethodTypeAfterTap = checkout.session.paymentOption?.paymentMethodType
        let paymentMethodTypeAfterTapDescription = paymentMethodTypeAfterTap ?? "nil"
        let embeddedHighlightDescription = embeddedHighlightAfterSheet.map { String(describing: $0) } ?? "nothing"
        XCTAssertEqual(
            paymentMethodTypeAfterTap,
            "alipay",
            "Tapping Alipay in the embedded view should make it Checkout's payment option, but Checkout kept the sheet's "
                + "\(paymentMethodTypeAfterTapDescription) selection. The embedded view was still highlighting "
                + "\(embeddedHighlightDescription) after the sheet closed, so it treated the tap as no change "
                + "and never told Checkout about it."
        )

        // ...and confirming would charge Alipay rather than the sheet's PayNow selection
        guard case .paymentMethod(let confirmationParameters, _) = checkout.makeConfirmationFlow(
            for: paymentElement,
            presentingViewController: UIViewController()
        ) else {
            return XCTFail("Precondition: confirming a selected payment method builds a payment method confirmation flow")
        }
        guard case .new(let confirmParams) = confirmationParameters.option else {
            return XCTFail("Precondition: confirming uses a new payment method, not a saved one")
        }
        XCTAssertEqual(
            confirmParams.paymentMethodType,
            .stripe(.alipay),
            "Confirming should charge Alipay, the highlighted row the customer just tapped, but it would charge "
                + "\(confirmParams.paymentMethodType) from the sheet instead."
        )
    }
}
