//
//  IdentityUI.swift
//  StripeIdentity
//
//  Created by Jaime Park on 1/26/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// Stores common UI values used throughout Identity
struct IdentityUI {

    // MARK: Font

    static var titleFont: UIFont {
        preferredFont(forTextStyle: .title1, weight: .bold)
    }

    private static let bodyFontSize: CGFloat = 16

    static var bodyFont: UIFont {
        bodyFont(withWeight: .regular)
    }

    static func bodyFont(withWeight weight: UIFont.Weight, size: CGFloat = bodyFontSize) -> UIFont {
        let font: UIFont
        if let customFont = UILabel.appearance().font {
            let descriptor = customFont.fontDescriptor.addingAttributes([
                .traits: [UIFontDescriptor.TraitKey.weight: weight],
            ])
            font = UIFont(descriptor: descriptor, size: size)
        } else {
            font = UIFont.systemFont(ofSize: size, weight: weight)
        }

        return UIFontMetrics(forTextStyle: .body).scaledFont(for: font)
    }

    static var instructionsFont: UIFont {
        bodyFont
    }

    static func preferredFont(
        forTextStyle style: UIFont.TextStyle,
        weight: UIFont.Weight? = nil
    ) -> UIFont {
        // If app has font set using UIAppearance, use that
        guard let font = UILabel.appearance().font else {
            if let weight = weight {
                // Not `UIFont.preferredFont(forTextStyle:weight:)`: it scales a size that is already scaled
                return UIFont.systemFont(ofSize: UIFont.systemFontSize).withPreferredSize(forTextStyle: style, weight: weight)
            } else {
                return UIFont.preferredFont(forTextStyle: style)
            }
        }

        return font.withPreferredSize(forTextStyle: style, weight: weight)
    }

    // MARK: Colors

    static let containerColor = UIColor.dynamic(
        light: UIColor(red: 0.969, green: 0.98, blue: 0.988, alpha: 1),
        dark: UIColor(red: 0.11, green: 0.11, blue: 0.118, alpha: 1)
    )

    static let stripeBlurple = UIColor(red: 0.33, green: 0.41, blue: 0.83, alpha: 1)

    static var textColor: UIColor {
        return UILabel.appearance().textColor ?? .label
    }

    static var secondaryLabelColor: UIColor {
        return UIColor.systemGray
    }

    static let iconColor = UIColor.systemGray
    static let darkIconColor = UIColor.label

    static let htmlLineTextColor = UIColor.dynamic(
        light: UIColor(red: 0.408, green: 0.451, blue: 0.522, alpha: 1),
        dark: UIColor(red: 0.922, green: 0.933, blue: 0.945, alpha: 1)
    )

    // MARK: Separator

    static let separatorColor = UIColor.separator
    static let separatorHeight: CGFloat = 1

    // MARK: Scanning View

    static let documentCameraPreviewAspectRatio: CGFloat = 1.25  // 5:4
    static let scanningViewLabelMinHeightNumberOfLines: Int = 3
    static let scanningViewLabelBottomPadding: CGFloat = 24

    static let identityElementsUITheme: ElementsAppearance = {
        var identityElementsUITheme = ElementsAppearance.default

        var fonts = ElementsAppearance.Font()
        fonts.subheadline = preferredFont(forTextStyle: .body).withSize(14)
        fonts.subheadlineBold = preferredFont(forTextStyle: .body, weight: .bold).withSize(14)
        fonts.sectionHeader = preferredFont(forTextStyle: .body, weight: .semibold).withSize(13)
        fonts.caption = preferredFont(forTextStyle: .caption1, weight: .regular).withSize(12)
        fonts.footnote = preferredFont(forTextStyle: .footnote, weight: .regular)
        fonts.footnoteEmphasis = preferredFont(forTextStyle: .footnote, weight: .medium)

        identityElementsUITheme.fonts = fonts
        return identityElementsUITheme
    }()
}
