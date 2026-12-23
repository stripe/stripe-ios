//
//  PrimaryActionReveal.swift
//  StripePaymentSheet
//

import UIKit

/// Decides when a sheet should scroll its primary action button (e.g. Pay) into view while the keyboard is up,
/// so it isn't left hidden behind the keyboard once the customer reaches the last field.
enum PrimaryActionReveal {
    /// The rect to scroll into view: the focused field, plus the primary action button when one is given and both fit in `visibleHeight`.
    /// If they don't fit together, the focused field wins so the customer never loses sight of what they're typing in.
    static func rectToReveal(
        focusedFrame: CGRect,
        primaryActionFrame: CGRect?,
        visibleHeight: CGFloat,
        padding: CGFloat
    ) -> CGRect {
        let paddedFocusedFrame = focusedFrame.insetBy(dx: -padding, dy: -padding)
        guard let primaryActionFrame else {
            return paddedFocusedFrame
        }
        let combined = paddedFocusedFrame.union(primaryActionFrame.insetBy(dx: -padding, dy: -padding))
        return combined.height <= visibleHeight ? combined : paddedFocusedFrame
    }

    /// Whether `field` is the last focusable text field in `root`, in reading order (top to bottom, then along the row for the layout direction).
    /// Hidden, disabled, and non-interactive text fields are ignored since the customer can't move focus to them.
    static func isLastEditableTextField(_ field: UIView, in root: UIView) -> Bool {
        let rowTolerance: CGFloat = 1
        let isRightToLeft = root.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let fieldFrame = root.convert(field.bounds, from: field)

        func isAfter(_ other: CGRect) -> Bool {
            if other.minY > fieldFrame.minY + rowTolerance {
                return true
            }
            guard abs(other.minY - fieldFrame.minY) <= rowTolerance else {
                return false
            }
            return isRightToLeft ? other.maxX < fieldFrame.maxX : other.minX > fieldFrame.minX
        }

        return !root.allTextFields().contains { textField in
            guard textField !== field, textField.isEnabled, textField.isUserInteractionEnabled, textField.isVisibleInHierarchy(below: root) else {
                return false
            }
            return isAfter(root.convert(textField.bounds, from: textField))
        }
    }

    /// The height at the bottom of a sheet's scroll view that is covered by `responder`'s input accessory view.
    /// On iOS 26+ the accessory view (e.g. the number pad's Done toolbar) is transparent, so sheets let their scroll view
    /// extend behind it instead of shifting content above it. That strip is on screen, but covered.
    @MainActor
    static func obscuredBottomHeight(for responder: UIResponder?) -> CGFloat {
        #if !os(visionOS)
        if #available(iOS 26.0, *), let inputAccessoryView = responder?.inputAccessoryView {
            return inputAccessoryView.frame.height
        }
        #endif
        return 0
    }

    /// Scrolls `focusedView` above the keyboard in `scrollView`. If `focusedView` is the last editable field in `root`,
    /// also reveals `primaryActionView` when both fit.
    /// - Parameter obscuredBottomHeight: Height of the strip at the bottom of `scrollView` that is covered by an input accessory view.
    ///   It is excluded from the visible area, and added as a bottom content inset so there is room to scroll content clear of it.
    @MainActor
    static func scroll(
        _ scrollView: UIScrollView,
        toReveal focusedView: UIView,
        primaryActionView: UIView?,
        in root: UIView,
        padding: CGFloat,
        obscuredBottomHeight: CGFloat = 0,
        animated: Bool = true
    ) {
        scrollView.contentInset.bottom = obscuredBottomHeight
        var primaryActionFrame: CGRect?
        if let primaryActionView,
           !primaryActionView.isHidden,
           primaryActionView.window != nil,
           isLastEditableTextField(focusedView, in: root) {
            primaryActionFrame = scrollView.convert(primaryActionView.bounds, from: primaryActionView)
        }
        let visibleHeight = scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        var rect = rectToReveal(
            focusedFrame: scrollView.convert(focusedView.bounds, from: focusedView),
            primaryActionFrame: primaryActionFrame,
            visibleHeight: visibleHeight,
            padding: padding
        )
        // Padding can push the rect past the end of the content. scrollRectToVisible would then overscroll and snap back, so stop at the content's end.
        if rect.maxY > scrollView.contentSize.height {
            rect.size.height = max(scrollView.contentSize.height - rect.minY, 0)
        }
        scrollView.scrollRectToVisible(rect, animated: animated)
    }
}

// MARK: - Text field lookup
private extension UIView {
    /// All `UITextField`s in this view's hierarchy, in no particular order.
    func allTextFields() -> [UITextField] {
        subviews.flatMap { subview -> [UITextField] in
            let nested = subview.allTextFields()
            if let textField = subview as? UITextField {
                return nested + [textField]
            }
            return nested
        }
    }

    /// Whether this view and every ancestor up to (not including) `ancestor` is visible.
    func isVisibleInHierarchy(below ancestor: UIView) -> Bool {
        var view: UIView? = self
        while let current = view, current !== ancestor {
            if current.isHidden || current.alpha == 0 {
                return false
            }
            view = current.superview
        }
        return view === ancestor
    }
}
