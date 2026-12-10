//
//  SectionSelectionBehavior.swift
//  StripeUICore
//
//  Created by Mat Schmid on 5/27/25.
//

import UIKit

@_spi(InternalOnlyAPI) public enum SelectionBehavior {
    case `default`
    case highlightBorder(configuration: HighlightBorderConfiguration)
}

@_spi(InternalOnlyAPI) public struct HighlightBorderConfiguration {
    /// What the highlighted border is drawn around.
    @_spi(InternalOnlyAPI) public enum Scope {
        /// The whole section, replacing its resting border while one of its fields is being edited.
        case section
        /// The row holding the field being edited, keeping the section's resting border and hiding the
        /// dividers that touch the row so they can't protrude through the border's rounded corners.
        case focusedRow
    }

    @_spi(InternalOnlyAPI) public let width: CGFloat
    @_spi(InternalOnlyAPI) public let cornerRadius: CGFloat
    @_spi(InternalOnlyAPI) public let color: UIColor
    @_spi(InternalOnlyAPI) public let scope: Scope
    @_spi(InternalOnlyAPI) public let animator: UIViewPropertyAnimator

    @_spi(InternalOnlyAPI) public init(
        width: CGFloat,
        cornerRadius: CGFloat,
        color: UIColor,
        scope: Scope = .section,
        animator: UIViewPropertyAnimator
    ) {
        self.width = width
        self.cornerRadius = cornerRadius
        self.color = color
        self.scope = scope
        self.animator = animator
    }
}
