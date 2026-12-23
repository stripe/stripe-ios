//
//  CheckoutClientAPIResponseDiscountTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import XCTest

final class CheckoutClientAPIResponseDiscountTests: XCTestCase {

    /// Builds a public Session from a $10.00 session carrying the given `total_discount_amounts`.
    private func makeSession(discounts: [[String: Any]], total: Int) -> CheckoutElementsController.Session {
        return CheckoutTestHelpers.makeSession([
            "total_summary": CheckoutTestHelpers.makeTotalSummaryJSON(
                subtotal: 1000,
                total: total,
                totalDiscountAmounts: discounts
            ),
        ]).makePublicSession()
    }

    func testDecodesPromotionCodeDiscount() throws {
        // Given a 25% promotion code discount, with a server display string that differs from on-device formatting
        let session = makeSession(
            discounts: [
                [
                    "amount": 250,
                    "formatted_localized_amount": "US$2.50",
                    "display_name": "SAVE25",
                    "promotion_code": "SAVE25",
                    "percent_off": 25.0,
                ],
            ],
            total: 750
        )

        // Then the discount is exposed, with its amount formatted on device like every other Session amount
        XCTAssertEqual(session.discountAmounts.count, 1)
        let discount = try XCTUnwrap(session.discountAmounts.first)
        XCTAssertEqual(discount.amount, "$2.50")
        XCTAssertEqual(discount.minorUnitsAmount, 250)
        XCTAssertEqual(discount.displayName, "SAVE25")
        XCTAssertEqual(discount.promotionCode, "SAVE25")
        XCTAssertEqual(discount.percentOff, 25)
        // ...and the discount total reflects it
        XCTAssertEqual(session.totals.discount.minorUnitsAmount, 250)
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 750)
    }

    func testDecodesMerchantDiscountWithoutPromotionCodeOrPercentOff() throws {
        // Given an amount-off coupon the merchant applied, so promotion code and percent are null
        let session = makeSession(
            discounts: [
                [
                    "amount": 300,
                    "display_name": "Welcome offer",
                    "promotion_code": NSNull(),
                    "percent_off": NSNull(),
                ],
            ],
            total: 700
        )

        // Then it is still exposed and counted, with no promotion code or percentage
        let discount = try XCTUnwrap(session.discountAmounts.first)
        XCTAssertEqual(discount.displayName, "Welcome offer")
        XCTAssertEqual(discount.amount, "$3.00")
        XCTAssertNil(discount.promotionCode)
        XCTAssertNil(discount.percentOff)
        XCTAssertEqual(session.totals.discount.minorUnitsAmount, 300)
    }

    func testMultipleDiscountsKeepOrderAndSumIntoTotalsDiscount() {
        // Given two discounts, the second with its optional keys absent
        let session = makeSession(
            discounts: [
                ["amount": 150, "display_name": "FIRST15", "promotion_code": "FIRST15", "percent_off": 15.0],
                ["amount": 200, "display_name": "Loyalty"],
            ],
            total: 650
        )

        // Then both are exposed in server order
        XCTAssertEqual(session.discountAmounts.map(\.displayName), ["FIRST15", "Loyalty"])
        XCTAssertEqual(session.discountAmounts.map(\.minorUnitsAmount), [150, 200])
        XCTAssertEqual(session.discountAmounts.map(\.promotionCode), ["FIRST15", nil])
        // ...and the discount total is their sum
        XCTAssertEqual(session.totals.discount.minorUnitsAmount, 350)
        XCTAssertEqual(session.totals.discount.amount, "$3.50")
    }

    func testZeroAmountDiscountIsKept() {
        // Given a promotion code that is applied but discounts nothing in this session
        let session = makeSession(
            discounts: [["amount": 0, "display_name": "SHIRTS10", "promotion_code": "SHIRTS10"]],
            total: 1000
        )

        // Then it is exposed rather than filtered out, so the applied code stays visible
        XCTAssertEqual(session.discountAmounts.map(\.promotionCode), ["SHIRTS10"])
        XCTAssertEqual(session.totals.discount.minorUnitsAmount, 0)
    }

    func testRejectsMalformedDiscounts() {
        // Given discounts missing a required field, and one with a negative amount
        let malformedDiscounts: [[String: Any]] = [
            ["display_name": "No amount"],
            ["amount": 100],
            ["amount": -100, "display_name": "Negative"],
        ]
        for discount in malformedDiscounts {
            let json = CheckoutTestHelpers.makeSessionJSON([
                "total_summary": CheckoutTestHelpers.makeTotalSummaryJSON(totalDiscountAmounts: [discount]),
            ])

            // Then decoding fails
            XCTAssertThrowsError(
                try CheckoutClientAPIResponse.decode(fromAPIResponse: json),
                "Expected \(discount) to fail decoding"
            )
        }
    }
}
