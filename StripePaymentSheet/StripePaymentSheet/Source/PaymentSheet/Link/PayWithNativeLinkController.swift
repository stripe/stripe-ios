//
//  PayWithLinkController.swift
//  StripePaymentSheet
//
//  Created by Ramon Torres on 7/18/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// Standalone Link controller
@available(iOSApplicationExtension, unavailable)
@available(macCatalystApplicationExtension, unavailable)
@MainActor
final class PayWithNativeLinkController {

    typealias ConfirmHandler = (STPAuthenticationContext, Intent, STPElementsSession, PaymentOption, @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) -> Void

    enum Mode {
        case full
        case paymentMethodSelection
        /// Sign in or sign up only, for another Stripe product; the wallet isn't shown.
        case authentication
    }

    enum CompletionResult {
        case full(
            result: PaymentSheetResult,
            deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?,
            didFinish: Bool
        )
        case paymentMethodSelection(
            confirmOption: PaymentSheet.LinkConfirmOption?,
            shouldReturnToPaymentSheet: Bool = false
        )
        /// The verified account, or nil when the user dismissed Link.
        case authentication(PaymentSheetLinkAccount?)

        var shouldShowPaymentSheetAgain: Bool {
            switch self {
            case .full(let result, _, _):
                return result.isCanceledOrFailed
            case .paymentMethodSelection(let confirmOption, _):
                return confirmOption == nil
            case .authentication:
                return false
            }
        }
    }

    private let paymentHandler: STPPaymentHandler

    private var completion: ((CompletionResult) -> Void)?

    private var selfRetainer: PayWithNativeLinkController?

    let mode: Mode
    let intent: Intent
    let elementsSession: STPElementsSession
    let configuration: PaymentElementConfiguration
    private let customerProvider: CustomerProvider
    private let nativeSheetPresentation: SheetImplementationResolver?
    let logPayment: Bool
    let analyticsHelper: PaymentSheetAnalyticsHelper
    let supportedPaymentMethodTypes: [LinkPaymentMethodType]?

    private let linkAppearance: LinkAppearance?
    private let linkConfiguration: LinkConfiguration?
    private let confirmationChallenge: ConfirmationChallenge?
    private let totalUpdater: LinkTotalUpdater?
    // If you pass a confirmHandler, it's used to confirm the payment. Otherwise, PaymentSheet.confirm is used.
    private let confirmHandler: ConfirmHandler?

    init(
        mode: Mode,
        intent: Intent,
        elementsSession: STPElementsSession,
        configuration: PaymentElementConfiguration,
        customerProvider: CustomerProvider,
        paymentHandler: STPPaymentHandler,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        logPayment: Bool = true,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        supportedPaymentMethodTypes: [LinkPaymentMethodType]? = nil,
        linkAppearance: LinkAppearance? = nil,
        linkConfiguration: LinkConfiguration? = nil,
        confirmationChallenge: ConfirmationChallenge? = nil,
        totalUpdater: LinkTotalUpdater? = nil,
        confirmHandler: ConfirmHandler? = nil
    ) {
        self.mode = mode
        self.intent = intent
        self.logPayment = logPayment
        self.elementsSession = elementsSession
        self.configuration = configuration
        self.customerProvider = customerProvider
        self.nativeSheetPresentation = nativeSheetPresentation
        self.analyticsHelper = analyticsHelper
        self.supportedPaymentMethodTypes = supportedPaymentMethodTypes
        self.paymentHandler = paymentHandler
        self.linkAppearance = linkAppearance
        self.linkConfiguration = linkConfiguration
        self.confirmationChallenge = confirmationChallenge
        self.totalUpdater = totalUpdater
        self.confirmHandler = confirmHandler
    }

    func presentAsSheet(
        from presentingController: UIViewController,
        shouldOfferApplePay: Bool,
        hidingUnderlyingBottomSheet: Bool = true,
        shouldFinishOnClose: Bool,
        canContinueWithoutLink: Bool = true,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?, _ didFinish: Bool) -> Void
    ) {
        presentAsSheetInternal(
            from: presentingController,
            shouldOfferApplePay: shouldOfferApplePay,
            hidingUnderlyingBottomSheet: hidingUnderlyingBottomSheet,
            shouldFinishOnClose: shouldFinishOnClose,
            canContinueWithoutLink: canContinueWithoutLink
        ) { completionResult in
            guard case .full(let result, let deferredIntentConfirmationType, let didFinish) = completionResult else {
                return
            }

            completion(result, deferredIntentConfirmationType, didFinish)
        }
    }

    func presentForPaymentMethodSelection(
        from presentingController: UIViewController,
        initiallySelectedPaymentDetailsID: String?,
        canContinueWithoutLink: Bool = true,
        completion: @escaping (_ confirmOption: PaymentSheet.LinkConfirmOption?, _ shouldReturnToPaymentSheet: Bool, _ error: Error?) -> Void
    ) {
        presentAsSheetInternal(
            from: presentingController,
            shouldOfferApplePay: false,
            hidingUnderlyingBottomSheet: true,
            launchedFromFlowController: true,
            initiallySelectedPaymentDetailsID: initiallySelectedPaymentDetailsID,
            callToAction: .continue,
            shouldFinishOnClose: false,
            canContinueWithoutLink: canContinueWithoutLink
        ) { completionResult in
            let values = Self.paymentMethodSelectionValues(for: completionResult)
            completion(values.confirmOption, values.shouldReturnToPaymentSheet, values.error)
        }
    }

    func presentForAuthentication(
        from presentingController: UIViewController,
        content: LinkController.AuthenticationContent,
        requestSurface: LinkRequestSurface,
        completion: @escaping (Result<PaymentSheetLinkAccount?, Error>) -> Void
    ) {
        if let linkAccount = LinkAccountContext.shared.account, linkAccount.sessionState == .verified {
            completion(.success(linkAccount))
            return
        }
        presentAsSheetInternal(
            from: presentingController,
            shouldOfferApplePay: false,
            hidingUnderlyingBottomSheet: false,
            shouldFinishOnClose: true,
            canContinueWithoutLink: false,
            authenticationContent: content,
            requestSurface: requestSurface
        ) { completionResult in
            switch completionResult {
            case .authentication(let linkAccount):
                completion(.success(linkAccount))
            case .full(.failed(let error), _, _):
                completion(.failure(error))
            case .full, .paymentMethodSelection:
                completion(.success(nil))
            }
        }
    }

    /// Maps a payment method selection's completion to its callback values. Selection mode only finishes with
    /// `.full` when the web fallback ends it; anything other than a failure is treated like closing Link.
    static func paymentMethodSelectionValues(
        for completionResult: CompletionResult
    ) -> (confirmOption: PaymentSheet.LinkConfirmOption?, shouldReturnToPaymentSheet: Bool, error: Error?) {
        switch completionResult {
        case .paymentMethodSelection(let confirmOption, let shouldReturnToPaymentSheet):
            return (confirmOption, shouldReturnToPaymentSheet, nil)
        case .full(let result, _, _):
            if case .failed(let error) = result {
                return (nil, false, error)
            }
            return (nil, false, nil)
        case .authentication:
            return (nil, false, nil)
        }
    }

    private func presentAsSheetInternal(
        from presentingController: UIViewController,
        shouldOfferApplePay: Bool,
        hidingUnderlyingBottomSheet: Bool = true,
        launchedFromFlowController: Bool = false,
        initiallySelectedPaymentDetailsID: String? = nil,
        callToAction: ConfirmButton.CallToActionType? = nil,
        shouldFinishOnClose: Bool,
        canContinueWithoutLink: Bool = true,
        authenticationContent: LinkController.AuthenticationContent? = nil,
        requestSurface: LinkRequestSurface = .default,
        completion: @escaping (CompletionResult) -> Void
    ) {
        self.selfRetainer = self

        let targetBottomSheet = (presentingController as? any PaymentSheetContainer)
            ?? presentingController.bottomSheetController
        let targetPresentationController = targetBottomSheet?.presentingViewController

        let presentBottomSheet: (UIViewController) -> Void = { presentingController in
            let payWithLinkVC = PayWithLinkViewController(
                intent: self.intent,
                linkAccount: LinkAccountContext.shared.account,
                elementsSession: self.elementsSession,
                configuration: self.configuration,
                customerProvider: self.customerProvider,
                nativeSheetPresentation: self.nativeSheetPresentation,
                shouldOfferApplePay: shouldOfferApplePay,
                shouldFinishOnClose: shouldFinishOnClose,
                canContinueWithoutLink: canContinueWithoutLink,
                launchedFromFlowController: launchedFromFlowController,
                initiallySelectedPaymentDetailsID: initiallySelectedPaymentDetailsID,
                callToAction: callToAction,
                analyticsHelper: self.analyticsHelper,
                supportedPaymentMethodTypes: self.supportedPaymentMethodTypes,
                linkAppearance: self.linkAppearance,
                linkConfiguration: self.linkConfiguration,
                // The total can only be updated in full mode, where Link shows the amount.
                totalUpdater: launchedFromFlowController ? nil : self.totalUpdater,
                authenticationContent: authenticationContent,
                requestSurface: requestSurface
            )

            payWithLinkVC.payWithLinkDelegate = self
            presentingController.presentAsSheet(
                payWithLinkVC.sheetContainer,
                completion: {}
            )

            self.completion =  { completionResult in
                payWithLinkVC.dismiss(animated: true) {
                    completion(completionResult)

                    guard completionResult.shouldShowPaymentSheetAgain else {
                        return
                    }
                    // Handle representing the previous bottom sheet
                    if let targetBottomSheet, let targetPresentationController, hidingUnderlyingBottomSheet {
                        targetPresentationController.presentAsSheet(targetBottomSheet)
                    }
                }
            }
        }

        // Dismiss the underlying bottom sheet
        if let targetBottomSheet, let targetPresentationController, hidingUnderlyingBottomSheet {
            targetBottomSheet.dismiss(animated: true) {
                presentBottomSheet(targetPresentationController)
            }
        } else {
            presentBottomSheet(presentingController)
        }
    }

    /// Reports only the first result, since a sheet's dismissal can follow a result it already reported,
    /// then stops keeping the controller alive.
    private func finish(with completionResult: CompletionResult) {
        let completion = self.completion
        self.completion = nil
        completion?(completionResult)
        selfRetainer = nil
    }

}

@available(iOSApplicationExtension, unavailable)
@available(macCatalystApplicationExtension, unavailable)
extension PayWithNativeLinkController: PayWithLinkViewControllerDelegate {
    func payWithLinkViewControllerDidFinish(
        _ payWithLinkViewController: PayWithLinkViewController,
        confirmOption: PaymentSheet.LinkConfirmOption
    ) {
        payWithLinkViewController.dismiss(animated: true) {
            self.finish(with: .paymentMethodSelection(confirmOption: confirmOption))
        }
    }

    func payWithLinkViewControllerDidAuthenticate(
        _ payWithLinkViewController: PayWithLinkViewController,
        linkAccount: PaymentSheetLinkAccount
    ) {
        payWithLinkViewController.dismiss(animated: true) {
            self.completion?(.authentication(linkAccount))
            self.selfRetainer = nil
        }
    }

    func payWithLinkViewControllerDidConfirm(
        _ payWithLinkViewController: PayWithLinkViewController,
        intent: Intent,
        elementsSession: STPElementsSession,
        with paymentOption: PaymentOption,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        let wrappedCompletion: (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void = { result, confirmationType in
            if self.logPayment {
                self.analyticsHelper.logPayment(paymentOption: paymentOption, result: result, deferredIntentConfirmationType: confirmationType)
            }
            completion(result, confirmationType)
        }

        // If you pass a confirmHandler, it's used to confirm the payment. Otherwise, PaymentSheet.confirm is used.
        if let confirmHandler {
            confirmHandler(payWithLinkViewController.sheetContainer, intent, elementsSession, paymentOption, wrappedCompletion)
            return
        }

        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: customerProvider,
            nativeSheetPresentation: nativeSheetPresentation,
            authenticationContext: payWithLinkViewController.sheetContainer,
            intent: intent,
            elementsSession: elementsSession,
            paymentOption: paymentOption,
            paymentHandler: paymentHandler,
            confirmationChallenge: confirmationChallenge,
            analyticsHelper: analyticsHelper,
            completion: { result, confirmationType in
                if self.logPayment {
                    self.analyticsHelper.logPayment(paymentOption: paymentOption, result: result, deferredIntentConfirmationType: confirmationType)
                }
                completion(result, confirmationType)
            }
        )
    }

    func payWithLinkViewControllerDidCancel(_ payWithLinkViewController: PayWithLinkViewController, shouldReturnToPaymentSheet: Bool) {
        payWithLinkViewController.dismiss(animated: true) {
            let completionResult: CompletionResult = {
                switch self.mode {
                case .paymentMethodSelection:
                    return .paymentMethodSelection(confirmOption: nil, shouldReturnToPaymentSheet: shouldReturnToPaymentSheet)
                case .full:
                    return .full(result: .canceled, deferredIntentConfirmationType: nil, didFinish: false)
                case .authentication:
                    return .authentication(nil)
                }
            }()

            self.finish(with: completionResult)
        }
    }

    func payWithLinkViewControllerDidFinish(_ payWithLinkViewController: PayWithLinkViewController, result: PaymentSheetResult, deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?) {
        payWithLinkViewController.dismiss(animated: true) {
            self.finish(with: .full(result: result, deferredIntentConfirmationType: deferredIntentConfirmationType, didFinish: true))
        }
    }

    func payWithLinkViewControllerShouldCancel3DS2ChallengeFlow(_ payWithLinkViewController: PayWithLinkViewController) {
        paymentHandler.cancel3DS2ChallengeFlow()
    }

}

// Used if the native controlled falls back to the web controller
// We may want to refactor this someday to merge PayWithNativeLinkController and PayWithWebLinkController.
extension PayWithNativeLinkController: PayWithLinkWebControllerDelegate {
    func payWithLinkWebControllerDidComplete(
        _ payWithLinkWebController: PayWithLinkWebController,
        intent: Intent,
        elementsSession: STPElementsSession,
        with paymentOption: PaymentOption
    ) {
        // If you pass a confirmHandler, it's used to confirm the payment. Otherwise, PaymentSheet.confirm is used.
        if let confirmHandler {
            confirmHandler(payWithLinkWebController, intent, elementsSession, paymentOption) { result, deferredIntentConfirmationType in
                self.finish(with: .full(result: result, deferredIntentConfirmationType: deferredIntentConfirmationType, didFinish: true))
            }
            return
        }

        PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: customerProvider,
            nativeSheetPresentation: nativeSheetPresentation,
            authenticationContext: payWithLinkWebController,
            intent: intent,
            elementsSession: elementsSession,
            paymentOption: paymentOption,
            paymentHandler: paymentHandler,
            integrationShape: .complete,
            confirmationChallenge: confirmationChallenge,
            analyticsHelper: analyticsHelper
        ) { result, deferredIntentConfirmationType in
            self.finish(with: .full(result: result, deferredIntentConfirmationType: deferredIntentConfirmationType, didFinish: true))
        }
    }

    func payWithLinkWebControllerDidCancel() {
        finish(with: .full(result: .canceled, deferredIntentConfirmationType: nil, didFinish: false))
    }
}
