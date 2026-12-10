//
//  STPThreeDSCustomizationSettings+PaymentSheet.swift
//  StripePaymentSheet
//

import Foundation
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension STPThreeDSCustomizationSettings {

    /// 3DS2 challenge settings for a sheet. On the native sheet the challenge's action buttons match the
    /// sheet's primary button, because the 3DS2 defaults (a #1D73FA button with 8pt corners) read as a
    /// different product next to a Pay button the merchant's appearance owns. The legacy sheet keeps those
    /// defaults.
    /// - Note: Merchants can't customize 3DS2 through `PaymentSheet.Configuration`, so this only replaces defaults.
    static func forPaymentSheet(
        appearance: PaymentSheet.Appearance,
        usesNativeSheet: Bool
    ) -> STPThreeDSCustomizationSettings {
        let settings = STPThreeDSCustomizationSettings()
        guard usesNativeSheet else { return settings }
        // primaryButton.backgroundColor takes priority over appearance.colors.primary, as in ConfirmButton.
        let backgroundColor = appearance.primaryButton.backgroundColor ?? appearance.colors.primary
        // The primary button's resolved corner radius, mirroring `ConfirmButton.applyCornerRadius()`.
        let cornerRadius: CGFloat = {
            if let cornerRadius = appearance.primaryButton.cornerRadius ?? appearance.cornerRadius {
                return cornerRadius
            }
            // The primary button is a capsule by default on Liquid Glass. 3DS2 takes a number rather than a
            // corner configuration, so match the capsule with half the primary button's height.
            return LiquidGlassDetector.isEnabledInMerchantApp
                ? appearance.primaryButton.height / 2
                : ElementsUI.defaultCornerRadius
        }()
        let customization = STPThreeDSButtonCustomization(
            backgroundColor: backgroundColor,
            cornerRadius: cornerRadius
        )
        customization.textColor = appearance.primaryButton.textColor ?? backgroundColor.contrastingColor
        customization.font = appearance.primaryButton.font
        // Only the buttons that complete the challenge; Cancel and Resend stay the plain text actions 3DS2 draws.
        for buttonType in [STPThreeDSCustomizationButtonType.submit, .continue] {
            settings.uiCustomization.setButtonCustomization(customization, for: buttonType)
        }
        return settings
    }
}
