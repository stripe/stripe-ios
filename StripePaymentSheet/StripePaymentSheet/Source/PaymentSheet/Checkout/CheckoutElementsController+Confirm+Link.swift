//
//  CheckoutElementsController+Confirm+Link.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 7/30/26.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

extension CheckoutElementsController {
    // 😵😵😵 `LinkConfirmOption` represents both the beginning and the result of a Link wallet flow:
    //
    // | Option                | Link UI       | Meaning |
    // |-----------------------|---------------|---------|
    // | `.wallet`             | Native or web | Link is selected, but payment details have not been resolved. Open Link UI. |
    // | `.withPaymentDetails` | Native        | Native Link returned consumer payment details that still need conversion or sharing. |
    // | `.withPaymentMethod`  | Web           | Web Link returned a Stripe PaymentMethod. |
    // | `.signUp`             | Neither       | The customer entered a payment method in Payment Element and opted into Link inline. |
    //
    // Therefore, `.wallet` can begin a flow that later returns `.withPaymentDetails` or
    // `.withPaymentMethod`. A previously completed native selection can also enter confirmation
    // directly as `.withPaymentDetails`.
    static func confirmLink(
        checkoutSession: Session,
        parameters: LinkConfirmationParameters,
        checkoutWalletUpdater: CheckoutSessionWalletUpdater? = nil,
        currentSession: (@MainActor () -> Session?)? = nil
    ) async -> InternalConfirmResult {
        // Native Link can update its total while it's open, so it may change the session's tax region.
        // Read the latest session when confirming so the expected amount matches what the customer saw.
        let latestSession: () -> Session = {
            currentSession?() ?? checkoutSession
        }
        let attemptSessionResponse = LinkAttemptSessionResponse()
        let linkTotalUpdater = makeLinkTotalUpdater(
            checkoutSession: checkoutSession,
            parameters: parameters,
            checkoutWalletUpdater: checkoutWalletUpdater,
            latestSession: latestSession,
            attemptSessionResponse: attemptSessionResponse
        )
        let initialTaxRegion = checkoutWalletUpdater?.currentTaxRegion
        let result = await confirmLink(
            checkoutSession: checkoutSession,
            parameters: parameters,
            checkoutWalletUpdater: checkoutWalletUpdater,
            latestSession: latestSession,
            linkTotalUpdater: linkTotalUpdater,
            attemptSessionResponse: attemptSessionResponse
        )
        guard let linkTotalUpdater else {
            return result
        }
        await linkTotalUpdater.waitUntilIdle()
        if case .canceled = result,
           let checkoutWalletUpdater,
           await checkoutWalletUpdater.restoreTaxRegion(to: initialTaxRegion, confirmationSource: parameters.attribution.confirmingElement) {
            // Mirror Apple Pay: if the customer leaves Link, restore the tax region they started with.
            // The restored session is newer than any from a confirm attempt.
            attemptSessionResponse.value = nil
        }
        // Tax updates may have replaced the attempt's session since `result` was created. Re-read it so
        // the caller doesn't commit an outdated session.
        switch result {
        case .completed:
            return result
        case .canceled:
            return .canceled(sessionResponse: attemptSessionResponse.value)
        case .failed(let error, _):
            return .failed(error, sessionResponse: attemptSessionResponse.value)
        }
    }

    /// Creates an updater that recalculates tax while native Link is open, if the session's tax depends on the billing or
    /// shipping address.
    @MainActor
    private static func makeLinkTotalUpdater(
        checkoutSession: Session,
        parameters: LinkConfirmationParameters,
        checkoutWalletUpdater: CheckoutSessionWalletUpdater?,
        latestSession: @escaping () -> Session,
        attemptSessionResponse: LinkAttemptSessionResponse
    ) -> LinkTotalUpdater? {
        guard let checkoutWalletUpdater,
              case .wallet = parameters.confirmOption,
              checkoutSession.collectsTaxFromBillingAddress || checkoutSession.collectsTaxFromShippingAddress,
              deviceCanUseNativeLink(elementsSession: checkoutSession.elementsSession, configuration: parameters.configuration) else {
            return nil
        }
        let confirmationSource = parameters.attribution.confirmingElement
        return LinkTotalUpdater(amount: checkoutSession.amount) { [weak checkoutWalletUpdater] linkAddress in
            guard let checkoutWalletUpdater else {
                throw CheckoutError.unknown(debugDescription: "Checkout was deallocated while Link was open.")
            }
            // Without a country, clear the tax region so a previous selection's tax doesn't stick.
            let address = Address(taxRegionFrom: linkAddress)
            guard address != checkoutWalletUpdater.currentTaxRegion else {
                return latestSession().amount
            }
            let session = try await checkoutWalletUpdater.updateTaxRegionWithoutEnqueueing(
                address: address,
                canUpdateWhileSheetPresented: true,
                confirmationSource: confirmationSource
            )
            // This session is newer than any from an earlier confirm attempt.
            attemptSessionResponse.value = nil
            return session.amount
        }
    }

    private static func confirmLink(
        checkoutSession: Session,
        parameters: LinkConfirmationParameters,
        checkoutWalletUpdater: CheckoutSessionWalletUpdater?,
        latestSession: @escaping () -> Session,
        linkTotalUpdater: LinkTotalUpdater?,
        attemptSessionResponse: LinkAttemptSessionResponse
    ) async -> InternalConfirmResult {
        let elementsSession = checkoutSession.elementsSession
        // Derive the customer from the same session snapshot as the rest of this confirmation.
        let customerProvider = CustomerProvider(checkoutSession: checkoutSession)
        let configuration = parameters.configuration
        let confirmationChallenge = parameters.confirmationChallenge
        let clientAttributionMetadata = STPClientAttributionMetadata.makeClientAttributionMetadata(
            checkoutSession: checkoutSession,
            attribution: parameters.attribution
        )
        let isSettingUp: (STPPaymentMethodType) -> Bool = { paymentMethodType in
            checkoutSession.merchantWillSavePaymentMethod(paymentMethodType)
        }
        let linkShipping = linkShippingDetailsParams(for: parameters.confirmOption, checkoutSession: checkoutSession)
        let setAllowRedisplay: (IntentConfirmParams, STPPaymentMethodType) -> Void = { confirmParams, paymentMethodType in
            confirmParams.setAllowRedisplayForCheckoutSession(
                merchantWillSavePaymentMethod: checkoutSession.merchantWillSavePaymentMethod(paymentMethodType)
            )
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<InternalConfirmResult, Never>) in
            let completion: (InternalConfirmResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void = { result, _ in
                continuation.resume(returning: result)
            }
            // TODO: Have the Link confirmation callback return InternalConfirmResult for Checkout so the
            // confirmed session doesn't need to be passed through this side channel.
            // An attempt can fail while the wallet stays open. Keep its session update, but let
            // the wallet's final result determine whether Checkout completed, canceled, or failed.
            func resultWithSessionResponse(_ result: PaymentSheetResult) -> InternalConfirmResult {
                let latestSessionResponse = attemptSessionResponse.value
                switch result {
                case .completed:
                    if let latestSessionResponse {
                        return .completed(latestSessionResponse)
                    }
                    let message = "Link completed Checkout confirmation without returning the confirmed session."
                    logUnexpectedCheckoutElementsErrorAndAssert(.linkCompletedWithoutSession, message: message, apiClient: configuration.apiClient)
                    let error = CheckoutError.unknown(debugDescription: message)
                    return .failed(error)
                case .canceled:
                    return .canceled(sessionResponse: latestSessionResponse)
                case .failed(let error):
                    return .failed(error, sessionResponse: latestSessionResponse)
                }
            }

            // Called when Link produces raw payment method params, including signup fallback/direct confirm paths.
            func confirmWithPaymentMethodParams(
                paymentMethodParams: STPPaymentMethodParams,
                linkAccount: PaymentSheetLinkAccount?,
                saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState
            ) {
                Task { @MainActor in
                    let confirmParams = IntentConfirmParams(
                        params: paymentMethodParams,
                        type: .stripe(paymentMethodParams.type)
                    )
                    confirmParams.saveForFutureUseCheckboxState = saveForFutureUseCheckboxState
                    let paymentMethodParameters = PaymentMethodConfirmationParameters(
                        option: .new(confirmParams),
                        configuration: configuration,
                        returnURL: parameters.returnURL,
                        nativeSheetPresentation: parameters.nativeSheetPresentation,
                        confirmationChallenge: confirmationChallenge,
                        authenticationContext: parameters.authenticationContext,
                        paymentHandler: parameters.paymentHandler,
                        attribution: parameters.attribution
                    )
                    let result = await Self.confirmLinkPaymentMethod(
                        checkoutSession: latestSession(),
                        parameters: paymentMethodParameters,
                        shipping: linkShipping
                    )
                    if PaymentSheet.shouldLogOutOfLink(result: result.paymentSheetResult, elementsSession: elementsSession) {
                        linkAccount?.logout()
                    }
                    completion(result, nil)
                }
            }

            // Called when Link produces an existing/shared payment method, including Link web and passthrough share success.
            func confirmWithPaymentMethod(
                paymentMethod: STPPaymentMethod,
                linkAccount: PaymentSheetLinkAccount?,
                saveForFutureUseCheckboxState: IntentConfirmParams.CheckboxState,
                linkClientAttributionMetadata _: STPClientAttributionMetadata?
            ) {
                Task { @MainActor in
                    let paymentMethodParameters = PaymentMethodConfirmationParameters(
                        option: .saved(paymentMethod, nil),
                        configuration: configuration,
                        returnURL: parameters.returnURL,
                        nativeSheetPresentation: parameters.nativeSheetPresentation,
                        confirmationChallenge: confirmationChallenge,
                        authenticationContext: parameters.authenticationContext,
                        paymentHandler: parameters.paymentHandler,
                        attribution: parameters.attribution
                    )
                    let result = await Self.confirmLinkPaymentMethod(
                        checkoutSession: latestSession(),
                        parameters: paymentMethodParameters,
                        shipping: linkShipping
                    )
                    if PaymentSheet.shouldLogOutOfLink(result: result.paymentSheetResult, elementsSession: elementsSession) {
                        linkAccount?.logout()
                    }
                    completion(result, nil)
                }
            }

            // Link wallet UI calls this with its result:
            // - native Link returns `.link(.withPaymentDetails)`
            // - web Link returns `.link(.withPaymentMethod)`.
            // Route the result back through Checkout confirmation.
            func confirmHandler(
                linkAuthenticationContext: STPAuthenticationContext,
                intent: Intent,
                elementsSession: STPElementsSession,
                linkPaymentOption: PaymentOption,
                linkCompletion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
            ) {
                Task { @MainActor in
                    guard case .link(let confirmOption) = linkPaymentOption else {
                        let error = PaymentSheetError.confirmingWithInvalidPaymentOption
                        logUnexpectedCheckoutElementsErrorAndAssert(
                            .linkUnsupportedPaymentOption,
                            message: "Link returned an unsupported Checkout confirmation option.",
                            apiClient: configuration.apiClient
                        )
                        linkCompletion(.failed(error: error), nil)
                        return
                    }
                    let result = await Self.confirmLink(
                        checkoutSession: latestSession(),
                        parameters: LinkConfirmationParameters(
                            confirmOption: confirmOption,
                            canContinueWithoutLink: parameters.canContinueWithoutLink,
                            configuration: configuration,
                            returnURL: parameters.returnURL,
                            nativeSheetPresentation: parameters.nativeSheetPresentation,
                            confirmationChallenge: confirmationChallenge,
                            analyticsHelper: parameters.analyticsHelper,
                            authenticationContext: linkAuthenticationContext,
                            paymentHandler: parameters.paymentHandler,
                            attribution: parameters.attribution
                        ),
                        checkoutWalletUpdater: checkoutWalletUpdater,
                        currentSession: { latestSession() }
                    )
                    if let response = result.checkoutSessionResponse {
                        attemptSessionResponse.value = response
                    }
                    linkCompletion(result.paymentSheetResult, nil)
                }
            }

            PaymentSheet.confirmLinkPaymentOption(
                confirmOption: parameters.confirmOption,
                configuration: configuration,
                customerProvider: customerProvider,
                paymentHandler: parameters.paymentHandler,
                nativeSheetPresentation: parameters.nativeSheetPresentation,
                authenticationContext: parameters.authenticationContext,
                intent: .checkout(checkoutSession),
                elementsSession: elementsSession,
                // Link controllers still require PaymentSheet analytics; keep that coupling on this typed path.
                analyticsHelper: parameters.analyticsHelper,
                confirmationChallenge: confirmationChallenge,
                canContinueWithoutLink: parameters.canContinueWithoutLink,
                clientAttributionMetadata: clientAttributionMetadata,
                linkTotalUpdater: linkTotalUpdater,
                isSettingUp: isSettingUp,
                setAllowRedisplay: setAllowRedisplay,
                confirmWithPaymentMethodParams: confirmWithPaymentMethodParams(paymentMethodParams:linkAccount:saveForFutureUseCheckboxState:),
                confirmWithPaymentMethod: confirmWithPaymentMethod(paymentMethod:linkAccount:saveForFutureUseCheckboxState:linkClientAttributionMetadata:),
                confirmHandler: confirmHandler(linkAuthenticationContext:intent:elementsSession:linkPaymentOption:linkCompletion:),
                paymentHandlerCompletion: { status, error in
                    completion(resultWithSessionResponse(PaymentSheet.makePaymentSheetResult(for: status, error: error)), nil)
                },
                completion: { result, confirmationType in
                    completion(resultWithSessionResponse(result), confirmationType)
                }
            )
        }
    }

    /// Confirms a payment method produced by Link using the shared Checkout Session flow.
    @MainActor
    private static func confirmLinkPaymentMethod(
        checkoutSession: Session,
        parameters: PaymentMethodConfirmationParameters,
        shipping: STPPaymentIntentShippingDetailsParams?
    ) async -> InternalConfirmResult {
        let requestParameters = await makeConfirmationRequestParameters(
            for: parameters,
            checkoutSession: checkoutSession,
            preconfirmedIntentParams: nil,
            shippingOverride: shipping
        )
        return await confirmCheckoutSession(
            with: requestParameters,
            apiClient: parameters.configuration.apiClient,
            authenticationContext: parameters.authenticationContext,
            paymentHandler: parameters.paymentHandler,
            confirmationChallenge: parameters.confirmationChallenge
        )
    }

    /// The shipping address the customer selected in native Link, if the session collects one.
    static func linkShippingDetailsParams(
        for confirmOption: PaymentSheet.LinkConfirmOption,
        checkoutSession: Session
    ) -> STPPaymentIntentShippingDetailsParams? {
        guard checkoutSession.requiresShippingAddress,
              let shippingAddress = confirmOption.shippingAddress,
              let line1 = shippingAddress.address.line1?.nonEmpty,
              let name = shippingAddress.name?.nonEmpty else {
            return nil
        }
        let address = shippingAddress.address
        let addressParams = STPPaymentIntentShippingDetailsAddressParams(line1: line1)
        addressParams.line2 = address.line2
        addressParams.city = address.city
        addressParams.state = address.state
        addressParams.postalCode = address.postalCode
        addressParams.country = address.country

        // Checkout Session confirmation doesn't accept a shipping phone number.
        return STPPaymentIntentShippingDetailsParams(address: addressParams, name: name)
    }

}

/// The Checkout Session from a Link confirm attempt that left the wallet open, e.g. after a decline.
/// Tax updates while Link is open commit newer sessions, so they clear it.
private final class LinkAttemptSessionResponse {
    var value: CheckoutClientAPIResponse?
}
