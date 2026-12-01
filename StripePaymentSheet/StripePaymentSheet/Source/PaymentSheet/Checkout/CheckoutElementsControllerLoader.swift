//
//  CheckoutElementsControllerLoader.swift
//  StripePaymentSheet
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

@MainActor
enum CheckoutElementsControllerLoader {
    struct PaymentElementInitializationParameters {
        let flowController: FlowControllerInitializationParameters
        let embedded: EmbeddedPaymentElementInitializationParameters
    }

    struct FlowControllerInitializationParameters {
        let configuration: PaymentSheet.Configuration
        let loadResult: PaymentSheetLoader.LoadResult
        let analyticsHelper: PaymentSheetAnalyticsHelper
    }

    struct EmbeddedPaymentElementInitializationParameters {
        let configuration: EmbeddedPaymentElement.Configuration
        let loadResult: PaymentSheetLoader.LoadResult
        let analyticsHelper: PaymentSheetAnalyticsHelper
    }

    /// Loads the initial Checkout Session and shared resources.
    static func initCheckoutSession(configuration: CheckoutElementsController.Configuration) async throws -> CheckoutElementsController.Session {
        // 1a. Load misc. singletons
        let resources = Task { // Use a Task instead of async let; see PaymentSheetLoader.load.
            await PaymentSheetLoader.loadMiscellaneousSingletons()
        }
        // 1b. Call the /init endpoint
        let response = try await configuration.apiClient.initCheckoutSession(
            checkoutSessionId: CheckoutElementsController.extractSessionId(from: configuration.clientSecret),
            clientSecret: configuration.clientSecret,
            adaptivePricingAllowed: configuration.currencySelectorElement != nil
        )
        let session = CheckoutElementsController.Session(apiResponse: response, clientSecret: configuration.clientSecret, localState: .empty, configuration: configuration)
        await resources.value

        STPTelemetryClient.shared.sendTelemetryData() // see https://docs.google.com/document/d/18Aamx_KxPZLHOc1x-9MJriEoTiX7l0N-x0cj8Nk_IYM
        return session
    }

    /// Loads the shared Link account
    static func loadLink(
        session: CheckoutElementsController.Session,
        configuration: CheckoutElementsController.Configuration
    ) async {
        // Link lookup logs analytics and FC experiment dimensions using these session settings.
        PaymentSheetLoader.applyFinancialConnectionsSettings(elementsSession: session.elementsSession)
        STPAnalyticsClient.sendAnalyticsToRStripe = session.elementsSession.isAnalyticsToRStripeEnabled
        let paymentElementConfiguration = configuration.paymentElement.map {
            makeFlowControllerConfiguration(paymentElementConfiguration: $0, configuration: configuration, session: session)
        }
        let paymentElementUsesLink = paymentElementConfiguration.map {
            PaymentSheet.isLinkEnabled(elementsSession: session.elementsSession, configuration: $0)
        } ?? false
        let expressCheckoutUsesLink = session.availableExpressCheckoutPaymentMethods.contains(.link)
        // Hack: Link experiment exposures send default billing details
        var defaultBillingDetails = PaymentSheet.BillingDetails()
        defaultBillingDetails.email = session.email
        defaultBillingDetails.name = configuration.defaults.billingDetails?.name
        defaultBillingDetails.phone = configuration.defaults.phone
        _ = await PaymentSheetLoader.loadLink(
            elementsSession: session.elementsSession,
            apiClient: configuration.apiClient,
            isLinkEnabled: paymentElementUsesLink || expressCheckoutUsesLink,
            email: defaultBillingDetails.email,
            defaultBillingDetails: defaultBillingDetails,
            analyticsHelper: ExperimentAnalyticsHelper(integrationShape: .checkoutElements, analyticsClientV2: configuration.analyticsClientV2),
            prefetchedEmailAndSourceTask: Task { nil },
            loadTimings: .init(loadingStartDate: Date()),
            isUpdate: false,
            linkAnalytics: .init(checkoutSessionID: session.id)
        )
    }

    static func logLinkAvailability(
        session: CheckoutElementsController.Session,
        configuration: CheckoutElementsController.Configuration,
        paymentElementConfiguration: PaymentSheet.Configuration?
    ) {
        if let paymentElementConfiguration {
            PaymentSheet.PaymentMethodType.logLinkAvailability(.paymentElementButton(elementsSession: session.elementsSession, configuration: paymentElementConfiguration, elementName: "Payment Element"))
        }
        if let expressCheckoutConfiguration = configuration.expressCheckoutElement {
            PaymentSheet.PaymentMethodType.logLinkAvailability(.expressCheckout(session: session, configuration: expressCheckoutConfiguration, apiClient: configuration.apiClient))
        }
    }

    /// Reports that the session offers Stripe balance to the Payment Element, which Checkout Sessions don't support yet.
    /// Call once when the session loads, so it counts sessions rather than session updates.
    static func logStripeBalanceUnsupportedIfNeeded(checkout: CheckoutElementsController) {
        // TODO(porter) Stripe balance: Support Checkout Sessions once CheckoutClient can list the buyer's financial accounts.
        // `v1/elements/stripe_balance/customer_session/financial_accounts` requires a CustomerSession, so until then Stripe
        // balance isn't offered here. Report it so we know how many merchants offer Stripe balance with Checkout Sessions.
        guard checkout.configuration.paymentElement != nil,
              checkout.session.elementsSession.orderedPaymentMethodTypes.contains(.stripeBalance) else {
            return
        }
        STPAnalyticsClient.sharedClient.logPaymentSheetEvent(
            event: .paymentSheetStripeBalanceCheckoutSessionUnsupported,
            checkoutSessionID: checkout.session.id,
            apiClient: checkout.apiClient
        )
    }

    /// This method contains all the stuff we have to do after (1) init and (2) updates i.e. when the session+elements session changes:
    ///
    /// - Apply Financial Connections settings
    /// - Set analytics to R
    /// - Create a confirmation challenge from the current session settings.
    /// - If PaymentElement is configured, also derive FC/Embedded configurations and layouts, filter
    ///   available and saved payment methods, update analytics context, and start a shared promotions
    ///   fetch in the background.
    ///
    /// - Returns: the challenge and FC/Embedded initialization parameters so the caller can create or update PaymentElement.
    static func handleSessionChange(checkout: CheckoutElementsController, isUpdate: Bool) -> (
        confirmationChallenge: ConfirmationChallenge,
        paymentElement: PaymentElementInitializationParameters?
    ) {
        let session = checkout.session
        let elementsSession = session.elementsSession
        PaymentSheetLoader.applyFinancialConnectionsSettings(elementsSession: elementsSession)
        STPAnalyticsClient.sendAnalyticsToRStripe = elementsSession.isAnalyticsToRStripeEnabled
        let confirmationChallenge = ConfirmationChallenge(
            elementsSession: elementsSession,
            stripeAttest: checkout.apiClient.stripeAttest
        )
        guard let paymentElementConfiguration = checkout.configuration.paymentElement else {
            return (confirmationChallenge: confirmationChallenge, paymentElement: nil)
        }
        let fcConfiguration = makeFlowControllerConfiguration(
            paymentElementConfiguration: paymentElementConfiguration,
            configuration: checkout.configuration,
            session: session
        )
        let embeddedConfiguration = makeEmbeddedConfiguration(
            paymentElementConfiguration: paymentElementConfiguration,
            configuration: checkout.configuration,
            session: session
        )

        let intent = Intent.checkout(session)
        let customerProvider = CustomerProvider(checkoutSession: session)
        PaymentSheetLoader.logAvailabilityMessages(elementsSession: elementsSession)
        // Filter PMs
        let paymentMethodTypes = PaymentSheet.PaymentMethodType.filteredPaymentMethodTypes(
            from: intent,
            elementsSession: elementsSession,
            configuration: fcConfiguration, // assume this method returns the same result for Embedded
            logAvailability: true
        )
        // TODO: Define PaymentElement behavior when no supported payment methods remain.
        // Filter saved PMs
        // TODO: this logic should live on the server
        let savedPaymentMethods = PaymentSheetLoader.filterSavedPaymentMethods(
            intent: intent,
            elementsSession: elementsSession,
            configuration: fcConfiguration, // assume this method returns the same result for Embedded
            customerProvider: customerProvider,
            prefetchedSPMs: nil
        )
        // Create/reuse and update FC analytics helper
        let flowControllerAnalyticsHelper = checkout.paymentElement?.paymentSheetFlowController.analyticsHelper
            ?? PaymentSheetAnalyticsHelper(
                integrationShape: .flowController,
                configuration: fcConfiguration,
                checkoutSessionID: session.id,
                checkoutAttribution: .init(confirmingElement: .paymentElement, configuredElements: checkout.configuration.configuredElements),
                analyticsClientV2: checkout.configuration.analyticsClientV2
            )
        let orientation = fcConfiguration.resolveLayout(elementsSession: elementsSession, paymentMethodTypes: paymentMethodTypes)
        // Create/reuse Embedded analytics helper
        let embeddedAnalyticsHelper = checkout.paymentElement?.embeddedPaymentElement.analyticsHelper
        ?? PaymentSheetAnalyticsHelper(
            integrationShape: .embedded,
            configuration: embeddedConfiguration,
            checkoutSessionID: session.id,
            checkoutAttribution: .init(confirmingElement: .paymentElement, configuredElements: checkout.configuration.configuredElements),
            analyticsClientV2: checkout.configuration.analyticsClientV2
        )
        let isApplePayEnabled = PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: fcConfiguration)
        let hasLastUsedLink = CustomerPaymentOption.selectedPaymentMethod(
            for: customerProvider.customerID,
            elementsSession: elementsSession,
            surface: .paymentSheet
        ) == .link && PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: fcConfiguration)
        // Checkout shares its initial selection across the sheet and embedded presentations.
        let preselectLink = !isUpdate && PreselectLinkExperiment.shouldPreselectLink(
            elementsSession: elementsSession,
            configuration: fcConfiguration,
            integrationShape: .flowController,
            hasExistingSelection: session.paymentOption != nil || isApplePayEnabled || !savedPaymentMethods.isEmpty || hasLastUsedLink,
            isApplePayEnabled: isApplePayEnabled,
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: paymentMethodTypes,
            linkAccount: LinkAccountContext.shared.account,
            analyticsHelper: ExperimentAnalyticsHelper(
                integrationShape: .checkoutElements,
                analyticsClientV2: flowControllerAnalyticsHelper.analyticsClientV2
            )
        )
        // Return
        let flowControllerLoadResult = PaymentSheetLoader.LoadResult(
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: paymentMethodTypes,
            paymentMethodMessagingPromotionsHelper: nil,
            paymentMethodOrientation: orientation,
            customerProvider: customerProvider,
            preselectLink: preselectLink
        )
        let embeddedLoadResult = PaymentSheetLoader.LoadResult(
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: paymentMethodTypes,
            paymentMethodMessagingPromotionsHelper: nil,
            paymentMethodOrientation: .vertical,
            customerProvider: customerProvider,
            preselectLink: preselectLink
        )
        return (
            confirmationChallenge: confirmationChallenge,
            paymentElement: .init(
                flowController: .init(
                    configuration: fcConfiguration,
                    loadResult: flowControllerLoadResult,
                    analyticsHelper: flowControllerAnalyticsHelper
                ),
                embedded: .init(
                    configuration: embeddedConfiguration,
                    loadResult: embeddedLoadResult,
                    analyticsHelper: embeddedAnalyticsHelper
                )
            )
        )
    }

    private static func makeFlowControllerConfiguration(
        paymentElementConfiguration: PaymentElement.Configuration,
        configuration: CheckoutElementsController.Configuration,
        session: CheckoutElementsController.Session
    ) -> PaymentSheet.Configuration {
        var paymentSheetConfiguration = paymentElementConfiguration.makeFlowControllerConfiguration(
            apiClient: configuration.apiClient,
            returnURL: configuration.returnURL,
            defaults: configuration.defaults,
            merchantDisplayName: configuration.merchantDisplayName ?? session.businessName ?? Bundle.displayName ?? "",
            merchantCountryCode: session.merchantCountryCode,
            applePayMerchantId: configuration.applePayMerchantId,
            userInterfaceStyle: configuration.userInterfaceStyle
        )
        session.applyAddressOverrides(to: &paymentSheetConfiguration)
        return paymentSheetConfiguration
    }

    private static func makeEmbeddedConfiguration(
        paymentElementConfiguration: PaymentElement.Configuration,
        configuration: CheckoutElementsController.Configuration,
        session: CheckoutElementsController.Session
    ) -> EmbeddedPaymentElement.Configuration {
        var embeddedConfiguration = paymentElementConfiguration.makeEmbeddedConfiguration(
            apiClient: configuration.apiClient,
            returnURL: configuration.returnURL,
            defaults: configuration.defaults,
            merchantDisplayName: configuration.merchantDisplayName ?? session.businessName ?? Bundle.displayName ?? "",
            merchantCountryCode: session.merchantCountryCode,
            applePayMerchantId: configuration.applePayMerchantId,
            userInterfaceStyle: configuration.userInterfaceStyle
        )
        session.applyAddressOverrides(to: &embeddedConfiguration)
        return embeddedConfiguration
    }
}
