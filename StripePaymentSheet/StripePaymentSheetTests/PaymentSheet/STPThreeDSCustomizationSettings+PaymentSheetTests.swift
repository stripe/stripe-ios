//
//  STPThreeDSCustomizationSettings+PaymentSheetTests.swift
//  StripePaymentSheetTests
//

@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) @testable import StripePaymentSheet
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

final class STPThreeDSCustomizationSettingsPaymentSheetTests: XCTestCase {

    func testSubmitAndContinueMatchTheMerchantsPrimaryButton() {
        // Given an appearance with a customized primary button
        var appearance = PaymentSheet.Appearance.default
        appearance.primaryButton.backgroundColor = .magenta
        appearance.primaryButton.textColor = .yellow
        appearance.primaryButton.cornerRadius = 20
        appearance.primaryButton.font = UIFont.systemFont(ofSize: 19, weight: .medium)

        // When the native sheet builds its 3DS2 challenge settings
        let settings = STPThreeDSCustomizationSettings.forPaymentSheet(appearance: appearance, usesNativeSheet: true)

        // Then the buttons that complete the challenge match the primary button
        for buttonType in [STPThreeDSCustomizationButtonType.submit, .continue] {
            let customization = settings.uiCustomization.buttonCustomization(for: buttonType)
            XCTAssertEqual(customization.backgroundColor, .magenta, "\(buttonType)")
            XCTAssertEqual(customization.textColor, .yellow, "\(buttonType)")
            XCTAssertEqual(customization.cornerRadius, 20, "\(buttonType)")
            XCTAssertEqual(customization.font, UIFont.systemFont(ofSize: 19, weight: .medium), "\(buttonType)")
        }

        // ...and the challenge's text actions keep the 3DS2 defaults
        for buttonType in [STPThreeDSCustomizationButtonType.cancel, .resend, .next] {
            let customization = settings.uiCustomization.buttonCustomization(for: buttonType)
            let `default` = STPThreeDSButtonCustomization.defaultSettings(for: buttonType)
            XCTAssertEqual(customization.backgroundColor, `default`.backgroundColor, "\(buttonType)")
            XCTAssertEqual(customization.cornerRadius, `default`.cornerRadius, "\(buttonType)")
        }
    }

    func testTheLegacySheetKeepsThe3DS2Defaults() {
        // Given the legacy sheet, which doesn't restyle the challenge
        let customization = STPThreeDSCustomizationSettings
            .forPaymentSheet(appearance: .default, usesNativeSheet: false)
            .uiCustomization
            .buttonCustomization(for: .submit)

        // Then Submit is 3DS2's own button, not the sheet's
        let `default` = STPThreeDSButtonCustomization.defaultSettings(for: .submit)
        XCTAssertEqual(customization.backgroundColor, `default`.backgroundColor)
        XCTAssertEqual(customization.cornerRadius, `default`.cornerRadius)
    }

    func testDefaultAppearanceFallsBackToTheSheetsPrimaryColorAndCornerRadius() {
        // Given the default appearance, where the primary button has no colors or corner radius of its own
        let appearance = PaymentSheet.Appearance.default
        XCTAssertEqual(appearance.cornerRadius, 6, "The sheet's corner radius is the primary button's fallback.")

        // When the native sheet builds its 3DS2 challenge settings
        let customization = STPThreeDSCustomizationSettings
            .forPaymentSheet(appearance: appearance, usesNativeSheet: true)
            .uiCustomization
            .buttonCustomization(for: .submit)

        // Then Submit takes the sheet's primary color, a contrasting title, and the sheet's corner radius
        XCTAssertEqual(customization.backgroundColor, appearance.colors.primary)
        XCTAssertEqual(customization.textColor, appearance.colors.primary.contrastingColor)
        XCTAssertEqual(customization.cornerRadius, 6)
    }

    // @iOS26
    func testLiquidGlassSubmitMatchesThePrimaryButtonsCapsule() throws {
        try XCTSkipUnless(
            LiquidGlassDetector.isEnabledInMerchantApp,
            "The primary button is only a capsule by default on Liquid Glass."
        )

        // Given a Liquid Glass appearance, where the primary button has no corner radius and draws a capsule
        var appearance = PaymentSheet.Appearance.default
        appearance.applyLiquidGlassIfPossible()
        XCTAssertNil(appearance.cornerRadius)
        XCTAssertEqual(appearance.primaryButton.height, 44)

        // When the native sheet builds its 3DS2 challenge settings
        let customization = STPThreeDSCustomizationSettings
            .forPaymentSheet(appearance: appearance, usesNativeSheet: true)
            .uiCustomization
            .buttonCustomization(for: .submit)

        // Then Submit is rounded to half the primary button's height, which 3DS2 draws as the same capsule
        XCTAssertEqual(customization.cornerRadius, 22)
    }
}
