//
//  WalletHeaderView.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 11/9/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

import Foundation
import PassKit
import UIKit

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore

protocol WalletHeaderViewDelegate: AnyObject {
    func walletHeaderViewApplePayButtonTapped(
        _ header: PaymentSheetViewController.WalletHeaderView
    )

    func walletHeaderViewPayWithLinkTapped(
        _ header: PaymentSheetViewController.WalletHeaderView
    )
}

extension PaymentSheetViewController {
    /// A view that looks like:
    ///
    /// [Apple Pay button]
    /// [Link button]
    ///  --- or pay with ---
    ///
    final class WalletHeaderView: UIView {
        struct Constants {
            /// Space between buttons
            static let buttonSpacing: CGFloat = 8
            /// Space between the separator label and the last button
            static let labelSpacing: CGFloat = 24
            /// Height for the Apple Pay button
            static let applePayButtonHeight: CGFloat = 44
            /// Padding inside the native sheet's express checkout container
            static let containerPadding: CGFloat = 12
        }

        struct WalletOptions: OptionSet {
            let rawValue: Int

            static let applePay = WalletOptions(rawValue: 1 << 0)
            static let link = WalletOptions(rawValue: 1 << 1)
        }

        weak var delegate: WalletHeaderViewDelegate?

        var showsCardPaymentMessage: Bool = false {
            didSet {
                updateSeparatorLabel()
            }
        }

        private let options: WalletOptions
        private let appearance: PaymentSheet.Appearance
        private let applePayButtonType: PKPaymentButtonType
        private let isPaymentIntent: Bool
        /// On the native sheet, the buttons sit in a subtle material container under an "Express checkout" label,
        /// instead of above an "Or pay using" divider.
        private let usesExpressCheckoutContainer: Bool
        private let linkBrandProvider: () -> LinkBrand
        private var linkBrand: LinkBrand {
            didSet {
                guard oldValue != linkBrand else {
                    return
                }
                payWithLinkButton.brand = linkBrand
            }
        }
        private var stackView = UIStackView()
        private var linkAccountObserver: LinkAccountContextObserver?

        private lazy var payWithLinkButton: PayWithLinkButton = {
            let button = PayWithLinkButton(brand: linkBrand)
            if appearance.cornerRadius == nil, LiquidGlassDetector.isEnabledInMerchantApp {
                button.ios26_applyCapsuleCornerConfiguration()
            } else {
                button.cornerRadius = appearance.cornerRadius ?? PaymentSheet.Appearance.defaultCornerRadius
            }
            button.accessibilityIdentifier = "pay_with_link_button"
            button.addTarget(self, action: #selector(handleTapPayWithLink), for: .touchUpInside)
            return button
        }()

        private var isApplePayLastButton: Bool = false
        private var currentApplePayButtonStyle: PKPaymentButtonStyle?

        private var applePayButtonStyle: PKPaymentButtonStyle {
            appearance.colors.background.contrastingColor == .black ? .black : .white
        }

        private lazy var separatorLabel = SeparatorLabel()

        private var supportsApplePay: Bool {
            return options.contains(.applePay)
        }

        private var supportsPayWithLink: Bool {
            return options.contains(.link)
        }

        var separatorText: String {
            switch (isPaymentIntent, showsCardPaymentMessage) {
            case (true, true):
                return STPLocalizedString(
                    "Or pay with a card",
                    "Title of a section displayed below an Apple Pay button. The section contains a credit card form as an alternative way to pay.")
            case (true, false):
                return STPLocalizedString(
                    "Or pay using",
                    "Title of a section displayed below an Apple Pay button. The section contains alternative ways to pay.")
            case (false, true):
                return STPLocalizedString(
                    "Or use a card",
                    "Title of a section displayed below an Apple Pay button. The section contains a credit card form as an alternative way to set up.")
            case (false, false):
                return STPLocalizedString(
                    "Or use",
                    "Title of a section displayed below an Apple Pay button. The section contains alternative ways to set up.")
            }
        }

        init(options: WalletOptions,
             appearance: PaymentSheet.Appearance,
             applePayButtonType: PKPaymentButtonType = .plain,
             linkBrand: LinkBrand = .link,
             linkBrandProvider: (() -> LinkBrand)? = nil,
             isPaymentIntent: Bool = true,
             usesExpressCheckoutContainer: Bool = false,
             delegate: WalletHeaderViewDelegate?) {
            self.options = options
            self.appearance = appearance
            self.applePayButtonType = applePayButtonType
            self.linkBrand = linkBrand
            self.linkBrandProvider = linkBrandProvider ?? { linkBrand }
            self.isPaymentIntent = isPaymentIntent
            self.usesExpressCheckoutContainer = usesExpressCheckoutContainer
            self.delegate = delegate
            super.init(frame: .zero)

            buildAndPinStackView()
            linkAccountObserver = LinkAccountContextObserver { [weak self] _ in
                DispatchQueue.main.async {
                    self?.syncLinkBrand()
                }
            }
            _ = linkAccountObserver

            updateSeparatorLabel()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc func handleTapApplePay() {
            delegate?.walletHeaderViewApplePayButtonTapped(self)
        }

        @objc func handleTapPayWithLink() {
            delegate?.walletHeaderViewPayWithLinkTapped(self)
        }

        private func syncLinkBrand() {
            linkBrand = linkBrandProvider()
        }

        private func buildAndPinStackView() {
            var buttons: [UIView] = []

            let applePayButton = createApplePayButton()
            if supportsApplePay {
                buttons.append(applePayButton)
            }

            if supportsPayWithLink {
                buttons.append(payWithLinkButton)
            }

            if usesExpressCheckoutContainer {
                isApplePayLastButton = false
                buildExpressCheckoutContainer(buttons: buttons)
                return
            }

            stackView = UIStackView(arrangedSubviews: buttons + [separatorLabel])
            stackView.axis = .vertical
            stackView.spacing = Constants.buttonSpacing

            if let lastButton = buttons.last {
                stackView.setCustomSpacing(Constants.labelSpacing, after: lastButton)
                isApplePayLastButton = lastButton == applePayButton
            }

            addAndPinSubview(stackView)
        }
        static var expressCheckoutTitle: String {
            STPLocalizedString(
                "Express checkout",
                "Label above the Apple Pay and Link buttons, which pay in one step without filling in the form"
            )
        }

        private func buildExpressCheckoutContainer(buttons: [UIView]) {
            let titleLabel = UILabel()
            // Small caption type, tracked in slightly from the system's loose small-size tracking.
            titleLabel.attributedText = NSAttributedString(string: Self.expressCheckoutTitle, attributes: [.kern: -0.1])
            titleLabel.font = appearance.scaledFont(for: appearance.font.base.medium, style: .caption2, maximumPointSize: 18)
            // A step darker than the sheet's secondary text, so the caption stays above 4.5:1 on the container's fill.
            titleLabel.textColor = UIColor.dynamic(light: UIColor(hex: 0x545458), dark: .secondaryLabel)
            titleLabel.textAlignment = .center
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.accessibilityTraits = .header

            stackView = UIStackView(arrangedSubviews: [titleLabel] + buttons)
            stackView.axis = .vertical
            stackView.spacing = Constants.buttonSpacing
            stackView.setCustomSpacing(Constants.containerPadding - 2, after: titleLabel)
            stackView.isLayoutMarginsRelativeArrangement = true
            let padding = Constants.containerPadding
            stackView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: padding - 2, leading: padding, bottom: padding, trailing: padding)

            // A faint fill gives the group just enough contrast above the sheet, glass or opaque (Apple layers fills,
            // not more glass, on glass), with continuous corners concentric with the capsule buttons inside it.
            let container = UIView()
            container.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.1)
                    : UIColor.black.withAlphaComponent(0.06)
            }
            container.layer.cornerRadius = Constants.applePayButtonHeight / 2 + padding
            container.layer.cornerCurve = .continuous
            container.addAndPinSubview(stackView)
            addAndPinSubview(container)
        }

        private func regenerateApplePayButton() {

            // Find the Apple Pay button currently in the stackview
            guard let existingButtonIndex = stackView.arrangedSubviews.firstIndex(where: { view in
                view is PKPaymentButton
            }) else {
                return
            }
            let existingButton = stackView.arrangedSubviews[existingButtonIndex]

            // Remove old button
            existingButton.removeFromSuperview()
            stackView.removeArrangedSubview(existingButton)

            // Create fresh button with correct style
            let newButton = createApplePayButton()
            stackView.insertArrangedSubview(newButton, at: existingButtonIndex)
            if isApplePayLastButton {
                stackView.setCustomSpacing(Constants.labelSpacing, after: newButton)
            }
        }

        private func createApplePayButton() -> UIView {
            let style = applePayButtonStyle
            let button = PKPaymentButton(paymentButtonType: applePayButtonType, paymentButtonStyle: style)
            currentApplePayButtonStyle = style
            // The corner configuration API that powers ios26_applyDefaultCornerConfiguration doesn't work on PKPaymentButton
            // Instead, we set the cornerRadius directly to half the button height to emulate the behavior
            // TODO(gbirch): align Apple Pay button liquid glass styling with other elements
            if appearance.cornerRadius == nil, LiquidGlassDetector.isEnabledInMerchantApp {
                button.cornerRadius = Constants.applePayButtonHeight / 2
            } else {
                button.cornerRadius = appearance.cornerRadius ?? PaymentSheet.Appearance.defaultCornerRadius
            }

            button.accessibilityIdentifier = "apple_pay_button"
            button.addTarget(self, action: #selector(handleTapApplePay), for: .touchUpInside)

            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: Constants.applePayButtonHeight),
            ])
            return button
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, supportsApplePay else { return }
            // Recreate the currently visible button to fix iOS 26.2 rendering bug where the Apple Pay button, despite its frame width being correct, renders less wide than it should, *only* reproducible when the Link modal is shown first :|
            regenerateApplePayButton()
        }

        private func updateSeparatorLabel() {
            separatorLabel.textColor = appearance.colors.textSecondary
            separatorLabel.separatorColor = appearance.colors.background.contrastingColor.withAlphaComponent(0.2)
            separatorLabel.font = appearance.scaledFont(for: appearance.font.base.regular, style: .footnote, maximumPointSize: 21)
            separatorLabel.text = separatorText
        }

        override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
            super.traitCollectionDidChange(previousTraitCollection)
            // Replacing an unchanged PKPaymentButton makes it flash during presentation.
            if currentApplePayButtonStyle != applePayButtonStyle {
                regenerateApplePayButton()
            }
            updateSeparatorLabel()
        }
    }
}

// MARK: - EventHandler
extension PaymentSheetViewController.WalletHeaderView: EventHandler {
    func handleEvent(_ event: STPEvent) {
        switch event {
        case .shouldEnableUserInteraction:
            alpha = 1
        case .shouldDisableUserInteraction:
            alpha = 0.8
        default:
            break
        }
    }
}
