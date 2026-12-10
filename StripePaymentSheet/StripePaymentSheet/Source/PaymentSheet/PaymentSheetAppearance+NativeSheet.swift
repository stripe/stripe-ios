//
//  PaymentSheetAppearance+NativeSheet.swift
//  StripePaymentSheet
//
//  Created by Bill Chung on 12/8/26.
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension SheetImplementationResolver {

    /// `appearance` restyled for the native sheet when this flow presents in one, otherwise unchanged.
    /// The one place a flow turns its presentation decision into styling, so a flow restyles the views it
    /// builds without any of them re-reading a process-wide flag.
    @MainActor
    func styling(_ appearance: PaymentSheet.Appearance) -> PaymentSheet.Appearance {
        return usesNativeSheet ? appearance.restyledForNativeSheet : appearance
    }
}

extension PaymentSheet.Appearance {

    /// Whether the merchant kept the default background, or the one `applyLiquidGlass()` sets. On iOS 26 those
    /// leave the sheet unpainted so the system's sheet material shows, as Apple recommends for Liquid Glass
    /// sheets. A merchant's own background color still paints the sheet.
    /// The background the address screens paint. They have no `SheetImplementationResolver`, so on a device that
    /// prefers native sheet styling they read the device signal, and leave the system's sheet material showing like
    /// the payment sheet does.
    var addressScreenBackground: UIColor {
        let showsSheetMaterial = SheetImplementationResolver.prefersNativeSheetStyling
            && LiquidGlassDetector.isEnabledInMerchantApp
            && keepsSystemSheetBackground
        return showsSheetMaterial ? .clear : colors.background
    }

    var keepsSystemSheetBackground: Bool {
        guard #available(iOS 26.0, *) else { return false }
        var liquidGlassAppearance = PaymentSheet.Appearance()
        liquidGlassAppearance.applyLiquidGlass()
        return [Self.default.colors.background, liquidGlassAppearance.colors.background].contains { defaultBackground in
            [UIUserInterfaceStyle.light, .dark].allSatisfy { style in
                let traits = UITraitCollection(userInterfaceStyle: style)
                return colors.background.resolvedColor(with: traits) == defaultBackground.resolvedColor(with: traits)
            }
        }
    }

    /// The values the native sheet uses in place of the SDK's defaults: input fields with 10 pt corners,
    /// a 1 pt hairline and a 1.5 pt focus ring, and colours that clear WCAG 4.5:1 on every background the
    /// sheet shows.
    ///
    /// The light-mode colours are measured on four backgrounds: a white field, the `#F2F2F7` sheet, and the
    /// glass material, which renders `#E4E4E4` down to `#DEDEDE`. The darkest glass is the binding case, and
    /// the ratios below run white → `#F2F2F7` → `#E4E4E4` → `#DEDEDE`. The system's dark-mode values already
    /// clear 4.5:1 on `#1C1C1E`, so only the light ones change. How dark the glass goes over a dark merchant
    /// screen is unmeasured.
    enum NativeSheet {
        static let inputFieldCornerRadius: CGFloat = 10
        static let inputFieldBorderWidth: CGFloat = 1
        static let focusRingWidth: CGFloat = 1.5

        /// `secondaryLabel`'s own tint, opaque and deeper, for labels and placeholders:
        /// 6.45:1, 5.78:1, 5.07:1, 4.79:1. `secondaryLabel` resolves to `#8A8A8E`, which is 3.44:1 and 3.30:1.
        static let secondaryText = UIColor.dynamic(light: UIColor(hex: 0x5E5E63), dark: .secondaryLabel)

        /// A darker `systemBlue`, used both as text ("Scan card", mandate links) and as the fill behind the
        /// primary button's white label: 6.08:1, 5.45:1, 4.78:1, 4.52:1 as text, and 6.08:1 under white.
        /// iOS 26's `systemBlue` is `#0088FF`, which is 3.52:1 as text and 3.52:1 under white.
        static let accessiblePrimary = UIColor.dynamic(light: UIColor(hex: 0x0062BA), dark: .systemBlue)

        /// A darker `systemRed` for error text: 6.27:1, 5.62:1, 4.93:1, 4.66:1.
        /// iOS 26's `systemRed` is `#FF383C`, which is 3.57:1 and 3.20:1.
        static let dangerText = UIColor.dynamic(light: UIColor(hex: 0xB8262A), dark: .systemRed)
    }

    /// This appearance restyled for the native sheet.
    ///
    /// Each value changes only where this appearance kept `Appearance.default`'s, so a merchant's own
    /// `Appearance` always wins. Call it once, where a flow's `SheetImplementationResolver` decides that the
    /// flow presents natively; every view built from the result then styles itself to match, including the
    /// labels, buttons and 3DS customisation that never see an `ElementsAppearance`.
    var restyledForNativeSheet: PaymentSheet.Appearance {
        var appearance = self
        let sdkDefaults = Self.default.colors

        if colors.textSecondary == sdkDefaults.textSecondary {
            appearance.colors.textSecondary = NativeSheet.secondaryText
        }
        if colors.componentPlaceholderText == sdkDefaults.componentPlaceholderText {
            appearance.colors.componentPlaceholderText = NativeSheet.secondaryText
        }
        // Also the fill behind the primary button's white label, which reads
        // `primaryButton.backgroundColor ?? colors.primary`, and the 3DS buttons that follow it.
        if colors.primary == sdkDefaults.primary {
            appearance.colors.primary = NativeSheet.accessiblePrimary
        }
        if colors.danger == sdkDefaults.danger {
            appearance.colors.danger = NativeSheet.dangerText
        }

        appearance.isRestyledForNativeSheet = true
        return appearance
    }

    /// Whether `cornerRadius` and `borderWidth` still hold `Appearance.default`'s values, or the preset
    /// `applyLiquidGlass()` writes. A merchant's own outline wins over the native sheet's.
    var keepsSDKInputFieldOutline: Bool {
        if didCallApplyLiquidGlass {
            return cornerRadius == nil && borderWidth == 0
        }
        return cornerRadius == Self.defaultCornerRadius && borderWidth == Self.defaultBorderWidth
    }

    /// `theme` with the native sheet's input field styling: a 10 pt corner radius, a 1 pt `separator`
    /// hairline, one focus ring that moves between rows, and a cursor tinted like the text.
    func applyingNativeSheetInputFieldStyle(to theme: ElementsAppearance) -> ElementsAppearance {
        var theme = theme
        let sdkDefaults = Self.default.colors

        if keepsSDKInputFieldOutline {
            theme.inputFieldCornerRadius = NativeSheet.inputFieldCornerRadius
            theme.borderWidth = NativeSheet.inputFieldBorderWidth
            if colors.componentBorder == sdkDefaults.componentBorder {
                theme.colors.border = .separator
                // A field's hairline can be faint, but an empty checkbox's outline is the only thing that shows it.
                // This clears 3:1 on white and on the glass.
                theme.colors.checkboxBorder = NativeSheet.secondaryText
            }
            if colors.componentDivider == sdkDefaults.componentDivider {
                theme.colors.divider = .separator
            }
        }

        theme.selectionBehavior = .highlightBorder(
            configuration: HighlightBorderConfiguration(
                width: NativeSheet.focusRingWidth,
                cornerRadius: theme.inputFieldCornerRadius ?? theme.cornerRadius ?? NativeSheet.inputFieldCornerRadius,
                color: colors.selectedComponentBorder ?? theme.colors.primary,
                scope: .focusedRow,
                animator: ElementsUI.fieldHighlightAnimator
            )
        )
        theme.textFieldCursorTint = theme.colors.textFieldText
        // The native sheet shows the keyboard's Done button beside its pinned footer instead.
        theme.showsKeyboardDoneToolbar = false

        return theme
    }
}
