//
//  FormHeaderViewTests.swift
//  StripePaymentSheetTests
//

@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
import UIKit
import XCTest

@MainActor
final class FormHeaderViewTests: XCTestCase {

    func testHidingTheTitleLeavesOnlyThePromoBadge() throws {
        // Given a form header for a payment method with an incentive, built for a sheet that titles itself
        let header = FormHeaderView(
            paymentMethodType: .instantDebits,
            shouldUseNewCardHeader: false,
            appearance: .default,
            currency: "usd",
            incentive: PaymentMethodIncentive(identifier: "incentive", displayText: "$5"),
            showsTitle: false
        )

        // Then only the badge is left in the content; the title and its icon go to the navigation bar
        let stackView = try XCTUnwrap(header.subviews.first as? UIStackView)
        XCTAssertTrue(stackView.arrangedSubviews.contains { $0 is PromoBadgeView })
        XCTAssertFalse(stackView.arrangedSubviews.contains { $0 is UILabel })
        XCTAssertFalse(stackView.arrangedSubviews.contains { $0 is PaymentMethodTypeImageView })
    }

    func testTheTitleShowsByDefault() throws {
        // Given a form header built for the legacy sheet, which has no title of its own
        let header = FormHeaderView(
            paymentMethodType: .stripe(.card),
            shouldUseNewCardHeader: false,
            appearance: .default,
            currency: "usd",
            incentive: nil
        )

        // Then the header still carries the form's title
        let stackView = try XCTUnwrap(header.subviews.first as? UIStackView)
        let label = try XCTUnwrap(stackView.arrangedSubviews.compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(label.text, String.Localized.add_card)
    }
}
