//
//  PaymentSheetAnalyticsHelper.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 8/1/24.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

final class PaymentSheetAnalyticsHelper {

    let analyticsClient: STPAnalyticsClient
    let integrationShape: IntegrationShape
    let configuration: PaymentElementConfiguration
    private var customerProvider: CustomerProvider
    // Checkout-specific context lives here because Checkout's PaymentElement reuses MPE UI analytics.
    let checkoutSessionID: String?
    /// Checkout attribution shared by Payment Element collection and Link flows. Nil outside Checkout.
    let checkoutAttribution: CheckoutAttributionContext?

    var linkAnalytics: LinkAnalyticsHelper {
        .init(analyticsClient: analyticsClient, checkoutSessionID: checkoutSessionID)
    }

    /// Logs analytics to `r.stripe.com`.
    let analyticsClientV2: AnalyticsClientV2Protocol

    // Vars set later as PaymentSheet successfully loads, etc.
    var intent: Intent?
    var elementsSession: STPElementsSession?
    /// Resolved after each successful initial load or update; nil before initial loading completes.
    /// Included in subsequent analytics events.
    private(set) var paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout?
    private var startTimes: [TimeMeasurement: Date] = [:]

    enum IntegrationShape {
        case flowController
        case complete
        case embedded
        case linkController

        var analyticsValue: String {
            switch self {
            case .flowController:
                return "flowcontroller"
            case .complete:
                return "paymentsheet"
            case .embedded:
                return "embedded"
            case .linkController:
                return "linkcontroller"
            }
        }
    }

    /// Whether collection UI should attach CAM. Basically, only stand-alone Link does not.
    var shouldIncludeClientAttributionMetadata: Bool {
        switch integrationShape {
        case .complete, .flowController, .embedded:
            return true
        case .linkController:
            return false
        }
    }

    init(
        integrationShape: IntegrationShape,
        configuration: PaymentElementConfiguration,
        checkoutSessionID: String? = nil,
        checkoutAttribution: CheckoutAttributionContext? = nil,
        analyticsClient: STPAnalyticsClient = .sharedClient,
        analyticsClientV2: AnalyticsClientV2Protocol = AnalyticsClientV2(
            clientId: "stripe-mobile-sdk",
            origin: "stripe-mobile-sdk-ios"
        )
    ) {
        self.integrationShape = integrationShape
        self.configuration = configuration
        self.customerProvider = CustomerProvider(customer: configuration.customer)
        self.checkoutSessionID = checkoutSessionID
        self.checkoutAttribution = checkoutAttribution
        self.analyticsClient = analyticsClient
        self.analyticsClientV2 = analyticsClientV2
    }

    func logInitialized() {
        let event: STPAnalyticEvent = {
            switch integrationShape {
            case .flowController:
                switch (customerProvider.hasCustomer, configuration.applePay != nil) {
                case (false, false):
                    return .mcInitCustomDefault
                case (true, false):
                    return .mcInitCustomCustomer
                case (false, true):
                    return .mcInitCustomApplePay
                case (true, true):
                    return .mcInitCustomCustomerApplePay
                }
            case .complete, .linkController:
                switch (customerProvider.hasCustomer, configuration.applePay != nil) {
                case (false, false):
                    return .mcInitCompleteDefault
                case (true, false):
                    return .mcInitCompleteCustomer
                case (false, true):
                    return .mcInitCompleteApplePay
                case (true, true):
                    return .mcInitCompleteCustomerApplePay
                }
            case .embedded:
                return .mcInitEmbedded
            }
        }()
        log(event: event)
    }

    @MainActor
    func logLoadStarted(isUpdate: Bool, customerProvider: CustomerProvider) {
        log(
            event: .paymentSheetLoadStarted,
            params: [
                "integration_shape": integrationShape.analyticsValue,
                "is_update": isUpdate,
            ],
            customerProvider: customerProvider
        )
    }

    @MainActor
    func logLoadFailed(
        error: Error,
        loadTimings: PaymentSheetLoader.LoadTimings,
        isUpdate: Bool,
        customerProvider: CustomerProvider
    ) {
        let duration = Date().timeIntervalSince(loadTimings.loadingStartDate)
        log(
            event: .paymentSheetLoadFailed,
            duration: duration,
            error: error,
            params: [
                "integration_shape": integrationShape.analyticsValue,
                "load_timings": loadTimings.jsonObject,
                "is_update": isUpdate,
            ],
            customerProvider: customerProvider
        )
    }

    /// Updates interaction analytics after the payment surface accepts this load result.
    func didLoad(_ loadResult: PaymentSheetLoader.LoadResult) {
        intent = loadResult.intent
        elementsSession = loadResult.elementsSession
        customerProvider = loadResult.customerProvider
        paymentMethodOrientation = loadResult.paymentMethodOrientation
    }

    @MainActor
    func logLoadSucceeded(
        intent: Intent,
        elementsSession: STPElementsSession,
        defaultPaymentMethod: SavedPaymentOptionsViewController.Selection?,
        orderedPaymentMethodTypes: [PaymentSheet.PaymentMethodType],
        paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout,
        loadTimings: PaymentSheetLoader.LoadTimings,
        isUpdate: Bool,
        customerProvider: CustomerProvider,
        hasCardArt: Bool,
        didLinkLookupTimeOut: Bool?
    ) {
        let defaultPaymentMethodAnalyticsValue: String = {
            switch defaultPaymentMethod {
            case .applePay:
                return "apple_pay"
            case .link:
                return "link"
            case .saved(paymentMethod: let paymentMethod):
                return paymentMethod.type.identifier
            case nil:
                return "none"
            case .add:
                stpAssertionFailure("Caller should ensure that default payment method is `nil` in this case.")
                return "none"
            }
        }()
        var params: [String: Any] = [
            "selected_lpm": defaultPaymentMethodAnalyticsValue,
            "intent_type": intent.analyticsValue,
            "ordered_lpms": orderedPaymentMethodTypes.map({ $0.identifier }).joined(separator: ","),
            "integration_shape": integrationShape.analyticsValue,
            "load_timings": loadTimings.jsonObject,
            "is_update": isUpdate,
            "has_card_art": hasCardArt,
        ]
        if let linkMode = elementsSession.linkSettings?.linkMode {
            params["link_mode"] = linkMode.rawValue
        }
        params["link_display"] = configuration.link.display.rawValue
        if customerProvider.usesCustomerSession {
            let setAsDefaultEnabled = elementsSession.paymentMethodSetAsDefaultForPaymentSheet
            params["set_as_default_enabled"] = setAsDefaultEnabled
            if setAsDefaultEnabled {
                params["has_default_payment_method"] = elementsSession.customer?.defaultPaymentMethod != nil
            }
        }
        let duration = Date().timeIntervalSince(loadTimings.loadingStartDate)

        params["link_disabled_reasons"] = PaymentSheet.linkDisabledReasons(elementsSession: elementsSession, configuration: configuration).analyticsValue
        params["link_signup_disabled_reasons"] = PaymentSheet.linkSignupDisabledReasons(elementsSession: elementsSession, configuration: configuration).analyticsValue
        params["link_native_available"] = deviceCanUseNativeLink(elementsSession: elementsSession, configuration: configuration)
        if let didLinkLookupTimeOut {
            params["link_lookup_timed_out"] = didLinkLookupTimeOut
        }

        log(
            event: .paymentSheetLoadSucceeded,
            duration: duration,
            params: params,
            customerProvider: customerProvider,
            intent: intent,
            elementsSession: elementsSession,
            paymentMethodOrientation: paymentMethodOrientation
        )
    }

    func logShow(showingSavedPMList: Bool) {
        if case .embedded = integrationShape {
            stpAssertionFailure("logShow() is not supported for embedded integration")
            return
        }
        let isFlowController = integrationShape == .flowController
        if !isFlowController {
            startTimeMeasurement(.checkout)
        }
        let event: STPAnalyticEvent = {
            switch showingSavedPMList {
            case true:
                return isFlowController ? .mcShowCustomSavedPM : .mcShowCompleteSavedPM
            case false:
                return isFlowController ? .mcShowCustomNewPM : .mcShowCompleteNewPM
            }
        }()
        log(event: event)
    }

    func logInitialDisplayedPaymentMethods(visiblePaymentMethods: [String], hiddenPaymentMethods: [String]) {
        var params: [String: Any] = [:]
        if !visiblePaymentMethods.isEmpty {
            params["visible_payment_methods"] = visiblePaymentMethods
        }
        if !hiddenPaymentMethods.isEmpty {
            params["hidden_payment_methods"] = hiddenPaymentMethods
        }
        log(event: .mcInitialDisplayedPaymentMethods, params: params)
    }

    func logSavedPMScreenOptionSelected(option: SavedPaymentOptionsViewController.Selection) {
        let (event, selectedLPM): (STPAnalyticEvent?, String?) = {
            switch integrationShape {
            case .flowController:
                switch option {
                case .add:
                    return (.mcOptionSelectCustomNewPM, nil)
                case .saved(let paymentMethod):
                    return (.mcOptionSelectCustomSavedPM, paymentMethod.type.identifier)
                case .applePay:
                    return (.mcOptionSelectCustomApplePay, nil)
                case .link:
                    return (.mcOptionSelectCustomLink, nil)
                }
            case .complete, .linkController:
                switch option {
                case .add:
                    return (.mcOptionSelectCompleteNewPM, nil)
                case .saved(let paymentMethod):
                    return (.mcOptionSelectCompleteSavedPM, paymentMethod.type.identifier)
                case .applePay:
                    return (.mcOptionSelectCompleteApplePay, nil)
                case .link:
                    return (.mcOptionSelectCompleteLink, nil)
                }
            case .embedded:
                if case .saved(let paymentMethod) = option {
                    return (.mcOptionSelectEmbeddedSavedPM, paymentMethod.type.identifier)
                } else {
                    stpAssertionFailure("Embedded should only use this function to record tapped saved payment methods")
                    return (nil, nil)
                }
            }
        }()
        guard let event else {
            return
        }
        var params: [String: Any] = [:]
        if case .saved(let paymentMethod) = option {
            params["has_card_art"] = hasCardArt(paymentMethod: paymentMethod)
        }
        log(event: event, selectedLPM: selectedLPM, params: params)
    }

    func logNewPaymentMethodSelected(paymentMethodTypeIdentifier: String, isServerDriven: Bool = false) {
        log(event: .paymentSheetCarouselPaymentMethodTapped, selectedLPM: paymentMethodTypeIdentifier, params: Self.serverDrivenParams(isServerDriven))
    }

    /// `is_server_driven`, sent only while server payment method availability is on so other events are unchanged.
    static func serverDrivenParams(_ isServerDriven: Bool) -> [String: Any] {
        guard PaymentSheet.MobileSessionFeatureFlags.serverPaymentMethodAvailabilityEnabled else {
            return [:]
        }
        return ["is_server_driven": isServerDriven]
    }

    func logWalletButtonTapped(walletType: PaymentSheet.WalletButtonsVisibility.ExpressType) {
        let selectedLPM: String = {
            switch walletType {
            case .applePay:
                return "apple_pay"
            case .link:
                return "link"
            }
        }()
        log(event: .mcWalletButtonTapped, selectedLPM: selectedLPM)
    }

    func logSavedPaymentMethodRemoved(paymentMethod: STPPaymentMethod) {
        let event: STPAnalyticEvent = {
            switch integrationShape {
            case .flowController:
                return .mcOptionRemoveCustomSavedPM
            case .complete, .linkController:
                return .mcOptionRemoveCompleteSavedPM
            case .embedded:
                return .mcOptionRemoveEmbeddedSavedPM
            }
        }()
        log(event: event, selectedLPM: paymentMethod.type.identifier)
    }

    /// Used to ensure we only send one `mc_form_interacted` event per `mc_form_shown` to avoid spamming.
    var didSendPaymentSheetFormInteractedEventAfterFormShown: Bool = false
    func logFormShown(paymentMethodTypeIdentifier: String, isServerDriven: Bool = false) {
        didSendPaymentSheetFormInteractedEventAfterFormShown = false
        didSendPaymentSheetFormCompletedEvent = false
        lastLogFormShown = paymentMethodTypeIdentifier
        startTimeMeasurement(.formShown)
        log(
            event: .paymentSheetFormShown,
            selectedLPM: paymentMethodTypeIdentifier,
            params: Self.serverDrivenParams(isServerDriven)
        )
    }

    func logFormInteracted(paymentMethodTypeIdentifier: String, isServerDriven: Bool = false) {
        if !didSendPaymentSheetFormInteractedEventAfterFormShown {
            didSendPaymentSheetFormInteractedEventAfterFormShown = true
            log(
                event: .paymentSheetFormInteracted,
                selectedLPM: paymentMethodTypeIdentifier,
                params: Self.serverDrivenParams(isServerDriven)
            )
        }
    }
    var lastCardBrandSelected: STPCardBrand?
    func logCardBrandSelected(hostedSurface: HostedSurface, cardBrand: STPCardBrand) {
        if lastCardBrandSelected != cardBrand {
            lastCardBrandSelected = cardBrand
            let params = ["selected_card_brand": STPCardBrandUtilities.apiValue(from: cardBrand), "cbc_event_source": "add"]
            log(event: hostedSurface.analyticEvent(for: .cardBrandSelected), params: params)
        }
    }
    /// Used to ensure we only send one `mc_form_completed` event per `mc_form_shown` to avoid spamming.
    var didSendPaymentSheetFormCompletedEvent: Bool = false
    /// Used because it is possible for logFormCompleted to be called before logFormShown when switching payment methods
    var lastLogFormShown: String?
    func logFormCompleted(paymentMethodTypeIdentifier: String, isServerDriven: Bool = false) {
        if !didSendPaymentSheetFormCompletedEvent && paymentMethodTypeIdentifier == lastLogFormShown {
            didSendPaymentSheetFormCompletedEvent = true
            log(
                event: .paymentSheetFormCompleted,
                selectedLPM: paymentMethodTypeIdentifier,
                params: Self.serverDrivenParams(isServerDriven)
            )
        }
    }

    func logConfirmButtonTapped(paymentOption: PaymentOption) {
        let duration = getDuration(for: .formShown)
        var params = Self.serverDrivenParams(paymentOption.isServerDriven)
        if case .saved(let paymentMethod, _) = paymentOption {
            params["has_card_art"] = hasCardArt(paymentMethod: paymentMethod)
        }
        log(
            event: .paymentSheetConfirmButtonTapped,
            duration: duration,
            selectedLPM: paymentOption.paymentMethodTypeAnalyticsValue,
            linkContext: paymentOption.linkContextAnalyticsValue,
            linkUI: paymentOption.linkUIAnalyticsValue,
            params: params
        )
    }

    func logPayment(
        paymentOption: PaymentOption,
        result: PaymentSheetResult,
        deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?
    ) {
        if NSClassFromString("XCTest") == nil {
            stpAssert(intent != nil)
        }
        var success: Bool
        switch result {
        case .canceled:
            // We don't report these to analytics, bail out.
            return
        case .failed:
            success = false
        case .completed:
            success = true
            if intent?.isDeferredIntent ?? true {
                if !paymentOption.isExternal {
                    stpAssert(deferredIntentConfirmationType != nil, "Successful deferred intent payments should always know the deferred intent confirm type")
                }
            } else {
                stpAssert(deferredIntentConfirmationType == nil, "Non-deferred intent should not send deferred intent confirm type")
            }
        }

        let event: STPAnalyticEvent = {
            switch integrationShape {
            case .flowController:
                switch paymentOption {
                case .new, .external:
                    return success ? .mcPaymentCustomNewPMSuccess : .mcPaymentCustomNewPMFailure
                case .saved:
                    return success ? .mcPaymentCustomSavedPMSuccess : .mcPaymentCustomSavedPMFailure
                case .applePay:
                    return success ? .mcPaymentCustomApplePaySuccess : .mcPaymentCustomApplePayFailure
                case .link:
                    return success ? .mcPaymentCustomLinkSuccess : .mcPaymentCustomLinkFailure
                }
            case .complete, .linkController:
                switch paymentOption {
                case .new, .external:
                    return success ? .mcPaymentCompleteNewPMSuccess : .mcPaymentCompleteNewPMFailure
                case .saved:
                    return success ? .mcPaymentCompleteSavedPMSuccess : .mcPaymentCompleteSavedPMFailure
                case .applePay:
                    return success ? .mcPaymentCompleteApplePaySuccess : .mcPaymentCompleteApplePayFailure
                case .link:
                    return success ? .mcPaymentCompleteLinkSuccess : .mcPaymentCompleteLinkFailure
                }
            case .embedded:
                return success ? .mcPaymentEmbeddedSuccess : .mcPaymentEmbeddedFailure
            }
        }()
        var params = Self.serverDrivenParams(paymentOption.isServerDriven)
        if case .saved(let paymentMethod, _) = paymentOption {
            params["is_saved_payment_method"] = true
            params["has_card_art"] = hasCardArt(paymentMethod: paymentMethod)
        } else {
            params["is_saved_payment_method"] = false
        }
        if case let .new(confirmParams) = paymentOption {
            if let setAsDefault = confirmParams.setAsDefaultPM {
                params["set_as_default"] = setAsDefault
            }
        }
        log(event: event,
            duration: getDuration(for: .checkout),
            error: result.error,
            deferredIntentConfirmationType: deferredIntentConfirmationType,
            selectedLPM: paymentOption.paymentMethodTypeAnalyticsValue,
            linkContext: paymentOption.linkContextAnalyticsValue,
            linkUI: paymentOption.linkUIAnalyticsValue,
            params: params
        )
    }

    func logEmbeddedUpdateStarted() {
        stpAssert(integrationShape == .embedded, "This function should only be used with embedded integration")
        log(event: .mcUpdateStartedEmbedded)
    }

    func logEmbeddedUpdateFinished(result: EmbeddedPaymentElement.UpdateResult, duration: TimeInterval) {
        stpAssert(integrationShape == .embedded, "This function should only be used with embedded integration")

        let error: Error? = {
            switch result {
            case .failed(let error):
                return error
            default:
                return nil
            }
        }()
        log(event: .mcUpdateFinishedEmbedded, duration: duration, error: error, params: ["status": result.analyticValue])
    }

    func logPaymentMethodMessagingFetchBegin() {
        log(event: .paymentMethodMessagingFetchBegin)
    }

    func logPaymentMethodMessagingDisplayed(duration: TimeInterval, displayedSuccessfully: Bool) {
        log(
            event: .paymentMethodMessagingDisplayed,
            duration: duration,
            params: [
                "displayed_successfully": displayedSuccessfully,
            ]
        )
    }

    func logFeaturedInstitutionsShown() {
        log(event: .paymentSheetFeaturedInstitutionsShown)
    }

    func logFeaturedInstitutionsInsufficient(count: Int) {
        log(event: .paymentSheetFeaturedInstitutionsInsufficient, params: ["count": count])
    }

    func logFeaturedInstitutionsLoadFailed(error: Error) {
        log(event: .paymentSheetFeaturedInstitutionsLoadFailed, error: error)
    }

    func log(
        event: STPAnalyticEvent,
        duration: TimeInterval? = nil,
        error: Error? = nil,
        deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType? = nil,
        selectedLPM: String? = nil,
        linkContext: String? = nil,
        linkUI: String? = nil,
        params: [String: Any] = [:],
        customerProvider: CustomerProvider? = nil,
        intent: Intent? = nil,
        elementsSession: STPElementsSession? = nil,
        paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout? = nil
    ) {
        let customerProvider = customerProvider ?? self.customerProvider
        let intent = intent ?? self.intent
        let elementsSession = elementsSession ?? self.elementsSession
        let paymentMethodOrientation = paymentMethodOrientation ?? self.paymentMethodOrientation
        let linkEnabled: Bool? = {
            guard let elementsSession else { return nil }
            return PaymentSheet.isLinkEnabled(elementsSession: elementsSession, configuration: configuration)
        }()

        var additionalParams = [:] as [String: Any]
        additionalParams["duration"] = duration
        additionalParams["link_enabled"] = linkEnabled
        additionalParams["active_link_session"] = LinkAccountContext.shared.account?.sessionState == .verified
        additionalParams["link_session_type"] = elementsSession?.linkPopupWebviewOption.rawValue
        additionalParams["link_use_attestation"] = elementsSession?.linkSettings?.useAttestationEndpoints
        additionalParams["link_mobile_suppress_2fa_modal"] = elementsSession?.linkSettings?.suppress2FAModal
        var configurationPayload = configuration.analyticPayload
        // Customer fields come from the load's CustomerProvider rather than the configuration,
        // since the customer may be provided by a source other than `configuration.customer`, like a Checkout Session.
        configurationPayload["customer"] = customerProvider.hasCustomer
        configurationPayload["customer_access_provider"] = customerProvider.analyticValue
        additionalParams["mpe_config"] = configurationPayload
        additionalParams["currency"] = intent?.currency
        additionalParams["is_decoupled"] = intent?.intentConfig != nil
        additionalParams["is_spt"] = intent?.intentConfig?.preparePaymentMethodHandler != nil
        additionalParams["deferred_intent_confirmation_type"] = deferredIntentConfirmationType?.rawValue
        additionalParams["require_cvc_recollection"] = intent?.cvcRecollectionEnabled
        additionalParams["selected_lpm"] = selectedLPM
        additionalParams["link_context"] = linkContext
        additionalParams["link_ui"] = linkUI
        additionalParams["setup_future_usage"] = intent?.setupFutureUsageString
        additionalParams["payment_method_options_setup_future_usage"] = intent?.isPaymentMethodOptionsSetupFutureUsageSet
        additionalParams["checkout_session_id"] = checkoutSessionID
        additionalParams["elements_session_config_id"] = elementsSession?.configID
        additionalParams["is_confirmation_tokens"] = intent?.intentConfig?.confirmationTokenConfirmHandler != nil
        additionalParams["payment_method_orientation"] = paymentMethodOrientation?.rawValue
        if event.shouldLogFcSdkAvailability {
            additionalParams["fc_sdk_availability"] = FinancialConnectionsSDKAvailability.analyticsValue
        }

        if let error {
            additionalParams.mergeAssertingOnOverwrites(error.serializeForV1Analytics())
        }

        additionalParams.mergeAssertingOnOverwrites(params)
        let analytic = PaymentSheetAnalytic(event: event, additionalParams: additionalParams)
        analyticsClient.log(analytic: analytic, apiClient: configuration.apiClient)
    }
}

// MARK: - Time measurement helper
extension PaymentSheetAnalyticsHelper {
    enum TimeMeasurement {
        case checkout
        case formShown
    }

    func startTimeMeasurement(_ measurement: TimeMeasurement) {
        startTimes[measurement] = Date()
    }

    func getDuration(for measurement: TimeMeasurement) -> TimeInterval? {
        guard let startTime = startTimes[measurement] else {
            // Return `nil` if the time measurement hasn't started.
            return nil
        }

        return Date().roundedTimeIntervalSince(startTime)
    }
}

// MARK: - Card art helper
extension PaymentSheetAnalyticsHelper {
    func hasCardArt(paymentMethod: STPPaymentMethod) -> Bool {
        return paymentMethod.card?.cardArt?.artImage?.url != nil
    }
}

extension STPAnalyticsClient {
    enum DeferredIntentConfirmationType: String {
        case server = "server"
        case client = "client"
        /// The merchant backend used `COMPLETE_WITHOUT_CONFIRMING_INTENT` instead of a intent client secret, so we completed the payment without confirming an intent.
        case completeWithoutConfirmingIntent = "none"
    }
}

extension PaymentSheet.Configuration {
    /// Serializes the configuration into a safe dictionary containing no PII for analytics logging
    var analyticPayload: [String: Any] {
        var payload = commonAnalyticPayload
        payload["payment_method_layout"] = paymentMethodLayout.description
        return payload
    }
}

extension EmbeddedPaymentElement.Configuration {
    /// Serializes the configuration into a safe dictionary containing no PII for analytics logging
    var analyticPayload: [String: Any] {
        var payload = commonAnalyticPayload
        payload["form_sheet_action"] = formSheetAction.analyticValue
        payload["embedded_view_displays_mandate_text"] = embeddedViewDisplaysMandateText
        return payload
    }
}

extension PaymentElementConfiguration {

    var commonAnalyticPayload: [String: Any] {
        var payload = [String: Any]()
        payload["allows_delayed_payment_methods"] = allowsDelayedPaymentMethods
        payload["apple_pay_config"] = applePay != nil
        payload["style"] = style.rawValue
        payload["return_url"] = returnURL != nil
        payload["default_billing_details"] = defaultBillingDetails != PaymentSheet.BillingDetails()
        payload["save_payment_method_opt_in_behavior"] = savePaymentMethodOptInBehavior.description
        payload["appearance"] = appearance.analyticPayload
        payload["billing_details_collection_configuration"] = billingDetailsCollectionConfiguration.analyticPayload
        payload["preferred_networks"] = preferredNetworks?.map({ STPCardBrandUtilities.apiValue(from: $0) }).joined(separator: ", ")
        payload["card_brand_acceptance"] = cardBrandAcceptance != .all
        payload["card_funding_acceptance"] = allowedCardFundingTypes != .all
        if let cpms = customPaymentMethodConfiguration?.customPaymentMethods {
            payload["custom_payment_methods"] = cpms.map { $0.id }
        }
        payload["opens_card_scanner_automatically"] = opensCardScannerAutomatically
        payload["terms_display"] = termsDisplay.analyticValue

        return payload
    }
}

extension EmbeddedPaymentElement.UpdateResult {
    var analyticValue: String {
        switch self {
        case .succeeded:
            return "succeeded"
        case .canceled:
            return "canceled"
        case .failed:
            return "failed"
        }
    }
}

extension STPAnalyticEvent {
    var shouldLogFcSdkAvailability: Bool {
        let allowlist: Set<STPAnalyticEvent> = [
            .paymentSheetLoadSucceeded,
            .paymentSheetCarouselPaymentMethodTapped,
            .bankAccountCollectorStarted,
            .bankAccountCollectorFinished,
            .paymentSheetConfirmButtonTapped,
        ]
        return allowlist.contains(self)
    }
}
