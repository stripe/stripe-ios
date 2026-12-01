//
//  STPApplePayContextAmountRoundingTest.swift
//  StripeApplePayTests
//
//  Created by George Birch on 11/30/26.
//

import PassKit
@_spi(InternalOnlyAPI) @testable import StripeApplePay
@_spi(InternalOnlyAPI) import StripeCore
import XCTest

// STPApplePayContext fails an assertion in debug builds when it has to round an amount,
// so rounding is tested on the NSDecimalNumber helper rather than through the context.
final class STPApplePayContextAmountRoundingTest: XCTestCase {

    // IDR has no decimal places in iOS's currency data, so PassKit rejects fractional IDR amounts
    func testRoundsUpAmountsWithTooManyDecimalPlaces() {
        for (amount, expected) in [("21000.49", "21001"), ("10.25", "11"), ("-100.5", "-100"), ("21812", "21812")] {
            // When rounding an IDR amount for Apple Pay
            let rounded = NSDecimalNumber(string: amount).roundedUpToApplePayPrecision(currencyCode: "IDR")

            // Then it's rounded up to a whole rupiah
            XCTAssertEqual(rounded, NSDecimalNumber(string: expected), amount)
        }
    }

    func testInitPreservesAmountsWithSupportedDecimalPlaces() {
        for (currency, amount) in [("USD", "21811.49"), ("KWD", "21811.495")] {
            // Given a request whose amount uses no more decimal places than the currency allows
            let request = StripeAPI.paymentRequest(withMerchantIdentifier: "merchant.com.stripe.test", country: "US", currency: currency)
            request.paymentSummaryItems = [PKPaymentSummaryItem(label: "Total", amount: NSDecimalNumber(string: amount))]

            // When creating the context
            let context = STPApplePayContext(paymentRequest: request, delegate: AmountRoundingTestDelegate())

            // Then the request is accepted with the amount unchanged
            XCTAssertNotNil(context, currency)
            XCTAssertEqual(request.paymentSummaryItems.first?.amount, NSDecimalNumber(string: amount), currency)
        }
    }
}

private class AmountRoundingTestDelegate: NSObject, ApplePayContextDelegate {

    func applePayContext(
        _ context: STPApplePayContext,
        didCreatePaymentMethod paymentMethod: StripeAPI.PaymentMethod,
        paymentInformation: PKPayment
    ) async throws -> String {
        return ""
    }

    func applePayContext(_ context: STPApplePayContext, didCompleteWith status: STPApplePayContext.PaymentStatus, error: Error?) {}
}
