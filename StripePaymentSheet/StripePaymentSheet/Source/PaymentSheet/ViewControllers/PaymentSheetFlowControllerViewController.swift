//
//  PaymentSheetFlowControllerViewController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 11/4/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// For internal SDK use only
class PaymentSheetFlowControllerViewController: UIViewController, FlowControllerViewControllerProtocol {

    // MARK: - Internal Properties
    let intent: Intent
    let elementsSession: STPElementsSession
    let configuration: PaymentSheet.Configuration
    private let nativeSheetPresentation: SheetImplementationResolver?

    /// Whether this flow resolved to the native sheet. The one gate for this screen's styling and layout:
    /// every host passes a resolver, and content built without one (tests) stays on the legacy sheet.
    private var usesNativeSheetStyling: Bool {
        nativeSheetPresentation?.usesNativeSheet ?? false
    }

    /// The screen's name, for the sheet's navigation bar. It's shorter than the heading above the content,
    /// which tells the customer what to do: a navigation title has far less room, and the folded iPhone Duo
    /// shows it in the side strip.
    private var screenTitle: String {
        switch mode {
        case .selectingSaved:
            return .Localized.sheet_title_payment_method
        case .addingNew:
            return addPaymentMethodViewController.paymentMethodTypes == [.stripe(.card)]
                ? .Localized.sheet_title_card_details
                : .Localized.sheet_title_payment_details
        }
    }
    let formCache: PaymentMethodFormCache = .init()
    let analyticsHelper: PaymentSheetAnalyticsHelper
    let loadResult: PaymentSheetLoader.LoadResult
    weak var checkout: CheckoutSessionUpdater?
    var savedPaymentMethods: [STPPaymentMethod] {
        return savedPaymentOptionsViewController.savedPaymentMethods
    }
    var selectedPaymentOption: PaymentOption? {
        switch mode {
        case .addingNew:
            if let linkConfirmOption {
                return .link(option: linkConfirmOption)
            } else if isHackyLinkButtonSelected {
                return .link(option: .wallet(brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)))
            } else if let paymentOption = addPaymentMethodViewController.paymentOption {
                return paymentOption
            } else if let paymentOption = savedPaymentOptionsViewController.selectedPaymentOption {
                // If no valid payment option from adding, fallback on any saved payment method
                return paymentOption
            } else if isApplePayEnabled {
                return .applePay
            }
            return nil
        case .selectingSaved:
            if let linkConfirmOption {
                return .link(option: linkConfirmOption)
            } else {
                return savedPaymentOptionsViewController.selectedPaymentOption
            }
        }
    }

    /// The type of the Stripe payment method that's currently selected in the UI for new and saved PMs. Returns nil Apple Pay and .stripe(.link) for Link.
    /// Note that, unlike selectedPaymentOption, this is non-nil even if the PM form is invalid.
    var selectedPaymentMethodType: PaymentSheet.PaymentMethodType? {
        switch mode {
        case .selectingSaved:
            return selectedPaymentOption?.paymentMethodType
        case .addingNew:
            return addPaymentMethodViewController.selectedPaymentMethodType
        }
    }
    weak var flowControllerDelegate: FlowControllerViewControllerDelegate?
    lazy var navigationBar: SheetNavigationBar = {
        let navBar = SheetNavigationBar(appearance: configuration.appearance)
        navBar.delegate = self
        return navBar
    }()
    /// Returns true when Link should render in the wallet header because there are no selectable carousel options (no Apple Pay and no SPMs).
    private var shouldUseLinkOnlyWalletHeader: Bool {
        return couldShowLinkInHeader && !savedPaymentOptionsViewController.hasOptionsExcludingAdd
    }
    // Only show the wallet header in adding new mode when there is a wallet header to show
    private var shouldShowWalletHeader: Bool {
        switch mode {
        case .addingNew:
            return shouldUseLinkOnlyWalletHeader
        case .selectingSaved:
            return false
        }
    }
    private(set) var error: Error?
    private(set) var isDismissable: Bool = true

    // MARK: - Private Properties
    enum Mode {
        case selectingSaved
        case addingNew
    }
    private var mode: Mode
    private let isApplePayEnabled: Bool
    private let isLinkEnabled: Bool
    private let couldShowLinkInHeader: Bool
    private var isHackyLinkButtonSelected: Bool = false
    var linkConfirmOption: PaymentSheet.LinkConfirmOption?

    var formConfirmParamsForCancellationRestoration: IntentConfirmParams? {
        if isHackyLinkButtonSelected {
            // Preserve the completed form behind the accepted Link header selection in case
            // cancellation later requires this controller to be rebuilt.
            return addPaymentMethodViewController.paymentOption?
                .formConfirmParamsForCancellationRestoration
        }
        return selectedPaymentOption?.formConfirmParamsForCancellationRestoration
    }

    // MARK: - Views
    private let addPaymentMethodViewController: AddPaymentMethodViewController
    let savedPaymentOptionsViewController: SavedPaymentOptionsViewController
    private lazy var headerLabel: UILabel = {
        return PaymentSheetUI.makeHeaderLabel(appearance: configuration.appearance)
    }()
    private lazy var paymentContainerView: DynamicHeightContainerView = {
        return DynamicHeightContainerView()
    }()
    private lazy var errorLabel: UILabel = {
        return ElementsUI.makeErrorLabel(theme: configuration.appearance.asElementsTheme)
    }()
    private lazy var confirmButton: ConfirmButton = {
        let button = ConfirmButton(
            callToAction: callToAction,
            appearance: configuration.appearance,
            didTap: { [weak self] in
                self?.didTapContinueButton()
            }
        )
        return button
    }()

    private var callToAction: ConfirmButton.CallToActionType {
        // The native sheet drops the padlock: the system sheet already presents the payment as a trusted,
        // system-owned surface.
        let showsLock = !usesNativeSheetStyling
        if let customCtaLabel = configuration.primaryButtonLabel {
            switch mode {
            case .selectingSaved:
                return showsLock ? .customWithLock(title: customCtaLabel) : .custom(title: customCtaLabel)
            case .addingNew:
                return .custom(title: customCtaLabel)
            }
        }

        switch mode {
        case .selectingSaved:
            return showsLock ? .customWithLock(title: String.Localized.continue) : .continue
        case .addingNew:
            return .continue
        }
    }

    private lazy var bottomNoticeTextField: UITextView = {
        return ElementsUI.makeNoticeTextField(theme: configuration.appearance.asElementsTheme)
    }()

    private typealias WalletHeaderView = PaymentSheetViewController.WalletHeaderView
    private lazy var walletHeader: WalletHeaderView = {
        var walletOptions: WalletHeaderView.WalletOptions = couldShowLinkInHeader ? [.link] : []

        let header = WalletHeaderView(
            options: walletOptions,
            appearance: configuration.appearance,
            applePayButtonType: configuration.applePay?.buttonType ?? .plain,
            linkBrand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account),
            linkBrandProvider: { [configuration, elementsSession] in
                configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
            },
            isPaymentIntent: intent.isPaymentIntent,
            delegate: self
        )
        return header
    }()

    // MARK: - Init

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(
        configuration: PaymentSheet.Configuration,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        loadResult: PaymentSheetLoader.LoadResult,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        checkout: CheckoutSessionUpdater? = nil,
        initialState: FlowControllerViewControllerInitialState = .preservingFormInput(from: nil)
    ) {
        let previousConfirmParams = initialState.previousCustomerInputForHorizontalController

        self.loadResult = loadResult
        self.intent = loadResult.intent
        self.elementsSession = loadResult.elementsSession
        self.checkout = checkout
        self.isApplePayEnabled = PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration)
        self.isLinkEnabled = PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration)
        self.couldShowLinkInHeader = isLinkEnabled && !isApplePayEnabled
        self.configuration = configuration
        self.nativeSheetPresentation = nativeSheetPresentation
        self.analyticsHelper = analyticsHelper

        // Restore completed form input from the selected initialization policy.
        // Caveats:
        // - Only payment method details (including checkbox state) and billing details are restored
        // - Only restored if the previous input resulted in a completed form i.e. partial or invalid input is still discarded

        // Default to saved payment selection mode, as long as we aren't restoring a customer's previous new payment method input
        // and they have saved PMs or Apple Pay or Link is enabled
        self.mode = (previousConfirmParams == nil) && (loadResult.savedPaymentMethods.count > 0 || isApplePayEnabled || isLinkEnabled)
                ? .selectingSaved
                : .addingNew

        self.savedPaymentOptionsViewController = SavedPaymentOptionsViewController(
            savedPaymentMethods: loadResult.savedPaymentMethods,
            configuration: .init(
                customerID: loadResult.customerProvider.customerID,
                showApplePay: isApplePayEnabled,
                showLink: isLinkEnabled,
                linkBrand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account),
                removeSavedPaymentMethodMessage: configuration.removeSavedPaymentMethodMessage,
                merchantDisplayName: configuration.merchantDisplayName,
                isCVCRecollectionEnabled: false,
                allowsRemovalOfLastSavedPaymentMethod: elementsSession.paymentMethodRemoveLast(configuration: configuration),
                allowsRemovalOfPaymentMethods: loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: elementsSession),
                allowsSetAsDefaultPM: elementsSession.paymentMethodSetAsDefaultForPaymentSheet,
                allowsUpdatePaymentMethod: loadResult.customerProvider.allowsPaymentMethodUpdate(elementsSession: elementsSession)
            ),
            paymentSheetConfiguration: configuration,
            appearance: configuration.appearance,
            elementsSession: elementsSession,
            cbcEligible: elementsSession.isCardBrandChoiceEligible,
            analyticsHelper: analyticsHelper,
            linkBrandProvider: { [configuration, elementsSession] in
                configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
            }
        )
        self.addPaymentMethodViewController = AddPaymentMethodViewController(
            intent: intent,
            elementsSession: elementsSession,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            paymentMethodOrientation: loadResult.paymentMethodOrientation,
            previousCustomerInput: previousConfirmParams, // Restore the customer's previous new payment method input
            paymentMethodTypes: loadResult.paymentMethodTypes,
            formCache: formCache,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts
        )
        super.init(nibName: nil, bundle: nil)

        // The carousel derives its initial selection from customer/server defaults. Cancellation
        // restoration is authoritative, so apply it after the carousel has been constructed.
        if case let .restoringAfterCancellation(selection) = initialState,
           let paymentOptionToRestore = selection.paymentOption {
            savedPaymentOptionsViewController.setSelectionForCancellationRestoration(
                to: paymentOptionToRestore
            )
            if case let .link(linkConfirmOption) = paymentOptionToRestore {
                switch linkConfirmOption {
                case .wallet where isLinkEnabled:
                    if shouldUseLinkOnlyWalletHeader {
                        // Link renders in the wallet header on the 'adding new' screen instead of the carousel
                        mode = .addingNew
                        isHackyLinkButtonSelected = true
                    }
                case .wallet:
                    // Link is no longer available. Keep the carousel's available fallback.
                    break
                case .signUp, .withPaymentMethod, .withPaymentDetails:
                    // The carousel only knows that Link is selected; retain the exact option.
                    self.linkConfirmOption = linkConfirmOption
                }
            }
        }
        self.savedPaymentOptionsViewController.delegate = self
        self.addPaymentMethodViewController.delegate = self
        if shouldUseLinkOnlyWalletHeader {
            switch initialState.paymentOption {
            case .link(.wallet):
                mode = .addingNew
                isHackyLinkButtonSelected = true
            case nil where loadResult.preselectLink || Self.customerDefaultIsLink(customerProvider: loadResult.customerProvider, elementsSession: elementsSession):
                mode = .addingNew
                isHackyLinkButtonSelected = true
            default:
                break
            }
        }
    }

    private static func customerDefaultIsLink(
        customerProvider: CustomerProvider,
        elementsSession: STPElementsSession
    ) -> Bool {
        return CustomerPaymentOption.selectedPaymentMethod(
            for: customerProvider.customerID,
            elementsSession: elementsSession,
            surface: .paymentSheet
        ) == .link
    }

    // MARK: - UIViewController Methods

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = configuration.appearance.colors.background
        configuration.style.configure(self)

        // One stack view contains all our subviews
        let stackView = UIStackView(arrangedSubviews: [
            headerLabel,
            walletHeader,
            paymentContainerView,
            errorLabel,
            confirmButton,
            bottomNoticeTextField,
        ])
        stackView.bringSubviewToFront(headerLabel)
        stackView.directionalLayoutMargins = configuration.appearance.topFormInsets
        // Form padding is explicit; safe-area adjustments can create a layout loop for small bottom insets.
        stackView.insetsLayoutMarginsFromSafeArea = false
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.spacing = PaymentSheetUI.defaultPadding
        stackView.axis = .vertical
        [stackView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        // Hack: Payment container needs to extend to the edges, so we'll 'cancel out' the layout margins with negative padding
        paymentContainerView.directionalLayoutMargins = .insets(
            leading: -configuration.appearance.formInsets.leading,
            trailing: -configuration.appearance.formInsets.trailing
        )

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: view.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stackView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor, constant: -configuration.appearance.formInsets.bottom),
        ])

        // Automatically switch into adding-new mode when showing Link wallet, there are no SPMs/Apple Pay in that case.
        if shouldUseLinkOnlyWalletHeader {
            mode = .addingNew
        }

        updateUI()
    }

    private var canPresentLinkOnWalletButton: Bool {
        elementsSession.enableFlowControllerRUX(for: configuration)
    }

    private func presentLink() {
        presentNativeLink(
            selectedPaymentDetailsID: selectedPaymentOption?.currentLinkPaymentMethod,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            nativeSheetPresentation: nativeSheetPresentation,
            intent: intent,
            elementsSession: elementsSession,
            analyticsHelper: analyticsHelper
        ) { [weak self] confirmOption, shouldReturnToPaymentSheet, _ in
            guard let self else { return }
            self.linkConfirmOption = confirmOption

            // A Link payment method was selected — report it and close the FlowController sheet.
            // For Checkout, sync its billing address first so tax reflects it.
            guard confirmOption == nil else {
                self.syncCheckoutBillingThenClose()
                return
            }

            // The user left Link without selecting it (e.g. tapped "Continue another way") or dismissed the
            // Link sheet. PayWithNativeLinkController re-presents this sheet automatically, so we must NOT
            // close the flow here. Clear a lingering Link selection so Link doesn't stay selected after the
            // user chose to pay another way (matches presentNativeLinkInPlaceOfFlowController).
            if shouldReturnToPaymentSheet,
               case .link(let option) = self.selectedPaymentOption,
               case .wallet = option {
                self.clearSelection()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        analyticsHelper.logShow(showingSavedPMList: mode == .selectingSaved)
    }

    // MARK: - Private Methods

    private func configureNavBar() {
        navigationBar.setStyle(
            {
                switch mode {
                case .selectingSaved:
                    if self.savedPaymentOptionsViewController.canEditPaymentMethods {
                        self.configureEditSavedPaymentMethodsButton()
                        return .close(showAdditionalButton: true)
                    } else {
                        self.navigationBar.additionalButton.removeTarget(
                            self, action: #selector(didSelectEditSavedPaymentMethodsButton),
                            for: .touchUpInside)
                        return .close(showAdditionalButton: false)
                    }
                case .addingNew:
                    self.navigationBar.additionalButton.removeTarget(
                        self, action: #selector(didSelectEditSavedPaymentMethodsButton),
                        for: .touchUpInside)
                    return savedPaymentOptionsViewController.hasPaymentOptions
                        ? .back(showAdditionalButton: false) : .close(showAdditionalButton: false)
                }
            }())
    }

    // state -> view
    private func updateUI() {
        configureNavBar()

        // Content header
        walletHeader.isHidden = !shouldShowWalletHeader
        walletHeader.showsCardPaymentMessage = (addPaymentMethodViewController.paymentMethodTypes == [.stripe(.card)])
        if usesNativeSheetStyling {
            // Editing saved payment methods disables Continue. The wallet buttons choose a payment method
            // too, so they dim with it instead of staying live while the customer is deleting a card.
            // Native sheet only; the legacy sheet keeps its existing behaviour.
            walletHeader.isEnabled = !savedPaymentOptionsViewController.isRemovingPaymentMethods
        }
        headerLabel.isHidden = shouldShowWalletHeader

        switch mode {
        case .selectingSaved:
            headerLabel.text = .Localized.select_your_payment_method
        case .addingNew:
            if addPaymentMethodViewController.paymentMethodTypes == [.stripe(.card)] {
                headerLabel.text = STPLocalizedString("Add a card", "Title shown above a card entry form")
            } else {
                headerLabel.text = STPLocalizedString("Choose a payment method", "TODO")
            }
        }
        // The native sheet publishes the screen's title in its navigation bar, which the system centers and
        // iPhone Duo can move into the side strip, so the content doesn't repeat it. The title is published
        // even when the wallet header replaces the visible heading, which is what VoiceOver lands on first.
        navigationBar.screenTitle = screenTitle
        if usesNativeSheetStyling {
            headerLabel.isHidden = true
        }

        // Content
        let targetViewController: UIViewController = {
            switch mode {
            case .selectingSaved:
                return savedPaymentOptionsViewController
            case .addingNew:
                return addPaymentMethodViewController
            }
        }()
        switchContentIfNecessary(
            to: targetViewController,
            containerView: paymentContainerView
        )

        // Error
        errorLabel.text = error?.localizedDescription
        UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
            self.errorLabel.setHiddenIfNecessary(self.error == nil)
        }

        // Buy button
        updateButton()

        // Notice
        updateBottomNotice()
    }

    func updateButton() {
        switch mode {
        case .selectingSaved:
            if selectedPaymentMethodType?.requiresMandateDisplayForSavedSelection ?? false {
                if confirmButton.isHidden {
                    confirmButton.alpha = 0
                    confirmButton.setHiddenIfNecessary(false)
                    UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
                        self.confirmButton.alpha = 1
                        self.view.layoutIfNeeded()
                    }
                }
                confirmButton.update(status: savedPaymentOptionsViewController.isRemovingPaymentMethods ? .disabled : .enabled, callToAction: callToAction, animated: true)
            } else {
                if !confirmButton.isHidden {
                    UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
                        // We're selecting a saved PM without a mandate, there's no 'Add' button
                        self.confirmButton.alpha = 0
                        self.confirmButton.setHiddenIfNecessary(true)
                        self.view.layoutIfNeeded()
                    }
                }
            }

        case .addingNew:
            // Configure add button
            if confirmButton.isHidden {
                confirmButton.alpha = 0
                confirmButton.setHiddenIfNecessary(false)
                UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
                    self.confirmButton.alpha = 1
                    self.view.layoutIfNeeded()
                }
            }
            var confirmButtonStatus: ConfirmButton.Status = {
                if addPaymentMethodViewController.paymentOption == nil {
                    // We don't have valid payment method params yet
                    return .disabled
                } else {
                    return .enabled
                }
            }()

            var callToAction: ConfirmButton.CallToActionType = callToAction
            if let overridePrimaryButtonState = addPaymentMethodViewController.overridePrimaryButtonState {
                callToAction = overridePrimaryButtonState.ctaType
                confirmButtonStatus = overridePrimaryButtonState.enabled ? .enabled : .disabled
            }

            confirmButton.update(
                status: confirmButtonStatus,
                callToAction: callToAction,
                animated: true
            )
        }
    }

    func updateBottomNotice() {
        switch mode {
        case .selectingSaved:
            if selectedPaymentMethodType?.requiresMandateDisplayForSavedSelection ?? false {
                self.bottomNoticeTextField.attributedText = savedPaymentOptionsViewController.bottomNoticeAttributedString // TODO remove probably?
            } else {
                self.bottomNoticeTextField.attributedText = nil
            }
        case .addingNew:
            self.bottomNoticeTextField.attributedText = addPaymentMethodViewController.bottomNoticeAttributedString
        }
        UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
            self.bottomNoticeTextField.setHiddenIfNecessary(self.bottomNoticeTextField.attributedText?.length == 0)
        }
    }

    func clearSelection() {
        savedPaymentOptionsViewController.unselectPaymentMethod()
        updateButton()
    }

    func clearErrorForReuseAfterCancellation() {
        error = nil
        updateUI()
    }

    @objc
    private func didTapContinueButton() {
        // The user is continuing with an LPM, so we un-select Link
        isHackyLinkButtonSelected = false

        switch mode {
        case .selectingSaved:
            if let selectedPaymentOption {
                analyticsHelper.logConfirmButtonTapped(paymentOption: selectedPaymentOption)
            } else {
                stpAssertionFailure("didTapContinueButton called w/o a payment option")
            }
            syncCheckoutBillingThenClose()
        case .addingNew:
            // If the form has overridden the primary button (e.g. to initiate bank linking),
            // hand control to the form before checking selectedPaymentOption — it will be nil
            // until the bank linking flow completes.
            if addPaymentMethodViewController.overridePrimaryButtonState != nil {
                addPaymentMethodViewController.didTapCallToActionButton(from: self)
            } else {
                if let selectedPaymentOption {
                    analyticsHelper.logConfirmButtonTapped(paymentOption: selectedPaymentOption)
                } else {
                    stpAssertionFailure("didTapContinueButton called w/o a payment option")
                }
                addPaymentMethodViewController.logBillingAddressCompletionIfNeeded()
                syncCheckoutBillingThenClose()
            }
        }
    }

    /// Syncs billing address to the checkout session, then closes the sheet.
    /// If the sync fails, stays on the sheet and shows the error instead.
    private func syncCheckoutBillingThenClose() {
        guard let checkout,
              let paymentOption = selectedPaymentOption else {
            flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            return
        }

        view.endEditing(true)
        error = nil
        confirmButton.update(status: .processing, animated: true)
        setUserInteraction(enabled: false)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await checkout.syncBillingAddress(from: paymentOption.checkoutBillingDetails)
            } catch {
                self.error = error
            }
            self.setUserInteraction(enabled: true)
            self.updateUI()
            if self.error == nil {
                self.flowControllerDelegate?.flowControllerViewControllerShouldClose(
                    self,
                    didCancel: false
                )
            }
        }
    }

    /// Enables or disables all interaction with the sheet, including drag/tap-to-dismiss.
    private func setUserInteraction(enabled: Bool) {
        isDismissable = enabled
        sendEventToSubviews(enabled ? .shouldEnableUserInteraction : .shouldDisableUserInteraction, from: view)
        view.isUserInteractionEnabled = enabled
        navigationBar.isUserInteractionEnabled = enabled
    }

    func didDismiss(didCancel: Bool) {
        // If the customer was adding a new payment method and it's incomplete/invalid, return to the saved PM screen
        flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: didCancel)
        if savedPaymentOptionsViewController.isRemovingPaymentMethods {
            savedPaymentOptionsViewController.isRemovingPaymentMethods = false
            configureEditSavedPaymentMethodsButton()
            updateUI()
        }
    }
}

// MARK: - BottomSheetContentViewController
/// :nodoc:
extension PaymentSheetFlowControllerViewController: BottomSheetContentViewController {
    var allowsDragToDismiss: Bool {
        return isDismissable
    }

    func didTapOrSwipeToDismiss() {
        if isDismissable {
            didDismiss(didCancel: true)
        }
    }

    var requiresFullScreen: Bool {
        return false
    }
}

// MARK: - SavedPaymentOptionsViewControllerDelegate
/// :nodoc:
extension PaymentSheetFlowControllerViewController: SavedPaymentOptionsViewControllerDelegate {
    enum PaymentSheetFlowControllerViewControllerError: Error {
        case didUpdateSelectionWithInvalidMode
        case sheetNavigationBarDidBack
    }

    func didUpdate(_ viewController: SavedPaymentOptionsViewController) {
        // no-op
    }
    func didSelectUpdateCardBrand(viewController: SavedPaymentOptionsViewController,
                                  paymentMethodSelection: SavedPaymentOptionsViewController.Selection,
                                  updateParams: STPPaymentMethodUpdateParams) async throws -> STPPaymentMethod {
        guard case .saved(let paymentMethod) = paymentMethodSelection else {
            throw PaymentSheetError.unknown(debugDescription: "Failed to read payment method from payment method selection")
        }

        return try await loadResult.customerProvider.update(
            paymentMethod: paymentMethod,
            with: updateParams,
            elementsSession: elementsSession,
            apiClient: configuration.apiClient,
            checkoutSavedPaymentMethodUpdater: checkout
        )
    }

    func didSelectUpdateDefault(viewController: SavedPaymentOptionsViewController,
                                paymentMethodSelection: SavedPaymentOptionsViewController.Selection) async throws -> STPCustomer {
        guard case .saved(let paymentMethod) = paymentMethodSelection else {
            throw PaymentSheetError.unknown(debugDescription: "Failed to read payment method from payment method selection")
        }

        return try await loadResult.customerProvider.setAsDefaultPaymentMethod(
            paymentMethod.stripeId,
            elementsSession: elementsSession,
            apiClient: configuration.apiClient
        )
    }

    func didUpdateSelection(
        viewController: SavedPaymentOptionsViewController,
        paymentMethodSelection: SavedPaymentOptionsViewController.Selection,
        previousSelection: SavedPaymentOptionsViewController.SelectionSnapshot
    ) {
        analyticsHelper.logSavedPMScreenOptionSelected(option: paymentMethodSelection)
        guard case Mode.selectingSaved = mode else {
            let errorAnalytic = ErrorAnalytic(event: .unexpectedFlowControllerViewControllerError,
                                              error: PaymentSheetFlowControllerViewControllerError.didUpdateSelectionWithInvalidMode,
                                              additionalNonPIIParams: [:])
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            stpAssertionFailure()
            return
        }
        switch paymentMethodSelection {
        case .add:
            mode = .addingNew
            error = nil // Clear any errors
            updateUI()
        case .saved(let paymentMethod):
            error = nil
            guard isDismissable,
                  !(selectedPaymentMethodType?.requiresMandateDisplayForSavedSelection ?? false) else {
                updateUI()
                return
            }
            if let checkout {
                syncCheckoutBillingThenClose(
                    checkoutBillingAddressUpdater: checkout,
                    billingDetails: paymentMethod.billingDetails,
                    previousSelection: previousSelection
                )
            } else {
                updateUI()
                flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            }
        case .applePay:
            error = nil
            updateUI()
            if isDismissable {
                flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            }
        case .link:
            error = nil
            updateUI()
            guard isDismissable else { return }
            if canPresentLinkOnWalletButton {
                // RUX: present the native Link sheet in place (matches the wallet-header path),
                // then close the FlowController sheet from presentLink()'s completion.
                presentLink()
            } else {
                // Legacy: report Link (.wallet) as the selection and let the merchant confirm later.
                flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            }
        }
    }

    /// Syncs Checkout billing before accepting a saved-method tap.
    private func syncCheckoutBillingThenClose(
        checkoutBillingAddressUpdater: CheckoutSessionBillingAddressUpdater,
        billingDetails: STPPaymentMethodBillingDetails?,
        previousSelection: SavedPaymentOptionsViewController.SelectionSnapshot
    ) {
        error = nil
        updateUI()
        savedPaymentOptionsViewController.setSelectedCellLoading(true)
        setUserInteraction(enabled: false)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await checkoutBillingAddressUpdater.syncBillingAddress(from: billingDetails)
            } catch {
                self.savedPaymentOptionsViewController.setSelectedCellLoading(false)
                self.savedPaymentOptionsViewController.restoreSelection(previousSelection)
                self.error = error
                self.setUserInteraction(enabled: true)
                self.updateUI()
                return
            }

            self.savedPaymentOptionsViewController.setSelectedCellLoading(false)
            self.setUserInteraction(enabled: true)
            self.updateUI()
            self.flowControllerDelegate?.flowControllerViewControllerShouldClose(
                self,
                didCancel: false
            )
        }
    }

    func didSelectRemove(
        viewController: SavedPaymentOptionsViewController,
        paymentMethodSelection: SavedPaymentOptionsViewController.Selection
    ) {
        guard case .saved(let paymentMethod) = paymentMethodSelection else {
            return
        }

        loadResult.customerProvider.detach(
            paymentMethod: paymentMethod,
            elementsSession: elementsSession,
            apiClient: configuration.apiClient,
            checkoutSavedPaymentMethodUpdater: checkout
        )
        analyticsHelper.logSavedPaymentMethodRemoved(paymentMethod: paymentMethod)

        if !savedPaymentOptionsViewController.canEditPaymentMethods {
            savedPaymentOptionsViewController.isRemovingPaymentMethods = false
        }

        // If there are no more options in the saved screen, switch to the "add" screen
        if !savedPaymentOptionsViewController.hasPaymentOptions {
            error = nil  // Clear any errors
            mode = .addingNew // Switch to the "Add" screen
        }
        updateUI()
    }

    func shouldCloseSheet(_ viewController: SavedPaymentOptionsViewController) {
        if isDismissable {
            didDismiss(didCancel: true)
        }
    }

    // MARK: Helpers
    func configureEditSavedPaymentMethodsButton() {
        navigationBar.configureEditButton(isEditingPaymentMethods: savedPaymentOptionsViewController.isRemovingPaymentMethods)
        navigationBar.additionalButton.addTarget(
            self, action: #selector(didSelectEditSavedPaymentMethodsButton), for: .touchUpInside)
    }

    @objc
    func didSelectEditSavedPaymentMethodsButton() {
        savedPaymentOptionsViewController.isRemovingPaymentMethods.toggle()
        configureEditSavedPaymentMethodsButton()
        updateUI()
    }
}

// MARK: - AddPaymentMethodViewControllerDelegate
/// :nodoc:
extension PaymentSheetFlowControllerViewController: AddPaymentMethodViewControllerDelegate {
    func getWalletHeaders() -> [String] {
        return shouldUseLinkOnlyWalletHeader ? ["link"] : []
    }

    func didUpdate(_ viewController: AddPaymentMethodViewController) {
        error = nil  // clear error
        updateUI()
        if viewController.paymentOption != nil {
            analyticsHelper.logFormCompleted(paymentMethodTypeIdentifier: viewController.selectedPaymentMethodType.identifier)
        }
    }

    func updateErrorLabel(for error: Error?) {
        // no-op: No current use case for this
    }
}
// MARK: - SheetNavigationBarDelegate
/// :nodoc:
extension PaymentSheetFlowControllerViewController: SheetNavigationBarDelegate {
    func sheetNavigationBarDidClose(_ sheetNavigationBar: SheetNavigationBar) {
        didDismiss(didCancel: true)
    }

    func sheetNavigationBarDidBack(_ sheetNavigationBar: SheetNavigationBar) {
        // This is quite hardcoded. Could make some generic "previous mode" or "previous VC" that we always go back to
        switch mode {
        case .addingNew:
            error = nil
            mode = .selectingSaved
            updateUI()
        default:
            let errorAnalytic = ErrorAnalytic(event: .unexpectedFlowControllerViewControllerError,
                                              error: PaymentSheetFlowControllerViewControllerError.sheetNavigationBarDidBack,
                                              additionalNonPIIParams: [:])
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            stpAssertionFailure()
        }
    }
}

// MARK: - PaymentSheetPaymentMethodType Helpers
extension PaymentSheet.PaymentMethodType {
    var requiresMandateDisplayForSavedSelection: Bool {
        return self == .stripe(.USBankAccount) || self == .stripe(.SEPADebit)
    }
}

extension PaymentSheetFlowControllerViewController: WalletHeaderViewDelegate {
    func walletHeaderViewApplePayButtonTapped(_ header: PaymentSheetViewController.WalletHeaderView) {
        assertionFailure("Should never show Apple Pay in FlowController")
    }

    func walletHeaderViewPayWithLinkTapped(_ header: PaymentSheetViewController.WalletHeaderView) {
        // Link should be the selected payment option, as the Link header button is only available here.
        mode = .addingNew

        if canPresentLinkOnWalletButton {
            presentLink()
        } else {
            didDismiss(didCancel: false)
            isHackyLinkButtonSelected = true
        }

        updateUI()
    }
}
