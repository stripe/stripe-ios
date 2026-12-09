//
//  PrimaryButtonPadlockExperiment.swift
//  StripePaymentSheet
//
//  Created by Joyce Qin on 12/09/2026.
//

import Foundation
@_spi(InternalOnlyAPI) import StripePayments

/// Tests whether removing (or replacing) the padlock icon on the primary "Pay" button improves conversion.
struct PrimaryButtonPadlockExperiment: LoggableExperiment {
    static let experimentName = "ocs_mobile_remove_primary_button_padlock"

    let name = experimentName
    let arbId: String
    let group: ExperimentGroup
    let dimensions: [String: String]

    /// Returns the icon the primary button should show next to its label and logs an exposure.
    ///
    /// Only call this when displaying a confirm button that would otherwise show a padlock.
    /// Sessions without a recognized assignment keep the padlock and don't log an exposure.
    @MainActor
    static func lockIconStyle(
        elementsSession: STPElementsSession,
        configuration: PaymentElementConfiguration,
        paymentMethodTypes: [PaymentSheet.PaymentMethodType],
        analyticsHelper: ExperimentAnalyticsHelper
    ) -> ConfirmButton.LockIconStyle {
        guard let experimentsData = elementsSession.experimentsData,
              let group = experimentsData.experimentAssignments[experimentName] else {
            return .lock
        }
//        let style: ConfirmButton.LockIconStyle
//        switch group {
//        case .control, .controlTest:
//            style = .lock
//        case .treatmentNoPadlock:
//            style = .none
//        case .treatmentReplacePadlock:
//            style = .secure
//        case .treatment, .holdback:
//            // Not variants of this experiment. Don't log an exposure for unrecognized variants.
//            return .lock
//        }

        let paymentMethodTypeNames = paymentMethodTypes.map { $0.identifier }
        var paymentMethodTypesIncludingWallets = paymentMethodTypeNames
        if PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration) {
            paymentMethodTypesIncludingWallets.append("apple_pay")
        }
        if PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration) {
            paymentMethodTypesIncludingWallets.append("link")
        }

        analyticsHelper.logExposure(
            experiment: PrimaryButtonPadlockExperiment(
                arbId: experimentsData.arbId ?? "",
                group: group,
                dimensions: [
                    "in_app_elements_integration_type": analyticsHelper.integrationShape.rawValue,
                    "displayed_payment_method_types": paymentMethodTypeNames.joined(separator: ","),
                    "displayed_payment_method_types_including_wallets": paymentMethodTypesIncludingWallets.joined(separator: ","),
                ]
            )
        )
        return .secure
    }
}
