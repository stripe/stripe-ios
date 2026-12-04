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

    /// Asks the customer to verify if they need to, then closes the card form with their default Link card selected on the Link-only row.
    /// Opens the Link wallet to pick a card instead if that card can't be used without it. Otherwise the customer is back on the card form.
    func presentLinkFromCardForm(_ formViewController: EmbeddedFormViewController) {
        guard cardFormLinkPreselectionTask == nil else { return }
        guard let linkAccount = LinkAccountContext.shared.account, linkAccount.isRegistered else {
            updateCardFormLinkStepUp(for: formViewController)
            return
        }
        let requiresVerification = linkAccount.sessionState != .verified
        analyticsHelper.linkAnalytics.logEmbeddedCardFormStepUpTapped(requiresVerification: requiresVerification)
        // Blocks a second tap until the dialog is up and, after that, until the form is back or closed.
        formViewController.isUserInteractionEnabled = false
        guard requiresVerification else {
            preselectDefaultLinkCard(from: formViewController)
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
                self.preselectDefaultLinkCard(from: formViewController)
            case .canceled, .failed, .switchAccount:
                formViewController.isUserInteractionEnabled = true
                // Hides the prompt if the customer is no longer eligible, e.g. after logging out.
                self.updateCardFormLinkStepUp(for: formViewController)
            }
        }
    }

    /// Loads the card the Link wallet would select first, usually the customer's default, while the prompt shows a spinner.
    private func preselectDefaultLinkCard(from formViewController: EmbeddedFormViewController) {
        guard let linkAccount = LinkAccountContext.shared.account, linkAccount.sessionState == .verified else {
            formViewController.isUserInteractionEnabled = true
            updateCardFormLinkStepUp(for: formViewController)
            return
        }
        formViewController.setLinkStepUpLoading(true)
        cardFormLinkPreselectionTask = Task { @MainActor [weak self, weak formViewController] in
            guard let self else { return }
            // The prompt offers saved cards, like the Link wallet it opens otherwise.
            let result = await self.loadDefaultLinkConfirmOption(linkAccount: linkAccount, supportedPaymentMethodTypes: [.card])
            self.cardFormLinkPreselectionTask = nil
            guard let formViewController else { return }
            self.finishPreselectingDefaultLinkCard(result, linkAccount: linkAccount, from: formViewController)
        }
    }

    func finishPreselectingDefaultLinkCard(
        _ result: Result<PaymentSheet.LinkConfirmOption, LinkPreselectionFallbackReason>,
        linkAccount: PaymentSheetLinkAccount,
        from formViewController: EmbeddedFormViewController
    ) {
        formViewController.setLinkStepUpLoading(false)
        // Drop the result if the account changed, or the selection changed some other way, e.g. the merchant cleared it.
        // The customer can't close the form themselves while it loads.
        guard !hasConfirmedIntent,
              LinkAccountContext.shared.account === linkAccount,
              linkAccount.sessionState == .verified,
              selectedFormViewController === formViewController else {
            updateCardFormLinkStepUp(for: formViewController)
            return
        }
        switch result {
        case .success(let confirmOption):
            if case .withPaymentDetails(_, _, let paymentDetails, _, _) = confirmOption {
                analyticsHelper.linkAnalytics.logEmbeddedCardFormStepUpPreselected(paymentDetailsType: paymentDetails.type.rawValue)
            }
            // Keeps the form from changing while it closes.
            formViewController.isUserInteractionEnabled = false
            formViewController.dismiss(animated: true) {
                if case .withPaymentDetails(_, _, let paymentDetails, _, _) = confirmOption {
                    self.preselectedLinkPaymentDetailsID = paymentDetails.stripeID
                }
                self.selectLink(with: confirmOption)
                // The customer hasn't seen which card was picked, so they pay back in the merchant's app, as after closing the form.
                if case let .confirm(completion) = self.configuration.formSheetAction {
                    completion(.canceled)
                }
            }
        case .failure(let reason):
            analyticsHelper.linkAnalytics.logEmbeddedCardFormStepUpPreselectionFellBack(reason: reason.rawValue)
            formViewController.isUserInteractionEnabled = false
            presentLinkWallet(revertsSelectionOnClose: false, source: .cardForm, from: formViewController)
        }
    }
}
