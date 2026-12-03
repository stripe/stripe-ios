//
//  EmbeddedPaymentElement+CardFormLinkStepUp.swift
//  StripePaymentSheet
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
import UIKit

/// The Link prompt at the top of the card form, which offers a returning Link customer the cards they saved to Link.
extension EmbeddedPaymentElement {
    /// Shows the Link prompt on `formViewController`, about to be presented, if the customer is eligible and in the experiment's treatment.
    /// Logs exposure to the experiment the first time an eligible customer opens the card form.
    func updateCardFormLinkStepUp(for formViewController: EmbeddedFormViewController) {
        let linkAccount = LinkAccountContext.shared.account
        let linkBrand = configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: linkAccount)
        // Checkout Elements doesn't offer Link from inline entry points yet.
        guard checkout == nil, !hasConfirmedIntent,
              let eligibleLinkAccount = EmbeddedLinkCardFormStepUpEligibility.eligibleLinkAccount(
                for: formViewController.paymentMethodType,
                elementsSession: elementsSession,
                configuration: configuration,
                linkAccount: linkAccount
              ) else {
            formViewController.setLinkStepUp(email: nil, linkBrand: linkBrand)
            return
        }
        let experiment = EmbeddedLinkCardFormStepUpExperiment(
            elementsSession: elementsSession,
            dimensions: cardFormLinkStepUpExperimentDimensions(linkAccount: eligibleLinkAccount)
        )
        // Playground overrides aren't real assignments.
        if let experiment, !didLogCardFormLinkStepUpExposure, PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride == nil {
            didLogCardFormLinkStepUpExposure = true
            analyticsHelper.experimentAnalyticsHelper.logExposure(experiment: experiment)
        }
        let showsPrompt = EmbeddedLinkCardFormStepUpExperiment.showsPrompt(for: experiment)
        formViewController.setLinkStepUp(email: showsPrompt ? eligibleLinkAccount.email : nil, linkBrand: linkBrand)
    }

    private func cardFormLinkStepUpExperimentDimensions(linkAccount: PaymentSheetLinkAccount) -> [String: String] {
        var dimensions = Self.linkInlineVerificationExperimentDimensions(configuration: configuration, loadResult: loadResult, coordinator: nil)
        dimensions["link_login_state"] = linkAccount.sessionState == .verified ? "verified" : "requires_verification"
        // Whether the customer already saw inline verification on the Link row, which the prompt may follow.
        dimensions["inline_verification_shown"] = placesLinkFirst.description
        return dimensions
    }

    /// Asks the customer to verify if they need to, then opens the Link wallet to pick a card.
    /// A picked card replaces the card form with the Link-only row. Otherwise the customer is back on the card form.
    func presentLinkFromCardForm(_ formViewController: EmbeddedFormViewController) {
        guard let linkAccount = LinkAccountContext.shared.account, linkAccount.isRegistered else {
            updateCardFormLinkStepUp(for: formViewController)
            return
        }
        let requiresVerification = linkAccount.sessionState != .verified
        analyticsHelper.linkAnalytics.logEmbeddedCardFormStepUpTapped(requiresVerification: requiresVerification)
        // Blocks a second tap until the wallet or the dialog is up and, for the wallet, until it closes.
        formViewController.isUserInteractionEnabled = false
        guard requiresVerification else {
            presentLinkWallet(revertsSelectionOnClose: false, source: .cardForm, from: formViewController)
            return
        }
        let verificationController = LinkVerificationController(
            mode: .inlineLogin,
            linkAccount: linkAccount,
            brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: linkAccount),
            configuration: configuration,
            analyticsHelper: analyticsHelper.linkAnalytics
        )
        verificationController.present(from: formViewController) { [weak self, weak formViewController] result in
            guard let self, let formViewController else { return }
            switch result {
            case .completed:
                // Verifying changes the account in place, which LinkAccountContext doesn't announce.
                self.linkInlineAuth?.linkAccountMayHaveBeenVerifiedElsewhere()
                self.embeddedPaymentMethodsView.updateLinkRow(for: LinkAccountContext.shared.account, animated: false)
                self.presentLinkWallet(revertsSelectionOnClose: false, source: .cardForm, from: formViewController)
            case .canceled, .failed, .switchAccount:
                formViewController.isUserInteractionEnabled = true
                // Hides the prompt if the customer is no longer eligible, e.g. after logging out.
                self.updateCardFormLinkStepUp(for: formViewController)
            }
        }
    }
}
