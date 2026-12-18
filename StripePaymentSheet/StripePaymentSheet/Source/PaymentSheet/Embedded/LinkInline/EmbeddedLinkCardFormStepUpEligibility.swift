//
//  EmbeddedLinkCardFormStepUpEligibility.swift
//  StripePaymentSheet
//

@_spi(InternalOnlyAPI) import StripePayments

/// Decides whether Embedded's card form can offer a returning Link customer their saved Link payment methods.
enum EmbeddedLinkCardFormStepUpEligibility {
    /// Returns the returning customer's Link account if the card form for `paymentMethodType` can show the Link prompt.
    @MainActor
    static func eligibleLinkAccount(
        for paymentMethodType: PaymentSheet.PaymentMethodType,
        elementsSession: STPElementsSession,
        configuration: EmbeddedPaymentElement.Configuration,
        linkAccount: PaymentSheetLinkAccount?
    ) -> PaymentSheetLinkAccount? {
        guard paymentMethodType == .stripe(.card) else { return nil }
        // The prompt offers saved cards, which Link can't use if the session only takes other funding sources, like bank accounts.
        guard elementsSession.supportsLinkCard else { return nil }
        guard PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration) else { return nil }
        // Only returning customers found by the lookup, whether they still need to verify or already did.
        guard let linkAccount, linkAccount.isRegistered,
              linkAccount.sessionState == .requiresVerification || linkAccount.sessionState == .verified else {
            return nil
        }
        // The prompt opens the native Link wallet, which can only handle Link credentials in attested apps.
        guard linkAccount.useMobileEndpoints, deviceCanUseNativeLink(elementsSession: elementsSession, configuration: configuration) else {
            return nil
        }
        guard linkAccount.currentSession?.mobileFallbackWebviewParams?.webviewRequirementType != .required else {
            return nil
        }
        return linkAccount
    }
}
