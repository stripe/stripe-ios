//
//  EmbeddedLinkCardFormStepUpExperiment.swift
//  StripePaymentSheet
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

/// Measures the Link prompt at the top of the Embedded Payment Element's card form, shown to returning Link customers.
///
/// `treatment` shows the prompt, and `control` and `control_test` keep the existing card form. Sessions without an assignment don't show it.
struct EmbeddedLinkCardFormStepUpExperiment: LoggableExperiment {
    static let experimentName = "ocs_mobile_embedded_link_card_form_step_up"

    let name: String = experimentName
    let arbId: String
    let group: ExperimentGroup
    let dimensions: [String: String]

    var showsPrompt: Bool {
        group == .treatment
    }

    /// Returns nil when the session has no assignment and `LinkFeatureFlags.embeddedCardFormStepUpGroupOverride` isn't set.
    init?(elementsSession: STPElementsSession, dimensions: [String: String]) {
        let groupOverride = PaymentSheet.LinkFeatureFlags.embeddedCardFormStepUpGroupOverride.flatMap(ExperimentGroup.init(rawValue:))
        guard let assignment = groupOverride ?? elementsSession.experimentsData?.experimentAssignments[Self.experimentName] else {
            return nil
        }
        self.arbId = elementsSession.experimentsData?.arbId ?? ""
        self.group = assignment
        self.dimensions = dimensions.merging([
            "in_app_elements_integration_type": ExperimentIntegrationShape.embedded.rawValue,
            "elements_session_id": elementsSession.sessionID,
            "mobile_session_id": AnalyticsHelper.shared.sessionID ?? "N/a",
            "mobile_sdk_version": StripeAPIConfiguration.STPSDKVersion,
        ]) { experimentValue, _ in experimentValue }
    }

    /// Whether to show the prompt, given the session's assignment if it has one.
    static func showsPrompt(for experiment: Self?) -> Bool {
        experiment?.showsPrompt ?? false
    }
}
