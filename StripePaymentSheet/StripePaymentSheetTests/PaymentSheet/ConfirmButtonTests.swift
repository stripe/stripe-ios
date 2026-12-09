//
//  ConfirmButtonTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import XCTest

@MainActor
final class ConfirmButtonTests: XCTestCase {

    override func tearDown() {
        PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = nil
        super.tearDown()
    }

    func testNativeSheetHidesTheLockOnCallToActionsThatShowIt() throws {
        try XCTSkipIf(
            PaymentSheet.NativeSheetFeatureFlags.isNativeSheetRequiredForDevice,
            "This device always uses the native sheet, so the legacy sheet can't be exercised."
        )

        for callToAction in [
            ConfirmButton.CallToActionType.pay(amount: 1099, currency: "usd"),
            .setup,
            .continueWithLock,
            .customWithLock(title: "Buy now"),
        ] {
            // Given the legacy sheet
            PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = false

            // Then the button shows the lock
            XCTAssertFalse(makeButton(callToAction: callToAction).lockIcon.isHidden, "\(callToAction)")

            // When the native sheet styles the content
            PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = true

            // Then the button drops the lock
            XCTAssertTrue(makeButton(callToAction: callToAction).lockIcon.isHidden, "\(callToAction)")
        }
    }

    func testCallToActionsWithoutALockAreUnchanged() {
        for callToAction in [
            ConfirmButton.CallToActionType.continue,
            .custom(title: "Buy now"),
            .pay(amount: 1099, currency: "usd", withLock: false),
        ] {
            for usesNativeSheet in [false, true] {
                PaymentSheet.NativeSheetFeatureFlags.nativeSheetEnabledOverride = usesNativeSheet
                XCTAssertTrue(makeButton(callToAction: callToAction).lockIcon.isHidden, "\(callToAction)")
            }
        }
    }

    private func makeButton(callToAction: ConfirmButton.CallToActionType) -> ConfirmButton {
        ConfirmButton(callToAction: callToAction, appearance: .default, didTap: {})
    }
}
