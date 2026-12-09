//
//  PaymentSheetAppearance+NativeSheet.swift
//  StripePaymentSheet
//
//  Created by Bill Chung on 12/8/26.
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension PaymentSheet.Appearance {

    /// The input field style the native sheet uses, from Verde's input field spec: a 10pt rounded rectangle
    /// with a `separator` hairline, one focus ring that moves between rows, and a cursor tinted like the text.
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
