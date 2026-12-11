//
//  LinkAnalyticsHelper.swift
//  StripePaymentSheet
//
//  Created by Ramon Torres on 2/22/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

/// Analytics for one Link flow. Checkout context stays with the flow, not the shared Link account.
struct LinkAnalyticsHelper {
    private let analyticsClient: STPAnalyticsClient
    /// The Checkout Session ID attached to this flow's Link events. Nil for ordinary MPE and standalone Link.
    private let checkoutSessionID: String?

    init(analyticsClient: STPAnalyticsClient = .sharedClient, checkoutSessionID: String? = nil) {
        self.analyticsClient = analyticsClient
        self.checkoutSessionID = checkoutSessionID
    }

    // MARK: - Signup

    func logSignupCheckboxChecked() {
        analyticsClient.logPaymentSheetEvent(event: .linkSignupCheckboxChecked, checkoutSessionID: checkoutSessionID)
    }

    func logSignupFlowPresented() {
        analyticsClient.logPaymentSheetEvent(event: .linkSignupFlowPresented, checkoutSessionID: checkoutSessionID)
    }

    func logSignupStart() {
        AnalyticsHelper.shared.startTimeMeasurement(.linkSignup)
        analyticsClient.logPaymentSheetEvent(event: .linkSignupStart, checkoutSessionID: checkoutSessionID)
    }
    func logInvalidSessionState(sessionState: PaymentSheetLinkAccount.SessionState) {
        let params = ["sessionState": sessionState.rawValue]
        analyticsClient.logPaymentSheetEvent(event: .linkSignupFailureInvalidSessionState, checkoutSessionID: checkoutSessionID, params: params)
    }

    func logSignupComplete() {
        let duration = AnalyticsHelper.shared.getDuration(for: .linkSignup)
        analyticsClient.logPaymentSheetEvent(event: .linkSignupComplete, checkoutSessionID: checkoutSessionID, duration: duration)
    }

    func logSignupFailure(error: Error) {
        var params: [String: Any] = [:]
        if let stripeError = error as? StripeError,
           case .apiError(let stripeAPIError) = stripeError,
           let message = stripeAPIError.message{
            params["error_message"] = message
        }
        analyticsClient.logPaymentSheetEvent(event: .linkSignupFailure, checkoutSessionID: checkoutSessionID, error: error, params: params)
    }

    func logSignupFailureAccountExists() {
        analyticsClient.logPaymentSheetEvent(event: .linkSignupFailureAccountExists, checkoutSessionID: checkoutSessionID)
    }

    func logCreatePaymentDetailsFailure(error: Error) {
        analyticsClient.logPaymentSheetEvent(event: .linkCreatePaymentDetailsFailure, checkoutSessionID: checkoutSessionID, error: error)
    }

    func logSharePaymentDetailsFailure(error: Error) {
        analyticsClient.logPaymentSheetEvent(event: .linkSharePaymentDetailsFailure, checkoutSessionID: checkoutSessionID, error: error)
    }

    func logAccountLookupComplete(lookupResult: ConsumerSession.LookupResponse.ResponseType) {
        let params = ["lookupResult": lookupResult.analyticValue]
        analyticsClient.logPaymentSheetEvent(event: .linkAccountLookupComplete, checkoutSessionID: checkoutSessionID, params: params)
    }

    func logAccountLookupFailure(error: Error) {
        analyticsClient.logPaymentSheetEvent(event: .linkAccountLookupFailure, checkoutSessionID: checkoutSessionID, error: error)
    }

    func logEmailSuggestionAccepted() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmailSuggestionAccepted, checkoutSessionID: checkoutSessionID)
    }

    func logInlineSignupShown(mode: LinkInlineSignupViewModel.Mode) {
        let params = ["mode": mode.analyticsValue]
        analyticsClient.logPaymentSheetEvent(event: .linkInlineSignupShown, checkoutSessionID: checkoutSessionID, params: params)
    }

    // MARK: - 2FA

    /// Where the customer enters a Link verification code, for flows that move between presentations.
    enum AuthSurface: String {
        case embeddedInline = "embedded_inline"
        case embeddedDialog = "embedded_dialog"
    }

    private func verificationParams(_ type: SupportedVerificationType?, surface: AuthSurface?) -> [String: Any] {
        var params: [String: Any] = [:]
        if let type {
            params["verification_type"] = type.rawValue
        }
        if let surface {
            params["link_auth_surface"] = surface.rawValue
        }
        return params
    }

    func log2FAStart(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FAStart, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func log2FAStartFailure(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FAStartFailure, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func log2FAComplete(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FAComplete, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func log2FAFailure(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FAFailure, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func log2FACancel(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FACancel, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func log2FAResendCode(type: SupportedVerificationType?, surface: AuthSurface? = nil) {
        analyticsClient.logPaymentSheetEvent(event: .link2FAResendCode, checkoutSessionID: checkoutSessionID, params: verificationParams(type, surface: surface))
    }

    func logBailedToWebFlow() {
        analyticsClient.logPaymentSheetEvent(event: .linkNativeBailed, checkoutSessionID: checkoutSessionID)
    }

    // MARK: - Embedded inline verification

    /// The card was first on screen.
    func logEmbeddedInlineAuthShown() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthShown, checkoutSessionID: checkoutSessionID)
    }

    /// The customer started typing their code in the card.
    func logEmbeddedInlineAuthFocused() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthFocused, checkoutSessionID: checkoutSessionID)
    }

    func logEmbeddedInlineAuthDialogShown(reason: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthDialogShown, checkoutSessionID: checkoutSessionID, params: ["reason": reason])
    }

    /// The customer closed the card.
    func logEmbeddedInlineAuthDismissed() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthDismissed, checkoutSessionID: checkoutSessionID)
    }

    /// The card went back to the regular Link row without the customer closing it.
    func logEmbeddedInlineAuthFellBack(reason: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthFellBack, checkoutSessionID: checkoutSessionID, params: ["reason": reason])
    }

    func logEmbeddedInlineAuthWalletSelected() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthWalletSelected, checkoutSessionID: checkoutSessionID)
    }

    func logEmbeddedInlineAuthWalletClosed() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthWalletClosed, checkoutSessionID: checkoutSessionID)
    }

    /// The customer left the Link-only list through "Pay another way" in the Link wallet, which shows the other payment methods again.
    func logEmbeddedInlineAuthPaidAnotherWay() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthPaidAnotherWay, checkoutSessionID: checkoutSessionID)
    }

    /// After verifying, the Link row was selected with the customer's default Link payment method instead of opening the wallet.
    func logEmbeddedInlineAuthPreselected(paymentDetailsType: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthPreselected, checkoutSessionID: checkoutSessionID, params: ["payment_details_type": paymentDetailsType])
    }

    /// After verifying, the default Link payment method couldn't be used without the wallet, so the wallet opened instead.
    func logEmbeddedInlineAuthPreselectionFellBack(reason: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthPreselectionFellBack, checkoutSessionID: checkoutSessionID, params: ["reason": reason])
    }

    /// A returning customer who needs to verify didn't get the card.
    func logEmbeddedInlineAuthIneligible(reason: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedInlineAuthIneligible, checkoutSessionID: checkoutSessionID, params: ["reason": reason])
    }

    // MARK: - Embedded card form Link prompt

    /// The customer tapped the Link prompt at the top of the card form.
    /// - Parameter requiresVerification: Whether the customer still needed to verify, so the tap opened the verification dialog rather than the wallet.
    func logEmbeddedCardFormStepUpTapped(requiresVerification: Bool) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedCardFormStepUpTapped, checkoutSessionID: checkoutSessionID, params: ["requires_verification": requiresVerification])
    }

    /// The customer picked a card in the Link wallet opened from the card form.
    func logEmbeddedCardFormStepUpWalletSelected() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedCardFormStepUpWalletSelected, checkoutSessionID: checkoutSessionID)
    }

    /// The customer closed the Link wallet opened from the card form without picking anything.
    func logEmbeddedCardFormStepUpWalletClosed() {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedCardFormStepUpWalletClosed, checkoutSessionID: checkoutSessionID)
    }

    /// After the customer tapped the card form's Link prompt, the card form closed with their default Link card selected, without opening the Link wallet.
    func logEmbeddedCardFormStepUpPreselected(paymentDetailsType: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedCardFormStepUpPreselected, checkoutSessionID: checkoutSessionID, params: ["payment_details_type": paymentDetailsType])
    }

    /// After the customer tapped the card form's Link prompt, their default Link card couldn't be selected, so the Link wallet opened instead.
    func logEmbeddedCardFormStepUpPreselectionFellBack(reason: String) {
        analyticsClient.logPaymentSheetEvent(event: .linkEmbeddedCardFormStepUpPreselectionFellBack, checkoutSessionID: checkoutSessionID, params: ["reason": reason])
    }

    // MARK: - popup
    func logPopupShow(sessionType: LinkSettings.PopupWebviewOption) {
        AnalyticsHelper.shared.startTimeMeasurement(.linkPopup)
        self.logPopupEvent(event: .linkPopupShow, sessionType: sessionType)
    }

    func logPopupSuccess(sessionType: LinkSettings.PopupWebviewOption) {
        let duration = AnalyticsHelper.shared.getDuration(for: .linkPopup)
        self.logPopupEvent(event: .linkPopupSuccess, duration: duration, sessionType: sessionType)
    }

    func logPopupCancel(sessionType: LinkSettings.PopupWebviewOption) {
        let duration = AnalyticsHelper.shared.getDuration(for: .linkPopup)
        self.logPopupEvent(event: .linkPopupCancel, duration: duration, sessionType: sessionType)
    }

    func logPopupSkipped() {
        analyticsClient.logPaymentSheetEvent(event: .linkPopupSkipped, checkoutSessionID: checkoutSessionID)
    }

    func logPopupError(error: Error?, returnURL: URL?, sessionType: LinkSettings.PopupWebviewOption) {
        let duration = AnalyticsHelper.shared.getDuration(for: .linkPopup)
        var params: [String: Any] = [:]
        if let redactedURL = LinkPopupURLParser.redactedURLForLogging(url: returnURL) {
            params["returnURL"] = redactedURL
        }
        if let error = error {
            params["error"] = error.localizedDescription
        }
        analyticsClient.logPaymentSheetEvent(event: .linkPopupError, checkoutSessionID: checkoutSessionID, duration: duration, linkSessionType: sessionType, params: params)
    }

    func logPopupLogout(sessionType: LinkSettings.PopupWebviewOption) {
        let duration = AnalyticsHelper.shared.getDuration(for: .linkPopup)
        self.logPopupEvent(event: .linkPopupLogout, duration: duration, sessionType: sessionType)
    }

    private func logPopupEvent(
        event: STPAnalyticEvent,
        duration: TimeInterval? = nil,
        sessionType: LinkSettings.PopupWebviewOption
    ) {
        analyticsClient.logPaymentSheetEvent(
            event: event,
            checkoutSessionID: checkoutSessionID,
            duration: duration,
            linkSessionType: sessionType
        )
    }
}

extension LinkInlineSignupViewModel.Mode {

    var analyticsValue: String {
        switch self {
        case .checkbox:
            "checkbox_default_unchecked"
        case .checkboxWithDefaultOptIn:
            "checkbox_default_checked"
        case .textFieldsOnlyEmailFirst:
            "text_fields_only_email_first"
        case .textFieldsOnlyPhoneFirst:
            "text_fields_only_phone_first"
        case .signupOptIn:
            "signup_opt_in"
        }
    }

}
