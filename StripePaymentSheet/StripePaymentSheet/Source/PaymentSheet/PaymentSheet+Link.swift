//
//  PaymentSheet+Link.swift
//  StripePaymentSheet
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
import UIKit

// MARK: - Webview Link

extension PaymentSheet: PayWithLinkWebControllerDelegate {

    func payWithLinkWebControllerDidComplete(
        _ PayWithLinkWebController: PayWithLinkWebController,
        intent: Intent,
        elementsSession: STPElementsSession,
        with paymentOption: PaymentOption
    ) {
        guard let psvc = self.findPaymentSheetViewController() else {
            stpAssertionFailure()
            return
        }
        let backgroundColor = self.configuration.appearance.colors.background.withAlphaComponent(0.85)
        self.bottomSheetViewController.addBlurEffect(animated: false, backgroundColor: backgroundColor) {
            self.bottomSheetViewController.startSpinner()
            psvc.clearTextFields()
            psvc.pay(with: paymentOption)
        }
    }

    func payWithLinkWebControllerDidCancel() {
    }
}

extension PaymentSheet {
    @MainActor
    func presentPayWithLinkController(
        from presentingController: UIViewController,
        intent: Intent,
        elementsSession: STPElementsSession,
        completion: (() -> Void)? = nil
    ) {
        let payWithLinkVC = PayWithLinkWebController(
            intent: intent,
            elementsSession: elementsSession,
            configuration: configuration,
            linkAccount: LinkAccountContext.shared.account,
            checkoutAttribution: analyticsHelper.checkoutAttribution,
            analyticsHelper: analyticsHelper.linkAnalytics
        )

        payWithLinkVC.payWithLinkDelegate = self
        payWithLinkVC.present(over: presentingController)
    }

}

// MARK: - Native Link

@available(iOSApplicationExtension, unavailable)
@available(macCatalystApplicationExtension, unavailable)
extension PaymentSheet {

    @MainActor
    func presentPayWithNativeLinkController(
        from presentingController: UIViewController,
        intent: Intent,
        elementsSession: STPElementsSession,
        customerProvider: CustomerProvider,
        shouldOfferApplePay: Bool,
        shouldFinishOnClose: Bool,
        onClose: (() -> Void)? = nil
    ) {
        let payWithNativeLink = PayWithNativeLinkController(mode: .full, intent: intent, elementsSession: elementsSession, configuration: configuration, customerProvider: customerProvider, paymentHandler: paymentHandler, nativeSheetPresentation: nativeSheetPresentation, analyticsHelper: analyticsHelper, confirmationChallenge: confirmationChallenge)

        payWithNativeLink.presentAsSheet(from: presentingController, shouldOfferApplePay: shouldOfferApplePay, shouldFinishOnClose: shouldFinishOnClose, completion: { result, _, didFinish in
            if case let .failed(error) = result {
                self.mostRecentError = error
            }

            if didFinish {
                self.completion?(result)
            }

            onClose?()
        })
    }
}

@available(iOSApplicationExtension, unavailable)
@available(macCatalystApplicationExtension, unavailable)
extension PaymentSheet {

    private func findPaymentSheetViewController() -> PaymentSheetViewControllerProtocol? {
        for vc in bottomSheetViewController.contentStack {
            if let paymentSheetVC = vc as? PaymentSheetViewControllerProtocol {
                return paymentSheetVC
            }
        }

        return nil
    }
}

// MARK: - Native Link helpers

/// Check if native Link is available on this device
func deviceCanUseNativeLink(elementsSession: STPElementsSession, configuration: PaymentElementConfiguration) -> Bool {
    return deviceCanUseNativeLink(elementsSession: elementsSession, apiClient: configuration.apiClient)
}

func deviceCanUseNativeLink(elementsSession: STPElementsSession, apiClient: STPAPIClient) -> Bool {
    if let nativeLinkEnabledOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride {
        return nativeLinkEnabledOverride
    }
    return deviceCanUseNativeLink(
        useAttestationEndpoints: elementsSession.linkSettings?.useAttestationEndpoints,
        apiClient: apiClient
    )
}

// MARK: - Link features

extension PaymentSheet {

    @_spi(InternalOnlyAPI) public enum LinkFeatureFlags {

        /// Decides whether Link inline verification is shown in the `WalletButtonsView`.
        @_spi(InternalOnlyAPI) public static var enableLinkInlineVerification: Bool = false

        /// Overrides whether native Link is available. Intended for test playgrounds only.
        @_spi(InternalOnlyAPI) public static var nativeLinkEnabledOverride: Bool?

        /// Overrides the server flag that enables inline Link verification in Embedded. Intended for test playgrounds only.
        @_spi(InternalOnlyAPI) public static var embeddedInlineVerificationEnabledOverride: Bool?

        /// Overrides the server flag that sends inline Link verification to the dialog. Intended for test playgrounds only.
        @_spi(InternalOnlyAPI) public static var embeddedInlineVerificationForcesDialogOverride: Bool?

        /// Overrides the session's `ocs_mobile_embedded_link_card_form_step_up` assignment, which decides whether Embedded's card form
        /// shows a Link prompt to returning Link customers. Pass `"treatment"` to show it, or `"control"` to hide it.
        /// Intended for test playgrounds only.
        @_spi(InternalOnlyAPI) public static var embeddedCardFormStepUpGroupOverride: String?

        /// Forgets which customers closed the inline Link verification card or were sent a code automatically in this app session,
        /// so the next Embedded Payment Element can show the card again. Intended for test playgrounds only.
        @MainActor
        @_spi(InternalOnlyAPI) public static func resetEmbeddedInlineVerificationSession() {
            EmbeddedLinkInlineAuthRegistry.reset()
        }
    }
}

// MARK: - Link disabled reasons

extension PaymentSheet {

    enum LinkDisabledReason: String {
        /// The Elements session response indicates that Link isn't supported.
        case notSupportedInElementsSession = "not_supported_in_elements_session"
        /// Link is disabled via `PaymentSheet.LinkConfiguration`.
        case linkConfiguration = "link_configuration"
        /// Card brand filtering is requested and native Link isn't available.
        case cardBrandFiltering = "card_brand_filtering"
        /// Billing details collection is requested and native Link isn't available.
        case billingDetailsCollection = "billing_details_collection"
        /// Automatic tax with billing address source is incompatible with Link.
        case automaticTaxBillingAddress = "automatic_tax_billing_address"
    }

    enum LinkSignupDisabledReason: String {
        /// Link itself is not enabled.
        case linkNotEnabled = "link_not_enabled"
        /// The card funding source is not supported.
        case linkCardNotSupported = "link_card_not_supported"
        /// Link signup is disabled in Elements session. Consult backend logs for more info.
        case disabledInElementsSession = "disabled_in_elements_session"
        /// Link signup opt-in feature is enabled, but the merchant didn't provide an email address via the customer or billing details.
        case signupOptInFeatureNoEmailProvided = "signup_opt_in_feature_no_email_provided"
        /// Attestation is requested, but isn't supported on this device.
        case attestationIssues = "attestation_issues"
        /// The customer has used Link before in this app.
        case linkUsedBefore = "link_used_before"
    }
}

extension Array where Element == PaymentSheet.LinkDisabledReason {
    var analyticsValue: String {
        return self.map { $0.rawValue }.joined(separator: ",")
    }
}

extension Array where Element == PaymentSheet.LinkSignupDisabledReason {
    var analyticsValue: String {
        return self.map { $0.rawValue }.joined(separator: ",")
    }
}
