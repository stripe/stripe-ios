//
//  FormHeaderView.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 6/4/24.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class FormHeaderView: UIView {

    /// The form's heading, shown above the fields.
    static func title(for paymentMethodType: PaymentSheet.PaymentMethodType, shouldUseNewCardHeader: Bool) -> String {
        if paymentMethodType == .stripe(.card) {
            return shouldUseNewCardHeader ? String.Localized.add_new_card : String.Localized.add_card
        } else if paymentMethodType == .stripe(.USBankAccount) {
            return String.Localized.add_us_bank_account
        } else {
            return paymentMethodType.displayName
        }
    }

    /// The form's title for the sheet's navigation bar, which has far less room than the heading above.
    /// Each one names what the customer is entering instead of telling them to add it.
    static func navigationTitle(for paymentMethodType: PaymentSheet.PaymentMethodType) -> String {
        switch paymentMethodType {
        case .stripe(.card):
            return String.Localized.sheet_title_card_details
        case .stripe(.USBankAccount), .instantDebits, .linkCardBrand:
            return String.Localized.sheet_title_bank_details
        case .stripe, .external:
            // Every other payment method's own name already names the screen, and stays short.
            return paymentMethodType.displayName
        }
    }

    private lazy var label: UILabel = {
        let label = PaymentSheetUI.makeHeaderLabel(appearance: appearance)
        label.text = Self.title(for: paymentMethodType, shouldUseNewCardHeader: shouldUseNewCardHeader)
        return label
    }()

    private lazy var imageView: PaymentMethodTypeImageView? = {
        guard showsTitle else {
            // Without the title beside it, the icon reads as decoration.
            return nil
        }
        switch paymentMethodType {
        case .stripe(.card), .stripe(.USBankAccount):
            // Don't show an image on the form header for card and US bank account
            return nil
        default:
            return PaymentMethodTypeImageView(paymentMethodType: paymentMethodType,
                                              contrastMatchingColor: appearance.colors.componentText,
                                              currency: currency,
                                              iconStyle: appearance.iconStyle)
        }
    }()

    private var promoBadgeView: PromoBadgeView?

    private lazy var spacerView: UIView = {
        // This spacer makes sure that the promo badge is aligned correctly
        let spacerView = UIView()
        spacerView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return spacerView
    }()

    private lazy var stackView: UIStackView = {
        // The native sheet puts the title in the sheet's navigation bar instead, leaving only a promo badge here.
        var views: [UIView] = showsTitle ? [imageView, label].compactMap { $0 } : []
        if let promoBadgeView {
            views.append(contentsOf: [promoBadgeView, spacerView])
        }

        let stackView = UIStackView(arrangedSubviews: views)
        stackView.spacing = 12
        if imageView == nil {
            // Avoid stackview ambiguous height
            stackView.alignment = .fill
        } else {
            stackView.alignment = .center
        }
        return stackView
    }()

    private let paymentMethodType: PaymentSheet.PaymentMethodType
    private let shouldUseNewCardHeader: Bool // true if the customer has a saved payment method that is type card
    private let appearance: PaymentSheet.Appearance
    private let currency: String?
    /// False when the sheet's navigation bar shows the form's title, leaving this header to a promo badge alone.
    private let showsTitle: Bool
    private var incentive: PaymentMethodIncentive?

    init(
        paymentMethodType: PaymentSheet.PaymentMethodType,
        shouldUseNewCardHeader: Bool,
        appearance: PaymentSheet.Appearance,
        currency: String?,
        incentive: PaymentMethodIncentive?,
        showsTitle: Bool = true
    ) {
        self.paymentMethodType = paymentMethodType
        self.shouldUseNewCardHeader = shouldUseNewCardHeader
        self.appearance = appearance
        self.currency = currency
        self.showsTitle = showsTitle
        self.incentive = incentive
        self.promoBadgeView = Self.makePromoBadge(for: incentive, with: appearance)
        super.init(frame: .zero)
        addAndPinSubview(stackView)

        if let imageView {
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: 20),
                imageView.heightAnchor.constraint(equalToConstant: 20),
            ])
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setIncentive(_ incentive: PaymentMethodIncentive?) {
        guard incentive != self.incentive else {
            return
        }

        if let promoBadgeView {
            stackView.removeArrangedSubview(promoBadgeView)
            promoBadgeView.removeFromSuperview()

            stackView.removeArrangedSubview(spacerView)
            spacerView.removeFromSuperview()
        }

        self.incentive = incentive

        if let incentive {
            promoBadgeView = Self.makePromoBadge(for: incentive, with: appearance)
            if let promoBadgeView {
                stackView.addArrangedSubview(promoBadgeView)
                stackView.addArrangedSubview(spacerView)
            }
        }
    }

    private static func makePromoBadge(
        for incentive: PaymentMethodIncentive?,
        with appearance: PaymentSheet.Appearance
    ) -> PromoBadgeView? {
        guard let incentive else {
            return nil
        }

        return PromoBadgeView(
            appearance: appearance,
            tinyMode: false,
            text: incentive.displayText
        )
    }
}
