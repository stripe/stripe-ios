//
//  PaymentSheet+API.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 12/10/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeApplePay
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripeUICore
import SwiftUI
import UIKit

enum PaymentOrSetupIntent {
    case paymentIntent(STPPaymentIntent)
    case setupIntent(STPSetupIntent)

    func isSetupFutureUsageSet(paymentMethodType: STPPaymentMethodType) -> Bool {
        switch self {
        case .paymentIntent(let paymentIntent):
            return paymentIntent.isSetupFutureUsageSet(for: paymentMethodType)
        case .setupIntent:
            return true
        }
    }

    var paymentMethod: STPPaymentMethod? {
        switch self {
        case .paymentIntent(let paymentIntent):
            return paymentIntent.paymentMethod
        case .setupIntent(let setupIntent):
            return setupIntent.paymentMethod
        }
    }
}

extension PaymentSheet {
    static var _preconfirmShim: ((UIViewController) -> Void)?

    enum IntegrationShape {
        case complete
        case flowController
        case embedded

        var requiresInterstitialForCVC: Bool {
            switch self {
            case .complete:
                return false
            case .flowController, .embedded:
                return true
            }
        }
    }

    enum PreconfirmActionsResult {
        case succeeded(intentConfirmParams: IntentConfirmParams?)
        case canceled
        case failed(Error)
    }

    /// Confirms a PaymentIntent with the given PaymentOption and returns a PaymentResult
    /// Shares the owning flow's presentation state without resolving it until a sheet is needed.
    static func confirm(
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        authenticationContext: STPAuthenticationContext,
        intent: Intent,
        elementsSession: STPElementsSession,
        paymentOption: PaymentOption,
        paymentHandler: STPPaymentHandler,
        integrationShape: IntegrationShape = .complete,
        paymentMethodID: String? = nil,
        confirmationChallenge: ConfirmationChallenge? = nil,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        if case .checkout = intent {
            let message = "Checkout Session confirmation must go through CheckoutElementsController.confirm, not PaymentSheet.confirm."
            stpAssertionFailure(message)
            completion(.failed(error: PaymentSheetError.unknown(debugDescription: message)), nil)
            return
        }

        Task { @MainActor in
            let preconfirmActionsResult = await handlePreconfirmActionsIfNecessary(
                configuration: configuration,
                nativeSheetPresentation: nativeSheetPresentation,
                authenticationContext: authenticationContext,
                intent: intent,
                paymentOption: paymentOption,
                paymentHandler: paymentHandler,
                integrationShape: integrationShape
            )

            let intentConfirmParams: IntentConfirmParams?
            switch preconfirmActionsResult {
            case .succeeded(let params):
                intentConfirmParams = params
            case .canceled:
                completion(.canceled, nil)
                return
            case .failed(let error):
                completion(.failed(error: error), nil)
                return
            }

            confirmAfterHandlingLocalActions(
                configuration: configuration,
                customerProvider: customerProvider,
                nativeSheetPresentation: nativeSheetPresentation,
                authenticationContext: authenticationContext,
                intent: intent,
                elementsSession: elementsSession,
                paymentOption: paymentOption,
                // TODO: intentConfirmParamsForDeferredIntent is bad:
                // - The name says "DeferredIntent", but this is also used for PaymentIntent and not used for SetupIntent.
                // - The type is IntentConfirmParams, but downstream only consumes confirmPaymentMethodOptions.
                // - The real contract is "saved-card CVC recollection may override payment options", which should be represented directly by a narrower type.
                intentConfirmParamsForDeferredIntent: intentConfirmParams,
                paymentHandler: paymentHandler,
                confirmationChallenge: confirmationChallenge,
                analyticsHelper: analyticsHelper,
                completion: completion
            )
        }
    }

    @MainActor
    static func handlePreconfirmActionsIfNecessary(
        configuration: PaymentElementConfiguration,
        nativeSheetPresentation: SheetImplementationResolver?,
        authenticationContext: STPAuthenticationContext,
        intent: Intent,
        paymentOption: PaymentOption,
        paymentHandler: STPPaymentHandler,
        integrationShape: IntegrationShape,
        checkoutSessionID: String? = nil
    ) async -> PreconfirmActionsResult {
        // Perform PaymentSheet-specific local actions before confirming.
        // These actions are not represented in the PaymentIntent state and are specific to
        // Payment Element (not the API bindings), so we need to handle them here.
        // First, handle any client-side required actions:
        if case let .new(confirmParams) = paymentOption,
           confirmParams.paymentMethodType == .stripe(.bacsDebit) {
            return await withCheckedContinuation { (continuation: CheckedContinuation<PreconfirmActionsResult, Never>) in
                // MARK: - Bacs Debit
                // Display the Bacs Debit mandate view
                let mandateView = BacsDDMandateView(email: confirmParams.paymentMethodParams.billingDetails?.email ?? "",
                                                    name: confirmParams.paymentMethodParams.billingDetails?.name ?? "",
                                                    sortCode: confirmParams.paymentMethodParams.bacsDebit?.sortCode ?? "",
                                                    accountNumber: confirmParams.paymentMethodParams.bacsDebit?.accountNumber ?? "",
                                                    confirmAction: {
                    // If confirmed, dismiss the MandateView and complete the transaction:
                    authenticationContext.authenticationPresentingViewController().dismiss(animated: true)
                    continuation.resume(returning: .succeeded(intentConfirmParams: nil))
                }, cancelAction: {
                    // Dismiss the MandateView and return to PaymentSheet
                    authenticationContext.authenticationPresentingViewController().dismiss(animated: true)
                    continuation.resume(returning: .canceled)
                })

                let hostingController = UIHostingController(rootView: mandateView)
                hostingController.isModalInPresentation = true
                authenticationContext.authenticationPresentingViewController().present(hostingController, animated: true)
                _preconfirmShim?(hostingController)
            }
        } else if case let .saved(paymentMethod, _) = paymentOption,
                  paymentMethod.type == .card,
                  integrationShape.requiresInterstitialForCVC,
                  intent.cvcRecollectionEnabled {
            // MARK: - CVC Recollection
            let presentingViewController = authenticationContext.authenticationPresentingViewController()

            guard presentingViewController.presentedViewController == nil else {
                assertionFailure("presentingViewController is already presenting a view controller")
                return .failed(PaymentSheetError.alreadyPresented)
            }

            return await withCheckedContinuation { (continuation: CheckedContinuation<PreconfirmActionsResult, Never>) in
                let preConfirmationViewController = CVCReconfirmationViewController(
                    paymentMethod: paymentMethod,
                    intent: intent,
                    configuration: configuration,
                    onCompletion: { vc, intentConfirmParams in
                        vc.dismiss(animated: true)
                        continuation.resume(returning: .succeeded(intentConfirmParams: intentConfirmParams))
                    },
                    onCancel: { vc in
                        vc.dismiss(animated: true)
                        continuation.resume(returning: .canceled)
                    }
                )

                // Present CVC VC
                let bottomSheetVC = FlowController.makePaymentSheetContainerViewController(
                    preConfirmationViewController,
                    configuration: configuration,
                    nativeSheetPresentation: nativeSheetPresentation,
                    checkoutSessionID: checkoutSessionID,
                    didCancelNative3DS2: {
                        paymentHandler.cancel3DS2ChallengeFlow()
                    }
                )
                presentingViewController.presentAsSheet(bottomSheetVC)
            }
        } else {
            // MARK: - No local actions
            return .succeeded(intentConfirmParams: nil)
        }
    }

    static func confirm(
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        authenticationContext: STPAuthenticationContext,
        intent: Intent,
        elementsSession: STPElementsSession,
        paymentOption: PaymentOption,
        paymentHandler: STPPaymentHandler,
        integrationShape: IntegrationShape = .complete,
        confirmationChallenge: ConfirmationChallenge? = nil,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        paymentMethodID: String? = nil
    ) async -> (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) {
        await withCheckedContinuation { continuation in
            Task { @MainActor in
                confirm(
                    configuration: configuration,
                    customerProvider: customerProvider,
                    nativeSheetPresentation: nativeSheetPresentation,
                    authenticationContext: authenticationContext,
                    intent: intent,
                    elementsSession: elementsSession,
                    paymentOption: paymentOption,
                    paymentHandler: paymentHandler,
                    integrationShape: integrationShape,
                    paymentMethodID: paymentMethodID,
                    confirmationChallenge: confirmationChallenge,
                    analyticsHelper: analyticsHelper
                ) { result, deferredType in
                    continuation.resume(returning: (result, deferredType))
                }
            }
        }
    }

    @MainActor
    static fileprivate func confirmAfterHandlingLocalActions(
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider,
        nativeSheetPresentation: SheetImplementationResolver?,
        authenticationContext: STPAuthenticationContext,
        intent: Intent,
        elementsSession: STPElementsSession,
        paymentOption: PaymentOption,
        intentConfirmParamsForDeferredIntent: IntentConfirmParams?,
        paymentHandler: STPPaymentHandler,
        isFlowController: Bool = false,
        paymentMethodID: String? = nil,
        confirmationChallenge: ConfirmationChallenge?,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        // Translates a STPPaymentHandler result to a PaymentResult
        let paymentHandlerCompletion: (STPPaymentHandlerActionStatus, NSError?) -> Void = { status, error in
            completion(makePaymentSheetResult(for: status, error: error), nil)
        }

        let clientAttributionMetadata = STPClientAttributionMetadata.makeClientAttributionMetadata(intent: intent, elementsSession: elementsSession, checkoutAttribution: analyticsHelper.checkoutAttribution)

        let isSettingUp: (STPPaymentMethodType) -> Bool = { paymentMethodType in
            intent.isSetupFutureUsageSet(for: paymentMethodType) || elementsSession.forceSaveFutureUseBehaviorAndNewMandateText
        }
        let setAllowRedisplay: (IntentConfirmParams, STPPaymentMethodType) -> Void = { confirmParams, paymentMethodType in
            confirmParams.setAllowRedisplay(
                mobilePaymentElementFeatures: elementsSession.customerSessionMobilePaymentElementFeatures,
                isSettingUp: isSettingUp(paymentMethodType)
            )
        }

        switch paymentOption {
        // MARK: - Apple Pay
        case .applePay:
            guard
                let applePayContext = STPApplePayContext.create(
                    intent: intent,
                    elementsSession: elementsSession,
                    configuration: configuration,
                    clientAttributionMetadata: clientAttributionMetadata,
                    completion: completion
                )
            else {
                assertionFailure(PaymentSheetError.applePayNotSupportedOrMisconfigured.debugDescription)
                completion(.failed(error: PaymentSheetError.applePayNotSupportedOrMisconfigured), nil)
                return
            }
            applePayContext.presentApplePay()

        // MARK: - New Payment Method
        case let .new(confirmParams):
            Task { @MainActor in
                let radarOptions = await confirmationChallenge?.makeRadarOptions(for: confirmParams.paymentMethodParams.type)
                let paymentMethodType: STPPaymentMethodType = {
                    switch paymentOption.paymentMethodType {
                    case .stripe(let paymentMethodType):
                        return paymentMethodType
                    default:
                        return .unknown
                    }
                }()
                let serverDrivenBehavior = serverDrivenPaymentMethodBehavior(for: confirmParams.paymentMethodParams.rawTypeString)
                // Set allow_redisplay on params
                setAllowRedisplay(confirmParams, paymentMethodType)
                confirmParams.paymentMethodParams.radarOptions = radarOptions
                confirmParams.paymentMethodParams.clientAttributionMetadata = clientAttributionMetadata
                switch intent {
                    // MARK: ↪ PaymentIntent
                case .paymentIntent(let paymentIntent):
                    let params = makePaymentIntentParams(
                        confirmPaymentMethodType: .new(
                            params: confirmParams.paymentMethodParams,
                            paymentOptions: confirmParams.confirmPaymentMethodOptions,
                            saveForFutureUseCheckboxState: confirmParams.saveForFutureUseCheckboxState,
                            shouldSetAsDefaultPM: confirmParams.setAsDefaultPM
                        ),
                        paymentIntent: paymentIntent,
                        configuration: configuration,
                        customerProvider: customerProvider
                    )
                    paymentHandler.confirmPaymentIntent(
                        params: params,
                        authenticationContext: authenticationContext,
                        serverDrivenBehavior: serverDrivenBehavior,
                        completion: { actionStatus, paymentIntent, error in
                            Task { await confirmationChallenge?.complete() }
                            if let paymentIntent {
                                setLocalDefaultPaymentMethodIfNecessary(actionStatus: actionStatus, intent: .paymentIntent(paymentIntent), customerProvider: customerProvider, paymentMethodSetAsDefault: elementsSession.paymentMethodSetAsDefaultForPaymentSheet)
                            }
                            paymentHandlerCompletion(actionStatus, error)
                        }
                    )
                    // MARK: ↪ SetupIntent
                case .setupIntent(let setupIntent):
                    let setupIntentParams = makeSetupIntentParams(
                        confirmPaymentMethodType: .new(
                            params: confirmParams.paymentMethodParams,
                            paymentOptions: confirmParams.confirmPaymentMethodOptions,
                            saveForFutureUseCheckboxState: confirmParams.saveForFutureUseCheckboxState,
                            shouldSetAsDefaultPM: confirmParams.setAsDefaultPM
                        ),
                        setupIntent: setupIntent,
                        configuration: configuration
                    )
                    paymentHandler.confirmSetupIntent(
                        params: setupIntentParams,
                        authenticationContext: authenticationContext,
                        serverDrivenBehavior: serverDrivenBehavior,
                        completion: { actionStatus, setupIntent, error in
                            Task { await confirmationChallenge?.complete() }
                            if let setupIntent {
                                setLocalDefaultPaymentMethodIfNecessary(actionStatus: actionStatus, intent: .setupIntent(setupIntent), customerProvider: customerProvider, paymentMethodSetAsDefault: elementsSession.paymentMethodSetAsDefaultForPaymentSheet)
                            }
                            paymentHandlerCompletion(actionStatus, error)
                        }
                    )
                    // MARK: ↪ Deferred Intent
                case .deferredIntent(let intentConfig):
                    Task { @MainActor in
                        let result = await routeDeferredIntentConfirmation(
                            confirmType: .new(
                                params: confirmParams.paymentMethodParams,
                                paymentOptions: confirmParams.confirmPaymentMethodOptions,
                                saveForFutureUseCheckboxState: confirmParams.saveForFutureUseCheckboxState,
                                shouldSetAsDefaultPM: confirmParams.setAsDefaultPM
                            ),
                            configuration: configuration,
                            customerProvider: customerProvider,
                            intentConfig: intentConfig,
                            authenticationContext: authenticationContext,
                            paymentHandler: paymentHandler,
                            isFlowController: isFlowController,
                            allowsSetAsDefaultPM: elementsSession.paymentMethodSetAsDefaultForPaymentSheet,
                            elementsSession: elementsSession
                        )
                        await confirmationChallenge?.complete()
                        completion(result.result, result.deferredIntentConfirmationType)
                    }
                case .checkout:
                    stpAssertionFailure()
                }
            }

        // MARK: - Saved Payment Method
        case let .saved(paymentMethod, intentConfirmParamsFromSavedPaymentMethod):
            switch intent {
            // MARK: ↪ PaymentIntent
            case .paymentIntent(let paymentIntent):
                let paymentOptions = intentConfirmParamsForDeferredIntent?.confirmPaymentMethodOptions != nil
                    // Flow controller collects CVC using interstitial:
                    ? intentConfirmParamsForDeferredIntent?.confirmPaymentMethodOptions
                    // PaymentSheet collects CVC in sheet:
                    : intentConfirmParamsFromSavedPaymentMethod?.confirmPaymentMethodOptions

                let paymentIntentParams = makePaymentIntentParams(confirmPaymentMethodType: .saved(paymentMethod, paymentOptions: paymentOptions, clientAttributionMetadata: clientAttributionMetadata, radarOptions: nil), paymentIntent: paymentIntent, configuration: configuration, customerProvider: customerProvider)

                paymentHandler.confirmPaymentIntent(
                    params: paymentIntentParams,
                    authenticationContext: authenticationContext,
                    completion: { actionStatus, _, error in
                        paymentHandlerCompletion(actionStatus, error)
                    }
                )
            // MARK: ↪ SetupIntent
            case .setupIntent(let setupIntent):
                let setupIntentParams = makeSetupIntentParams(
                    confirmPaymentMethodType: .saved(paymentMethod, paymentOptions: nil, clientAttributionMetadata: clientAttributionMetadata, radarOptions: nil),
                    setupIntent: setupIntent,
                    configuration: configuration
                )
                paymentHandler.confirmSetupIntent(
                    params: setupIntentParams,
                    authenticationContext: authenticationContext,
                    completion: { actionStatus, _, error in
                        paymentHandlerCompletion(actionStatus, error)
                    }
                )
            // MARK: ↪ Deferred Intent
            case .deferredIntent(let intentConfig):
                let paymentOptions = intentConfirmParamsForDeferredIntent?.confirmPaymentMethodOptions != nil
                    // Flow controller and embedded collects CVC using interstitial:
                    ? intentConfirmParamsForDeferredIntent?.confirmPaymentMethodOptions
                    // PaymentSheet collects CVC in sheet:
                    : intentConfirmParamsFromSavedPaymentMethod?.confirmPaymentMethodOptions
                Task { @MainActor in
                    let result = await routeDeferredIntentConfirmation(
                        confirmType: .saved(paymentMethod, paymentOptions: paymentOptions, clientAttributionMetadata: clientAttributionMetadata, radarOptions: nil),
                        configuration: configuration,
                        customerProvider: customerProvider,
                        intentConfig: intentConfig,
                        authenticationContext: authenticationContext,
                        paymentHandler: paymentHandler,
                        isFlowController: isFlowController,
                        elementsSession: elementsSession
                    )
                    completion(result.result, result.deferredIntentConfirmationType)
                }
            case .checkout:
                stpAssertionFailure()
            }
        // MARK: - Link
        case .link(let confirmOption):
            // Called when Link produces raw payment method params, including signup fallback/direct confirm paths.
            func confirmWithPaymentMethodParams(
                _ paymentMethodParams: STPPaymentMethodParams,
                _ linkAccount: PaymentSheetLinkAccount?,
                _ saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState
            ) {
                Task { @MainActor in
                    let radarOptions = await confirmationChallenge?.makeRadarOptions(for: paymentMethodParams.type)
                    paymentMethodParams.radarOptions = radarOptions
                    paymentMethodParams.clientAttributionMetadata = clientAttributionMetadata
                    switch intent {
                    case .paymentIntent(let paymentIntent):
                        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: paymentIntent.clientSecret)
                        paymentIntentParams.paymentMethodParams = paymentMethodParams
                        paymentIntentParams.returnURL = configuration.returnURL
                        let paymentOptions = paymentIntentParams.paymentMethodOptions ?? STPConfirmPaymentMethodOptions()
                        let paymentMethodType = paymentMethodParams.type
                        let currentSetupFutureUsage = paymentIntent.paymentMethodOptions?.setupFutureUsage(for: paymentMethodType)
                        paymentOptions.setSetupFutureUsageIfNecessary(saveForFutureUseCheckboxState == .selected, currentSetupFutureUsage: currentSetupFutureUsage, paymentMethodType: paymentMethodType, customerProvider: customerProvider)
                        paymentIntentParams.paymentMethodOptions = paymentOptions
                        paymentIntentParams.shipping = makeShippingParams(for: paymentIntent, configuration: configuration)
                        paymentIntentParams.clientAttributionMetadata = paymentMethodParams.clientAttributionMetadata
                        paymentHandler.confirmPaymentIntent(
                            params: paymentIntentParams,
                            authenticationContext: authenticationContext,
                            completion: { actionStatus, _, error in
                                Task { await confirmationChallenge?.complete() }
                                paymentHandlerCompletion(actionStatus, error)
                                if actionStatus == .succeeded {
                                    linkAccount?.logout()
                                }
                            }
                        )
                    case .setupIntent(let setupIntent):
                        let setupIntentParams = STPSetupIntentConfirmParams(clientSecret: setupIntent.clientSecret)
                        setupIntentParams.paymentMethodParams = paymentMethodParams
                        setupIntentParams.returnURL = configuration.returnURL
                        setupIntentParams.clientAttributionMetadata = paymentMethodParams.clientAttributionMetadata
                        paymentHandler.confirmSetupIntent(
                            params: setupIntentParams,
                            authenticationContext: authenticationContext,
                            completion: { actionStatus, _, error in
                                Task { await confirmationChallenge?.complete() }
                                paymentHandlerCompletion(actionStatus, error)
                                if actionStatus == .succeeded {
                                    linkAccount?.logout()
                                }
                            }
                        )
                    case .deferredIntent(let intentConfig):
                        let result = await routeDeferredIntentConfirmation(
                            confirmType: .new(
                                params: paymentMethodParams,
                                paymentOptions: STPConfirmPaymentMethodOptions(),
                                saveForFutureUseCheckboxState: saveForFutureUseCheckboxState
                            ),
                            configuration: configuration,
                            customerProvider: customerProvider,
                            intentConfig: intentConfig,
                            authenticationContext: authenticationContext,
                            paymentHandler: paymentHandler,
                            isFlowController: isFlowController,
                            elementsSession: elementsSession
                        )
                        if shouldLogOutOfLink(result: result.result, elementsSession: elementsSession) {
                            linkAccount?.logout()
                        }
                        await confirmationChallenge?.complete()
                        completion(result.result, result.deferredIntentConfirmationType)
                    case .checkout:
                        stpAssertionFailure()
                    }
                }
            }

            // Called when Link produces an existing/shared payment method, including Link web and passthrough share success.
            func confirmWithPaymentMethod(
                _ paymentMethod: STPPaymentMethod,
                _ linkAccount: PaymentSheetLinkAccount?,
                _ saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState,
                _ clientAttributionMetadata: STPClientAttributionMetadata?
            ) {
                Task { @MainActor in
                    let radarOptions = await confirmationChallenge?.makeRadarOptions(for: paymentMethod.type)
                    let mandateCustomerAcceptanceParams = STPMandateCustomerAcceptanceParams()
                    let onlineParams = STPMandateOnlineParams(ipAddress: "", userAgent: "")
                    // Tell Stripe to infer mandate info from client
                    onlineParams.inferFromClient = true
                    mandateCustomerAcceptanceParams.onlineParams = onlineParams
                    mandateCustomerAcceptanceParams.type = .online
                    let mandateData = STPMandateDataParams(customerAcceptance: mandateCustomerAcceptanceParams)
                    switch intent {
                    case .paymentIntent(let paymentIntent):
                        let paymentIntentParams = STPPaymentIntentConfirmParams(clientSecret: paymentIntent.clientSecret)
                        paymentIntentParams.paymentMethodId = paymentMethod.stripeId
                        paymentIntentParams.returnURL = configuration.returnURL
                        paymentIntentParams.shipping = makeShippingParams(for: paymentIntent, configuration: configuration)
                        let paymentOptions = paymentIntentParams.paymentMethodOptions ?? STPConfirmPaymentMethodOptions()
                        let paymentMethodType = paymentMethod.type
                        let currentSetupFutureUsage = paymentIntent.paymentMethodOptions?.setupFutureUsage(for: paymentMethodType)
                        paymentOptions.setSetupFutureUsageIfNecessary(saveForFutureUseCheckboxState == .selected, currentSetupFutureUsage: currentSetupFutureUsage, paymentMethodType: paymentMethodType, customerProvider: customerProvider)
                        paymentIntentParams.paymentMethodOptions = paymentOptions
                        paymentIntentParams.radarOptions = radarOptions
                        paymentIntentParams.mandateData = mandateData
                        paymentIntentParams.clientAttributionMetadata = clientAttributionMetadata
                        paymentHandler.confirmPaymentIntent(
                            params: paymentIntentParams,
                            authenticationContext: authenticationContext,
                            completion: { actionStatus, _, error in
                                Task { await confirmationChallenge?.complete() }
                                if actionStatus == .succeeded {
                                    linkAccount?.logout()
                                }
                                paymentHandlerCompletion(actionStatus, error)
                            }
                        )
                    case .setupIntent(let setupIntent):
                        let setupIntentParams = STPSetupIntentConfirmParams(clientSecret: setupIntent.clientSecret)
                        setupIntentParams.paymentMethodID = paymentMethod.stripeId
                        setupIntentParams.returnURL = configuration.returnURL
                        setupIntentParams.mandateData = mandateData
                        setupIntentParams.radarOptions = radarOptions
                        setupIntentParams.clientAttributionMetadata = clientAttributionMetadata
                        paymentHandler.confirmSetupIntent(
                            params: setupIntentParams,
                            authenticationContext: authenticationContext,
                            completion: { actionStatus, _, error in
                                Task { await confirmationChallenge?.complete() }
                                if actionStatus == .succeeded {
                                    linkAccount?.logout()
                                }
                                paymentHandlerCompletion(actionStatus, error)
                            }
                        )
                    case .deferredIntent(let intentConfig):
                        let result = await routeDeferredIntentConfirmation(
                            confirmType: .saved(paymentMethod, paymentOptions: nil, clientAttributionMetadata: clientAttributionMetadata, radarOptions: radarOptions),
                            configuration: configuration,
                            customerProvider: customerProvider,
                            intentConfig: intentConfig,
                            authenticationContext: authenticationContext,
                            paymentHandler: paymentHandler,
                            isFlowController: isFlowController,
                            elementsSession: elementsSession,
                            isFromLink: true
                        )
                        if shouldLogOutOfLink(result: result.result, elementsSession: elementsSession) {
                            linkAccount?.logout()
                        }
                        await confirmationChallenge?.complete()
                        completion(result.result, result.deferredIntentConfirmationType)
                    case .checkout:
                        stpAssertionFailure()
                    }
                }
            }

            // Called when Link UI returns a payment option that PaymentSheet should confirm recursively.
            func confirmReturnedLinkPaymentOption(
                linkAuthenticationContext: STPAuthenticationContext,
                linkIntent: Intent,
                linkElementsSession: STPElementsSession,
                linkPaymentOption: PaymentOption,
                linkCompletion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
            ) {
                PaymentSheet.confirm(
                    configuration: configuration,
                    customerProvider: customerProvider,
                    nativeSheetPresentation: nativeSheetPresentation,
                    authenticationContext: linkAuthenticationContext,
                    intent: linkIntent,
                    elementsSession: linkElementsSession,
                    paymentOption: linkPaymentOption,
                    paymentHandler: paymentHandler,
                    integrationShape: .complete,
                    confirmationChallenge: confirmationChallenge,
                    analyticsHelper: analyticsHelper,
                    completion: linkCompletion
                )
            }

            confirmLinkPaymentOption(
                confirmOption: confirmOption,
                configuration: configuration,
                customerProvider: customerProvider,
                paymentHandler: paymentHandler,
                nativeSheetPresentation: nativeSheetPresentation,
                authenticationContext: authenticationContext,
                intent: intent,
                elementsSession: elementsSession,
                analyticsHelper: analyticsHelper,
                confirmationChallenge: confirmationChallenge,
                clientAttributionMetadata: clientAttributionMetadata,
                isSettingUp: isSettingUp,
                setAllowRedisplay: setAllowRedisplay,
                confirmWithPaymentMethodParams: confirmWithPaymentMethodParams,
                confirmWithPaymentMethod: confirmWithPaymentMethod,
                confirmHandler: confirmReturnedLinkPaymentOption(linkAuthenticationContext:linkIntent:linkElementsSession:linkPaymentOption:linkCompletion:),
                paymentHandlerCompletion: paymentHandlerCompletion,
                completion: completion
            )
        case let .external(externalPaymentOption, billingDetails):
            Task { @MainActor in
                // Call confirmHandler so that the merchant completes the payment
                let result = await externalPaymentOption.confirm(billingDetails: billingDetails)
                completion(result, nil)
            }
        }
    }

    @MainActor
    static func confirmLinkPaymentOption(
        confirmOption: LinkConfirmOption,
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider,
        paymentHandler: STPPaymentHandler,
        nativeSheetPresentation: SheetImplementationResolver?,
        authenticationContext: STPAuthenticationContext,
        intent: Intent,
        elementsSession: STPElementsSession,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        confirmationChallenge: ConfirmationChallenge?,
        canContinueWithoutLink: Bool = true,
        clientAttributionMetadata: STPClientAttributionMetadata,
        linkTotalUpdater: LinkTotalUpdater? = nil,
        isSettingUp: @escaping (STPPaymentMethodType) -> Bool,
        setAllowRedisplay: @escaping (IntentConfirmParams, STPPaymentMethodType) -> Void,
        confirmWithPaymentMethodParams: @escaping (STPPaymentMethodParams, PaymentSheetLinkAccount?, IntentConfirmParams.CheckboxState) -> Void,
        confirmWithPaymentMethod: @escaping (STPPaymentMethod, PaymentSheetLinkAccount?, IntentConfirmParams.CheckboxState, STPClientAttributionMetadata?) -> Void,
        confirmHandler: @escaping (STPAuthenticationContext, Intent, STPElementsSession, PaymentOption, @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) -> Void,
        paymentHandlerCompletion: @escaping (STPPaymentHandlerActionStatus, NSError?) -> Void,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        // This is called when the customer pays in the sheet (as opposed to the Link webview) and agreed to sign up for Link.
        let confirmWithPaymentDetails:
            (
                PaymentSheetLinkAccount,
                ConsumerPaymentDetails,
                String?, // cvc
                String?, // phone number
                IntentConfirmParams.CheckboxState,
                STPPaymentMethodAllowRedisplay?
            ) -> Void = { linkAccount, paymentDetails, cvc, billingPhoneNumber, saveForFutureUseCheckboxState, allowRedisplay in
                let attachedBillingDetails = LinkAttachedBillingDetails(paymentDetails: paymentDetails, configuration: configuration)
                guard let paymentMethodParams = linkAccount.makePaymentMethodParams(
                    from: paymentDetails,
                    cvc: cvc,
                    billingPhoneNumber: billingPhoneNumber ?? attachedBillingDetails?.phone,
                    allowRedisplay: allowRedisplay
                ) else {
                    let error = PaymentSheetError.payingWithoutValidLinkSession
                    completion(.failed(error: error), nil)
                    return
                }
                attachedBillingDetails?.apply(to: paymentMethodParams)

                confirmWithPaymentMethodParams(paymentMethodParams, linkAccount, saveForFutureUseCheckboxState)
            }

        let createPaymentDetailsAndConfirm:
            (
                PaymentSheetLinkAccount,
                STPPaymentMethodParams,
                IntentConfirmParams.CheckboxState
            ) -> Void = { linkAccount, paymentMethodParams, saveForFutureUseCheckboxState in
                paymentMethodParams.clientAttributionMetadata = clientAttributionMetadata
                guard linkAccount.sessionState == .verified else {
                    // We don't support 2FA in the native mobile Link flow, so if 2FA is required then this is a no-op.
                    // Just fall through and don't save the card details to Link.
                    analyticsHelper.linkAnalytics.logPopupSkipped()

                    // Attempt to confirm directly with params
                    confirmWithPaymentMethodParams(paymentMethodParams, linkAccount, saveForFutureUseCheckboxState)
                    return
                }

                linkAccount.createPaymentDetails(with: paymentMethodParams, isDefault: false) { result in
                    switch result {
                    case .success(let paymentDetails):
                        // We need to explicitly pass the billing phone number to the share and payment method endpoints,
                        // since it's not part of the consumer payment details.
                        let billingPhoneNumber = paymentMethodParams.billingDetails?.phone

                        if elementsSession.linkPassthroughModeEnabled {
                            // If passthrough mode, share payment details
                            linkAccount.sharePaymentDetails(
                                id: paymentDetails.stripeID,
                                cvc: paymentMethodParams.card?.cvc,
                                allowRedisplay: paymentMethodParams.allowRedisplay,
                                expectedPaymentMethodType: paymentDetails.expectedPaymentMethodTypeForPassthroughMode(elementsSession),
                                billingPhoneNumber: billingPhoneNumber,
                                clientAttributionMetadata: clientAttributionMetadata
                            ) { result in
                                switch result {
                                case .success(let paymentDetailsShareResponse):
                                    confirmWithPaymentMethod(paymentDetailsShareResponse.paymentMethod, linkAccount, saveForFutureUseCheckboxState, clientAttributionMetadata)
                                case .failure(let error):
                                    analyticsHelper.linkAnalytics.logSharePaymentDetailsFailure(error: error)
                                    // If this fails, confirm directly
                                    confirmWithPaymentMethodParams(paymentMethodParams, linkAccount, saveForFutureUseCheckboxState)
                                }
                            }
                        } else {
                            // If not passthrough mode, confirm details directly
                            confirmWithPaymentDetails(linkAccount, paymentDetails, paymentMethodParams.card?.cvc, billingPhoneNumber, saveForFutureUseCheckboxState, paymentMethodParams.allowRedisplay)
                        }
                    case .failure(let error):
                        analyticsHelper.linkAnalytics.logCreatePaymentDetailsFailure(error: error)
                        // Attempt to confirm directly
                        confirmWithPaymentMethodParams(paymentMethodParams, linkAccount, saveForFutureUseCheckboxState)
                    }
                }
            }

        switch confirmOption {
        case .wallet(_, let supportedPaymentMethodTypes):
            let useNativeLink = deviceCanUseNativeLink(elementsSession: elementsSession, configuration: configuration)
            if useNativeLink {
                // logPayment is false because callers of PaymentSheet.confirm() are responsible for logging the payment result.
                let linkController = PayWithNativeLinkController(
                    mode: .full,
                    intent: intent,
                    elementsSession: elementsSession,
                    configuration: configuration,
                    customerProvider: customerProvider,
                    paymentHandler: paymentHandler,
                    nativeSheetPresentation: nativeSheetPresentation,
                    logPayment: false,
                    analyticsHelper: analyticsHelper,
                    supportedPaymentMethodTypes: supportedPaymentMethodTypes,
                    confirmationChallenge: confirmationChallenge,
                    totalUpdater: linkTotalUpdater,
                    confirmHandler: confirmHandler
                )
                linkController.presentAsSheet(
                    from: authenticationContext.authenticationPresentingViewController(),
                    shouldOfferApplePay: false,
                    shouldFinishOnClose: false,
                    canContinueWithoutLink: canContinueWithoutLink,
                    completion: { result, confirmationType, _ in
                        completion(result, confirmationType)
                    }
                )
            } else {
                let linkController = PayWithLinkController(
                    intent: intent,
                    elementsSession: elementsSession,
                    configuration: configuration,
                    customerProvider: customerProvider,
                    nativeSheetPresentation: nativeSheetPresentation,
                    analyticsHelper: analyticsHelper,
                    confirmationChallenge: confirmationChallenge,
                    confirmHandler: confirmHandler
                )
                linkController.present(from: authenticationContext.authenticationPresentingViewController(), completion: completion)
            }
        case .signUp(_, let linkAccount, let phoneNumberFromSignup, let consentAction, let legalName, let intentConfirmParams):
            let billingDetails = intentConfirmParams.paymentMethodParams.billingDetails
            let countryCode = billingDetails?.address?.country ?? elementsSession.countryCode

            let phoneNumber = if elementsSession.linkSignupOptInFeatureEnabled {
                billingDetails?.phone.flatMap { PhoneNumber.fromE164($0) }
            } else {
                phoneNumberFromSignup
            }

            linkAccount.signUp(
                with: phoneNumber,
                legalName: legalName,
                countryCode: countryCode,
                consentAction: consentAction,
                analyticsHelper: analyticsHelper.linkAnalytics
            ) { result in
                UserDefaults.standard.markLinkAsUsed()
                switch result {
                case .success:
                    analyticsHelper.linkAnalytics.logSignupComplete()
                    let linkPaymentMethodType: STPPaymentMethodType = elementsSession.linkPassthroughModeEnabled ? intentConfirmParams.paymentMethodParams.type : .link
                    // Set allow_redisplay on params
                    setAllowRedisplay(intentConfirmParams, linkPaymentMethodType)
                    createPaymentDetailsAndConfirm(linkAccount, intentConfirmParams.paymentMethodParams, intentConfirmParams.saveForFutureUseCheckboxState)
                case .failure(let error as NSError):
                    analyticsHelper.linkAnalytics.logSignupFailure(error: error)
                    // Attempt to confirm directly with params as a fallback.
                    setAllowRedisplay(intentConfirmParams, intentConfirmParams.paymentMethodParams.type)
                    confirmWithPaymentMethodParams(intentConfirmParams.paymentMethodParams, linkAccount, intentConfirmParams.saveForFutureUseCheckboxState)
                }
            }
        case .withPaymentMethod(_, let paymentMethod):
            confirmWithPaymentMethod(paymentMethod, nil, .hidden, clientAttributionMetadata) // from Link web controller
        case .withPaymentDetails(_, let linkAccount, let paymentDetails, let confirmationExtras, _):
            let saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState = .hidden // we don't show a save-to-merchant checkbox in Link VC
            let allowRedisplay = paymentDetails.computeAllowRedisplay(
                elementsSession: elementsSession,
                isSettingUp: isSettingUp
            )

            if elementsSession.linkPassthroughModeEnabled {
                let attachedBillingDetails = LinkAttachedBillingDetails(paymentDetails: paymentDetails, configuration: configuration)
                linkAccount.sharePaymentDetails(
                    id: paymentDetails.stripeID,
                    cvc: paymentDetails.cvc,
                    allowRedisplay: allowRedisplay,
                    expectedPaymentMethodType: paymentDetails.expectedPaymentMethodTypeForPassthroughMode(elementsSession),
                    billingPhoneNumber: confirmationExtras?.billingPhoneNumber ?? attachedBillingDetails?.phone,
                    billingName: attachedBillingDetails?.name,
                    billingAddress: attachedBillingDetails?.address.map { STPPaymentMethodAddress(address: $0) },
                    clientAttributionMetadata: clientAttributionMetadata
                ) { result in
                    switch result {
                    case .success(let paymentDetailsShareResponse):
                        confirmWithPaymentMethod(paymentDetailsShareResponse.paymentMethod, linkAccount, saveForFutureUseCheckboxState, clientAttributionMetadata)
                    case .failure(let error):
                        analyticsHelper.linkAnalytics.logSharePaymentDetailsFailure(error: error)
                        paymentHandlerCompletion(.failed, error as NSError)
                    }
                }
            } else {
                confirmWithPaymentDetails(linkAccount, paymentDetails, paymentDetails.cvc, confirmationExtras?.billingPhoneNumber, saveForFutureUseCheckboxState, allowRedisplay)
            }
        }
    }

    // MARK: - Helper methods

    /// A helper method that sets the Customer's default payment method in local (on-device) storage, if necessary.
    /// - Note: Skips the local write when `paymentMethodSetAsDefault` is `true`, since the backend has already recorded this as the default.
    /// - Parameter actionStatus: The final status returned by `STPPaymentHandler`'s completion block.
    static func setLocalDefaultPaymentMethodIfNecessary(actionStatus: STPPaymentHandlerActionStatus, intent: PaymentOrSetupIntent, customerProvider: CustomerProvider, paymentMethodSetAsDefault: Bool) {

        guard
            // Did we successfully save this payment method?
            actionStatus == .succeeded,
            let customer = customerProvider.customerID,
            let paymentMethod = intent.paymentMethod,
            intent.isSetupFutureUsageSet(paymentMethodType: paymentMethod.type),
            // Can it appear in the list of saved PMs?
            PaymentSheet.supportedSavedPaymentMethods.contains(paymentMethod.type),
            // Should it write to local storage?
            !paymentMethodSetAsDefault
        else {
            return
        }
        CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(paymentMethod.stripeId), forCustomer: customer)
    }

    static func makeShippingParams(for paymentIntent: STPPaymentIntent, configuration: PaymentElementConfiguration)
        -> STPPaymentIntentShippingDetailsParams?
    {
        let params = STPPaymentIntentShippingDetailsParams(paymentSheetConfiguration: configuration)
        // If a merchant attaches shipping to the PI on their server, the /confirm endpoint will error if we update shipping with a “requires secret key” error message.
        // To accommodate this, don't attach if our shipping is the same as the PI's shipping
        guard !isEqual(paymentIntent.shipping, params) else {
            return nil
        }
        return params
    }

    enum ConfirmPaymentMethodType {
        case saved(STPPaymentMethod, paymentOptions: STPConfirmPaymentMethodOptions?, clientAttributionMetadata: STPClientAttributionMetadata?, radarOptions: STPRadarOptions?)
        /// - paymentMethod: Pass this if you created a PaymentMethod already (e.g. for the deferred flow).
        /// - saveForFutureUseCheckboxState: The single source of truth for save consent when confirming with a new
        ///   payment method. It preserves whether the save checkbox was hidden, shown and deselected, or shown and
        ///   selected so intent-based flows can derive the API parameters they need.
        case new(params: STPPaymentMethodParams, paymentOptions: STPConfirmPaymentMethodOptions, paymentMethod: STPPaymentMethod? = nil, saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState, shouldSetAsDefaultPM: Bool? = nil)

        /// The raw payment method type, e.g. "card".
        var rawPaymentMethodType: String? {
            switch self {
            case .saved(let paymentMethod, _, _, _):
                return paymentMethod.allResponseFields["type"] as? String
            case .new(let params, _, _, _, _):
                return params.rawTypeString
            }
        }

        /// Projects the unified checkbox state into intent save semantics.
        var shouldSaveForIntent: Bool {
            saveForFutureUseCheckboxState == .selected
        }

        private var saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState {
            switch self {
            case .saved:
                return .hidden
            case .new(_, _, _, let saveForFutureUseCheckboxState, _):
                return saveForFutureUseCheckboxState
            }
        }
    }

    /// How STPPaymentHandler should treat the intent for a server-driven payment method type, or nil for types the SDK models.
    static func serverDrivenPaymentMethodBehavior(for rawPaymentMethodType: String?) -> STPPaymentHandler.ServerDrivenPaymentMethodBehavior? {
        // TODO: Look up the behavior for server-driven payment method types.
        return nil
    }

    static func makePaymentIntentParams(
        confirmPaymentMethodType: ConfirmPaymentMethodType,
        paymentIntent: STPPaymentIntent,
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider
    ) -> STPPaymentIntentConfirmParams {
        let params: STPPaymentIntentConfirmParams
        let shouldSaveForIntent: Bool
        let paymentMethodType: STPPaymentMethodType
        switch confirmPaymentMethodType {
        case .saved(let paymentMethod, let paymentMethodOptions, let clientAttributionMetadata, let radarOptions):
            shouldSaveForIntent = false
            paymentMethodType = paymentMethod.type
            params = STPPaymentIntentConfirmParams(clientSecret: paymentIntent.clientSecret, paymentMethodType: paymentMethod.type)
            params.paymentMethodOptions = paymentMethodOptions
            params.paymentMethodId = paymentMethod.stripeId
            params.radarOptions = radarOptions
            params.clientAttributionMetadata = clientAttributionMetadata
        case let .new(paymentMethodParams, paymentMethodoptions, paymentMethod, _, shouldSetAsDefaultPM):
            shouldSaveForIntent = confirmPaymentMethodType.shouldSaveForIntent
            if let paymentMethod = paymentMethod {
                paymentMethodType = paymentMethod.type
                params = STPPaymentIntentConfirmParams(clientSecret: paymentIntent.clientSecret, paymentMethodType: paymentMethod.type)
                params.paymentMethodId = paymentMethod.stripeId
                params.paymentMethodOptions = paymentMethodoptions
            } else {
                params = STPPaymentIntentConfirmParams(clientSecret: paymentIntent.clientSecret)
                params.paymentMethodParams = paymentMethodParams
                params.paymentMethodOptions = paymentMethodoptions
                paymentMethodType = paymentMethodParams.type
            }
            // Send CAM at the top-level of all requests in scope for consistency
            // Also send under payment_method_data because there are existing dependencies
            params.clientAttributionMetadata = paymentMethodParams.clientAttributionMetadata
            if let shouldSetAsDefaultPM {
                params.setAsDefaultPM = NSNumber(value: shouldSetAsDefaultPM)
            }
            // Set mandate data if the PM requires it
            if STPPaymentMethodType.requiresMandateDataForPaymentIntent.contains(paymentMethodType)
                && paymentIntent.isSetupFutureUsageSet(for: paymentMethodType)
            {
                params.mandateData = .makeWithInferredValues()
            }
        }

        let paymentOptions = params.paymentMethodOptions ?? STPConfirmPaymentMethodOptions()
        let currentSetupFutureUsage = paymentIntent.paymentMethodOptions?.setupFutureUsage(for: paymentMethodType)
        paymentOptions.setSetupFutureUsageIfNecessary(shouldSaveForIntent, currentSetupFutureUsage: currentSetupFutureUsage, paymentMethodType: paymentMethodType, customerProvider: customerProvider)

        // Set moto (mail order and telephone orders) for Dashboard b/c merchants key in cards on behalf of customers
        if configuration.apiClient.publishableKeyIsUserKey {
            paymentOptions.setMoto()
        }
        params.paymentMethodOptions = paymentOptions
        params.returnURL = configuration.returnURL
        params.shipping = makeShippingParams(for: paymentIntent, configuration: configuration)
        return params
    }

    static func makeSetupIntentParams(
        confirmPaymentMethodType: ConfirmPaymentMethodType,
        setupIntent: STPSetupIntent,
        configuration: PaymentElementConfiguration
    ) -> STPSetupIntentConfirmParams {
        let params: STPSetupIntentConfirmParams
        switch confirmPaymentMethodType {
        case let .saved(paymentMethod, _, clientAttributionMetadata, radarOptions):
            params = STPSetupIntentConfirmParams(
                clientSecret: setupIntent.clientSecret,
                paymentMethodType: paymentMethod.type
            )
            params.paymentMethodID = paymentMethod.stripeId
            params.radarOptions = radarOptions
            params.clientAttributionMetadata = clientAttributionMetadata
        case let .new(paymentMethodParams, _, paymentMethod, _, shouldSetAsDefaultPM):
            if let paymentMethod {
                params = STPSetupIntentConfirmParams(
                    clientSecret: setupIntent.clientSecret,
                    paymentMethodType: paymentMethod.type
                )
                params.paymentMethodID = paymentMethod.stripeId
            } else {
                params = STPSetupIntentConfirmParams(clientSecret: setupIntent.clientSecret)
                params.paymentMethodParams = paymentMethodParams
            }
            // Send CAM at the top-level of all requests in scope for consistency
            // Also send under payment_method_data because there are existing dependencies
            params.clientAttributionMetadata = paymentMethodParams.clientAttributionMetadata
            if let shouldSetAsDefaultPM {
                params.setAsDefaultPM = NSNumber(value: shouldSetAsDefaultPM)
            }
            // These payment methods require mandate_data if setting up
            if let paymentMethodType = params.paymentMethodType, STPPaymentMethodType.requiresMandateDataForSetupIntent.contains(paymentMethodType) {
                params.mandateData = .makeWithInferredValues()
            }
        }
        // Set moto (mail order and telephone orders) for Dashboard b/c merchants key in cards on behalf of customers
        if configuration.apiClient.publishableKeyIsUserKey {
            params.additionalAPIParameters["payment_method_options"] = ["card": ["moto": true]]
        }
        params.returnURL = configuration.returnURL
        return params
    }

    static func shouldLogOutOfLink(
        result: PaymentSheetResult,
        elementsSession: STPElementsSession
    ) -> Bool {
        guard case .completed = result else {
            return false
        }
        // Only log out non-verified merchants.
        return elementsSession.linkSettings?.useAttestationEndpoints != true
    }
}

/// A helper method to compare shipping details
private func isEqual(_ lhs: STPPaymentIntentShippingDetails?, _ rhs: STPPaymentIntentShippingDetailsParams?) -> Bool {
    guard let lhs = lhs, let rhs = rhs else {
        // One or both are nil, so they're only equal if they're both nil
        return lhs == nil && rhs == nil
    }
    // Convert lhs to a STPPaymentIntentShippingDetailsAddressParams for ease of comparison
    let addressParams = STPPaymentIntentShippingDetailsAddressParams(line1: lhs.address?.line1 ?? "")
    addressParams.line2 = lhs.address?.line2
    addressParams.city = lhs.address?.city
    addressParams.state = lhs.address?.state
    addressParams.postalCode = lhs.address?.postalCode
    addressParams.country = lhs.address?.country

    let lhsConverted = STPPaymentIntentShippingDetailsParams(address: addressParams, name: lhs.name ?? "")
    lhsConverted.phone = lhs.phone

    return rhs == lhsConverted
}

private extension ConsumerPaymentDetails {

    var bankAccountDetails: ConsumerPaymentDetails.Details.BankAccount? {
        switch details {
        case .bankAccount(let bankAccount):
            return bankAccount
        case .card, .generic:
            return nil
        }
    }

    func expectedPaymentMethodTypeForPassthroughMode(
        _ elementsSession: STPElementsSession
    ) -> String? {
        switch type.value {
        case .card:
            return "card"
        case nil:
            return nil
        case .bankAccount:
            return elementsSession.useCardPaymentMethodTypeForIBP ? "card" : "bank_account"
        }
    }

    func computeAllowRedisplay(
        elementsSession: STPElementsSession,
        isSettingUp: (STPPaymentMethodType) -> Bool
    ) -> STPPaymentMethodAllowRedisplay? {
        let paymentMethodType: STPPaymentMethodType = {
            if elementsSession.linkPassthroughModeEnabled {
                let expectedPaymentMethodType = expectedPaymentMethodTypeForPassthroughMode(elementsSession)

                if expectedPaymentMethodType == "bank_account" {
                    return bankAccountDetails?.asPassthroughPaymentMethodType ?? .unknown
                } else if expectedPaymentMethodType == "card" {
                    return .card
                } else {
                    return .unknown
                }
            } else {
                return .link
            }
        }()

        return elementsSession.computeAllowRedisplay(isSettingUp: isSettingUp(paymentMethodType))
    }
}
