//
//  PaymentSheetViewController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 9/12/20.
//  Copyright © 2020 Stripe, Inc. All rights reserved.
//

import Foundation
import PassKit
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// For internal SDK use only
@objc(STP_Internal_PaymentSheetViewController)
class PaymentSheetViewController: UIViewController, PaymentSheetViewControllerProtocol {
    enum PaymentSheetViewControllerError: Error {
        case addingNewNoPaymentOptionOnBuyButtonTap
        case selectingSavedNoPaymentOptionOnBuyButtonTap
        case sheetNavigationBarDidBack
    }

    // MARK: - Read-only Properties
    var savedPaymentMethods: [STPPaymentMethod] {
        return savedPaymentOptionsViewController.savedPaymentMethods
    }
    let isApplePayEnabled: Bool
    let configuration: PaymentSheet.Configuration
    private let nativeSheetPresentation: SheetImplementationResolver?

    /// Whether this flow resolved to the native sheet. The one gate for this screen's styling and layout:
    /// every host passes a resolver, and content built without one (tests) stays on the legacy sheet.
    private var usesNativeSheetStyling: Bool {
        nativeSheetPresentation?.usesNativeSheet ?? false
    }

    let isLinkEnabled: Bool
    let isCVCRecollectionEnabled: Bool

    var isWalletEnabled: Bool {
        return isApplePayEnabled || isLinkEnabled
    }

    var shouldShowWalletHeader: Bool {
        switch mode {
        case .addingNew:
            return isWalletEnabled
        case .selectingSaved:
            return isLinkEnabled || isApplePayEnabled
        }
    }
    let intent: Intent
    let elementsSession: STPElementsSession
    let loadResult: PaymentSheetLoader.LoadResult
    let formCache: PaymentMethodFormCache = .init()
    let analyticsHelper: PaymentSheetAnalyticsHelper

    // MARK: - Writable Properties
    weak var delegate: PaymentSheetViewControllerDelegate?
    enum Mode {
        case selectingSaved
        case addingNew
    }
    private var mode: Mode
    private(set) var error: Error?
    private var isPaymentInFlight: Bool = false
    private var isReloading: Bool = false
    private var isBusy: Bool { isPaymentInFlight || isReloading }
    private(set) var isDismissable: Bool = true

    // MARK: - Views

    private let addPaymentMethodViewController: AddPaymentMethodViewController

    private let savedPaymentOptionsViewController: SavedPaymentOptionsViewController
    internal lazy var navigationBar: SheetNavigationBar = {
        let navBar = SheetNavigationBar(
            appearance: configuration.appearance
        )
        navBar.delegate = self
        return navBar
    }()
    private lazy var walletHeader: WalletHeaderView = {
        var walletOptions: WalletHeaderView.WalletOptions = []

        if isApplePayEnabled {
            walletOptions.insert(.applePay)
        }

        if isLinkEnabled {
            walletOptions.insert(.link)
        }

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
    private lazy var headerLabel: UILabel = {
        return PaymentSheetUI.makeHeaderLabel(appearance: configuration.appearance)
    }()
    private lazy var paymentContainerView: DynamicHeightContainerView = {
        return DynamicHeightContainerView()
    }()
    private lazy var errorLabel: UILabel = {
        return ElementsUI.makeErrorLabel(theme: configuration.appearance.asElementsTheme)
    }()
    private lazy var bottomNoticeTextField: UITextView = {
        return ElementsUI.makeNoticeTextField(theme: configuration.appearance.asElementsTheme)
    }()
    /// Whether the primary button shows a padlock. The native sheet drops it: the system sheet already
    /// presents the payment as a trusted, system-owned surface.
    private var showsLockOnPrimaryButton: Bool { !usesNativeSheetStyling }

    private lazy var buyButton: ConfirmButton = {
        let callToAction: ConfirmButton.CallToActionType = {
            if let customCtaLabel = configuration.primaryButtonLabel {
                return showsLockOnPrimaryButton ? .customWithLock(title: customCtaLabel) : .custom(title: customCtaLabel)
            }

            return .makeDefaultType(intent: intent, withLock: showsLockOnPrimaryButton)
        }()

        let button = ConfirmButton(
            callToAction: callToAction,
            appearance: configuration.appearance,
            didTap: { [weak self] in
                self?.didTapBuyButton()
            }
        )
        return button
    }()

    /// The native sheet pins the primary button above the keyboard, outside this view's scrolling content,
    /// the same way `PaymentSheetVerticalViewController` does.
    /// - Note: Pinned, the button no longer inherits this view's `isUserInteractionEnabled`. Its own status
    /// is what stops a second tap: every path that disables the view also makes it `.processing`, which
    /// `ConfirmButton.update(status:callToAction:animated:)` turns into `isUserInteractionEnabled = false`.
    private lazy var pinsPrimaryButton = usesNativeSheetStyling

    var pinnedFooterView: UIView? {
        pinsPrimaryButton ? buyButton : nil
    }

    // MARK: - Init

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(
        configuration: PaymentSheet.Configuration,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        loadResult: PaymentSheetLoader.LoadResult,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        delegate: PaymentSheetViewControllerDelegate,
        previousPaymentOption: PaymentOption? = nil
    ) {
        // Only call loadResult.intent.cvcRecollectionEnabled once per load
        let isCVCRecollectionEnabled = loadResult.intent.cvcRecollectionEnabled

        self.nativeSheetPresentation = nativeSheetPresentation
        self.loadResult = loadResult
        self.intent = loadResult.intent
        self.elementsSession = loadResult.elementsSession
        self.configuration = configuration
        self.isApplePayEnabled = PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration)
        self.isLinkEnabled = PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration)
        self.isCVCRecollectionEnabled = isCVCRecollectionEnabled
        self.delegate = delegate
        self.savedPaymentOptionsViewController = SavedPaymentOptionsViewController(
            savedPaymentMethods: loadResult.savedPaymentMethods,
            configuration: .init(
                customerID: loadResult.customerProvider.customerID,
                showApplePay: false,
                showLink: false,
                linkBrand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account),
                removeSavedPaymentMethodMessage: configuration.removeSavedPaymentMethodMessage,
                merchantDisplayName: configuration.merchantDisplayName,
                isCVCRecollectionEnabled: isCVCRecollectionEnabled,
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

        // Restore the customer's previous payment method.
        // For saved PMs, this happens naturally, so we just need to handle new payment methods.
        let previousConfirmParams = previousPaymentOption?.newConfirmParams

        if previousConfirmParams != nil {
            self.mode = .addingNew
        } else if loadResult.savedPaymentMethods.isEmpty {
            self.mode = .addingNew
        } else {
            self.mode = .selectingSaved
        }

        self.addPaymentMethodViewController = AddPaymentMethodViewController(
            intent: loadResult.intent,
            elementsSession: loadResult.elementsSession,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            paymentMethodOrientation: loadResult.paymentMethodOrientation,
            previousCustomerInput: previousConfirmParams,
            paymentMethodTypes: loadResult.paymentMethodTypes,
            formCache: formCache,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts
        )
        self.analyticsHelper = analyticsHelper

        super.init(nibName: nil, bundle: nil)
        self.configuration.style.configure(self)
        self.savedPaymentOptionsViewController.delegate = self
        self.addPaymentMethodViewController.delegate = self
        // TODO: This self.view call should be moved to viewDidLoad
        self.view.backgroundColor = configuration.appearance.colors.background
    }

    // MARK: UIViewController Methods

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = configuration.appearance.colors.background

        // One stack view contains all our subviews. The sheet's footer holds the pinned button instead.
        let arrangedSubviews: [UIView] = [
            headerLabel, walletHeader, paymentContainerView, errorLabel,
        ] + (pinsPrimaryButton ? [] : [buyButton]) + [bottomNoticeTextField]
        let stackView = UIStackView(arrangedSubviews: arrangedSubviews)
        stackView.directionalLayoutMargins = configuration.appearance.topFormInsets
        // Form padding is explicit; safe-area adjustments can create a layout loop for small bottom insets.
        stackView.insetsLayoutMarginsFromSafeArea = false
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.spacing = PaymentSheetUI.defaultPadding
        stackView.axis = .vertical
        stackView.bringSubviewToFront(headerLabel)
        stackView.setCustomSpacing(32, after: paymentContainerView)
        if !pinsPrimaryButton {
            stackView.setCustomSpacing(0, after: buyButton)
        }

        // Hack: Payment container needs to extend to the edges, so we'll 'cancel out' the layout margins with negative padding
        paymentContainerView.directionalLayoutMargins = .insets(
            leading: -configuration.appearance.formInsets.leading,
            trailing: -configuration.appearance.formInsets.trailing
        )

        [stackView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: view.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stackView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor,
                constant: -configuration.appearance.formInsets.bottom
            ),
        ])

        updateUI(animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        analyticsHelper.logShow(showingSavedPMList: mode == .selectingSaved)
    }

    func set(error: Error?) {
        self.error = error
        self.errorLabel.text = error?.nonGenericDescription
        UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
            self.errorLabel.setHiddenIfNecessary(self.error == nil)
        }
    }

    // MARK: Private Methods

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
                            self,
                            action: #selector(didSelectEditSavedPaymentMethodsButton),
                            for: .touchUpInside
                        )
                        return .close(showAdditionalButton: false)
                    }
                case .addingNew:
                    self.navigationBar.additionalButton.removeTarget(
                        self,
                        action: #selector(didSelectEditSavedPaymentMethodsButton),
                        for: .touchUpInside
                    )
                    return !savedPaymentOptionsViewController.hasPaymentOptions ? .close(showAdditionalButton: false) : .back(showAdditionalButton: false)
                }
            }()
        )

    }

    // state -> view
    private func updateUI(animated: Bool = true) {
        // Disable interaction if necessary
        let shouldEnableUserInteraction = !isBusy
        if shouldEnableUserInteraction != view.isUserInteractionEnabled {
            sendEventToSubviews(
                shouldEnableUserInteraction ? .shouldEnableUserInteraction : .shouldDisableUserInteraction,
                from: view
            )
        }
        view.isUserInteractionEnabled = shouldEnableUserInteraction
        isDismissable = !isPaymentInFlight
        navigationBar.isUserInteractionEnabled = shouldEnableUserInteraction

        // Update our views (starting from the top of the screen):
        configureNavBar()

        // Content header
        walletHeader.isHidden = !shouldShowWalletHeader
        walletHeader.showsCardPaymentMessage = (addPaymentMethodViewController.paymentMethodTypes == [.stripe(.card)])
        updateWalletHeaderEnabled()

        switch mode {
        case .addingNew:
            headerLabel.isHidden = isWalletEnabled
            headerLabel.text = configuration.addCardHeaderText ?? STPLocalizedString(
                "Add your payment information",
                "Title shown above a form where the customer can enter payment information like credit card details, email, billing address, etc."
            )
        case .selectingSaved:
            headerLabel.isHidden = shouldShowWalletHeader
            headerLabel.text = .Localized.select_your_payment_method
        }
        // The native sheet publishes the screen's title in its navigation bar, which the system centers and
        // iPhone Duo can move into the side strip, so the content doesn't repeat it. The title is published
        // even when the wallet header replaces the visible heading, which is what VoiceOver lands on first.
        navigationBar.screenTitle = screenTitle
        if usesNativeSheetStyling {
            headerLabel.isHidden = true
        }

        // Content
        switchContentIfNecessary(
            to: mode == .selectingSaved
                ? savedPaymentOptionsViewController : addPaymentMethodViewController,
            containerView: paymentContainerView
        )

        // Error
        errorLabel.text = error?.nonGenericDescription
        UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
            self.errorLabel.setHiddenIfNecessary(self.error == nil)
        }

        // Buy button
        var buyButtonStatus: ConfirmButton.Status
        var showBuyButton: Bool = true

        var callToAction = ConfirmButton.CallToActionType.makeDefaultType(intent: self.intent, withLock: showsLockOnPrimaryButton)
        if let customCtaLabel = configuration.primaryButtonLabel {
            callToAction = showsLockOnPrimaryButton ? .customWithLock(title: customCtaLabel) : .custom(title: customCtaLabel)
        }
        switch mode {
        case .selectingSaved:
            buyButtonStatus = buyButtonEnabledForSavedPayments()
            showBuyButton = savedPaymentOptionsViewController.selectedPaymentOption != nil
        case .addingNew:
            if let overridePrimaryButtonState = addPaymentMethodViewController.overridePrimaryButtonState {
                callToAction = overridePrimaryButtonState.ctaType
                buyButtonStatus = overridePrimaryButtonState.enabled ? .enabled : .disabled
            } else {
                buyButtonStatus = addPaymentMethodViewController.paymentOption == nil ? .disabled : .enabled
            }
        }

        // Notice
        updateBottomNotice()

        if isBusy {
            buyButtonStatus = .processing
        }
        if case .selectingSaved = mode, case .applePay = savedPaymentOptionsViewController.selectedPaymentOption {
            stpAssertionFailure("Apple Pay should be handled directly by the Apple Pay button in the wallet header")
        }
        self.buyButton.update(
            status: buyButtonStatus,
            callToAction: callToAction,
            animated: animated,
            completion: nil
        )

        let updateButtonVisibility = {
            // The sheet's footer reads `pinnedFooterView` once per screen, so a pinned button can't come and
            // go with the selection without leaving an empty footer behind. Keep it, disabled, the way the
            // vertical layout always does.
            self.buyButton.isHidden = self.pinsPrimaryButton ? false : !showBuyButton
        }

        if animated {
            animateHeightChange(updateButtonVisibility)
        } else {
            updateButtonVisibility()
        }
    }

    /// The screen's name, for the sheet's navigation bar. It's shorter than the heading above the content,
    /// which tells the customer what to do: a navigation title has far less room, and the folded iPhone Duo
    /// shows it in the side strip.
    private var screenTitle: String {
        switch mode {
        case .addingNew:
            if let addCardHeaderText = configuration.addCardHeaderText {
                return addCardHeaderText
            }
            return addPaymentMethodViewController.paymentMethodTypes == [.stripe(.card)]
                ? .Localized.sheet_title_card_details
                : .Localized.sheet_title_payment_details
        case .selectingSaved:
            return .Localized.sheet_title_payment_method
        }
    }

    /// Editing saved payment methods disables Pay. The wallet buttons are another way to pay the same
    /// amount, so they dim with it instead of staying live while the customer is deleting a card.
    /// Native sheet only; the legacy sheet keeps its existing behaviour.
    private func updateWalletHeaderEnabled() {
        guard usesNativeSheetStyling else { return }
        walletHeader.isEnabled = !isBusy && !savedPaymentOptionsViewController.isRemovingPaymentMethods
    }

    func buyButtonEnabledForSavedPayments() -> ConfirmButton.Status {
        if savedPaymentOptionsViewController.selectedPaymentOption == nil {
            // A pinned button stays on screen with nothing selected, so it has to say it isn't actionable.
            // Tapping it with no selection is an invariant failure (`didTapBuyButton`).
            return .disabled
        }
        if savedPaymentOptionsViewController.isRemovingPaymentMethods || (savedPaymentOptionsViewController.selectedPaymentOptionIntentConfirmParamsRequired &&
            savedPaymentOptionsViewController.selectedPaymentOptionIntentConfirmParams == nil) {
            return .disabled
        }
        return .enabled
    }

    func updateBottomNotice() {
        switch mode {
        case .selectingSaved:
            self.bottomNoticeTextField.attributedText = savedPaymentOptionsViewController.bottomNoticeAttributedString
        case .addingNew:
            self.bottomNoticeTextField.attributedText = addPaymentMethodViewController.bottomNoticeAttributedString
        }
        UIView.animate(withDuration: PaymentSheetUI.defaultAnimationDuration) {
            self.bottomNoticeTextField.setHiddenIfNecessary(self.bottomNoticeTextField.attributedText?.length == 0)
        }
    }

    @objc
    private func didTapBuyButton() {
        let paymentOption: PaymentOption
        switch mode {
        case .addingNew:
            if addPaymentMethodViewController.overridePrimaryButtonState != nil {
                addPaymentMethodViewController.didTapCallToActionButton(from: self)
                return
            } else {
                guard let newPaymentOption = addPaymentMethodViewController.paymentOption else {
                    let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetViewControllerError,
                                                      error: PaymentSheetViewControllerError.addingNewNoPaymentOptionOnBuyButtonTap,
                                                      additionalNonPIIParams: [:])
                    STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
                    stpAssertionFailure("Tapped buy button while adding without paymentOption")
                    return
                }
                addPaymentMethodViewController.logBillingAddressCompletionIfNeeded()
                paymentOption = newPaymentOption
            }
        case .selectingSaved:
            guard
                let selectedPaymentOption = savedPaymentOptionsViewController.selectedPaymentOption
            else {
                let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetViewControllerError,
                                                  error: PaymentSheetViewControllerError.selectingSavedNoPaymentOptionOnBuyButtonTap,
                                                  additionalNonPIIParams: [:])
                STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
                stpAssertionFailure("Tapped buy button while selecting saved without paymentOption")
                return
            }
            paymentOption = selectedPaymentOption
        }
        analyticsHelper.logConfirmButtonTapped(paymentOption: paymentOption)
        pay(with: paymentOption)
    }

    func pay(with paymentOption: PaymentOption) {
        view.endEditing(true)
        isPaymentInFlight = true
        // Clear any errors
        error = nil
        updateUI()

        // Confirm the payment with the payment option
        let startTime = NSDate.timeIntervalSinceReferenceDate
        self.delegate?.paymentSheetViewControllerShouldConfirm(self, with: paymentOption) { result, deferredIntentConfirmationType in
            let elapsedTime = NSDate.timeIntervalSinceReferenceDate - startTime
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(PaymentSheetUI.minimumFlightTime - elapsedTime, 0)
            ) {
                self.analyticsHelper.logPayment(
                    paymentOption: paymentOption,
                    result: result,
                    deferredIntentConfirmationType: deferredIntentConfirmationType
                )
                switch result {
                case .canceled:
                    self.isPaymentInFlight = false
                    // Do nothing, keep customer on payment sheet
                    self.updateUI()
                case .failed(let error):
                    self.isPaymentInFlight = false
                    #if !os(visionOS)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    #endif
                    // Update state
                    self.error = error
                    self.updateUI()
                    UIAccessibility.post(notification: .layoutChanged, argument: self.errorLabel)
                case .completed:
                    // We're done!
                    let delay: TimeInterval = self.presentedViewController?.isBeingDismissed == true ? 1 : 0
                    // Hack: PaymentHandler calls the completion block while SafariVC is still being dismissed - "wait" until it's finished before updating UI
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if !os(visionOS)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
#endif
                        self.buyButton.update(status: .succeeded, animated: true) {
                            // Wait a bit before closing the sheet
                            self.isPaymentInFlight = false
                            self.delegate?.paymentSheetViewControllerDidFinish(self, result: .completed)
                        }
                    }
                }
            }
        }
    }

}

// MARK: - Wallet Header Delegate

extension PaymentSheetViewController: WalletHeaderViewDelegate {

    func walletHeaderViewApplePayButtonTapped(_ header: WalletHeaderView) {
        set(error: nil)
        pay(with: .applePay)
    }

    func walletHeaderViewPayWithLinkTapped(_ header: WalletHeaderView) {
        set(error: nil)
        delegate?.paymentSheetViewControllerDidSelectPayWithLink(self)
    }

}

// MARK: - BottomSheetContentViewController
/// :nodoc:
extension PaymentSheetViewController: BottomSheetContentViewController {
    var allowsDragToDismiss: Bool {
        return isDismissable
    }

    func didTapOrSwipeToDismiss() {
        if isDismissable {
            delegate?.paymentSheetViewControllerDidCancel(self)
        }
    }

    var requiresFullScreen: Bool {
        return false
    }
}

// MARK: - SavedPaymentOptionsViewControllerDelegate
/// :nodoc:
extension PaymentSheetViewController: SavedPaymentOptionsViewControllerDelegate {

    func didUpdate(_ viewController: SavedPaymentOptionsViewController) {
        error = nil  // clear error
        updateUI()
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
            // PaymentSheet doesn't support Checkout Sessions
            checkoutSavedPaymentMethodUpdater: nil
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
        if case .add = paymentMethodSelection {
            mode = .addingNew
            error = nil  // Clear any errors
        }
        updateUI()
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
            // PaymentSheet doesn't support Checkout Sessions
            checkoutSavedPaymentMethodUpdater: nil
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
            delegate?.paymentSheetViewControllerDidCancel(self)
        }
    }

    // MARK: Helpers
    func configureEditSavedPaymentMethodsButton() {
        if savedPaymentOptionsViewController.isRemovingPaymentMethods {
            buyButton.update(status: .disabled)
        } else {
            buyButton.update(status: buyButtonEnabledForSavedPayments())
        }
        updateWalletHeaderEnabled()
        navigationBar.configureEditButton(isEditingPaymentMethods: savedPaymentOptionsViewController.isRemovingPaymentMethods)
        navigationBar.additionalButton.addTarget(
            self,
            action: #selector(didSelectEditSavedPaymentMethodsButton),
            for: .touchUpInside
        )
    }

    @objc
    func didSelectEditSavedPaymentMethodsButton() {
        savedPaymentOptionsViewController.isRemovingPaymentMethods.toggle()
        configureEditSavedPaymentMethodsButton()
    }

    func clearTextFields() {
        addPaymentMethodViewController.clearTextFields()
    }
}

// MARK: - AddPaymentMethodViewControllerDelegate
/// :nodoc:
extension PaymentSheetViewController: AddPaymentMethodViewControllerDelegate {
    func getWalletHeaders() -> [String] {
        var walletHeaders: [String] = []
        if isApplePayEnabled {
            walletHeaders.append("apple_pay")
        }
        if isLinkEnabled {
            walletHeaders.append("link")
        }
        return walletHeaders
    }

    func didUpdate(_ viewController: AddPaymentMethodViewController) {
        error = nil  // clear error
        updateUI()
        if viewController.paymentOption != nil {
            analyticsHelper.logFormCompleted(paymentMethodTypeIdentifier: viewController.selectedPaymentMethodType.identifier)
        }
    }

    func updateErrorLabel(for error: Error?) {
        set(error: error)
    }
}

// MARK: - SheetNavigationBarDelegate
/// :nodoc:
extension PaymentSheetViewController: SheetNavigationBarDelegate {
    func sheetNavigationBarDidClose(_ sheetNavigationBar: SheetNavigationBar) {
        delegate?.paymentSheetViewControllerDidCancel(self)
        // If the customer was editing saved payment methods, exit edit mode
        if savedPaymentOptionsViewController.isRemovingPaymentMethods {
            savedPaymentOptionsViewController.isRemovingPaymentMethods = false
            configureEditSavedPaymentMethodsButton()
        }

    }

    func sheetNavigationBarDidBack(_ sheetNavigationBar: SheetNavigationBar) {
        // This is quite hardcoded. Could make some generic "previous state" or "previous VC" that we always go back to
        switch mode {
        case .addingNew:
            error = nil
            mode = .selectingSaved
            updateUI()
        default:
            let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetViewControllerError,
                                              error: PaymentSheetViewControllerError.sheetNavigationBarDidBack,
                                              additionalNonPIIParams: [:])
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            stpAssertionFailure("Tapped back button in invalid mode")
        }
    }
}
