//
//  PaymentSheet.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 9/3/20.
//  Copyright © 2025 Stripe, Inc. All rights reserved.
//

import Foundation
import PassKit
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
import UIKit

/// The result of an attempt to confirm a PaymentIntent or SetupIntent
@frozen public enum PaymentSheetResult {
    /// The customer completed the payment or setup
    /// - Note: The payment may still be processing at this point; don't assume money has successfully moved.
    ///
    /// Your app should transition to a generic receipt view (e.g. a screen that displays "Your order is confirmed!"), and
    /// fulfill the order (e.g. ship the product to the customer) after receiving a successful payment event from Stripe -
    /// see https://stripe.com/docs/payments/handling-payment-events
    case completed

    /// The customer canceled the payment or setup attempt
    case canceled

    /// An error occurred.
    /// - Note: `PaymentSheet` returns this only when an unrecoverable error is encountered (e.g. if PaymentSheet fails to load). In other cases, the error is shown directly to the user in the sheet (e.g. if payment failed).
    ///   `PaymentSheet.FlowController` returns this whenever an error is encountered.
    /// - Parameter error: The error encountered by the customer. You can display its `localizedDescription` to the customer.
    case failed(error: Error)

    internal var error: Error? {
        switch self {
        case .failed(error: let error):
            return error
        default:
            return nil
        }
    }
}

/// A drop-in class that presents a sheet for a customer to complete their payment
@MainActor @preconcurrency
public class PaymentSheet {
    enum InitializationMode {
        case paymentIntentClientSecret(String)
        case setupIntentClientSecret(String)
        case deferredIntent(PaymentSheet.IntentConfiguration)

        var intentConfig: PaymentSheet.IntentConfiguration? {
            switch self {
            case .deferredIntent(let intentConfig):
                return intentConfig
            case .paymentIntentClientSecret, .setupIntentClientSecret:
                return nil
            }
        }

        var isDeferred: Bool {
            if case .deferredIntent = self {
                return true
            }
            return false
        }
    }

    /// This contains all configurable properties of PaymentSheet
    public private(set) var configuration: Configuration

    /// The most recent error encountered by the customer, if any.
    public internal(set) var mostRecentError: Error?

    /// Initializes a PaymentSheet
    /// - Parameter paymentIntentClientSecret: The [client secret](https://stripe.com/docs/api/payment_intents/object#payment_intent_object-client_secret) of a Stripe PaymentIntent object
    /// - Note: This can be used to complete a payment - don't log it, store it, or expose it to anyone other than the customer.
    /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
    public convenience init(paymentIntentClientSecret: String, configuration: Configuration) {
        self.init(
            mode: .paymentIntentClientSecret(paymentIntentClientSecret),
            configuration: configuration
        )
    }

    /// Initializes a PaymentSheet
    /// - Parameter setupIntentClientSecret: The [client secret](https://stripe.com/docs/api/setup_intents/object#setup_intent_object-client_secret) of a Stripe SetupIntent object
    /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
    public convenience init(setupIntentClientSecret: String, configuration: Configuration) {
        self.init(
            mode: .setupIntentClientSecret(setupIntentClientSecret),
            configuration: configuration
        )
    }

    /// Initializes PaymentSheet with an `IntentConfiguration`
    /// - Parameter intentConfiguration: Information about the payment or setup used to render the PaymentSheet UI
    /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
    public convenience init(intentConfiguration: IntentConfiguration, configuration: Configuration) {
        self.init(
            mode: .deferredIntent(intentConfiguration),
            configuration: configuration
        )
    }

    required init(mode: InitializationMode, configuration: Configuration) {
        AnalyticsHelper.shared.generateSessionID()
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: PaymentSheet.self)
        self.mode = mode
        self.configuration = configuration
        self.analyticsHelper = PaymentSheetAnalyticsHelper(integrationShape: .complete, configuration: configuration)
        analyticsHelper.logInitialized()
    }

    /// Presents a sheet for a customer to complete their payment
    /// - Parameter presentingViewController: The view controller to present a payment sheet
    /// - Parameter completion: Called with the result of the payment after the payment sheet is dismissed.
    public func present(
        from presentingViewController: UIViewController,
        completion: @escaping (PaymentSheetResult) -> Void
    ) {
        // Retain PaymentSheet until the presentation finishes.
        self.completion = { [self] result in
            dismissAndCompletePresentation(with: result, merchantCompletion: completion)
        }

        // Guard against basic user error
        guard presentingViewController.presentedViewController == nil else {
            assertionFailure(PaymentSheetError.alreadyPresented.debugDescription)
            let error = PaymentSheetError.alreadyPresented
            self.completion?(.failed(error: error))
            return
        }
        // Configure the Payment Sheet VC after loading the PI/SI, Customer, etc.
        PaymentSheetLoader.load(
            mode: mode,
            configuration: configuration,
            analyticsHelper: analyticsHelper,
            integrationShape: .paymentSheet
        ) { result in
            switch result {
            case .success(let (loadResult, confirmationChallenge)):
                self.analyticsHelper.didLoad(loadResult)
                self.confirmationChallenge = confirmationChallenge
                let presentPaymentSheet: () -> Void = {
                    let paymentSheetVC = self.makePaymentSheetVC(
                        loadResult: loadResult,
                        previousPaymentOption: nil
                    )
                    self.bottomSheetViewController.setViewControllers([paymentSheetVC])
                }
                if let linkAccount = LinkAccountContext.shared.account,
                   loadResult.elementsSession.shouldShowLink2FABeforePaymentSheet(
                       for: linkAccount,
                       savedPaymentMethods: loadResult.savedPaymentMethods
                   ) {
                    let verificationController = LinkVerificationController(
                        mode: .inlineLogin,
                        linkAccount: linkAccount,
                        brand: self.configuration.resolvedLinkBrand(elementsSession: loadResult.elementsSession, linkAccount: linkAccount),
                        configuration: self.configuration,
                        analyticsHelper: self.analyticsHelper.linkAnalytics
                    )

                    verificationController.present(from: self.bottomSheetViewController) { result in
                        switch result {
                        case .completed:
                            self.presentPayWithNativeLinkController(from: self.bottomSheetViewController, intent: loadResult.intent, elementsSession: loadResult.elementsSession, customerProvider: loadResult.customerProvider, shouldOfferApplePay: self.configuration.isApplePayEnabled, shouldFinishOnClose: false, onClose: {
                                presentPaymentSheet()
                            })
                        case .canceled, .switchAccount:
                            presentPaymentSheet()
                        case .failed:
                            // Error is logged within LinkVerificationViewController
                            presentPaymentSheet()
                        }
                    }
                } else {
                    presentPaymentSheet()
                }
            case .failure(let error):
                self.completion?(.failed(error: error))
            }
        }
        self.bottomSheetViewController.setViewControllers([self.loadingViewController])
        presentingViewController.presentAsSheet(bottomSheetViewController)
    }

    private func dismissAndCompletePresentation(
        with result: PaymentSheetResult,
        merchantCompletion: @escaping (PaymentSheetResult) -> Void
    ) {
        // Clear the stored completion before dismissal so this presentation can't finish twice.
        completion = nil

        guard let presentingViewController = bottomSheetViewController.presentingViewController else {
            completePresentation(with: result, merchantCompletion: merchantCompletion)
            return
        }

        // This also dismisses anything presented by PaymentSheet, such as Link.
        presentingViewController.dismiss(animated: true) { [self] in
            completePresentation(with: result, merchantCompletion: merchantCompletion)
        }
    }

    private func completePresentation(
        with result: PaymentSheetResult,
        merchantCompletion: (PaymentSheetResult) -> Void
    ) {
        switch result {
        case .canceled:
            // Native Link can return `.canceled` without calling the PaymentSheet cancel delegate.
            revertPersistedSelectionUsingCurrentPaymentMethodsIfNeeded()
        case .completed, .failed:
            // The snapshot is only needed to undo a canceled presentation.
            persistedSelectionSnapshotBeforePresentation = nil
        }

        merchantCompletion(result)
    }

    private func revertPersistedSelectionUsingCurrentPaymentMethodsIfNeeded() {
        guard let paymentSheetViewController = bottomSheetViewController.contentStack.first(
            where: { $0 is PaymentSheetViewControllerProtocol }
        ) as? PaymentSheetViewControllerProtocol else {
            return
        }
        revertPersistedSelectionAfterCancellationIfNeeded(
            using: paymentSheetViewController.savedPaymentMethods
        )
    }

    /// Presents a sheet for a customer to complete their payment
    /// - Parameter presentingViewController: The view controller to present a payment sheet
    /// - Returns: The result of the payment after the payment sheet is dismissed.
    public func present(
        from presentingViewController: UIViewController
    ) async -> PaymentSheetResult {
        return await withCheckedContinuation { continuation in
            present(from: presentingViewController) { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// Deletes all persisted authentication state associated with a customer.
    ///
    /// You must call this method when the user logs out from your app.
    /// This will ensure that any persisted authentication state in PaymentSheet
    /// is also cleared during logout.
    public nonisolated static func resetCustomer() {
        LinkAccountContext.shared.resetCustomer()
    }

    // MARK: - Internal Properties

    /// The initialization mode this instance was initialized with
    let mode: InitializationMode

    /// A user-supplied completion block. Nil until `present` is called.
    var completion: ((PaymentSheetResult) -> Void)?

    /// Used to revert persisted selection changes if the customer cancels PaymentSheet.
    private var persistedSelectionSnapshotBeforePresentation: CustomerPaymentOption.PersistedSelectionSnapshot?

    /// Loading View Controller
    lazy var loadingViewController = LoadingViewController(
        delegate: self,
        appearance: sheetAppearance
    )

    /// The STPPaymentHandler instance
    lazy var paymentHandler: STPPaymentHandler = STPPaymentHandler(
        apiClient: configuration.apiClient,
        threeDSCustomizationSettings: .forPaymentSheet(
            // The restyled appearance, so the 3DS buttons match the sheet's Pay button.
            appearance: sheetAppearance,
            usesNativeSheet: nativeSheetPresentation.usesNativeSheet
        )
    )

    /// The appearance the views this flow builds draw with: restyled when the flow presents in the native
    /// sheet, so its fields, labels, buttons and 3DS screens all match. `configuration` itself is left
    /// exactly as the merchant passed it, which is what its doc comment promises and what analytics report.
    var sheetAppearance: PaymentSheet.Appearance {
        return nativeSheetPresentation.styling(configuration.appearance)
    }

    /// `configuration` carrying `sheetAppearance`, for the view controllers this flow builds.
    var sheetConfiguration: Configuration {
        var configuration = self.configuration
        configuration.appearance = sheetAppearance
        return configuration
    }

    /// Shared with Link so that its sheets match the PaymentSheet container.
    lazy var nativeSheetPresentation = SheetImplementationResolver(
        // The playground can opt in while complete PaymentSheet remains outside the server-controlled rollout.
        isEnabled: NativeSheetFeatureFlags.nativeSheetEnabledOverride == true
    )

    /// The parent view controller to present
    lazy var bottomSheetViewController: any PaymentSheetContainer = {
        let usesNativeSheet = nativeSheetPresentation.usesNativeSheet

        let vc = PaymentSheetContainerFactory.make(
            contentViewController: loadingViewController,
            appearance: sheetAppearance,
            usesNativeSheet: usesNativeSheet,
            didCancelNative3DS2: { [weak self] in
                self?.paymentHandler.cancel3DS2ChallengeFlow()
            }
        )

        configuration.style.configure(vc)
        return vc
    }()

    let analyticsHelper: PaymentSheetAnalyticsHelper

    var confirmationChallenge: ConfirmationChallenge?

    // MARK: - Factory & Reload
    func makePaymentSheetVC(
        loadResult: PaymentSheetLoader.LoadResult,
        previousPaymentOption: PaymentOption?
    ) -> PaymentSheetViewControllerProtocol {
        persistedSelectionSnapshotBeforePresentation = .init(
            customerID: loadResult.customerProvider.customerID,
            availableSavedPaymentMethods: loadResult.savedPaymentMethods
        )
        switch loadResult.paymentMethodOrientation {
        case .horizontal:
            let vc = PaymentSheetViewController(
                configuration: sheetConfiguration,
                nativeSheetPresentation: nativeSheetPresentation,
                loadResult: loadResult,
                analyticsHelper: analyticsHelper,
                delegate: self,
                previousPaymentOption: previousPaymentOption
            )
            return vc
        case .vertical:
            let vc = PaymentSheetVerticalViewController(
                configuration: sheetConfiguration,
                nativeSheetPresentation: nativeSheetPresentation,
                loadResult: loadResult,
                isFlowController: false,
                analyticsHelper: analyticsHelper,
                checkout: nil,
                previousPaymentOption: previousPaymentOption
            )
            vc.paymentSheetDelegate = self
            return vc
        }
    }

}

extension PaymentSheet: PaymentSheetViewControllerDelegate {

    func paymentSheetViewControllerShouldConfirm(
        _ paymentSheetViewController: PaymentSheetViewControllerProtocol,
        with paymentOption: PaymentOption,
        completion: @escaping (PaymentSheetResult, StripeCore.STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        let presentingViewController = paymentSheetViewController.presentingViewController
        let confirm: (@escaping (PaymentSheetResult, StripeCore.STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void) -> Void = { completion in
            PaymentSheet.confirm(
                configuration: self.configuration,
                customerProvider: paymentSheetViewController.loadResult.customerProvider,
                nativeSheetPresentation: self.nativeSheetPresentation,
                authenticationContext: self.bottomSheetViewController,
                intent: paymentSheetViewController.intent,
                elementsSession: paymentSheetViewController.elementsSession,
                paymentOption: paymentOption,
                paymentHandler: self.paymentHandler,
                integrationShape: .complete,
                confirmationChallenge: self.confirmationChallenge,
                analyticsHelper: self.analyticsHelper
            ) { result, deferredIntentConfirmationType in
                if case let .failed(error) = result {
                    self.mostRecentError = error
                }

                if case .link = paymentOption {
                    // End special Link blur animation before calling completion
                    switch result {
                    case .canceled, .failed:
                        self.bottomSheetViewController.removeBlurEffect(animated: true) {
                            completion(result, deferredIntentConfirmationType)
                        }
                    case .completed:
                        self.bottomSheetViewController.transitionSpinnerToComplete(animated: true) {
                            completion(result, deferredIntentConfirmationType)
                        }
                    }
                } else {
                    completion(result, deferredIntentConfirmationType)
                }
            }
        }

        if case .applePay = paymentOption {
            // Don't present the Apple Pay sheet on top of the Payment Sheet
            paymentSheetViewController.dismiss(animated: true) {
                confirm { result, deferredIntentConfirmationType in
                    if case .completed = result {
                    } else {
                        // We dismissed the Payment Sheet to show the Apple Pay sheet
                        // Bring it back if it didn't succeed
                        presentingViewController?.presentAsSheet(self.bottomSheetViewController)
                    }
                    completion(result, deferredIntentConfirmationType)
                }
            }
        } else {
            confirm(completion)
        }
    }

    func paymentSheetViewControllerDidFinish(_ paymentSheetViewController: PaymentSheetViewControllerProtocol, result: PaymentSheetResult) {
        paymentSheetViewController.dismiss(animated: true) {
            self.completion?(result)
        }
    }

    func paymentSheetViewControllerDidCancel(_ paymentSheetViewController: PaymentSheetViewControllerProtocol) {
        paymentSheetViewController.dismiss(animated: true) {
            // Restoring earlier can relayout the outgoing PaymentSheet during dismissal.
            self.revertPersistedSelectionAfterCancellationIfNeeded(
                using: paymentSheetViewController.savedPaymentMethods
            )
            self.completion?(.canceled)
        }
    }

    private func revertPersistedSelectionAfterCancellationIfNeeded(
        using currentlyAvailableSavedPaymentMethods: [STPPaymentMethod]
    ) {
        guard let persistedSelectionSnapshot = persistedSelectionSnapshotBeforePresentation else {
            return
        }
        // The cancel delegate and native Link completion can both reach this method. Clear the snapshot
        // before applying it so the selection is reverted only once.
        persistedSelectionSnapshotBeforePresentation = nil
        persistedSelectionSnapshot.revertPersistedSelection(using: currentlyAvailableSavedPaymentMethods)
    }

    func paymentSheetViewControllerDidSelectPayWithLink(_ paymentSheetViewController: PaymentSheetViewControllerProtocol) {
        let useNativeLink = deviceCanUseNativeLink(elementsSession: paymentSheetViewController.elementsSession, configuration: configuration)
        if useNativeLink {
            presentPayWithNativeLinkController(from: paymentSheetViewController, intent: paymentSheetViewController.intent, elementsSession: paymentSheetViewController.elementsSession, customerProvider: paymentSheetViewController.loadResult.customerProvider, shouldOfferApplePay: false, shouldFinishOnClose: false)
        } else {
            self.presentPayWithLinkController(
                from: paymentSheetViewController,
                intent: paymentSheetViewController.intent,
                elementsSession: paymentSheetViewController.elementsSession
            )
        }
    }

}

extension PaymentSheet: LoadingViewControllerDelegate {
    func shouldDismiss(_ loadingViewController: LoadingViewController) {
        loadingViewController.dismiss(animated: true) {
            self.completion?(.canceled)
        }
    }
}

/// :nodoc:
@_spi(InternalOnlyAPI) extension PaymentSheet: STPAnalyticsProtocol {
    @_spi(InternalOnlyAPI) public nonisolated static let stp_analyticsIdentifier: String = "PaymentSheet"
}

// MARK: - PaymentSheetViewControllerProtocol

internal protocol PaymentSheetViewControllerProtocol: UIViewController, BottomSheetContentViewController {

    var loadResult: PaymentSheetLoader.LoadResult { get }
    var intent: Intent { get }
    var elementsSession: STPElementsSession { get }
    var savedPaymentMethods: [STPPaymentMethod] { get }

    func pay(with paymentOption: PaymentOption)
    func clearTextFields()
}

@MainActor
protocol PaymentSheetViewControllerDelegate: AnyObject {
    func paymentSheetViewControllerShouldConfirm(
        _ paymentSheetViewController: PaymentSheetViewControllerProtocol,
        with paymentOption: PaymentOption,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    )
    func paymentSheetViewControllerDidFinish(
        _ paymentSheetViewController: PaymentSheetViewControllerProtocol,
        result: PaymentSheetResult
    )
    func paymentSheetViewControllerDidCancel(_ paymentSheetViewController: PaymentSheetViewControllerProtocol)
    func paymentSheetViewControllerDidSelectPayWithLink(_ paymentSheetViewController: PaymentSheetViewControllerProtocol)
}
