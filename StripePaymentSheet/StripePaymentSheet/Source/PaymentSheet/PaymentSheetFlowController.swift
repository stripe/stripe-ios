//
//  PaymentSheetFlowController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 11/4/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

import Combine
import Foundation
import SafariServices
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

typealias PaymentOption = PaymentSheet.PaymentOption

extension PaymentSheet {
    /// Represents the ways a customer can pay in PaymentSheet
    enum PaymentOption {
        case applePay
        case saved(paymentMethod: STPPaymentMethod, confirmParams: IntentConfirmParams?)
        case new(confirmParams: IntentConfirmParams)
        case link(option: LinkConfirmOption)
        case external(paymentMethod: ExternalPaymentOption, billingDetails: STPPaymentMethodBillingDetails)

        var paymentMethodTypeAnalyticsValue: String {
            switch self {
            case .applePay:
                return "apple_pay"
            case .saved(paymentMethod: let paymentMethod, _):
                return paymentMethod.type.identifier
            case .new(confirmParams: let confirmParams):
                return confirmParams.paymentMethodType.identifier
            case .link(let confirmationOption):
                return confirmationOption.paymentMethodType
            case .external(let paymentMethod, _):
                return paymentMethod.type
            }
        }

        /// Returns confirm params for `.new` and `.external` options, nil otherwise.
        /// This is often used to restore a customer's previous form input when re-presenting `AddPaymentMethodViewController`.
        var newConfirmParams: IntentConfirmParams? {
            switch self {
            case .applePay, .saved, .link:
                return nil
            case .new(confirmParams: let params):
                return params
            case let .external(paymentMethod, billingDetails):
                let params = IntentConfirmParams(type: .external(paymentMethod))
                params.paymentMethodParams.billingDetails = billingDetails
                return params
            }
        }

        /// Returns completed form input needed to rebuild FlowController after payment-options
        /// cancellation. Unlike `newConfirmParams`, this includes form-backed saved methods and
        /// Link signup.
        var formConfirmParamsForCancellationRestoration: IntentConfirmParams? {
            switch self {
            case .saved(_, let confirmParams):
                // Linked banks are represented as `.saved` but rebuilt through their Instant
                // Debits or Link Card Brand form. Other saved methods restore from savedPaymentMethods.
                return confirmParams?.instantDebitsLinkedBank != nil ? confirmParams : nil
            case .new, .external:
                return newConfirmParams
            case .link(let confirmOption):
                return confirmOption.signupConfirmParams
            case .applePay:
                return nil
            }
        }

        var savedPaymentMethod: STPPaymentMethod? {
            switch self {
            case .applePay, .link, .new, .external:
                return nil
            case .saved(let paymentMethod, _):
                return paymentMethod
            }
        }

        var paymentMethodType: PaymentMethodType? {
            switch self {
            case let .saved(paymentMethod: paymentMethod, _):
                return .stripe(paymentMethod.type)
            case let .new(confirmParams: intentConfirmParams):
                return intentConfirmParams.paymentMethodType
            case .applePay, .link:
                return nil
            case let .external(paymentMethod: paymentMethod, _):
                return .external(paymentMethod)
            }
        }

        // Both "Link" and "Instant Debits" use the same payment method type
        // of "link." To differentiate between the two in metrics, we sometimes
        // need a "link_context."
        var linkContextAnalyticsValue: String? {
            if case .link = self {
               return "wallet"
            } else if
                case .new(let confirmParams) = self,
                let linkedBank = confirmParams.instantDebitsLinkedBank
            {
                return linkedBank.linkContextAnalyticsValue
            } else if
                case .saved(_, let confirmParams) = self,
                let linkedBank = confirmParams?.instantDebitsLinkedBank
            {
                return linkedBank.linkContextAnalyticsValue
            } else {
                return nil
            }
        }

        // The confirmation type used by Link
        var linkUIAnalyticsValue: String? {
            if case .link(let option) = self {
                switch option {
                case .withPaymentDetails(_, let account, _, _, _):
                    if account.currentSession?.hasVerifiedOTPVerification == true {
                        // This was a returning user who logged in
                        return "native-returning"
                    } else if account.sessionState == .verified {
                        return "native-signup"
                    } else {
                        // Should never reach this
                        stpAssertionFailure()
                        return "native-unknown"
                    }
                case .withPaymentMethod:
                    return "web-popup"
                case .wallet:
                    // From the "Link" button in FlowController, a separate Link popup
                    return "native-popup"
                case .signUp:
                    return "inline-signup"
                }
            } else {
                return nil
            }
        }

        var isExternal: Bool {
            if case .external = self {
                return true
            }
            return false
        }
    }

    /// A class that presents the individual steps of a payment flow
    @MainActor @preconcurrency
    public class FlowController: ObservableObject {
        // MARK: - Public properties
        /// Contains details about a payment method that can be displayed to the customer
        public struct PaymentOptionDisplayData {
            /// An image representing a payment method; e.g. the Apple Pay logo or a VISA logo
            public let image: UIImage
            /// A user facing string representing the payment method; e.g. "Apple Pay" or "····4242" for a card
            public let label: String

            /// The billing details associated with the customer's desired payment method
            public let billingDetails: PaymentSheet.BillingDetails?

            /// The shipping details associated with the current customer.
            @_spi(InternalOnlyAPI) public let shippingDetails: AddressViewController.Configuration.DefaultAddressDetails?

            /// A string representation of the customer's desired payment method
            /// - If this is a Stripe payment method, see https://stripe.com/docs/api/payment_methods/object#payment_method_object-type for possible values.
            /// - If this is an external payment method, see https://stripe.com/docs/payments/external-payment-methods?platform=ios#available-external-payment-methods for possible values.
            /// - If this is Apple Pay, the value is "apple_pay"
            public let paymentMethodType: String

            /// An expanded label containing additional information about the payment option.
            @_spi(InternalOnlyAPI) public let labels: Labels

            /// A type that holds additional display data
            @_spi(InternalOnlyAPI) public struct Labels: Equatable {
                /// Primary label for the payment option. This will primarily describe
                /// the type of the payment option being used. For cards, this could
                /// be 'Mastercard', 'Visa', or others. For other payment methods, this is typically the
                /// payment method name.
                public let label: String

                /// Secondary optional label for the payment option. This will primarily
                /// describe any expanded details about the payment option such as the last
                /// four digits of a card or bank account.
                public let sublabel: String?

                init(label: String, sublabel: String?) {
                    self.label = label
                    // Set sublabel to nil if it matches label to avoid redundancy
                    self.sublabel = sublabel == label ? nil : sublabel
                }

                init(paymentOption: PaymentOption, linkBrand: LinkBrand) {
                    switch paymentOption {
                    case .applePay:
                        self.init(label: String.Localized.apple_pay, sublabel: nil)
                    case .saved(let paymentMethod, let confirmParams):
                        if let linkedBank = confirmParams?.instantDebitsLinkedBank {
                            self.init(label: linkedBank.bankName ?? .Localized.bank, sublabel: linkedBank.last4.flatMap { "••••\($0)" })
                        } else {
                            self.init(
                                label: paymentMethod.expandedPaymentSheetLabel(brand: linkBrand),
                                sublabel: paymentMethod.paymentSheetSublabel(brand: linkBrand)
                            )
                        }
                    case .new(let confirmParams):
                        self.init(
                            label: confirmParams.expandedPaymentSheetLabel(brand: linkBrand),
                            sublabel: confirmParams.paymentSheetSublabel
                        )
                    case .link(let option):
                        if case let .signUp(_, _, _, _, _, confirmParams) = option {
                            self.init(
                                label: confirmParams.expandedPaymentSheetLabel(brand: linkBrand),
                                sublabel: confirmParams.paymentSheetSublabel
                            )
                        } else {
                            self.init(label: linkBrand.displayName, sublabel: option.displayPaymentSheetSubLabel(brand: linkBrand))
                        }
                    case .external(let paymentMethod, _):
                        self.init(label: paymentMethod.displayText, sublabel: nil)
                    }
                }
            }

            init(paymentOption: PaymentOption, currency: String?, iconStyle: PaymentSheet.Appearance.IconStyle, linkBrand: LinkBrand = .link) {
                image = paymentOption.makeIcon(currency: currency, iconStyle: iconStyle)
                labels = Labels(paymentOption: paymentOption, linkBrand: linkBrand)
                switch paymentOption {
                case .applePay:
                    label = String.Localized.apple_pay
                    paymentMethodType = "apple_pay"
                    billingDetails = nil
                    shippingDetails = nil
                case .saved(let paymentMethod, let confirmParams):
                    label = paymentMethod.paymentOptionLabel(confirmParams: confirmParams, brand: linkBrand)
                    paymentMethodType = paymentMethod.type.identifier
                    billingDetails = paymentMethod.billingDetails?.toPaymentSheetBillingDetails()
                    shippingDetails = nil
                case .new(let confirmParams):
                    label = confirmParams.paymentSheetLabel(brand: linkBrand)
                    paymentMethodType = confirmParams.paymentMethodType.identifier
                    billingDetails = confirmParams.paymentMethodParams.billingDetails?.toPaymentSheetBillingDetails()
                    shippingDetails = nil
                case .link(let option):
                    label = option.paymentSheetLabel(brand: linkBrand)
                    paymentMethodType = option.paymentMethodType
                    billingDetails = option.billingDetails?.toPaymentSheetBillingDetails()
                    shippingDetails = option.shippingAddress
                case .external(let paymentMethod, let stpBillingDetails):
                    label = paymentMethod.displayText
                    paymentMethodType = paymentMethod.type
                    billingDetails = stpBillingDetails.toPaymentSheetBillingDetails()
                    shippingDetails = nil
                }
            }
        }

        /// This contains all configurable properties of PaymentSheet
        /// - Note: `internal(set)` because checkout session updates may apply address overrides to the configuration.
        public internal(set) var configuration: Configuration

        /// Contains information about the customer's desired payment option.
        /// You can use this to e.g. display the payment option in your UI.
        @Published public private(set) var paymentOption: PaymentOptionDisplayData?

        // MARK: - Private properties
        var intent: Intent { viewController.loadResult.intent }
        var elementsSession: STPElementsSession { viewController.loadResult.elementsSession }
        /// The appearance the views this flow builds draw with: restyled when the flow presents in the
        /// native sheet. `configuration` keeps the appearance the merchant passed, as its doc promises.
        var sheetAppearance: PaymentSheet.Appearance {
            return nativeSheetPresentation.styling(configuration.appearance)
        }

        lazy var paymentHandler: STPPaymentHandler = STPPaymentHandler(
            apiClient: configuration.apiClient,
            threeDSCustomizationSettings: .forPaymentSheet(
                // The restyled appearance, so the 3DS buttons match the sheet's Pay button.
                appearance: sheetAppearance,
                usesNativeSheet: nativeSheetPresentation.usesNativeSheet
            )
        )
        var viewController: FlowControllerViewControllerProtocol

        private var presentPaymentOptionsCompletionWithResult: ((Bool) -> Void)?
        private var selectionSnapshotBeforePresentation: FlowControllerSelectionSnapshot?
        private var didDismissLinkVerificationDialog: Bool = false

        // If a WalletButtonsView is currently visible
        var walletButtonsViewState: WalletButtonsViewState = .hidden {
            didSet {
                if walletButtonsViewState.isVisible {
                    hasShownWalletButtonsView = true
                }
                // Update payment method options
                self.updateForWalletButtonsView()
            }
        }

        // Whether a WalletButtonsView has ever been shown for this FlowController
        private var hasShownWalletButtonsView: Bool = false

        /// The desired, valid (ie passed client-side checks) payment option from the underlying payment options VC.
        var internalPaymentOption: PaymentOption? {
            guard viewController.error == nil else {
                return nil
            }

            return viewController.selectedPaymentOption
        }

        private var canPresentLinkInPlaceOfFlowController: Bool {
            guard elementsSession.enableFlowControllerRUX(for: configuration) else {
                return false
            }

            let currentSession = LinkAccountContext.shared.account?.currentSession

            if currentSession?.hasStartedOTPVerification == true && didDismissLinkVerificationDialog {
                // We asked the user to sign in once, and they declined.
                return false
            }

            guard let internalPaymentOption, internalPaymentOption.canLaunchLink else {
                return false
            }

            // Link can be the payment option when it's the customer default and rendered as
            // the only wallet header. In that case, for whatever reason, a test asserts
            // that opening payment options shows FlowController instead of immediately
            // launching the Link payment-method selection flow. Preserve that behavior here
            // and only launch Link in place of FlowController after the customer has
            // continued from FlowController at least once.
            if case .link(.wallet) = internalPaymentOption {
                return didPresentAndContinue
            }

            return true
        }

        // Stores the state of the most recent call to the update API
        private var latestUpdateContext: UpdateContext?

        struct UpdateContext {
            /// The ID of the update API call
            let id: UUID

            /// The status of the last update API call
            var status: Status = .inProgress

            enum Status {
                case completed
                case inProgress
                case failed
            }
        }

        weak var checkout: CheckoutElementsController?
        private var isPresented = false
        private var pendingPresentTask: Task<Void, Never>?
        private(set) var didPresentAndContinue: Bool = false
        var confirmationChallenge: ConfirmationChallenge?
        let analyticsHelper: PaymentSheetAnalyticsHelper
        /// Retains this flow's initial native-sheet feature flag across configuration updates.
        let nativeSheetPresentation: SheetImplementationResolver
        private var linkAccountObserver: LinkAccountContextObserver?

        // MARK: - Initializer (Internal)

        required init(
            configuration: Configuration,
            loadResult: PaymentSheetLoader.LoadResult,
            confirmationChallenge: ConfirmationChallenge? = nil,
            analyticsHelper: PaymentSheetAnalyticsHelper
        ) {
            // Each new flow captures its own decision, even when a previous flow's configuration is reused.
            self.nativeSheetPresentation = SheetImplementationResolver(
                elementsSession: loadResult.elementsSession
            )
            self.configuration = configuration
            self.analyticsHelper = analyticsHelper
            self.analyticsHelper.didLoad(loadResult)
            self.analyticsHelper.logInitialized()
            self.analyticsHelper.startTimeMeasurement(.checkout)
            self.viewController = Self.makeViewController(
                configuration: configuration,
                nativeSheetPresentation: nativeSheetPresentation,
                loadResult: loadResult,
                analyticsHelper: analyticsHelper,
                walletButtonsViewState: self.walletButtonsViewState,
                checkout: nil
            )
            self.viewController.flowControllerDelegate = self
            self.confirmationChallenge = confirmationChallenge
            self.linkAccountObserver = LinkAccountContextObserver { [weak self] _ in
                // LinkAccountContext.account can be set from any thread, so this observer
                // isn't guaranteed to fire on the main actor.
                DispatchQueue.main.async {
                    self?.updatePaymentOption()
                }
            }
            _ = self.linkAccountObserver

            updatePaymentOption()
        }

        // MARK: - Public methods

        /// An asynchronous failable initializer for PaymentSheet.FlowController
        /// This asynchronously loads the Customer's payment methods, their default payment method, and the PaymentIntent.
        /// You can use the returned PaymentSheet.FlowController instance to e.g. update your UI with the Customer's default payment method
        /// - Parameter paymentIntentClientSecret: The [client secret](https://stripe.com/docs/api/payment_intents/object#payment_intent_object-client_secret) of a Stripe PaymentIntent object
        /// - Note: This can be used to complete a payment - don't log it, store it, or expose it to anyone other than the customer.
        /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
        /// - Parameter completion: This is called with either a valid PaymentSheet.FlowController instance or an error if loading failed.
        public static func create(
            paymentIntentClientSecret: String,
            configuration: PaymentSheet.Configuration,
            completion: @escaping (Result<PaymentSheet.FlowController, Error>) -> Void
        ) {
            create(mode: .paymentIntentClientSecret(paymentIntentClientSecret),
                   configuration: configuration,
                   completion: completion
            )
        }

        /// An asynchronous failable initializer for PaymentSheet.FlowController
        /// This asynchronously loads the Customer's payment methods, their default payment method, and the SetuptIntent.
        /// You can use the returned PaymentSheet.FlowController instance to e.g. update your UI with the Customer's default payment method
        /// - Parameter setupIntentClientSecret: The [client secret](https://stripe.com/docs/api/setup_intents/object#setup_intent_object-client_secret) of a Stripe SetupIntent object
        /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
        /// - Parameter completion: This is called with either a valid PaymentSheet.FlowController instance or an error if loading failed.
        public static func create(
            setupIntentClientSecret: String,
            configuration: PaymentSheet.Configuration,
            completion: @escaping (Result<PaymentSheet.FlowController, Error>) -> Void
        ) {
            create(mode: .setupIntentClientSecret(setupIntentClientSecret),
                   configuration: configuration,
                   completion: completion
            )
        }

        /// An asynchronous failable initializer for PaymentSheet.FlowController
        /// This asynchronously loads the Customer's payment methods, their default payment method.
        /// You can use the returned PaymentSheet.FlowController instance to e.g. update your UI with the Customer's default payment method
        /// - Parameter intentConfiguration: Information about the payment or setup used to render the UI
        /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
        /// - Parameter completion: This is called with either a valid PaymentSheet.FlowController instance or an error if loading failed.
        public static func create(
            intentConfiguration: IntentConfiguration,
            configuration: PaymentSheet.Configuration,
            completion: @escaping (Result<PaymentSheet.FlowController, Error>) -> Void
        ) {
            create(mode: .deferredIntent(intentConfiguration),
                   configuration: configuration,
                   completion: completion
            )
        }

        /// An asynchronous failable initializer for PaymentSheet.FlowController
        /// This asynchronously loads the Customer's payment methods, their default payment method, and the Intent.
        /// You can use the returned PaymentSheet.FlowController instance to e.g. update your UI with the Customer's default payment method
        /// - Parameter mode: The mode used to initialize PaymentSheet
        /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, Customer details, etc.
        /// - Parameter completion: This is called with either a valid PaymentSheet.FlowController instance or an error if loading failed.
        static func create(
            mode: InitializationMode,
            configuration: PaymentSheet.Configuration,
            completion: @escaping (Result<PaymentSheet.FlowController, Error>) -> Void
        ) {
            STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: PaymentSheet.FlowController.self)
            let analyticsHelper = PaymentSheetAnalyticsHelper(integrationShape: .flowController, configuration: configuration)
            AnalyticsHelper.shared.generateSessionID()
            PaymentSheetLoader.load(
                mode: mode,
                configuration: configuration,
                analyticsHelper: analyticsHelper,
                integrationShape: .flowController
            ) { result in
                switch result {
                case .success(let (loadResult, confirmationChallenge)):
                    let flowController = FlowController(
                        configuration: configuration,
                        loadResult: loadResult,
                        confirmationChallenge: confirmationChallenge,
                        analyticsHelper: analyticsHelper
                    )

                    // Synchronously pre-load image into cache.
                    // Accessing flowController.paymentOption has the side-effect of ensuring its `image` property is loaded (e.g. from the internet instead of disk) before we call the completion handler.
                    _ = flowController.paymentOption
                    completion(.success(flowController))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }

        /// Presents a sheet where the customer chooses how to pay, either by selecting an existing payment method or adding a new one
        /// Call this when your "Select a payment method" button is tapped
        /// - Parameter presentingViewController: The view controller that presents the sheet.
        /// - Parameter completion: This is called after the sheet is dismissed. Use the `paymentOption` property to get the customer's desired payment option.
        public func presentPaymentOptions(
            from presentingViewController: UIViewController,
            completion: (() -> Void)? = nil
        ) {
            // Call the version with the didCancel parameter, but ignore the didCancel result
            presentPaymentOptions(from: presentingViewController) { _ in
                completion?()
            }
        }

        /// Presents a sheet for a customer to select a payment option.
        /// - Parameter presentingViewController: The view controller to present the payment options sheet from
        /// - Parameter completion: Called after the sheet is dismissed. The didCancel parameter is "true" if the user canceled the sheet (e.g. by tapping the close button or tapping outside the sheet), and "false" if they tapped the primary ("Continue") button.
        public func presentPaymentOptions(
            from presentingViewController: UIViewController,
            completion: ((_ didCancel: Bool) -> Void)? = nil
        ) {
            switch latestUpdateContext?.status {
            case .inProgress, .failed:
                assertionFailure("Cannot call presentPaymentOptions when the last update call has not yet finished or failed.")
                completion?(true)
                return
            default:
                break
            }

            guard presentingViewController.presentedViewController == nil else {
                assertionFailure("presentingViewController is already presenting a view controller")
                completion?(true)
                return
            }

            // Capture the accepted selection before presenting payment options.
            selectionSnapshotBeforePresentation = FlowControllerSelectionSnapshot(
                viewController: viewController,
                customerID: viewController.loadResult.customerProvider.customerID
            )

            // Overwrite completion closure to retain self until called
            let wrappedCompletion: (Bool) -> Void = { didCancel in
                // The snapshot is no longer needed on completion
                self.selectionSnapshotBeforePresentation = nil

                self.updatePaymentOption()
                completion?(didCancel)
                self.presentPaymentOptionsCompletionWithResult = nil
            }
            presentPaymentOptionsCompletionWithResult = wrappedCompletion

            // Mutations in-flight: show loading, await them, then present payment options internally.
            if let checkout, !checkout.pendingOperations.isEmpty {
                presentPaymentOptionsAwaitingMutations(
                    from: presentingViewController,
                    checkout: checkout,
                    completion: wrappedCompletion
                )
                // Early exit, presentPaymentOptionsAwaitingMutations will present after awaiting mutations
                return
            }

            let showPaymentOptions: () -> Void = { [weak self] in
                guard let self = self else { return }

                // Set the PaymentSheetViewController as the content of our bottom sheet
                let bottomSheetVC = Self.makePaymentSheetContainerViewController(
                    self.viewController,
                    configuration: self.configuration,
                    nativeSheetPresentation: self.nativeSheetPresentation,
                    checkoutSessionID: self.analyticsHelper.checkoutSessionID,
                    // TODO(MOBILESDK-864): didCancelNative3DS2 is not used in FlowController
                    didCancelNative3DS2: { [weak self] in
                        self?.paymentHandler.cancel3DS2ChallengeFlow()
                    }
                )

                self.isPresented = true
                presentingViewController.presentAsSheet(bottomSheetVC) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.presentLinkVerificationIfNeeded(from: bottomSheetVC)
                    }
                }
            }

            if canPresentLinkInPlaceOfFlowController {
                isPresented = true
                presentNativeLinkInPlaceOfFlowController(
                    from: presentingViewController,
                    selectedPaymentDetailsID: internalPaymentOption?.currentLinkPaymentMethod,
                    returnToPaymentSheet: showPaymentOptions
                )
                return
            }

            showPaymentOptions()
        }

        var shouldPresentLinkVerification: Bool {
            guard !didDismissLinkVerificationDialog,
                  // Leave WalletButtonsView integrations unchanged.
                  !hasShownWalletButtonsView,
                  elementsSession.enableFlowControllerRUX(for: configuration),
                  PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration),
                  let linkAccount = LinkAccountContext.shared.account,
                  elementsSession.shouldShowLink2FABeforePaymentSheet(
                      for: linkAccount,
                      savedPaymentMethods: viewController.savedPaymentMethods
                  )
            else {
                return false
            }

            // Don't interrupt a customer who already chose something other than Link.
            switch internalPaymentOption {
            case nil, .link(.wallet):
                return true
            default:
                return false
            }
        }

        /// Prompts an existing Link user to verify over the FlowController sheet, like PaymentSheet does on present.
        @MainActor
        private func presentLinkVerificationIfNeeded(from presentingViewController: UIViewController) {
            guard shouldPresentLinkVerification, let linkAccount = LinkAccountContext.shared.account else {
                return
            }

            let verificationController = LinkVerificationController(
                mode: .inlineLogin,
                linkAccount: linkAccount,
                brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: linkAccount),
                configuration: configuration,
                analyticsHelper: analyticsHelper.linkAnalytics
            )
            verificationController.present(from: presentingViewController) { [weak self] result in
                guard let self else { return }
                switch result {
                case .completed:
                    self.viewController.presentLinkForPaymentMethodSelection()
                case .canceled, .switchAccount, .failed:
                    // Errors are logged within LinkVerificationViewController.
                    // Don't prompt again after the customer declines.
                    self.didDismissLinkVerificationDialog = true
                }
            }
        }

        /// Presents a loading sheet while awaiting in-flight Checkout mutations,
        /// then swaps to the payment options view controller on success or dismisses on failure.
        private func presentPaymentOptionsAwaitingMutations(
            from presentingViewController: UIViewController,
            checkout: CheckoutElementsController,
            completion: @escaping (Bool) -> Void
        ) {
            let loadingVC = LoadingViewController(
                delegate: self,
                appearance: sheetAppearance
            )
            let bottomSheetVC = Self.makePaymentSheetContainerViewController(
                loadingVC,
                configuration: configuration,
                nativeSheetPresentation: nativeSheetPresentation,
                checkoutSessionID: analyticsHelper.checkoutSessionID,
                // TODO(MOBILESDK-864): didCancelNative3DS2 is not used in FlowController
                didCancelNative3DS2: { [weak self] in
                    self?.paymentHandler.cancel3DS2ChallengeFlow()
                }
            )
            presentingViewController.presentAsSheet(bottomSheetVC)

            pendingPresentTask = Task { [weak self] in
                guard let self else { return }
                do {
                    try await checkout.awaitPendingOperations()
                } catch {
                    guard !Task.isCancelled else { return }
                    bottomSheetVC.dismiss(animated: true) {
                        completion(true)
                    }
                    return
                }
                guard !Task.isCancelled else { return }
                self.isPresented = true
                self.viewController.flowControllerDelegate = self
                bottomSheetVC.setViewControllers([self.viewController])
            }
        }

        private func presentNativeLinkInPlaceOfFlowController(
            from presentingViewController: UIViewController,
            selectedPaymentDetailsID: String? = nil,
            returnToPaymentSheet: @escaping () -> Void
        ) {
            let completionCallback: (PaymentSheet.LinkConfirmOption?, Bool, Error?) -> Void = { [weak self] confirmOption, shouldReturnToPaymentSheet, _ in
                self?.handleNativeLinkSelection(
                    confirmOption: confirmOption,
                    shouldReturnToPaymentSheet: shouldReturnToPaymentSheet,
                    returnToPaymentSheet: returnToPaymentSheet
                )
            }

            presentingViewController.presentNativeLink(
                selectedPaymentDetailsID: selectedPaymentDetailsID,
                configuration: configuration,
                customerProvider: viewController.loadResult.customerProvider,
                nativeSheetPresentation: nativeSheetPresentation,
                intent: intent,
                elementsSession: elementsSession,
                analyticsHelper: analyticsHelper,
                callback: completionCallback
            )
        }

        /// Handles the result of native Link presented in place of FlowController.
        func handleNativeLinkSelection(
            confirmOption: PaymentSheet.LinkConfirmOption?,
            shouldReturnToPaymentSheet: Bool,
            returnToPaymentSheet: @escaping () -> Void
        ) {
            if let confirmOption {
                viewController.linkConfirmOption = confirmOption
                updatePaymentOption()
            }

            if shouldReturnToPaymentSheet {
                viewController.linkConfirmOption = nil
                if case .link(let option) = internalPaymentOption, case .wallet = option {
                    // The Link row was selected before we launched the Link flow, but the user decided to drop out
                    // of the Link flow. We clear the selection to avoid having Link stay selected.
                    viewController.clearSelection()
                }
                updatePaymentOption()
                returnToPaymentSheet()
                return
            }

            guard let confirmOption, let checkout = viewController.checkout else {
                presentPaymentOptionsCompletionWithResult?(false)
                isPresented = false
                return
            }
            // For Checkout, sync the selected payment details' billing address first so tax reflects it.
            Task { @MainActor [weak self] in
                do {
                    try await checkout.syncBillingAddress(from: confirmOption.billingDetails)
                } catch {
                    // Keep the selection and show the payment options so the customer can try again.
                    returnToPaymentSheet()
                    return
                }
                self?.presentPaymentOptionsCompletionWithResult?(false)
                self?.isPresented = false
            }
        }

        /// Completes the payment or setup.
        /// - Parameter presentingViewController: The view controller used to present any view controllers required e.g. to authenticate the customer
        /// - Parameter completion: Called with the result of the payment after any presented view controllers are dismissed
        public func confirm(
            from presentingViewController: UIViewController,
            completion: @escaping (PaymentSheetResult) -> Void
        ) {
            switch latestUpdateContext?.status {
            case .inProgress:
                stpAssertionFailure("`confirm` should only be called when the last update has completed.")
                let error = PaymentSheetError.flowControllerConfirmFailed(message: "confirmPayment was called with an update API call in progress.")
                completion(.failed(error: error))
                return
            case .failed:
                stpAssertionFailure("`confirm` should only be called when the last update has completed without error.")
                let error = PaymentSheetError.flowControllerConfirmFailed(message: "confirmPayment was called when the last update API call failed.")
                completion(.failed(error: error))
                return
            default:
                break
            }

            guard let paymentOption = internalPaymentOption else {
                stpAssertionFailure("`confirm` should only be called when `paymentOption` is not nil")
                completion(.failed(error: PaymentSheetError.confirmingWithInvalidPaymentOption))
                return
            }

            let authenticationContext = AuthenticationContext(presentingViewController: presentingViewController, appearance: configuration.appearance)

            guard didPresentAndContinue || viewController.selectedPaymentMethodType != .stripe(.SEPADebit) else {
                // We're legally required to show the customer the SEPA mandate before every payment/setup
                // In the edge case where the customer never opened the sheet, and thus never saw the mandate, we present the mandate directly
                SepaMandateViewController.present(
                    from: presentingViewController,
                    configuration: configuration,
                    nativeSheetPresentation: nativeSheetPresentation,
                    checkoutSessionID: analyticsHelper.checkoutSessionID
                ) { didAcceptMandate in
                    if didAcceptMandate {
                        confirm()
                    } else {
                        completion(.canceled)
                    }
                }
                return
            }
            confirm()

            func confirm() {
                PaymentSheet.confirm(
                    configuration: self.configuration,
                    customerProvider: self.viewController.loadResult.customerProvider,
                    nativeSheetPresentation: self.nativeSheetPresentation,
                    authenticationContext: authenticationContext,
                    intent: self.intent,
                    elementsSession: self.elementsSession,
                    paymentOption: paymentOption,
                    paymentHandler: self.paymentHandler,
                    integrationShape: .flowController,
                    confirmationChallenge: self.confirmationChallenge,
                    analyticsHelper: self.analyticsHelper
                ) { result, deferredIntentConfirmationType in
                    self.analyticsHelper.logPayment(
                        paymentOption: paymentOption,
                        result: result,
                        deferredIntentConfirmationType: deferredIntentConfirmationType
                    )
                    if case .completed = result, case .link = paymentOption {
                        // Remember Link as default payment method for users who just created an account.
                        CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: self.viewController.loadResult.customerProvider.customerID)
                    }

                    completion(result)
                }
            }
        }

        /// Call this method when the IntentConfiguration values you used to initialize PaymentSheet.FlowController (amount, currency, etc.) change.
        /// This ensures the appropriate payment methods are displayed, etc.
        /// - Parameter intentConfiguration: An updated IntentConfiguration
        /// - Parameter completion: Called when the update completes with an optional error. Your implementation should get the customer's updated payment option by using the `paymentOption` property and update your UI. If an error occurred, retry.
        /// - Note: Don't call `confirm` or `present` until the update succeeds. Don't call this method while PaymentSheet is being presented.
        public func update(intentConfiguration: IntentConfiguration, completion: @escaping (Error?) -> Void) {
            assert(!isPresented, "PaymentSheet.FlowController.update must be when PaymentSheet is not presented.")
            performUpdate(mode: .deferredIntent(intentConfiguration), completion: completion)
        }

        @discardableResult
        private func beginUpdate(updateID: UUID = UUID()) -> UUID {
            latestUpdateContext = UpdateContext(id: updateID)
            return updateID
        }

        private func performUpdate(
            mode: PaymentSheet.InitializationMode,
            updateID: UUID = UUID(),
            completion: @escaping (Error?) -> Void
        ) {
            beginUpdate(updateID: updateID)

            // 1. Load the intent, payment methods, and link data from the Stripe API
            PaymentSheetLoader.load(
                mode: mode,
                configuration: configuration,
                analyticsHelper: analyticsHelper,
                integrationShape: .flowController,
                isUpdate: true
            ) { [weak self] result in
                guard let self = self else {
                    assertionFailure("The PaymentSheet.FlowController instance was destroyed during a call to `update`")
                    return
                }

                // If this update is not the latest, ignore the result and don't invoke completion block and exit early
                guard updateID == self.latestUpdateContext?.id else {
                    return
                }

                switch result {
                case .success(let (loadResult, confirmationChallenge)):
                    self.applyLoadResult(loadResult, confirmationChallenge: confirmationChallenge)

                    self.latestUpdateContext?.status = .completed
                    completion(nil)
                case .failure(let error):
                    self.latestUpdateContext?.status = .failed
                    completion(error)
                }
            }
        }

        /// Applies already-loaded data. The caller manages the update lifecycle.
        func applyLoadResult(
            _ loadResult: PaymentSheetLoader.LoadResult,
            confirmationChallenge: ConfirmationChallenge?
        ) {
            // Re-initialize PaymentSheetFlowControllerViewController to update the UI to match the newly loaded data e.g. payment method types may have changed.
            self.analyticsHelper.didLoad(loadResult)
            self.viewController = Self.makeViewController(
                configuration: self.configuration,
                nativeSheetPresentation: self.nativeSheetPresentation,
                loadResult: loadResult,
                analyticsHelper: analyticsHelper,
                walletButtonsViewState: walletButtonsViewState,
                checkout: self.checkout,
                initialState: .preservingFormInput(from: self.internalPaymentOption)
            )
            self.viewController.flowControllerDelegate = self
            self.confirmationChallenge = confirmationChallenge

            // Update the payment option and synchronously pre-load image into cache
            self.updatePaymentOption()
            self.preloadPaymentOptionImage()
        }

        func updateForWalletButtonsView() {
            // Rebuild with the current saved methods so deleted methods don't reappear.
            self.viewController = Self.makeViewController(
                configuration: self.configuration,
                nativeSheetPresentation: nativeSheetPresentation,
                loadResult: makeLoadResultWithCurrentSavedPaymentMethods(),
                analyticsHelper: analyticsHelper,
                walletButtonsViewState: self.walletButtonsViewState,
                checkout: viewController.checkout,
                initialState: .preservingFormInput(from: internalPaymentOption)
            )
            self.viewController.flowControllerDelegate = self
            updatePaymentOption()
        }

        private func makeLoadResultWithCurrentSavedPaymentMethods(
            prioritizing paymentOption: PaymentOption? = nil
        ) -> PaymentSheetLoader.LoadResult {
            var savedPaymentMethods = viewController.savedPaymentMethods
            // Move the prioritized payment option to the front of the saved payment methods if present
            if viewController.loadResult.paymentMethodOrientation == .vertical,
               case let .saved(paymentMethod, _) = paymentOption,
               let index = savedPaymentMethods.firstIndex(where: { $0.stripeId == paymentMethod.stripeId }) {
                savedPaymentMethods.insert(savedPaymentMethods.remove(at: index), at: 0)
            }
            return PaymentSheetLoader.LoadResult(
                intent: viewController.loadResult.intent,
                elementsSession: viewController.loadResult.elementsSession,
                savedPaymentMethods: savedPaymentMethods,
                paymentMethodTypes: viewController.loadResult.paymentMethodTypes,
                paymentMethodMessagingPromotionsHelper: viewController.loadResult.paymentMethodMessagingPromotionsHelper,
                stripeBalanceFinancialAccounts: viewController.loadResult.stripeBalanceFinancialAccounts,
                paymentMethodOrientation: viewController.loadResult.paymentMethodOrientation,
                customerProvider: viewController.loadResult.customerProvider,
                preselectLink: viewController.loadResult.preselectLink
            )
        }

        private func revertSelectionAfterCancellation() {
            guard let snapshot = selectionSnapshotBeforePresentation else {
                return
            }

            snapshot.revertPersistedSelection(
                using: viewController.savedPaymentMethods
            )

            guard let selection = snapshot.selectionForRebuilding(
                using: viewController
            ) else {
                viewController.clearErrorForReuseAfterCancellation()
                return
            }

            self.viewController = Self.makeViewController(
                configuration: configuration,
                nativeSheetPresentation: nativeSheetPresentation,
                loadResult: makeLoadResultWithCurrentSavedPaymentMethods(
                    prioritizing: selection.paymentOption
                ),
                analyticsHelper: analyticsHelper,
                walletButtonsViewState: walletButtonsViewState,
                checkout: viewController.checkout,
                initialState: .restoringAfterCancellation(selection)
            )
            self.viewController.flowControllerDelegate = self
        }

        /// Updates the published paymentOption property based on the current state
        func updatePaymentOption() {
            if let selectedPaymentOption = internalPaymentOption {
                paymentOption = PaymentOptionDisplayData(
                    paymentOption: selectedPaymentOption,
                    currency: intent.currency,
                    iconStyle: configuration.appearance.iconStyle,
                    linkBrand: configuration.resolvedLinkBrand(
                        elementsSession: elementsSession,
                        linkAccount: LinkAccountContext.shared.account
                    )
                )
            } else {
                paymentOption = nil
            }
        }

        /// Preloads the payment option image into cache
        private func preloadPaymentOptionImage() {
            // Accessing paymentOption has the side-effect of ensuring its `image` property is loaded (e.g. from the internet instead of disk)
            _ = paymentOption?.image
        }

        // MARK: Internal helper methods
        static func makePaymentSheetContainerViewController(
            _ contentViewController: BottomSheetContentViewController,
            configuration: PaymentElementConfiguration,
            nativeSheetPresentation: SheetImplementationResolver?,
            checkoutSessionID: String? = nil,
            didCancelNative3DS2: (() -> Void)? = nil
        ) -> any PaymentSheetContainer {
            let usesNativeSheet = nativeSheetPresentation?.usesNativeSheet ?? false
            let sheet = PaymentSheetContainerFactory.make(
                contentViewController: contentViewController,
                appearance: nativeSheetPresentation?.styling(configuration.appearance) ?? configuration.appearance,
                usesNativeSheet: usesNativeSheet,
                checkoutSessionID: checkoutSessionID,
                didCancelNative3DS2: didCancelNative3DS2 ?? { } // TODO(MOBILESDK-864): Refactor this out.
            )

            configuration.style.configure(sheet)
            return sheet
        }

        static func makeViewController(
            configuration: Configuration,
            nativeSheetPresentation: SheetImplementationResolver,
            loadResult: PaymentSheetLoader.LoadResult,
            analyticsHelper: PaymentSheetAnalyticsHelper,
            walletButtonsViewState: PaymentSheet.WalletButtonsViewState,
            checkout: CheckoutSessionUpdater?,
            initialState: FlowControllerViewControllerInitialState = .preservingFormInput(from: nil)
        ) -> FlowControllerViewControllerProtocol {
            // The views this flow builds draw with the native sheet's styling. The merchant's own
            // `configuration` keeps the appearance they passed; see `restyledForNativeSheet`.
            var configuration = configuration
            configuration.appearance = nativeSheetPresentation.styling(configuration.appearance)

            let controller: FlowControllerViewControllerProtocol
            switch loadResult.paymentMethodOrientation {
            case .horizontal:
                controller = PaymentSheetFlowControllerViewController(
                    configuration: configuration,
                    nativeSheetPresentation: nativeSheetPresentation,
                    loadResult: loadResult,
                    analyticsHelper: analyticsHelper,
                    checkout: checkout,
                    initialState: initialState
                )
            case .vertical:
                controller = PaymentSheetVerticalViewController(
                    configuration: configuration,
                    nativeSheetPresentation: nativeSheetPresentation,
                    loadResult: loadResult,
                    isFlowController: true,
                    analyticsHelper: analyticsHelper,
                    walletButtonsViewState: walletButtonsViewState,
                    checkout: checkout,
                    previousPaymentOption: initialState.paymentOption
                )
            }
            return controller
        }
    }

    enum WalletButtonsViewState {
        case visible(allowedWallets: [String])
        case hidden

        var isVisible: Bool {
            switch self {
            case .visible:
                return true
            case .hidden:
                return false
            }
        }

        private var visibleButtons: [String] {
            switch self {
            case .visible(let allowedWallets):
                return allowedWallets
            case .hidden:
                return []
            }
        }

        var showApplePay: Bool {
            visibleButtons.contains("apple_pay")
        }

        var showLink: Bool {
            visibleButtons.contains("link")
        }
    }
}

// MARK: - Checkout

extension PaymentSheet.FlowController {
    var isPresentingPaymentUI: Bool {
        return isPresented
    }
}

// MARK: - LoadingViewControllerDelegate

extension PaymentSheet.FlowController: LoadingViewControllerDelegate {
    func shouldDismiss(_ loadingViewController: LoadingViewController) {
        pendingPresentTask?.cancel()
        pendingPresentTask = nil
        loadingViewController.dismiss(animated: true) {
            self.isPresented = false
            self.presentPaymentOptionsCompletionWithResult?(true)
        }
    }
}

// MARK: - FlowControllerViewControllerDelegate

@MainActor
protocol FlowControllerViewControllerDelegate: AnyObject {
    func flowControllerViewControllerShouldClose(
        _ PaymentSheetFlowControllerViewController: FlowControllerViewControllerProtocol, didCancel: Bool)
}

extension PaymentSheet.FlowController: FlowControllerViewControllerDelegate {
    func flowControllerViewControllerShouldClose(
        _ flowControllerViewController: FlowControllerViewControllerProtocol,
        didCancel: Bool
    ) {
        if !didCancel {
            self.didPresentAndContinue = true
        }
        flowControllerViewController.dismiss(animated: true) {
            if didCancel {
                self.revertSelectionAfterCancellation()
            }
            self.presentPaymentOptionsCompletionWithResult?(didCancel)
            self.isPresented = false
        }
    }
}

// MARK: - STPAnalyticsProtocol
/// :nodoc:
@_spi(InternalOnlyAPI) extension PaymentSheet.FlowController: STPAnalyticsProtocol {
    @_spi(InternalOnlyAPI) public nonisolated static let stp_analyticsIdentifier: String = "PaymentSheet.FlowController"
}

// MARK: - PaymentSheetAuthenticationContext
/// A simple STPAuthenticationContext that wraps a UIViewController
/// For internal SDK use only
@objc(STP_Internal_AuthenticationContext)
class AuthenticationContext: NSObject, PaymentSheetAuthenticationContext {
    func present(_ authenticationViewController: UIViewController, completion: @escaping () -> Void) {
        presentingViewController.present(authenticationViewController, animated: true, completion: nil)
    }

    func presentPollingVCForAction(action: STPPaymentHandlerActionParams, type: STPPaymentMethodType, safariViewController: SFSafariViewController?) {
        let pollingVC = PollingViewController(currentAction: action, viewModel: PollingViewModel(paymentMethodType: type),
                                              appearance: self.appearance, safariViewController: safariViewController)
        presentingViewController.present(pollingVC, animated: true, completion: nil)
    }

    func dismiss(_ authenticationViewController: UIViewController, completion: (() -> Void)?) {
        authenticationViewController.dismiss(animated: true, completion: completion)
    }

    let presentingViewController: UIViewController
    let appearance: PaymentSheet.Appearance

    init(presentingViewController: UIViewController, appearance: PaymentSheet.Appearance) {
        self.presentingViewController = presentingViewController
        self.appearance = appearance
        super.init()
    }
    func authenticationPresentingViewController() -> UIViewController {
        return presentingViewController
    }
}

// MARK: - FlowControllerViewControllerProtocol

/// All the things FlowController needs from its UIViewController.
internal protocol FlowControllerViewControllerProtocol: BottomSheetContentViewController {
    var error: Error? { get }
    /// The load result that we used to initialize.
    var loadResult: PaymentSheetLoader.LoadResult { get }
    /// The up to date list of saved payment methods.
    var savedPaymentMethods: [STPPaymentMethod] { get }
    var linkConfirmOption: PaymentSheet.LinkConfirmOption? { get set }
    var selectedPaymentOption: PaymentOption? { get }
    /// Completed form input needed if cancellation rebuilds this view controller.
    var formConfirmParamsForCancellationRestoration: IntentConfirmParams? { get }
    /// The type of the Stripe payment method that's currently selected in the UI for new and saved PMs. Returns nil Apple Pay and .stripe(.link) for Link.
    /// Note that, unlike selectedPaymentOption, this is non-nil even if the PM form is invalid.
    var selectedPaymentMethodType: PaymentSheet.PaymentMethodType? { get }
    var flowControllerDelegate: FlowControllerViewControllerDelegate? { get set }
    var checkout: CheckoutSessionUpdater? { get set }
    func clearSelection()
    func clearErrorForReuseAfterCancellation()
    /// Presents native Link to select a payment method, then closes FlowController if one is selected.
    func presentLinkForPaymentMethodSelection()
}

extension PaymentOption {
    var canLaunchLink: Bool {
        let hasLinkAccount = LinkAccountContext.shared.account?.isRegistered ?? false
        switch self {
        case .link(let confirmOption):
            switch confirmOption {
            case .signUp, .withPaymentMethod:
                return false
            case .wallet:
                return hasLinkAccount
            case .withPaymentDetails:
                return true
            }
        case .applePay, .new, .external, .saved:
            return false
        }
    }

    var currentLinkPaymentMethod: String? {
        switch self {
        case .saved(let paymentMethod, _):
            return paymentMethod.linkPaymentDetails?.id
        case .link(let confirmOption):
            switch confirmOption {
            case .wallet, .signUp, .withPaymentMethod:
                return nil
            case .withPaymentDetails(_, _, let paymentDetails, _, _):
                return paymentDetails.stripeID
            }
        case .applePay, .new, .external:
            return nil
        }
    }
}

private extension InstantDebitsLinkedBank {
    var linkContextAnalyticsValue: String {
        linkMode == .linkCardBrand ? "link_card_brand" : "instant_debits"
    }
}
