//
//  ConfirmButtonTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import XCTest

@MainActor
final class ConfirmButtonTests: XCTestCase {

    func testCallToActionsCarryTheirOwnLock() {
        // Given the call-to-action types a sheet asks for with and without a lock
        let withLock: [ConfirmButton.CallToActionType] = [
            .pay(amount: 1099, currency: "usd"),
            .setup(withLock: true),
            .continueWithLock,
            .customWithLock(title: "Buy now"),
        ]
        let withoutLock: [ConfirmButton.CallToActionType] = [
            .pay(amount: 1099, currency: "usd", withLock: false),
            .setup(withLock: false),
            .continue,
            .custom(title: "Buy now"),
            .add(paymentMethodType: .stripe(.card)),
        ]

        // Then each one decides the lock on its own, so a caller that drops it can't change another screen
        for callToAction in withLock {
            XCTAssertFalse(makeButton(callToAction: callToAction).lockIcon.isHidden, "\(callToAction)")
        }
        for callToAction in withoutLock {
            XCTAssertTrue(makeButton(callToAction: callToAction).lockIcon.isHidden, "\(callToAction)")
        }
    }

    func testMakeDefaultTypeCarriesWithLockToSetupIntents() {
        // Given a setup intent, whose call to action reads "Set up"
        for withLock in [false, true] {
            let callToAction = ConfirmButton.CallToActionType.makeDefaultType(
                intent: ._testSetupIntent(),
                withLock: withLock
            )

            // Then it honours withLock, the same way a payment intent's "Pay" does
            XCTAssertEqual(makeButton(callToAction: callToAction).lockIcon.isHidden, !withLock)
        }
    }

    private func makeButton(callToAction: ConfirmButton.CallToActionType) -> ConfirmButton {
        ConfirmButton(callToAction: callToAction, appearance: .default, didTap: {})
    }
}
