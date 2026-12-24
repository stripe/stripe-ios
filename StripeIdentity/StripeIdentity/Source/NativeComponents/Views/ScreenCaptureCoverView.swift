//
//  ScreenCaptureCoverView.swift
//  StripeIdentity
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// Covers its superview while the screen is recorded, mirrored or shared.
/// The navigation bar is not covered, so the user can still leave.
final class ScreenCaptureCoverView: UIView {
    init() {
        super.init(frame: .zero)

        isHidden = true
        backgroundColor = .systemBackground

        let icon = UIImageView(
            image: UIImage(systemName: "eye.slash", withConfiguration: UIImage.SymbolConfiguration(textStyle: .largeTitle))
        )
        icon.contentMode = .center
        icon.tintColor = .secondaryLabel
        addAndPinSubview(icon)

        // A screen can open the keyboard while it is covered
        for name in [UIScreen.capturedDidChangeNotification, UIResponder.keyboardWillShowNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(update), name: name, object: nil)
        }
        update()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func update() {
        let isCaptured = UIScreen.main.isCaptured
        if isHidden == isCaptured {
            isHidden = !isCaptured
            accessibilityViewIsModal = isCaptured
            // Move VoiceOver away from the covered content
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
        if isCaptured {
            // The keyboard is above the cover and can suggest personal data and codes
            superview?.endEditing(true)
        }
    }
}
