//
//  CheckoutTwoDecimalCurrencyTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
import PassKit
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// Stripe's API represents UGX, AFN, ALL and MMK amounts in two-decimal minor units,
    /// even though Foundation treats them as zero-decimal currencies. A 500,000 minor-unit
    /// session in any of them is 5,000 major units.
    func testUGXAFNALLAndMMKSessionsUseTwoDecimalMinorUnits() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // The formatted-string assertions below assume en_US-style grouping (e.g. "5,000").
        XCTAssertEqual(Locale.autoupdatingCurrent.groupingSeparator, ",", "Precondition: simulator locale uses ',' grouping")

        for currency in ["ugx", "afn", "all", "mmk"] {
            // Given a Checkout Session in this currency with one item whose unit_amount is
            // 500,000 minor units (5,000.00 in Stripe's two-decimal representation)
            let response = try await STPTestingAPIClient.shared.createCheckoutSession(
                currency: currency,
                amount: 500_000,
                merchantCountry: "us"
            )
            var configuration = CheckoutElementsController.Configuration(
                clientSecret: response.clientSecret,
                returnURL: "stripe-ios-test://checkout-return"
            )
            configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)

            // When CheckoutElementsController loads it
            let checkout = try await CheckoutElementsController(configuration: configuration)
            let session = checkout.session

            // Then the backend reports the session's currency and its total in minor units
            XCTAssertEqual(session.currency, currency, "Precondition: session currency")
            XCTAssertEqual(session.totals.total.minorUnitsAmount, 500_000, "Precondition: \(currency) total in minor units")

            // ...and the divisor matches Stripe's two-decimal minor units
            XCTAssertEqual(session.minorUnitsAmountDivisor, 100, "\(currency): minorUnitsAmountDivisor")

            // ...and the formatted total represents 5,000 major units, not 500,000. Use `contains`
            // so this holds whether the amount is shown with or without fraction digits.
            let totalAmount = session.totals.total.amount
            XCTAssertTrue(totalAmount.contains("5,000"), "\(currency): totals.total.amount is \"\(totalAmount)\"")
            XCTAssertFalse(totalAmount.contains("500,000"), "\(currency): totals.total.amount is \"\(totalAmount)\"")

            // ...and the Apple Pay grand total (the last summary item) is 5,000 major units
            let summaryItems = CheckoutApplePayContext.makeSummaryItems(for: session, label: "Test")
            let grandTotal = try XCTUnwrap(summaryItems.last?.amount, "\(currency): Apple Pay grand total")
            XCTAssertEqual(grandTotal, NSDecimalNumber(value: 5_000), "\(currency): Apple Pay grand total")

            // ...and the Currency Selector amount label, which the default `.automatic` label
            // content resolves to, doesn't show 500,000
            let selectorItem = CurrencySelectorUtilities.makeSelectorItem(
                currency: .init(currency),
                total: session.totals.total.minorUnitsAmount,
                labelContent: .amount,
                flagPrefix: NSAttributedString()
            )
            let selectorLabel = selectorItem.displayText.string
            XCTAssertFalse(selectorLabel.contains("500,000"), "\(currency): currency selector label is \"\(selectorLabel)\"")
        }
    }
}
