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
        // The inline verification may already have sent a code. Verifying with it keeps that code working, where a new verification would send another one.
        if let linkInlineAuth, linkInlineAuth.linkAccount === linkAccount,
           linkInlineAuth.verifyFromCardForm(
            presentingViewController: formViewController,
            onResult: { [weak self] result in
                guard case .completed = result else { return }
                self?.startLoadingDefaultLinkCard()
            },
            completion: { [weak self, weak formViewController] result in
                self?.cardFormLinkVerificationDidFinish(result, formViewController: formViewController)
            }
           ) {
            return
        }
        let verificationController = LinkVerificationController(
            mode: .inlineLogin,
            linkAccount: linkAccount,
            brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: linkAccount),
            configuration: configuration,
            analyticsHelper: analyticsHelper.linkAnalytics
        )
        verificationController.present(from: formViewController, onResult: { [weak self] result in
            guard let self, case .completed = result else { return }
            // Verifying changes the account in place, which LinkAccountContext doesn't announce.
            self.linkInlineAuth?.linkAccountMayHaveBeenVerifiedElsewhere()
            // Starts loading the card while the dialog closes, so the prompt rarely needs to show a spinner.
            self.startLoadingDefaultLinkCard()
        }) { [weak self, weak formViewController] result in
            self?.cardFormLinkVerificationDidFinish(result, formViewController: formViewController)
        }
    }

    /// Continues once the Link dialog opened from the card form has dismissed.
    private func cardFormLinkVerificationDidFinish(_ result: LinkVerificationResult, formViewController: EmbeddedFormViewController?) {
        guard let formViewController else {
            clearCardFormLinkPreselection()
            return
        }
        switch result {
        case .completed:
            embeddedPaymentMethodsView.updateLinkRow(for: LinkAccountContext.shared.account, animated: false)
            preselectDefaultLinkCard(from: formViewController)
        case .canceled, .failed, .switchAccount:
            formViewController.isUserInteractionEnabled = true
            // Hides the prompt if the customer is no longer eligible, e.g. after logging out.
            updateCardFormLinkStepUp(for: formViewController)
        }
    }

    /// Starts loading the card the Link wallet would select first, usually the customer's default, if it isn't loading already.
    private func startLoadingDefaultLinkCard() {
        guard cardFormLinkPreselectionTask == nil,
              let linkAccount = LinkAccountContext.shared.account, linkAccount.sessionState == .verified else {
            return
        }
        cardFormLinkPreselectionResult = nil
        cardFormLinkPreselectionAccount = linkAccount
        cardFormLinkPreselectionTask = Task { @MainActor [weak self] in
            guard let self else { return .failure(.loadFailed) }
            // The prompt offers saved cards, like the Link wallet it opens otherwise.
            let result = await self.loadDefaultLinkConfirmOption(linkAccount: linkAccount, supportedPaymentMethodTypes: [.card])
            self.cardFormLinkPreselectionResult = result
            return result
        }
    }

    /// Selects the default Link card once it's loaded, showing a spinner on the prompt until then.
    private func preselectDefaultLinkCard(from formViewController: EmbeddedFormViewController) {
        startLoadingDefaultLinkCard()
        guard let linkAccount = cardFormLinkPreselectionAccount, let task = cardFormLinkPreselectionTask else {
            formViewController.isUserInteractionEnabled = true
            updateCardFormLinkStepUp(for: formViewController)
            return
        }
        if let result = cardFormLinkPreselectionResult {
            clearCardFormLinkPreselection()
            finishPreselectingDefaultLinkCard(result, linkAccount: linkAccount, from: formViewController)
            return
        }
        formViewController.setLinkStepUpLoading(true)
        Task { @MainActor [weak self, weak formViewController] in
            let result = await task.value
            guard let self else { return }
            self.clearCardFormLinkPreselection()
            guard let formViewController else { return }
            self.finishPreselectingDefaultLinkCard(result, linkAccount: linkAccount, from: formViewController)
        }
    }

    private func clearCardFormLinkPreselection() {
        cardFormLinkPreselectionTask = nil
        cardFormLinkPreselectionResult = nil
        cardFormLinkPreselectionAccount = nil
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
                preselectedLinkPaymentDetailsID = paymentDetails.stripeID
                // Shows the customer which card was picked before the form closes.
                formViewController.showLinkStepUpSelection(paymentDetails)
            }
            // Shows the Link-only row while the card form still covers the list, so the form closes onto it rather than the list changing after.
            selectLink(with: confirmOption, completesImmediateRowSelection: false)
            // Keeps the form from changing while it closes.
            formViewController.isUserInteractionEnabled = false
            DispatchQueue.main.asyncAfter(deadline: .now() + cardFormLinkSelectionDisplayDuration) { [weak self, weak formViewController] in
                guard let self, let formViewController else { return }
                self.closeCardFormAfterSelectingLink(formViewController)
            }
        case .failure(let reason):
            analyticsHelper.linkAnalytics.logEmbeddedCardFormStepUpPreselectionFellBack(reason: reason.rawValue)
            formViewController.isUserInteractionEnabled = false
            presentLinkWallet(revertsSelectionOnClose: false, source: .cardForm, from: formViewController)
        }
    }

    private func closeCardFormAfterSelectingLink(_ formViewController: EmbeddedFormViewController) {
        formViewController.dismiss(animated: true) {
            self.completeImmediateRowSelectionIfNeeded()
            // The customer pays back in the merchant's app, as after closing the form.
            if case let .confirm(completion) = self.configuration.formSheetAction {
                completion(.canceled)
            }
        }
    }
}
