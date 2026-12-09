//
//  PaymentSheetAppearance+NativeSheet.swift
//  StripePaymentSheet
//
//  Created by Bill Chung on 12/8/26.
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension PaymentSheet.Appearance {

    /// What the native sheet styles: its input fields, from Verde's input field spec, and the text colours
    /// that small text needs to clear WCAG 4.5:1 on the sheet's own backgrounds.
    enum NativeSheet {
        static let inputFieldCornerRadius: CGFloat = 10
        static let inputFieldBorderWidth: CGFloat = 1
        static let focusRingWidth: CGFloat = 1.5

        /// One interruptible spring, shared so a section's ring transforms between rows instead of fading out and back in.
        static let focusRingAnimator: UIViewPropertyAnimator = {
            let animator = UIViewPropertyAnimator(
                duration: 0,
                timingParameters: UISpringTimingParameters(mass: 1.0, dampingRatio: 0.93, frequencyResponse: 0.22)
            )
            animator.isInterruptible = true
            return animator
        }()

        // Small text on the native sheet needs WCAG 4.5:1 on both of the sheet's backgrounds: white and
        // #F2F2F7 in light mode, #1C1C1E in dark. The system's dark values already clear it, so only the
        // light ones move. Ratios below are measured against white, then #F2F2F7.

        /// `secondaryLabel`'s own tint at 75% rather than 60%, for labels and placeholders: 5.15:1, 4.61:1.
        /// `secondaryLabel` itself resolves to #8A8A8E over white, which is 3.44:1 and 3.30:1.
        static let secondaryText = UIColor.dynamic(light: UIColor(hex: 0x6D6D72), dark: .secondaryLabel)

        /// A darker `systemBlue` for link text such as "Scan card": 5.23:1, 4.68:1.
        /// iOS 26's `systemBlue` is #0088FF, which is 3.52:1 and 3.15:1.
        static let linkText = UIColor.dynamic(light: UIColor(hex: 0x006CCC), dark: .systemBlue)

        /// A darker `systemRed` for error text: 5.24:1, 4.69:1.
        /// iOS 26's `systemRed` is #FF383C, which is 3.57:1 and 3.20:1.
        static let dangerText = UIColor.dynamic(light: UIColor(hex: 0xCE2B2E), dark: .systemRed)
    }

    /// Whether `cornerRadius` and `borderWidth` still hold `Appearance.default`'s values, or the preset
    /// `applyLiquidGlass()` writes. A merchant's own outline wins over the native sheet's.
    var keepsSDKInputFieldOutline: Bool {
        if didCallApplyLiquidGlass {
            return cornerRadius == nil && borderWidth == 0
        }
        return cornerRadius == Self.defaultCornerRadius && borderWidth == Self.defaultBorderWidth
    }

    /// `theme` restyled for the native sheet. Each value changes only where this appearance kept
    /// `Appearance.default`'s value, so a merchant's `Appearance` always wins.
    func applyingNativeSheetStyle(to theme: ElementsAppearance) -> ElementsAppearance {
        var theme = theme
        let sdkDefaults = Self.default.colors

        if keepsSDKInputFieldOutline {
            theme.inputFieldCornerRadius = NativeSheet.inputFieldCornerRadius
            theme.borderWidth = NativeSheet.inputFieldBorderWidth
            if colors.componentBorder == sdkDefaults.componentBorder {
                theme.colors.border = .separator
            }
            if colors.componentDivider == sdkDefaults.componentDivider {
                theme.colors.divider = .separator
            }
        }

        if colors.textSecondary == sdkDefaults.textSecondary {
            theme.colors.secondaryText = NativeSheet.secondaryText
        }
        if colors.componentPlaceholderText == sdkDefaults.componentPlaceholderText {
            theme.colors.placeholderText = NativeSheet.secondaryText
        }
        if colors.primary == sdkDefaults.primary {
            theme.colors.primary = NativeSheet.linkText
        }
        if colors.danger == sdkDefaults.danger {
            theme.colors.danger = NativeSheet.dangerText
        }

        theme.selectionBehavior = .highlightBorder(
            configuration: HighlightBorderConfiguration(
                width: NativeSheet.focusRingWidth,
                cornerRadius: theme.inputFieldCornerRadius ?? theme.cornerRadius ?? NativeSheet.inputFieldCornerRadius,
                color: colors.selectedComponentBorder ?? theme.colors.primary,
                scope: .focusedRow,
                animator: NativeSheet.focusRingAnimator
            )
        )
        theme.textFieldCursorTint = theme.colors.textFieldText

        return theme
    }
}
