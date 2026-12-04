//
//  EmbeddedLinkCardFormStepUpView.swift
//  StripePaymentSheet
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// A button at the top of Embedded's card form that offers a returning Link customer their saved Link payment methods, instead of typing in a card.
final class EmbeddedLinkCardFormStepUpView: UIControl {
    let email: String
    private let appearance: PaymentSheet.Appearance
    private let didTap: () -> Void

    private let titleLabel = UILabel()
    private let emailLabel = UILabel()
    private let logoView: UIImageView
    private let chevronView = UIImageView()
    private let loadingIndicator: ActivityIndicator

    /// Whether the prompt shows a spinner in place of its chevron, e.g. while the customer's Link cards load.
    var isLoading: Bool = false {
        didSet {
            guard isLoading != oldValue else { return }
            chevronView.isHidden = isLoading
            loadingIndicator.isHidden = !isLoading
            if isLoading {
                loadingIndicator.startAnimating()
            } else {
                loadingIndicator.stopAnimating()
            }
        }
    }

    init(email: String, linkBrand: LinkBrand, appearance: PaymentSheet.Appearance, didTap: @escaping () -> Void) {
        self.email = email
        self.appearance = appearance
        self.didTap = didTap
        self.logoView = UIImageView(image: linkBrand.paymentSheetLogoImage)
        self.loadingIndicator = ActivityIndicator(size: .medium)
        super.init(frame: .zero)

        titleLabel.text = Self.title
        titleLabel.font = appearance.scaledFont(for: appearance.font.base.medium, style: .callout, maximumPointSize: 30)
        titleLabel.textColor = appearance.colors.componentText
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0

        emailLabel.text = email
        emailLabel.font = appearance.scaledFont(for: appearance.font.base.regular, style: .subheadline, maximumPointSize: 25)
        emailLabel.textColor = appearance.colors.textSecondary
        emailLabel.adjustsFontForContentSizeCategory = true
        // Keep the domain visible for long emails.
        emailLabel.lineBreakMode = .byTruncatingMiddle

        logoView.contentMode = .scaleAspectFit
        let logoSize = linkBrand.paymentSheetLogoImage.size
        let logoAspectRatio = logoSize.height > 0 ? logoSize.width / logoSize.height : 1
        NSLayoutConstraint.activate([
            logoView.heightAnchor.constraint(equalToConstant: titleLabel.font.lineHeight * 0.9),
            logoView.widthAnchor.constraint(equalTo: logoView.heightAnchor, multiplier: logoAspectRatio),
        ])

        chevronView.image = Image.icon_chevron_right.makeImage(template: true).imageFlippedForRightToLeftLayoutDirection()
        chevronView.tintColor = appearance.colors.componentText
        chevronView.contentMode = .scaleAspectFit

        loadingIndicator.tintColor = appearance.colors.primary
        loadingIndicator.isHidden = true

        let textStack = UIStackView(arrangedSubviews: [titleLabel, emailLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        let content = UIStackView(arrangedSubviews: [textStack, logoView, chevronView, loadingIndicator])
        content.alignment = .center
        content.spacing = 12
        content.setCustomSpacing(10, after: logoView)
        content.isUserInteractionEnabled = false
        [logoView, chevronView, loadingIndicator].forEach {
            $0.setContentHuggingPriority(.required, for: .horizontal)
            $0.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        addAndPinSubview(content, directionalLayoutMargins: .init(top: 14, leading: 16, bottom: 14, trailing: 16))

        backgroundColor = appearance.colors.componentBackground
        layer.borderWidth = appearance.borderWidth
        applyCornerRadius(appearance: appearance.asElementsTheme)
        updateBorderColor()

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [Self.title, linkBrand.accessibilityDisplayName, email].joined(separator: ", ")
        accessibilityIdentifier = "embedded_link_card_form_step_up"

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static var title: String {
        STPLocalizedString(
            "Choose a saved card",
            "Title of a button at the top of the card form that opens the customer's Link account to pay with a card they saved there."
        )
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.5 : 1
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorderColor()
    }

    private func updateBorderColor() {
        layer.borderColor = appearance.colors.componentBorder.resolvedColor(with: traitCollection).cgColor
    }

    @objc private func handleTap() {
        didTap()
    }
}
