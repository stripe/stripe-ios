//
//  BiometricConsentViewController.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 10/29/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class BiometricConsentViewController: IdentityFlowViewController {

    private let multilineContent = MultilineIconLabelHTMLView()
    private let privacyPolicyView = HTMLTextView()

    /// At the accessibility text sizes, a privacy policy below the buttons would leave almost no room for the
    /// consent text, so it scrolls with the text.
    private lazy var privacyPolicyScrolls = traitCollection.preferredContentSizeCategory.isAccessibilityCategory

    private lazy var contentStackView: UIStackView = {
        let stackView = UIStackView(arrangedSubviews: privacyPolicyScrolls ? [multilineContent, privacyPolicyView] : [multilineContent])
        stackView.axis = .vertical
        stackView.spacing = Style.contentTopPadding
        return stackView
    }()

    let brandLogo: UIImage
    let showsStripeLogo: Bool
    let consentContent: StripeAPI.VerificationPageStaticContentConsentPage
    let configuration: IdentityVerificationSheet.Configuration.BiometricConsentConfiguration?

    struct Style {
        static let contentHorizontalPadding: CGFloat = 32
        static let contentTopPadding: CGFloat = 16
        static let contentBottomPadding: CGFloat = 8
    }

    private var consentSelection: Bool?

    private var isSaving = false {
        didSet {
            updateUI()
        }
    }

    var scrolledToBottom = false {
        didSet {
            updateUI()
        }
    }

    private var contentSizeObservation: NSKeyValueObservation?

    private var privacyPolicyViewModel: HTMLTextView.ViewModel {
        return .init(
            text: consentContent.privacyPolicy,
            style: .html(makeStyle: IdentityFlowView.privacyPolicyLineContentStyle),
            didOpenURL: { [weak self] url in
                self?.openInSafariViewController(url: url)
            }
        )
    }

    var flowViewModel: IdentityFlowView.ViewModel {

        // Display loading indicator on user's selection while saving
        let acceptButtonState: IdentityFlowView.ViewModel.Button.State
        let declineButtonState: IdentityFlowView.ViewModel.Button.State

        switch (isSaving, consentSelection) {
        case (true, true):
            acceptButtonState = .loading
            declineButtonState = .disabled
        case (true, false):
            acceptButtonState = .disabled
            declineButtonState = .loading
        default:
            acceptButtonState = .enabled
            declineButtonState = .enabled
        }

        var buttons: [IdentityFlowView.ViewModel.Button] = []
        if scrolledToBottom {
            buttons.append(
                .init(
                    text: consentContent.acceptButtonText,
                    state: acceptButtonState,
                    didTap: { [weak self] in
                        self?.didTapButton(consentValue: true)
                    }
                )
            )
        } else {
            buttons.append(
                .init(
                    text: consentContent.scrollToContinueButtonText,
                    state: .disabled,
                    didTap: {}
                )
            )
        }
        if configuration?.hideDeclineButton != true {
            buttons.append(
                .init(
                    text: consentContent.declineButtonText,
                    state: declineButtonState,
                    isPrimary: false,
                    didTap: { [weak self] in
                        self?.didTapButton(consentValue: false)
                    }
                )
            )
        }

        return .init(
            headerViewModel: .init(
                backgroundColor: .systemBackground,
                headerType: {
                    if configuration?.hideBrandingHeader == true
                        || sheetController?.flowController.visitedIndividualWelcomePage == true
                    {
                        return .plain
                    } else {
                        // Otherwise this is the first screen, show icons
                        return .banner(
                            iconViewModel: .init(
                                iconType: showsStripeLogo ? .brand : .plain,
                                iconImage: brandLogo,
                                iconImageContentMode: .scaleToFill,
                                useLargeIcon: true
                            )
                        )
                    }
                }(),
                titleText: consentContent.title,
                subtitleText: consentContent.subtitle
            ),
            contentViewModel: .init(
                view: contentStackView,
                inset: .init(top: Style.contentTopPadding, leading: Style.contentHorizontalPadding, bottom: Style.contentBottomPadding, trailing: Style.contentHorizontalPadding)
            ),
            buttons: buttons,
            buttonBottomContentView: privacyPolicyScrolls ? nil : privacyPolicyView,
            scrollViewDelegate: self,
            flowViewDelegate: self
        )
    }

    init(
        brandLogo: UIImage,
        showsStripeLogo: Bool,
        consentContent: StripeAPI.VerificationPageStaticContentConsentPage,
        configuration: IdentityVerificationSheet.Configuration.BiometricConsentConfiguration? = nil,
        sheetController: VerificationSheetControllerProtocol
    ) throws {
        self.brandLogo = brandLogo
        self.showsStripeLogo = showsStripeLogo
        self.consentContent = consentContent
        self.configuration = configuration
        super.init(sheetController: sheetController, analyticsScreenName: .biometricConsent)

        // If HTML fails to render, throw error since it's unacceptable to not
        // display consent copy
        try multilineContent.configure(
            with: .init(
                lines: consentContent.lines.map {
                    return ($0.icon, $0.content)
                },
                textColor: .label
            ) { [weak self] url in
                self?.presentBottomsheet(withUrl: url)
            }
        )

        // Validate and configure the privacy policy.
        try privacyPolicyView.configure(with: privacyPolicyViewModel)

        updateUI()
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

}

// MARK: - Private Helpers

extension BiometricConsentViewController {

    fileprivate func updateUI() {
        configure(
            backButtonTitle: STPLocalizedString(
                "Consent",
                "Back button title for returning to consent screen of Identity verification"
            ),
            viewModel: flowViewModel
        )
    }

    fileprivate func didTapButton(consentValue: Bool) {
        consentSelection = consentValue
        isSaving = true
        sheetController?.saveAndTransition(
            from: analyticsScreenName,
            collectedData: .init(
                biometricConsent: consentValue
            )
        ) { [weak self] in
            self?.isSaving = false
        }
    }
}

// MARK: - IdentityDataCollecting

extension BiometricConsentViewController: IdentityDataCollecting {
    var collectedFields: Set<StripeAPI.VerificationPageFieldType> {
        return [.biometricConsent]
    }
}

// MARK: - UIScrollViewDelegate
extension BiometricConsentViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let endOffset = scrollView.contentSize.height - scrollView.frame.height + scrollView.contentInset.bottom
        // UIKit rounds the offset to pixels
        if !scrolledToBottom, scrollView.contentSize.height > 0, scrollView.contentOffset.y >= endOffset - 1 {
            scrolledToBottom = true
        }
    }
}

// MARK: - IdentityFlowViewDelegate
extension BiometricConsentViewController: IdentityFlowViewDelegate {
    func scrollViewFullyLaidOut(_ scrollView: UIScrollView) {
        // If all of the content is visible, the user cannot scroll
        scrollViewDidScroll(scrollView)

        // The content gets its size after this, and the size changes when the text wraps
        contentSizeObservation = contentSizeObservation ?? scrollView.observe(\.contentSize) { [weak self] scrollView, _ in
            self?.scrollViewDidScroll(scrollView)
        }
    }
}
