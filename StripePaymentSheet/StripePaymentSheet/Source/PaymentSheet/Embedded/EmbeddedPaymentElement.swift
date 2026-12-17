//
//  EmbeddedPaymentElement.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 9/25/24.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// An object that manages a view that displays payment methods and completes a checkout.
@MainActor
public final class EmbeddedPaymentElement {

    /// A view that displays payment methods. It can present a sheet to collect more details or display saved payment methods.
    public var view: UIView {
        return containerView
    }

    /// A view controller to present on.
    public var presentingViewController: UIViewController?

    /// This contains the `configuration` you passed in to `create`.
    /// - Note: `internal(set)` because checkout session updates may apply address overrides to the configuration.
    public internal(set) var configuration: Configuration

    /// See `EmbeddedPaymentElementDelegate`.
    public weak var delegate: EmbeddedPaymentElementDelegate?

    /// Contains details about a payment method that can be displayed to the customer
    public struct PaymentOptionDisplayData: Equatable {
        /// An image representing a payment method; e.g. the Apple Pay logo or a VISA logo
        public let image: UIImage
        /// A user facing string representing the payment method; e.g. "Apple Pay" or "····4242" for a card
        public let label: String
        let labels: PaymentSheet.FlowController.PaymentOptionDisplayData.Labels
        /// The billing details associated with the customer's desired payment method
        public let billingDetails: PaymentSheet.BillingDetails?
        /// A string representation of the customer's desired payment method
        /// - If this is a Stripe payment method, see https://stripe.com/docs/api/payment_methods/object#payment_method_object-type for possible values.
        /// - If this is an external payment method, see https://stripe.com/docs/payments/external-payment-methods?platform=ios#available-external-payment-methods for possible values.
        /// - If this is Apple Pay, the value is "apple_pay"
        public let paymentMethodType: String
        /// If you set `configuration.embeddedViewDisplaysMandateText = false`, this text must be displayed in a `UITextView` (so that URLs in the text are handled) to the customer near your “Buy” button to comply with regulations.
        public let mandateText: NSAttributedString?
        /// The shipping details associated with the current customer.
        @_spi(InternalOnlyAPI) public let shippingDetails: AddressViewController.Configuration.DefaultAddressDetails?
    }

    /// Contains information about the customer's selected payment option.
    /// Use this to display the payment option in your own UI
    public var paymentOption: PaymentOptionDisplayData? {
        guard let _paymentOption else {
            return nil
        }
        return .init(
            paymentOption: _paymentOption,
            mandateText: embeddedPaymentMethodsView.mandateText,
            currency: intent.currency,
            iconStyle: configuration.appearance.iconStyle,
            linkBrand: configuration.resolvedLinkBrand(
                elementsSession: elementsSession,
                linkAccount: LinkAccountContext.shared.account
            )
        )
    }

    /// An asynchronous failable initializer
    /// Loads the Customer's payment methods, their default payment method, etc.
    /// - Parameter intentConfiguration: Information about the PaymentIntent or SetupIntent you will create later to complete the confirmation.
    /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, customer details, etc.
    /// - Returns: A valid EmbeddedPaymentElement instance
    /// - Throws: An error if loading failed.
    public static func create(
        intentConfiguration: IntentConfiguration,
        configuration: Configuration
    ) async throws -> EmbeddedPaymentElement {
        try validateRowSelectionConfiguration(configuration: configuration, customerProvider: CustomerProvider(customer: configuration.customer))

        AnalyticsHelper.shared.generateSessionID()
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: EmbeddedPaymentElement.self)
        let analyticsHelper = PaymentSheetAnalyticsHelper(integrationShape: .embedded, configuration: configuration)

        let (loadResult, confirmationChallenge) = try await PaymentSheetLoader.load(
            mode: .deferredIntent(intentConfiguration),
            configuration: configuration,
            analyticsHelper: analyticsHelper,
            integrationShape: .embedded
        )
        let embeddedPaymentElement: EmbeddedPaymentElement = .init(
            configuration: configuration,
            loadResult: loadResult,
            confirmationChallenge: confirmationChallenge,
            analyticsHelper: analyticsHelper
        )
        embeddedPaymentElement.clearPaymentOptionIfNeeded()
        return embeddedPaymentElement
    }

    /// The result of an `update` call
    @frozen public enum UpdateResult {
        /// The update succeeded
        case succeeded
        /// The update was canceled. This is only returned when a subsequent `update` call cancels previous ones.
        case canceled
        /// The update call failed e.g. due to network failure or because of an invalid IntentConfiguration. Your integration should retry with exponential backoff.
        case failed(error: Error)
    }

    /// Call this method when the IntentConfiguration values you used to initialize `EmbeddedPaymentElement` (amount, currency, etc.) change.
    /// This ensures the appropriate payment methods are displayed, collect the right fields, etc.
    /// - Parameter intentConfiguration: An updated IntentConfiguration.
    /// - Returns: The result of the update.
    /// - Note: Upon completion, `paymentOption` may become nil if it's no longer available.
    /// - Note: If you call `update` while a previous call to `update` is still in progress, the previous call returns `.canceled`.
    public func update(
        intentConfiguration: IntentConfiguration
    ) async -> UpdateResult {
        return await performUpdate(mode: .deferredIntent(intentConfiguration))
    }

    private func performUpdate(mode: PaymentSheet.InitializationMode) async -> UpdateResult {
        let newUpdateContext = EmbeddedUpdateContext(status: .inProgress)
        self.latestUpdateContext = newUpdateContext

        let startTime = Date()
        analyticsHelper.logEmbeddedUpdateStarted()
        // Do not process any update calls if we have already successfully confirmed an intent
        guard !hasConfirmedIntent else {
            let result: EmbeddedPaymentElement.UpdateResult = .failed(error: PaymentSheetError.embeddedPaymentElementAlreadyConfirmedIntent)
            analyticsHelper.logEmbeddedUpdateFinished(result: result, duration: Date().timeIntervalSince(startTime))
            return result
        }

        // If we currently have a sheet presented, fail the update
        if isPresentingPaymentUI {
            let result: EmbeddedPaymentElement.UpdateResult = .failed(error: PaymentSheetError.embeddedPaymentElementUpdateWithFormPresented)
            analyticsHelper.logEmbeddedUpdateFinished(result: result, duration: Date().timeIntervalSince(startTime))
            return result
        }

        embeddedPaymentMethodsView.isUserInteractionEnabled = false
        linkInlineAuth?.endInlineEntry()
        // Cancel the old task and let it finish so that merchants receive update results in order
        latestUpdateTask?.cancel()
        _ = await latestUpdateTask?.value
        // An inline Link verification in progress keeps its account, so the code the customer was sent stays valid.
        let preservedLinkAccount = linkInlineAuth?.accountToPreserveOnUpdate
        // Start the new update task
        let currentUpdateTask: Task<UpdateResult, Never> = Task { @MainActor [weak self, configuration, analyticsHelper] in
            // ⚠️ Don't modify `self` until after all `awaits` to avoid being canceled halfway through and leaving self in a partially updated state.
            // 1. Reload v1/elements/session.
            let loadResult: PaymentSheetLoader.LoadResult
            let confirmationChallenge: ConfirmationChallenge
            do {
                // TODO(https://jira.corp.stripe.com/browse/MOBILESDK-3079): Make `load` respect task cancellation to reduce network consumption
                (loadResult, confirmationChallenge) = try await PaymentSheetLoader.load(
                    mode: mode,
                    configuration: configuration,
                    analyticsHelper: analyticsHelper,
                    integrationShape: .embedded,
                    isUpdate: true,
                    preservingLinkAccount: preservedLinkAccount
                )
            } catch {
                return UpdateResult.failed(error: error)
            }
            guard let self, !Task.isCancelled else {
                return UpdateResult.canceled
            }

            self.applyLoadResult(
                loadResult,
                confirmationChallenge: confirmationChallenge,
                configuration: configuration
            )
            return .succeeded
        }
        self.latestUpdateTask = currentUpdateTask
        let updateResult = await currentUpdateTask.value
        if latestUpdateContext?.id == newUpdateContext.id {
            switch updateResult {
            case .succeeded:
                self.latestUpdateContext?.status = .succeeded
            case .failed(let error):
                self.latestUpdateContext?.status = .failed(error: error)
            case .canceled:
                self.latestUpdateContext?.status = .canceled
            }
        }
        if case .succeeded = updateResult {
            clearPaymentOptionIfNeeded()
        }
        // A billing sync may still be running when this update finishes.
        embeddedPaymentMethodsView.isUserInteractionEnabled = pendingBillingAddressSyncSelection == nil && linkPreselectionTask == nil
        analyticsHelper.logEmbeddedUpdateFinished(result: updateResult, duration: Date().timeIntervalSince(startTime))
        return updateResult
    }

    /// Applies already-loaded data using the configuration captured for this update.
    /// The caller manages cancellation, update status, and post-update selection cleanup.
    func applyLoadResult(
        _ loadResult: PaymentSheetLoader.LoadResult,
        confirmationChallenge: ConfirmationChallenge?,
        configuration: Configuration
    ) {
        let previousPaymentOption = self._paymentOption
        self.loadResult = loadResult
        self.analyticsHelper.didLoad(loadResult)
        self.confirmationChallenge = confirmationChallenge
        self.savedPaymentMethods = loadResult.savedPaymentMethods
        self.formCache = .init() // Clear the cache because the form may have changed e.g. different mandate or different fields.
        let isPreviousPaymentOptionStillDisplayed: Bool = {
            switch previousPaymentOption {
            case .none:
                return true
            case .applePay:
                return PaymentSheet.isApplePayEnabled(elementsSession: loadResult.elementsSession, configuration: configuration)
            case .link(let confirmOption):
                // If `signupConfirmParams` exists, `confirmOption` is `PaymentSheet.LinkConfirmOption.signUp`: a card the customer
                // entered in the card form while opting in to Link signup. It's shown in the card row, so check that row, not the Link button.
                if let signupConfirmParams = confirmOption.signupConfirmParams {
                    return loadResult.paymentMethodTypes.contains(signupConfirmParams.paymentMethodType)
                }
                return PaymentSheet.shouldShowLinkButton(elementsSession: loadResult.elementsSession, configuration: configuration)
            case .saved(paymentMethod: let paymentMethod, confirmParams: let confirmParams):
                // If `instantDebitsLinkedBank` exists, this is a bank the customer linked in the Instant Debits or Link Card Brand
                // form, not a saved payment method. It's shown in that form's row, so check that row, not the saved payment methods.
                if let confirmParams, confirmParams.instantDebitsLinkedBank != nil {
                    return loadResult.paymentMethodTypes.contains(confirmParams.paymentMethodType)
                }
                return loadResult.savedPaymentMethods.contains(paymentMethod)
            case .new(confirmParams: let confirmParams):
                return loadResult.paymentMethodTypes.contains(confirmParams.paymentMethodType)
            case .external(paymentMethod: let paymentMethod, billingDetails: _):
                return loadResult.paymentMethodTypes.contains(.external(paymentMethod))
            }
        }()
        let previousSelectedRowType = self.embeddedPaymentMethodsView.selectedRowButton?.type
        var previousSelectedRowChangeButtonState = self.embeddedPaymentMethodsView.selectedRowChangeButtonState
        if previousSelectedRowType == .link, let linkConfirmOption, !isLinkConfirmOptionStillValid(linkConfirmOption) {
            // Fall back to paying through the Link wallet.
            self.linkConfirmOption = nil
            previousSelectedRowChangeButtonState = nil
        }
        // Make the new form VC for the previously selected row type if it's still in the list
        let selectedFormViewController = Self.makeFormViewControllerIfNecessary(
            selection: isPreviousPaymentOptionStillDisplayed ? previousSelectedRowType : nil,
            previousPaymentOption: previousPaymentOption,
            configuration: self.configuration,
            customerProvider: loadResult.customerProvider,
            intent: loadResult.intent,
            elementsSession: loadResult.elementsSession,
            savedPaymentMethods: loadResult.savedPaymentMethods,
            analyticsHelper: self.analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts,
            checkoutBillingAddressUpdater: self.checkout,
            formCache: self.formCache,
            delegate: self
        )
        self.selectedFormViewController = selectedFormViewController
        // Make the new list view, selecting the previous row if it's still in the list and it doesn't have a form or it's form is valid
        let shouldSelectPreviousRow: Bool = {
            guard isPreviousPaymentOptionStillDisplayed else { return false }
            if let selectedFormViewController {
                return selectedFormViewController.selectedPaymentOption != nil
            } else {
                return true
            }
        }()
        if !shouldSelectPreviousRow || previousSelectedRowType != .link {
            linkConfirmOption = nil
        }
        refreshLinkInlineAuth(loadResult: loadResult)
        // Link stays the only row while it's still selected with payment details the customer can pay with.
        let linkOnlyPaymentDetails = showsOnlyLink && shouldSelectPreviousRow && previousSelectedRowType == .link
            && deviceCanUseNativeLink(elementsSession: loadResult.elementsSession, configuration: configuration) ? linkPaymentDetails : nil
        self.embeddedPaymentMethodsView = Self.makeView(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: analyticsHelper,
            previousSelection: shouldSelectPreviousRow ? previousSelectedRowType : nil,
            selectsCustomerDefault: !(didPayAnotherWay && previousSelectedRowType == nil),
            previousSelectedRowChangeButtonState: shouldSelectPreviousRow ? previousSelectedRowChangeButtonState : nil,
            placesLinkFirst: placesLinkFirst,
            linkInlineVerificationView: linkOnlyPaymentDetails == nil ? linkInlineAuth?.makeCardView(appearance: configuration.appearance) : nil,
            linkOnlyPaymentDetails: linkOnlyPaymentDetails,
            delegate: self
        )
        showsOnlyLink = embeddedPaymentMethodsView.showsOnlyLink
        // Keep the rebuilt view loading while the billing sync finishes.
        if self.pendingBillingAddressSyncSelection != nil {
            self.embeddedPaymentMethodsView.isUserInteractionEnabled = false
            self.embeddedPaymentMethodsView.selectedRowButton?.setLoading(true, animated: false)
        }
        // Likewise while Link payment details are being preselected.
        if self.linkPreselectionTask != nil {
            self.embeddedPaymentMethodsView.setLinkRowLoading(true, animated: false)
        }
        self.containerView.updateEmbeddedPaymentMethodsView(embeddedPaymentMethodsView)
        informDelegateIfPaymentOptionUpdated()
    }

    /// Replaces the list, e.g. to show only Link or every payment method again, without loading anything.
    /// - Parameters:
    ///   - selection: The row to select, if any.
    ///   - linkOnlyPaymentDetails: The Link payment details the Link-only row shows, or nil to show every payment method.
    func remakeEmbeddedPaymentMethodsView(selection: RowButtonType?, linkOnlyPaymentDetails: ConsumerPaymentDetails?) {
        let embeddedPaymentMethodsView = Self.makeView(
            configuration: configuration,
            loadResult: loadResult,
            analyticsHelper: analyticsHelper,
            previousSelection: selection,
            // The customer's default is Link by now, and the list shows exactly `selection`.
            selectsCustomerDefault: false,
            placesLinkFirst: placesLinkFirst,
            linkInlineVerificationView: linkOnlyPaymentDetails == nil ? linkInlineAuth?.makeCardView(appearance: configuration.appearance) : nil,
            linkOnlyPaymentDetails: linkOnlyPaymentDetails,
            delegate: self
        )
        self.embeddedPaymentMethodsView = embeddedPaymentMethodsView
        showsOnlyLink = embeddedPaymentMethodsView.showsOnlyLink
        if linkPreselectionTask != nil {
            embeddedPaymentMethodsView.setLinkRowLoading(true, animated: false)
        }
        containerView.updateEmbeddedPaymentMethodsView(embeddedPaymentMethodsView)
    }

    /// Completes the payment or setup.
    /// - Returns: The result of the payment after any presented view controllers are dismissed.
    /// - Note: This method presents authentication screens on the instance's  `presentingViewController` property.
    /// - Note: This method requires that the last call to `update` succeeded. If the last `update` call failed, this call will fail. If this method is called while a call to `update` is in progress, it waits until the `update` call completes.
    public func confirm() async -> EmbeddedPaymentElementResult {
        analyticsHelper.log(event: .mcConfirmEmbedded)
        linkInlineAuth?.endInlineEntry()
        guard let presentingViewController = confirmPresentingViewController else {
            let errorMessage = "Presenting view controller is nil. Please set EmbeddedPaymentElement.presentingViewController."
            assertionFailure(errorMessage)
            return .failed(error: PaymentSheetError.integrationError(nonPIIDebugDescription: errorMessage))
        }
        guard let paymentOption = _paymentOption else {
            assertionFailure("`confirm` should only be called when `paymentOption` is not nil")
            return .failed(error: PaymentSheetError.confirmingWithInvalidPaymentOption)
        }
        if let linkInlineAuth {
            guard !linkInlineAuth.isPresentingUI else {
                return .failed(error: PaymentSheetError.integrationError(nonPIIDebugDescription: "confirm was called while Link verification is presented."))
            }
            // Verify a Link customer who closed the card in the Link dialog, which reuses the code they were sent.
            if case .link(let linkConfirmOption) = paymentOption, case .wallet = linkConfirmOption,
               await linkInlineAuth.verifyBeforeConfirming() == .canceled {
                clearPaymentOptionIfNeeded()
                return .canceled
            }
        }
        await recordLinkBankAccountConsentIfNeeded(for: paymentOption)
        let authContext = PaymentSheetAuthenticationContextViewController(presentingViewController: presentingViewController, appearance: configuration.appearance)
        let confirmResult = await _confirm(paymentOption: paymentOption, authContext: authContext).result
        if confirmResult.isCanceledOrFailed {
            clearPaymentOptionIfNeeded()
        }
        return confirmResult
    }

    /// Sets the currently selected payment option to `nil`.
    public func clearPaymentOption() {
        // If a payment has been successfully completed, we don't allow clearing the payment option.
        guard !hasConfirmedIntent else { return }

        // Early exit for a nil payment option, don't notify delegate since no change in payment option can occur
        guard paymentOption != nil else { return }

        // Clear out the form controller to clear any payment option
        selectedFormViewController = nil
        linkConfirmOption = nil

        // Reset the selection on the `embeddedPaymentMethodsView`
        if showsOnlyLink {
            // An unselected Link row on its own isn't useful, so show every payment method again.
            remakeEmbeddedPaymentMethodsView(selection: nil, linkOnlyPaymentDetails: nil)
        } else {
            embeddedPaymentMethodsView.resetSelection()
        }

#if DEBUG
        // Clear the testable payment option (only populated during unit testing)
        _test_paymentOption = nil
#endif

        // Notify the delegate that the payment option has changed
        informDelegateIfPaymentOptionUpdated()
    }

    #if DEBUG
    public func testHeightChange() {
        assert(configuration.embeddedViewDisplaysMandateText, "Before using this testing feature, ensure that embeddedViewDisplaysMandateText is set to true")
        self.embeddedPaymentMethodsView.testHeightChange()
    }
    #endif
    // MARK: - Internal

    internal private(set) lazy var containerView: EmbeddedPaymentElementContainerView = {
        return EmbeddedPaymentElementContainerView(
            embeddedPaymentMethodsView: embeddedPaymentMethodsView
        )
    }()
    internal private(set) lazy var embeddedPaymentMethodsView: EmbeddedPaymentMethodsView = {
       return Self.makeView(
        configuration: configuration,
        loadResult: loadResult,
        analyticsHelper: analyticsHelper,
        previousSelection: initialSelection,
        placesLinkFirst: placesLinkFirst,
        linkInlineVerificationView: linkInlineAuth?.makeCardView(appearance: configuration.appearance),
        delegate: self
       )
    }()
    internal var loadResult: PaymentSheetLoader.LoadResult
    internal var elementsSession: STPElementsSession { loadResult.elementsSession }
    internal var intent: Intent { loadResult.intent }
    internal var savedPaymentMethods: [STPPaymentMethod]
    internal var defaultPaymentMethod: STPPaymentMethod?
    internal private(set) var latestUpdateTask: Task<UpdateResult, Never>?
    internal private(set) var analyticsHelper: PaymentSheetAnalyticsHelper
    /// Retains this flow's initial native-sheet feature flag across configuration updates.
    let nativeSheetPresentation: SheetImplementationResolver
    private let initialSelection: RowButtonType?
    internal private(set) var formCache: PaymentMethodFormCache = .init()
    /// The form view controller for the currently selected payment method.
    internal var selectedFormViewController: EmbeddedFormViewController?
    /// The saved payment method waiting for its billing address to sync to CheckoutElementsController.
    internal var pendingBillingAddressSyncSelection: PendingBillingAddressSyncSelection?
    /// The accepted option of the form that was selected before the Link row, restored if the customer closes the Link wallet.
    internal var paymentOptionToRestoreAfterLinkWallet: PaymentOption?
    /// Indicates if a payment has been successfully completed.
    internal var hasConfirmedIntent = false
    /// Tracks info about the currently in-flight or most recent update attempt.
    internal var latestUpdateContext: EmbeddedUpdateContext?
    internal weak var checkout: CheckoutElementsController?
    /// The sheet we last presented, e.g. a form.
    internal weak var presentedSheet: (any PaymentSheetContainer)?
#if DEBUG
    internal var _test_paymentOption: PaymentOption? // for testing only
#endif

    /// The value of `paymentOption` when we last called `embeddedPaymentElementDidUpdatePaymentOption`
    internal var lastUpdatedPaymentOption: PaymentOptionDisplayData?
    internal var _paymentOption: PaymentOption? {
    #if DEBUG
        if let testPaymentOption = _test_paymentOption {
            return testPaymentOption
        }
    #endif
        // If we have a form use it's payment option
        if let selectedFormViewController {
            return selectedFormViewController.selectedPaymentOption
        }

        switch embeddedPaymentMethodsView.selectedRowButton?.type {
        case .applePay:
            return .applePay
        case .link:
            if let linkConfirmOption, isLinkConfirmOptionStillValid(linkConfirmOption) {
                return .link(option: linkConfirmOption)
            }
            return .link(option: .wallet(brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)))
        case let .new(paymentMethodType: paymentMethodType):
            let params = IntentConfirmParams(type: paymentMethodType)
            params.setDefaultBillingDetailsIfNecessary(for: configuration)
            switch paymentMethodType {
            case .stripe, .serverDriven:
                return .new(confirmParams: params)
            case .external(let type):
                return .external(paymentMethod: type, billingDetails: params.paymentMethodParams.nonnil_billingDetails)
            case .instantDebits, .linkCardBrand:
                guard let paymentMethod = params.instantDebitsLinkedBank?.paymentMethod.decode() else {
                    return nil
                }
                return .saved(paymentMethod: paymentMethod, confirmParams: params)
            }
        case .saved(paymentMethod: let paymentMethod):
            return .saved(paymentMethod: paymentMethod, confirmParams: nil)
        case .none:
            return nil
        }
    }
    internal private(set) lazy var paymentHandler: STPPaymentHandler = STPPaymentHandler(apiClient: configuration.apiClient)

    internal var confirmationChallenge: ConfirmationChallenge?
    internal var linkAccountObserver: LinkAccountContextObserver?
    /// A returning Link customer's inline verification, kept across updates.
    internal var linkInlineAuth: EmbeddedLinkInlineAuthController?
    /// Detects when the element is first on screen, which is when inline verification sends its code.
    internal var linkInlineAuthVisibilityMonitor: EmbeddedVisibilityMonitor?
    /// Link stays first once inline verification showed it there, so later updates don't reorder the rows.
    internal var placesLinkFirst = false
    /// The Link payment details last picked in the Link wallet, used while the Link row is selected. Nil means Link pays through the wallet.
    /// It's kept while another row's form is open, so canceling the form restores Link as it was.
    internal var linkConfirmOption: PaymentSheet.LinkConfirmOption?
    /// Loads and selects Link payment details after inline verification.
    internal var linkPreselectionTask: Task<Void, Never>?
    /// The Link payment details last preselected after inline verification rather than picked in the Link wallet.
    internal var preselectedLinkPaymentDetailsID: String?
    /// Whether Link, with the payment details picked after inline verification, is the only row until the customer pays another way.
    internal var showsOnlyLink = false
    /// Whether the customer chose to pay another way than Link, so updates don't select their default, Link, while nothing is selected.
    internal var didPayAnotherWay = false
    /// Whether this element logged exposure to the card form's Link prompt experiment, which it does once.
    internal var didLogCardFormLinkStepUpExposure = false
    /// Loads the customer's default Link card after they tap the card form's Link prompt.
    /// It starts as soon as they're verified, while the verification dialog is still closing.
    internal var cardFormLinkPreselectionTask: Task<Result<PaymentSheet.LinkConfirmOption, LinkPreselectionFallbackReason>, Never>?
    /// How long the card form's Link prompt shows the picked card before the form closes.
    internal var cardFormLinkSelectionDisplayDuration: TimeInterval = 0.6
    /// The Link account `cardFormLinkPreselectionTask` loads the card for.
    internal var cardFormLinkPreselectionAccount: PaymentSheetLinkAccount?
    /// The result of `cardFormLinkPreselectionTask`, once it finished.
    internal var cardFormLinkPreselectionResult: Result<PaymentSheet.LinkConfirmOption, LinkPreselectionFallbackReason>?
    var notifiesDelegateOnInitialHeight: Bool {
        get {
            return embeddedPaymentMethodsView.notifiesDelegateOnInitialHeight
        }
        set {
            embeddedPaymentMethodsView.notifiesDelegateOnInitialHeight = newValue
        }
    }

    internal init(
        configuration: Configuration,
        loadResult: PaymentSheetLoader.LoadResult,
        confirmationChallenge: ConfirmationChallenge? = nil,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        initialSelection: RowButtonType? = nil
    ) {
        // Each new flow captures its own decision, even when a previous flow's configuration is reused.
        self.nativeSheetPresentation = SheetImplementationResolver(
            elementsSession: loadResult.elementsSession
        )
        self.configuration = configuration
        self.loadResult = loadResult
        self.savedPaymentMethods = loadResult.savedPaymentMethods
        self.defaultPaymentMethod = loadResult.elementsSession.customer?.getDefaultPaymentMethod()
        self.analyticsHelper = analyticsHelper
        self.analyticsHelper.didLoad(loadResult)
        self.initialSelection = initialSelection
        self.confirmationChallenge = confirmationChallenge

        analyticsHelper.logInitialized()
        analyticsHelper.startTimeMeasurement(.checkout)
        // Before the list view is created, since it shows the card.
        setUpLinkInlineAuthIfEligible(loadResult: loadResult, logsIneligibility: true)
        self.containerView.didMoveToWindowHandler = { [weak self] in
            self?.linkInlineAuthVisibilityMonitor?.viewDidMoveToWindow()
        }
        self.containerView.needsUpdateSuperviewHeight = { [weak self] in
            guard let self else { return }
            self.delegate?.embeddedPaymentElementDidUpdateHeight(embeddedPaymentElement: self)
        }
        self.linkAccountObserver = LinkAccountContextObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.linkInlineAuth?.linkAccountDidChange(LinkAccountContext.shared.account)
                if let linkConfirmOption = self.linkConfirmOption, !self.isLinkConfirmOptionStillValid(linkConfirmOption) {
                    self.linkConfirmOption = nil
                    self.updateChangeButtonAndSublabelState(for: .link)
                }
                self.embeddedPaymentMethodsView.updateLinkRow(for: LinkAccountContext.shared.account, animated: true)
                self.informDelegateIfPaymentOptionUpdated()
            }
        }
        _ = self.linkAccountObserver
        self.lastUpdatedPaymentOption = paymentOption
    }
}

// MARK: - Checkout

extension EmbeddedPaymentElement {

    /// Picked Link payment details stay usable while the account that picked them is still the verified current account.
    func isLinkConfirmOptionStillValid(_ linkConfirmOption: PaymentSheet.LinkConfirmOption) -> Bool {
        guard let account = linkConfirmOption.account else { return true }
        return account === LinkAccountContext.shared.account && account.sessionState == .verified
    }

    var isPresentingPaymentUI: Bool {
        return presentedSheet?.presentingViewController != nil
            || linkInlineAuth?.isPresentingUI == true
    }

    /// The view controller `confirm()` presents authentication screens from.
    var confirmPresentingViewController: UIViewController? {
        // While our sheet is presented or dismissing, e.g. if the merchant confirms right after the customer taps Continue, present from whatever presented it.
        // Otherwise fall back to the key window: confirming isn't tied to `view`, e.g. the merchant can confirm from a later screen.
        return presentingViewController ?? presentedSheet?.presentingViewController ?? UIWindow.visibleViewController
    }

    /// Returns the merchant's `presentingViewController`, or the topmost view controller of the window displaying `view`.
    /// - Note: Don't store the result. The merchant can move `view` to a new screen, e.g. by dismissing and re-presenting the sheet holding it.
    var resolvedPresentingViewController: UIViewController? {
        if let presentingViewController {
            return presentingViewController
        }

        // `presentingViewController` isn't set, e.g. in Checkout, where merchants can't set it. Present from the window displaying `view`.
        guard let visibleViewController = view.window?.rootViewController?.findTopMostPresentedViewController() else {
            return nil
        }

        guard !visibleViewController.isBeingDismissed else {
            assert(false, "Cannot use a dismissing view controller to present EmbeddedPaymentElement.")
            return nil
        }

        guard !(visibleViewController is any PaymentSheetContainer) else {
            assert(false, "Cannot use a PaymentSheetContainer to present EmbeddedPaymentElement.")
            return nil
        }

        return visibleViewController
    }
}

// MARK: - STPAnalyticsProtocol
/// :nodoc:
@_spi(InternalOnlyAPI) extension EmbeddedPaymentElement: STPAnalyticsProtocol {
    @_spi(InternalOnlyAPI) public nonisolated static let stp_analyticsIdentifier: String = "EmbeddedPaymentElement"
}

// MARK: - Completion-block based APIs
extension EmbeddedPaymentElement {
    /// Creates an instance of `EmbeddedPaymentElement`
    /// This loads the Customer's payment methods, their default payment method, etc.
    /// - Parameter intentConfiguration: Information about the PaymentIntent or SetupIntent you will create later to complete the checkout.
    /// - Parameter configuration: Configuration for the PaymentSheet. e.g. your business name, customer details, etc.
    /// - Parameter completion: A completion block containing a valid EmbeddedPaymentElement instance or an error. Called on the main thread.
    /// - Returns: A valid EmbeddedPaymentElement instance
    /// - Throws: An error if loading failed.
    public static func create(
        intentConfiguration: IntentConfiguration,
        configuration: Configuration,
        completion: @escaping (Result<EmbeddedPaymentElement, Error>) -> Void
    ) {
        Task {
            do {
                let result = try await create(
                    intentConfiguration: intentConfiguration,
                    configuration: configuration
                )
                DispatchQueue.main.async {
                    completion(.success(result))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    /// Call this method when the IntentConfiguration values you used to initialize `EmbeddedPaymentElement` (amount, currency, etc.) change.
    /// This ensures the appropriate payment methods are displayed, collect the right fields, etc.
    /// - Parameter intentConfiguration: An updated IntentConfiguration.
    /// - Parameter completion: A completion block containing the result of the update. Called on the main thread.
    /// - Returns: The result of the update. Any calls made to `update` before this call that are still in progress will return a `.canceled` result.
    /// - Note: Upon completion, `paymentOption` may become nil if it's no longer available.
    public func update(
        intentConfiguration: IntentConfiguration,
        completion: @escaping (UpdateResult) -> Void
    ) {
        Task {
            let result = await update(intentConfiguration: intentConfiguration)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    /// Completes the payment or setup.
    /// - Parameter completion: Called with the result of the payment after any presented view controllers are dismissed. Called on the mai thread.
    /// - Note: This method presents authentication screens on the instance's  `presentingViewController` property.
    /// - Note: This method requires that the last call to `update` succeeded. If the last `update` call failed, this call will fail. If this method is called while a call to `update` is in progress, it waits until the `update` call completes.
    public func confirm(completion: @escaping (EmbeddedPaymentElementResult) -> Void) {
        Task {
            let result = await confirm()
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
}

// MARK: - Typealiases

public typealias EmbeddedPaymentElementResult = PaymentSheetResult
extension EmbeddedPaymentElement {
    public typealias IntentConfiguration = PaymentSheet.IntentConfiguration
    public typealias UserInterfaceStyle = PaymentSheet.UserInterfaceStyle
    public typealias SavePaymentMethodOptInBehavior = PaymentSheet.SavePaymentMethodOptInBehavior
    public typealias ApplePayConfiguration = PaymentSheet.ApplePayConfiguration
    public typealias LinkConfiguration = PaymentSheet.LinkConfiguration
    public typealias CustomerConfiguration = PaymentSheet.CustomerConfiguration
    public typealias BillingDetails = PaymentSheet.BillingDetails
    public typealias Address = PaymentSheet.Address
    public typealias BillingDetailsCollectionConfiguration = PaymentSheet.BillingDetailsCollectionConfiguration
    @available(
        *,
        deprecated,
        message: "External payment methods are deprecated. Use [custom payment methods](https://docs.stripe.com/payments/mobile/custom-payment-methods) instead."
    )
    public typealias ExternalPaymentMethodConfiguration = PaymentSheet.ExternalPaymentMethodConfiguration
    public typealias CustomPaymentMethodConfiguration = PaymentSheet.CustomPaymentMethodConfiguration
    @_spi(CardFundingFilteringPrivatePreview) public typealias CardFundingType = PaymentSheet.CardFundingType
    public typealias CardBrandAcceptance = PaymentSheet.CardBrandAcceptance
    public typealias BrandCategory = PaymentSheet.CardBrandAcceptance.BrandCategory
}

// MARK: - EmbeddedPaymentElement.PaymentOptionDisplayData

extension EmbeddedPaymentElement.PaymentOptionDisplayData {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Unfortunately, we need to manually define this because the implementation of Equatable on UIImage does not work
        return lhs.image.pngData() == rhs.image.pngData()
            && lhs.label == rhs.label
            && lhs.labels == rhs.labels
            && lhs.billingDetails == rhs.billingDetails
            && lhs.paymentMethodType == rhs.paymentMethodType
            && lhs.mandateText == rhs.mandateText
    }
}
