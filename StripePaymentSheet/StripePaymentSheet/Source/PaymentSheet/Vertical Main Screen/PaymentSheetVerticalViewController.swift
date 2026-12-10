//
//  PaymentSheetVerticalViewController.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 5/3/24.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

class PaymentSheetVerticalViewController: UIViewController, FlowControllerViewControllerProtocol, PaymentSheetViewControllerProtocol {

    enum Error: Swift.Error {
        case missingPaymentMethodListViewController
        case missingContentViewController
        case noPaymentOptionOnBuyButtonTap
    }
    var selectedPaymentOption: PaymentSheet.PaymentOption? {
        if let linkConfirmOption {
            return .link(option: linkConfirmOption)
        } else if isLinkWalletButtonSelected {
            return .link(option: .wallet(brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)))
        } else if let paymentMethodListViewController, children.contains(paymentMethodListViewController) {
            // If we're showing the list, use its selection:
            switch paymentMethodListViewController.currentSelection {
            case nil:
                return nil
            case .applePay:
                return .applePay
            case .link:
                return .link(option: .wallet(brand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)))
            case .new(paymentMethodType: let paymentMethodType):
                let params = IntentConfirmParams(type: paymentMethodType)
                params.setDefaultBillingDetailsIfNecessary(for: configuration)
                switch paymentMethodType {
                case .stripe:
                    return .new(confirmParams: params)
                case .external(let type):
                    return .external(paymentMethod: type, billingDetails: params.paymentMethodParams.nonnil_billingDetails)
                case .instantDebits, .linkCardBrand:
                    return .new(confirmParams: params)
                }
            case .saved(paymentMethod: let paymentMethod):
                return .saved(paymentMethod: paymentMethod, confirmParams: nil)
            }
        } else if let paymentMethodFormViewController {
            return paymentMethodFormViewController.paymentOption
        } else if isRecollectingCVC, let cvcRecollectionViewController {
            return cvcRecollectionViewController.paymentOption
        } else {
            stpAssertionFailure()
            let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetError, error: Error.missingContentViewController, additionalNonPIIParams: ["error_message": "Missing content! Expected list, form, or cvc", "first_child_vc": String(describing: children.first)])
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            return nil
        }
    }
    // Edge-case, only set to true when Link is selected via wallet in flow controller
    var isLinkWalletButtonSelected: Bool = false
    var linkConfirmOption: PaymentSheet.LinkConfirmOption?
    /// The type of the Stripe payment method that's currently selected in the UI for new and saved PMs. Returns nil Apple Pay and .stripe(.link) for Link.
    /// Note that, unlike selectedPaymentOption, this is non-nil even if the PM form is invalid.
    var selectedPaymentMethodType: PaymentSheet.PaymentMethodType? {
        if isLinkWalletButtonSelected {
            // If the Link wallet button was tapped, that is our selection until the sheet re-appears
            return nil
        } else if let paymentMethodListViewController, children.contains(paymentMethodListViewController) {
            return selectedPaymentOption?.paymentMethodType
        } else {
            // Otherwise, we must be showing the form - use its payment option
            return paymentMethodFormViewController?.paymentMethodType
        }
    }
    let loadResult: PaymentSheetLoader.LoadResult
    let paymentMethodTypes: [PaymentSheet.PaymentMethodType]
    let configuration: PaymentSheet.Configuration
    private let nativeSheetPresentation: SheetImplementationResolver?

    /// Whether this flow resolved to the native sheet. The one gate for this screen's styling and layout:
    /// every host passes a resolver, and content built without one (tests) stays on the legacy sheet.
    private var usesNativeSheetStyling: Bool {
        nativeSheetPresentation?.usesNativeSheet ?? false
    }
    let intent: Intent
    let elementsSession: STPElementsSession
    let formCache: PaymentMethodFormCache = .init()
    weak var checkout: CheckoutSessionUpdater?
    let analyticsHelper: PaymentSheetAnalyticsHelper
    let walletButtonsShownExternally: Bool
    var error: Swift.Error?
    var isPaymentInFlight: Bool = false
    private var isReloading: Bool = false
    var isBusy: Bool { isPaymentInFlight || isReloading }
    private(set) var savedPaymentMethods: [STPPaymentMethod]
    let isFlowController: Bool
    /// The selection used to seed this controller when it is rebuilt.
    private var previousPaymentOption: PaymentOption?
    private var previousFormConfirmParams: IntentConfirmParams? {
        return previousPaymentOption?.formConfirmParamsForCancellationRestoration
    }
    weak var flowControllerDelegate: FlowControllerViewControllerDelegate?
    weak var paymentSheetDelegate: PaymentSheetViewControllerDelegate?
    let shouldShowApplePayInList: Bool
    let shouldShowLinkInList: Bool
    /// Whether or not we are in the special case where we don't show the list and show the form directly
    var shouldDisplayFormOnly: Bool {
        return paymentMethodTypes.count == 1
               && savedPaymentMethods.isEmpty
               && !shouldShowApplePayInList
               && !shouldShowLinkInList
               && (paymentMethodTypes.first.map { shouldDisplayForm(for: $0) } ?? false)
    }
    /// The content offset % of the payment method list before we transitioned away from it
    var paymentMethodListContentOffsetPercentage: CGFloat?
    /// True while we are showing the CVC recollection UI (`cvcRecollectionViewController`)
    var isRecollectingCVC: Bool = false
    /// Variable to decide we should collect CVC
    var isCVCRecollectionEnabled: Bool

    var defaultPaymentMethod: STPPaymentMethod?

    // MARK: - UI properties

    lazy var navigationBar: SheetNavigationBar = {
        let navBar = SheetNavigationBar(
            appearance: configuration.appearance
        )
        navBar.delegate = self
        return navBar
    }()

    var paymentMethodListViewController: VerticalPaymentMethodListViewController?
    var paymentMethodFormViewController: PaymentMethodFormViewController?
    var cvcRecollectionViewController: CVCReconfirmationVerticalViewController?

    lazy var paymentContainerView: DynamicHeightContainerView = {
        DynamicHeightContainerView()
    }()

    lazy var primaryButton: ConfirmButton = {
        ConfirmButton(
            callToAction: .setup(withLock: true), // Dummy value; real value is set after init
            appearance: configuration.appearance,
            didTap: { [weak self] in
                self?.didTapPrimaryButton()
            },
            didTapWhenDisabled: { [weak self] in
                self?.didTapPrimaryButtonWhenDisabled()
            }
        )
    }()

    private lazy var mandateView = { SimpleMandateTextView(theme: configuration.appearance.asElementsTheme) }()
    private lazy var errorLabel: UILabel = {
        ElementsUI.makeErrorLabel(theme: configuration.appearance.asElementsTheme)
    }()
    let stackView: UIStackView = UIStackView()

    // MARK: - Initializers

    init(
        configuration: PaymentSheet.Configuration,
        nativeSheetPresentation: SheetImplementationResolver? = nil,
        loadResult: PaymentSheetLoader.LoadResult,
        isFlowController: Bool,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        walletButtonsViewState: PaymentSheet.WalletButtonsViewState = .hidden,
        checkout: CheckoutSessionUpdater? = nil,
        previousPaymentOption: PaymentOption? = nil
    ) {
        // Only call loadResult.intent.cvcRecollectionEnabled once per load
        self.isCVCRecollectionEnabled = loadResult.intent.cvcRecollectionEnabled

        self.loadResult = loadResult
        self.intent = loadResult.intent
        self.elementsSession = loadResult.elementsSession
        self.defaultPaymentMethod = elementsSession.customer?.getDefaultPaymentMethod()
        self.configuration = configuration
        self.nativeSheetPresentation = nativeSheetPresentation
        self.previousPaymentOption = previousPaymentOption
        self.isFlowController = isFlowController
        self.checkout = checkout
        self.savedPaymentMethods = loadResult.savedPaymentMethods
        self.paymentMethodTypes = loadResult.paymentMethodTypes
        self.walletButtonsShownExternally = walletButtonsViewState.isVisible
        self.shouldShowApplePayInList = PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration) && isFlowController && Self.walletButtonsViewAllowsExpressType(.applePay, walletButtonsViewState: walletButtonsViewState, configuration: configuration)
        // Edge case: If Apple Pay isn't in the list, show Link as a wallet button and not in the list
        self.shouldShowLinkInList = PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration) && isFlowController && (shouldShowApplePayInList || walletButtonsViewState.showApplePay) && Self.walletButtonsViewAllowsExpressType(.link, walletButtonsViewState: walletButtonsViewState, configuration: configuration)
        self.analyticsHelper = analyticsHelper
        super.init(nibName: nil, bundle: nil)
        // Link can be the customer's default even when it is rendered as a wallet button instead of a selected row.
        // Unfortunately, FlowController asks its UI (this code), rather than a view model, for the selected payment option (see `selectedPaymentOption`), so we need to mark the wallet button as selected.
        if previousPaymentOption == nil && isFlowController && isLinkShownAsWalletButton && (loadResult.preselectLink || customerDefaultIsLink) {
            isLinkWalletButtonSelected = true
        }

        if case let .link(linkConfirmOption) = previousPaymentOption {
            self.linkConfirmOption = linkConfirmOption
        }
        regenerateUI()

        // Initial construction is complete. Clear the seed so later UI regeneration preserves the customer's current selection.
        self.previousPaymentOption = nil
    }

    private var customerDefaultIsLink: Bool {
        CustomerPaymentOption.selectedPaymentMethod(
            for: loadResult.customerProvider.customerID,
            elementsSession: elementsSession,
            surface: .paymentSheet
        ) == .link
    }

    private var isLinkShownAsWalletButton: Bool {
        walletHeaderOptions.contains(.link)
    }

    private var walletHeaderOptions: PaymentSheetViewController.WalletHeaderView.WalletOptions {
        var walletOptions: PaymentSheetViewController.WalletHeaderView.WalletOptions = []
        if PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration)
            && !shouldShowApplePayInList
            && !walletButtonsShownExternally
            && !configuration.willUseWalletButtonsView {
            walletOptions.insert(.applePay)
        }
        if PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration)
            && !shouldShowLinkInList
            && !walletButtonsShownExternally
            && !configuration.willUseWalletButtonsView {
            walletOptions.insert(.link)
        }
        return walletOptions
    }

    static func walletButtonsViewAllowsExpressType(_ expressType: PaymentSheet.WalletButtonsVisibility.ExpressType, walletButtonsViewState: PaymentSheet.WalletButtonsViewState, configuration: PaymentSheet.Configuration) -> Bool {
        if !configuration.willUseWalletButtonsView {
            // Wallet buttons view isn't around, so allow any types
            return true
        }
        if let config = configuration.walletButtonsVisibility.paymentElement[expressType] {
            if config == .always {
                return true
            }
            if config == .never {
                return false
            }
        }
        switch expressType {
        case .applePay:
            return !walletButtonsViewState.showApplePay
        case .link:
            return !walletButtonsViewState.showLink
        }
    }

    /// Regenerates the main content - either the PM list or the PM form and updates all UI elements (pay button, error, mandate)
    func regenerateUI(updatedListSelection: RowButtonType? = nil) {
        // Remove any content vcs; we'll rebuild and add them now
        if let paymentMethodListViewController {
            remove(childViewController: paymentMethodListViewController)
        }
        if let paymentMethodFormViewController {
            remove(childViewController: paymentMethodFormViewController)
        }
        if shouldDisplayFormOnly, let paymentMethodType = loadResult.paymentMethodTypes.first {
            // If we'd only show one PM in the vertical list, and it collects user input, display the form instead of the payment method list.
            let formVC = makeFormVC(paymentMethodType: paymentMethodType)
            self.paymentMethodFormViewController = formVC
            add(childViewController: formVC, containerView: paymentContainerView)
        } else {
            // Otherwise, we're using the list
            let paymentMethodListViewController = makePaymentMethodListViewController(selection: updatedListSelection)
            self.paymentMethodListViewController = paymentMethodListViewController

            if let confirmParams = previousFormConfirmParams,
                paymentMethodTypes.contains(confirmParams.paymentMethodType),
                shouldDisplayForm(for: confirmParams.paymentMethodType)
            {
                // If the previous customer input was for a PM form and it collects user input, display the form on top of the list
                let formVC = makeFormVC(paymentMethodType: confirmParams.paymentMethodType)
                self.paymentMethodFormViewController = formVC
                add(childViewController: formVC, containerView: paymentContainerView)
                navigationBar.setStyle(.back(showAdditionalButton: false))
            } else {
                // Otherwise, show the list of PMs
                add(childViewController: paymentMethodListViewController, containerView: paymentContainerView)
            }
        }
        updateUI()
    }

    /// Updates all UI elements (pay button, error, mandate)
    func updateUI() {
        updateNavigationBarTitle()
        updatePrimaryButton()
        updateMandate()
        updateError()
    }

    /// The screen always names itself; only the native sheet's bar draws the name, which the system centers
    /// and iPhone Duo can move into the side strip. The horizontal screens publish theirs the same way.
    private func updateNavigationBarTitle() {
        // Which child is on screen decides the title, the same test `selectedPaymentOption` uses.
        if let paymentMethodListViewController, children.contains(paymentMethodListViewController) {
            navigationBar.screenTitle = .Localized.sheet_title_payment_method
        } else if let paymentMethodFormViewController, children.contains(paymentMethodFormViewController) {
            navigationBar.screenTitle = FormHeaderView.navigationTitle(
                for: paymentMethodFormViewController.paymentMethodType
            )
        } else {
            // TODO(duo-ux): the CVC screen still draws its own heading, so leave the bar untitled rather
            // than showing the title of the screen the customer left.
            navigationBar.screenTitle = nil
        }
    }

    func updatePrimaryButton() {
        let callToAction: ConfirmButton.CallToActionType = {
            if let override = paymentMethodFormViewController?.overridePrimaryButtonState {
                return override.ctaType
            }
            if isRecollectingCVC {
                return .custom(title: String.Localized.confirm)
            }
            // The native sheet drops the padlock: the system sheet already presents the payment as a
            // trusted, system-owned surface.
            let showsLock = !usesNativeSheetStyling
            if let customCtaLabel = configuration.primaryButtonLabel {
                return isFlowController || !showsLock
                    ? .custom(title: customCtaLabel)
                    : .customWithLock(title: customCtaLabel)
            }

            if isFlowController {
                return .continue
            }
            return .makeDefaultType(intent: intent, withLock: showsLock)
        }()
        let status: ConfirmButton.Status = {
            if isBusy {
                return .processing
            }
            if let cvcRecollectionViewController, isRecollectingCVC {
                return cvcRecollectionViewController.paymentOptionIntentConfirmParams == nil ? .disabled : .enabled
            }
            if let override = paymentMethodFormViewController?.overridePrimaryButtonState {
                return override.enabled ? .enabled : .disabled
            }
            return selectedPaymentOption == nil ? .disabled : .enabled
        }()
        if case .applePay = selectedPaymentOption, !isFlowController {
            stpAssertionFailure("Apple Pay should be handled by the wallet button, not the primary button")
        }
        primaryButton.update(
            status: status,
            callToAction: callToAction,
            animated: true
        )
    }

    func updateMandate(animated: Bool = true) {
        let hadLabelInStackView = mandateView.attributedText != nil || (!pinsPrimaryButton && errorLabel.text != nil)
        let mandateProvider = VerticalListMandateProvider(configuration: configuration, customerProvider: loadResult.customerProvider, elementsSession: elementsSession, intent: intent, analyticsHelper: analyticsHelper)
        let newMandateText = mandateProvider.mandate(
            for: selectedPaymentOption?.paymentMethodType,
            savedPaymentMethod: selectedPaymentOption?.savedPaymentMethod,
            bottomNoticeAttributedString: paymentMethodFormViewController?.bottomNoticeAttributedString
        )
        animateHeightChange {
            self.mandateView.attributedText = newMandateText
            self.mandateView.setHiddenIfNecessary(newMandateText == nil)
            let hasLabelInStackView = newMandateText != nil || (!self.pinsPrimaryButton && self.errorLabel.text != nil)
            if self.isViewLoaded, hadLabelInStackView != hasLabelInStackView {
                self.primaryButtonTopAnchorConstraint.isActive = false
                self.primaryButtonTopAnchorConstraint = self.stackView.bottomAnchor.constraint(equalTo: self.primaryButtonTopAnchor, constant: hasLabelInStackView ? -20 : -32)
                self.primaryButtonTopAnchorConstraint.isActive = true
            }
        }
    }

    func updateError() {
        errorLabel.text = error?.nonGenericDescription
        animateHeightChange({ [self] in
            errorLabel.setHiddenIfNecessary(error == nil)
            if error != nil {
                // Without this, setting `contentOffsetPercentage = 1` uses the height of the scroll view without accounting for the error label
                errorLabel.setNeedsLayout()
                errorLabel.layoutIfNeeded()
            }
        }, postLayoutAnimations: {
            // A pinned footer already shows the error beside the button, so the form stays where the customer left it.
            if self.error != nil, !self.pinsPrimaryButton {
                // Scroll the view to the bottom to ensure the error is visible
                self.bottomSheetController?.contentOffsetPercentage = 1
            }
        })
    }

    /// Returns the default selected row in the vertical list - the previous payment option, the last VC's selection, or the customer's default.
    func calculateInitialSelection() -> RowButtonType? {
        if let previousPaymentOption {
            switch previousPaymentOption {
            case .applePay:
                return .applePay
            case .link:
                return .link
            case .external(paymentMethod: let paymentMethod, billingDetails: _):
                return .new(paymentMethodType: .external(paymentMethod))
            case .saved(paymentMethod: let paymentMethod, confirmParams: _):
                return .saved(paymentMethod: paymentMethod)
            case .new(confirmParams: let confirmParams):
                if shouldDisplayForm(for: confirmParams.paymentMethodType) {
                    return nil
                } else {
                    return .new(paymentMethodType: confirmParams.paymentMethodType)
                }
            }
        }
        // If there's no previous customer input, use the previous paymentMethodListViewController's selection:
        if let paymentMethodListViewController, let lastSelection = paymentMethodListViewController.currentSelection {
            if case let .saved(paymentMethod: paymentMethod) = lastSelection {
                // If the previous selection was a saved PM, only use it if it still exists:
                if savedPaymentMethods.map({ $0.stripeId }).contains(paymentMethod.stripeId) {
                    return lastSelection
                }
            } else {
                return lastSelection
            }
        }
        // If there's no previous paymentMethodListViewController:
        // 1. Default to the customer's default if it will be displayed
        //    But don't treat it as a potential default if WalletButtonsView is in use
        func willDisplay(customerDefault: CustomerPaymentOption) -> Bool {
            switch customerDefault {
            case .applePay:
                return isFlowController && shouldShowApplePayInList && !configuration.willUseWalletButtonsView
            case .link:
                return isFlowController && shouldShowLinkInList && !configuration.willUseWalletButtonsView
            case .stripeId(let stripeId):
                guard let savedSelection = savedPaymentMethods.first else {
                    return false
                }
                return savedSelection.stripeId == stripeId
            }
        }

        let customerDefault = CustomerPaymentOption.selectedPaymentMethod(for: loadResult.customerProvider.customerID, elementsSession: elementsSession, surface: .paymentSheet)

        if let customerDefault, willDisplay(customerDefault: customerDefault) {
            switch customerDefault {
            case .applePay: return .applePay
            case .link: return .link
            case .stripeId:
                guard let savedPM = savedPaymentMethods.first else {
                    return nil
                }
                return .saved(paymentMethod: savedPM)
            }
        }

        // 2. Default to Apple Pay if WalletsButtonsView is not in use
        // If WalletButtonsView is in use, only default to Apple Pay if it's the saved PM.
        if shouldShowApplePayInList {
            if configuration.willUseWalletButtonsView {
                if CustomerPaymentOption.localDefaultPaymentMethod(for: loadResult.customerProvider.customerID) == .applePay {
                    return .applePay
                }
            } else {
                // Always return Apple Pay
                return .applePay
            }
        }

        // 3. Default to the saved PM
        if let savedPM = savedPaymentMethods.first {
            return .saved(paymentMethod: savedPM)
        }

        // 4. If we have only one payment method type, with no wallet options, no saved payment methods, and neither Link nor Apple Pay are in the list, auto-select the lone payment method type.
        if loadResult.paymentMethodTypes.count == 1,
           !shouldShowLinkInList,
           !shouldShowApplePayInList,
           makeWalletHeaderView() == nil,
           let paymentMethodType = loadResult.paymentMethodTypes.first {
            return .new(paymentMethodType: paymentMethodType)
        }

        return nil
    }

    func makePaymentMethodListViewController(selection: RowButtonType?) -> VerticalPaymentMethodListViewController {
        var initialSelection = selection ?? calculateInitialSelection()
        // If Apple Pay or Link is selected, but wallet buttons should be shown externally, then unselect any default option. The only exception is if Apple Pay was previously saved as the user's default PM -- in that case, it *is* a valid initialSelection.
        if (configuration.willUseWalletButtonsView || walletButtonsShownExternally) && previousPaymentOption == nil &&
            (
                (initialSelection == .applePay && configuration.walletButtonsVisibility.paymentElement[.applePay] != .always && !(CustomerPaymentOption.localDefaultPaymentMethod(for: loadResult.customerProvider.customerID) == .applePay)) ||
                initialSelection == .link && configuration.walletButtonsVisibility.paymentElement[.link] != .always) {
            initialSelection = nil
        }
        let savedPaymentMethodAccessoryType = RowButton.RightAccessoryButton.getAccessoryButtonType(
            savedPaymentMethodsCount: savedPaymentMethods.count,
            isFirstCardCoBranded: savedPaymentMethods.first?.isCoBrandedCard ?? false,
            isCBCEligible: loadResult.elementsSession.isCardBrandChoiceEligible,
            allowsRemovalOfLastSavedPaymentMethod: loadResult.elementsSession.paymentMethodRemoveLast(configuration: configuration),
            allowsPaymentMethodRemoval: loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: loadResult.elementsSession),
            allowsPaymentMethodUpdate: loadResult.customerProvider.allowsPaymentMethodUpdate(elementsSession: loadResult.elementsSession)
        )
        return VerticalPaymentMethodListViewController(
            initialSelection: initialSelection,
            savedPaymentMethods: savedPaymentMethods,
            paymentMethodTypes: paymentMethodTypes,
            shouldShowApplePay: shouldShowApplePayInList,
            shouldShowLink: shouldShowLinkInList,
            linkBrand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account),
            linkBrandProvider: { [configuration, elementsSession] in
                configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
            },
            savedPaymentMethodAccessoryType: savedPaymentMethodAccessoryType,
            overrideHeaderView: makeWalletHeaderView(),
            showsTitle: !usesNativeSheetStyling,
            appearance: configuration.appearance,
            currency: loadResult.intent.currency,
            amount: loadResult.intent.amount,
            incentive: loadResult.elementsSession.incentive,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            featuredInstitutionsLoader: loadResult.featuredInstitutionsLoader,
            delegate: self
        )
    }

    func makeWalletHeaderView() -> UIView? {
        let walletOptions = walletHeaderOptions
        guard !walletOptions.isEmpty else {
            return nil
        }
        return PaymentSheetViewController.WalletHeaderView(
            options: walletOptions,
            appearance: configuration.appearance,
            applePayButtonType: configuration.applePay?.buttonType ?? .plain,
            linkBrand: configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account),
            linkBrandProvider: { [configuration, elementsSession] in
                configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
            },
            isPaymentIntent: intent.isPaymentIntent,
            usesExpressCheckoutContainer: usesNativeSheetStyling,
            delegate: self
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var primaryButtonTopAnchorConstraint: NSLayoutConstraint!

    /// The native sheet pins the primary button and its error above the keyboard, outside this view's scrolling content.
    private lazy var pinsPrimaryButton = nativeSheetPresentation?.usesNativeSheet ?? false
    /// Stands in for the primary button's top edge when the sheet pins the button outside this view.
    private let pinnedPrimaryButtonSlot = UILayoutGuide()
    private var primaryButtonTopAnchor: NSLayoutYAxisAnchor {
        pinsPrimaryButton ? pinnedPrimaryButtonSlot.topAnchor : primaryButton.topAnchor
    }
    /// Keeps an error such as a decline beside the action it's about, while the form stays scrolled to its fields.
    private lazy var pinnedFooterStackView: UIStackView = {
        let stackView = UIStackView(arrangedSubviews: [errorLabel, primaryButton])
        stackView.axis = .vertical
        stackView.spacing = 12
        return stackView
    }()
    var pinnedFooterView: UIView? {
        pinsPrimaryButton ? pinnedFooterStackView : nil
    }
    // MARK: - UIViewController Methods

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if pinsPrimaryButton {
            // With the primary button pinned outside this view, the form reaches the native sheet's scroll view edges,
            // which already sit inside the safe area. Margins derived from the safe area there change with the scroll
            // position and never settle with a vertical bar (the iPhone Duo's side column).
            stopInsettingLayoutMarginsFromSafeArea(in: view)
        }
    }

    private func stopInsettingLayoutMarginsFromSafeArea(in view: UIView) {
        if view.insetsLayoutMarginsFromSafeArea {
            view.insetsLayoutMarginsFromSafeArea = false
        }
        view.subviews.forEach(stopInsettingLayoutMarginsFromSafeArea(in:))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = configuration.appearance.colors.background
        configuration.style.configure(self)
        paymentContainerView.directionalLayoutMargins = .zero

        // One stack view contains all our subviews
        let views: [UIView] = pinsPrimaryButton ? [paymentContainerView, mandateView] : [paymentContainerView, mandateView, errorLabel]
        for view in views {
            stackView.addArrangedSubview(view)
        }
        stackView.spacing = 20
        stackView.directionalLayoutMargins = configuration.appearance.topFormInsets
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.axis = .vertical
        stackView.sendSubviewToBack(mandateView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackView)
        if pinsPrimaryButton {
            view.addLayoutGuide(pinnedPrimaryButtonSlot)
            NSLayoutConstraint.activate([
                pinnedPrimaryButtonSlot.heightAnchor.constraint(equalToConstant: 0),
                pinnedPrimaryButtonSlot.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        } else {
            primaryButton.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(primaryButton)
            NSLayoutConstraint.activate([
                primaryButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: configuration.appearance.formInsets.leading),
                primaryButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -configuration.appearance.formInsets.trailing),
                primaryButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -configuration.appearance.formInsets.bottom),
            ])
        }
        let hasLabelInStackView = mandateView.attributedText != nil || (!pinsPrimaryButton && errorLabel.text != nil)
        primaryButtonTopAnchorConstraint = stackView.bottomAnchor.constraint(equalTo: primaryButtonTopAnchor, constant: hasLabelInStackView ? -20 : -32)
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: view.topAnchor),
            primaryButtonTopAnchorConstraint,
        ])
    }

    private var canPresentLinkOnPrimaryButton: Bool {
        // Presenting Link as the primary action should only happen when selecting Link
        // as the payment method (i.e. LinkConfirmOptions == .wallet) from the FlowController.
        guard elementsSession.enableFlowControllerRUX(for: configuration) else {
            return false
        }
        guard case .link(let confirmOption) = selectedPaymentOption, case .wallet = confirmOption else {
            return false
        }
        return isFlowController
    }

    private var canPresentLinkOnWalletButton: Bool {
        guard elementsSession.enableFlowControllerRUX(for: configuration) else {
            return false
        }
        return isFlowController
    }

    private func presentLinkInFlowController() {
        presentNativeLink(
            selectedPaymentDetailsID: nil,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            nativeSheetPresentation: nativeSheetPresentation,
            intent: intent,
            elementsSession: elementsSession,
            analyticsHelper: analyticsHelper,
            callback: { [weak self] confirmOption, shouldReturnToPaymentSheet, _ in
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
        )
    }

    var didSendLogShow: Bool = false
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !didSendLogShow {
            // Only send this once to match the behavior of horizontal mode
            didSendLogShow = true
            analyticsHelper.logShow(showingSavedPMList: false) // We never show the saved PM list first
        }
        // These Link selection fields are used to report a selection to FlowController,
        // not to persist selection across presentations. Clear them before the sheet is
        // visible again so the primary button reflects the current selectedPaymentOption.
        isLinkWalletButtonSelected = false
        linkConfirmOption = nil
        updatePrimaryButton()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        logInitialDisplayedPaymentMethods()
    }

    private func logInitialDisplayedPaymentMethods() {
        var visiblePaymentMethods: [String] = []
        var hiddenPaymentMethods: [String] = []
        // if ApplePay is showing as an express button
        if PaymentSheet.isApplePayEnabled(elementsSession: elementsSession, configuration: configuration), !shouldShowApplePayInList {
            visiblePaymentMethods.append(RowButtonType.applePay.analyticsIdentifier)
        }
        // if Link is showing as an express button
        if PaymentSheet.shouldShowLinkButton(elementsSession: elementsSession, configuration: configuration), !shouldShowLinkInList {
            visiblePaymentMethods.append(RowButtonType.link.analyticsIdentifier)
        }
        paymentMethodListViewController?.rowButtons.forEach { rowButton in
            let identifier = rowButton.type.analyticsIdentifier
            if rowButton.isFullyVisibleOnScreen {
                visiblePaymentMethods.append(identifier)
            } else {
                hiddenPaymentMethods.append(identifier)
            }
        }

        analyticsHelper.logInitialDisplayedPaymentMethods(visiblePaymentMethods: visiblePaymentMethods, hiddenPaymentMethods: hiddenPaymentMethods)
    }

    // MARK: - PaymentSheetViewControllerProtocol

    func clearTextFields() {
        paymentMethodFormViewController?.clearTextFields()
    }

    // MARK: - Helpers

    var isUserInteractionEnabled: Bool = true {
        didSet {
            if isUserInteractionEnabled != view.isUserInteractionEnabled {
                sendEventToSubviews(
                    isUserInteractionEnabled ? .shouldEnableUserInteraction : .shouldDisableUserInteraction,
                    from: view
                )
            }
            view.isUserInteractionEnabled = isUserInteractionEnabled
            navigationBar.isUserInteractionEnabled = isUserInteractionEnabled
        }
    }

    func pay(with paymentOption: PaymentOption) {
        view.endEditing(true)
        isPaymentInFlight = true
        error = nil
        updateError()
        updatePrimaryButton()
        isUserInteractionEnabled = false

        // Confirm the payment with the payment option
        let startTime = NSDate.timeIntervalSinceReferenceDate
        paymentSheetDelegate?.paymentSheetViewControllerShouldConfirm(self, with: paymentOption) { result, deferredIntentConfirmationType in
            let elapsedTime = NSDate.timeIntervalSinceReferenceDate - startTime
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(PaymentSheetUI.minimumFlightTime - elapsedTime, 0)
            ) { [self] in
                analyticsHelper.logPayment(
                    paymentOption: paymentOption,
                    result: result,
                    deferredIntentConfirmationType: deferredIntentConfirmationType
                )

                switch result {
                case .canceled:
                    self.isPaymentInFlight = false
                    // Keep customer on payment sheet
                    self.updatePrimaryButton()
                    self.isUserInteractionEnabled = true
                case .failed(let error):
                    self.isPaymentInFlight = false
#if !os(visionOS)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
#endif

                    let nsError = error as NSError
                    let isCVCError = nsError.domain == STPError.stripeDomain && nsError.userInfo[STPError.errorParameterKey] as? String == "cvc"
                    if isRecollectingCVC,
                       !isCVCError {
                        // If we're recollecting CVC, pop back to the main list unless the error is for the cvc field
                        sheetNavigationBarDidBack(navigationBar)
                    }

                    // Update state
                    self.isUserInteractionEnabled = true
                    self.error = error
                    self.updateError()
                    self.updatePrimaryButton()
                    UIAccessibility.post(notification: .layoutChanged, argument: self.errorLabel)
                case .completed:
                    // We're done!
                    let delay: TimeInterval =
                    self.presentedViewController?.isBeingDismissed == true ? 1 : 0
                    // Hack: PaymentHandler calls the completion block while SafariVC is still being dismissed - "wait" until it's finished before updating UI
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
#if !os(visionOS)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
#endif
                        self.primaryButton.update(status: .succeeded, animated: true) {
                            self.isPaymentInFlight = false
                            self.paymentSheetDelegate?.paymentSheetViewControllerDidFinish(self, result: .completed)
                        }
                    }
                }
            }
        }
    }

    func clearSelection() {
        paymentMethodListViewController?.clearSelection()
        updatePrimaryButton()
    }

    func clearErrorForReuseAfterCancellation() {
        error = nil
        updateUI()
    }

    func presentLinkForPaymentMethodSelection() {
        presentLinkInFlowController()
    }

    @objc func didTapPrimaryButton() {
        // If the form has overridden the primary buy button, hand control over to the form
        guard paymentMethodFormViewController?.overridePrimaryButtonState == nil else {
            paymentMethodFormViewController?.didTapCallToActionButton(from: self)
            return
        }

        // Otherwise, grab the payment option
        guard let selectedPaymentOption else {
            let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetViewControllerError, error: Error.noPaymentOptionOnBuyButtonTap)
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            stpAssertionFailure("Tapped buy button while adding without paymentOption")
            return
        }

        paymentMethodFormViewController?.logBillingAddressCompletionIfNeeded()

        // Send analytic when primary button is tapped
        analyticsHelper.logConfirmButtonTapped(paymentOption: selectedPaymentOption)

        if canPresentLinkOnPrimaryButton {
            presentLinkInFlowController()
            return
        }

        // If FlowController, sync billing then close the sheet
        if isFlowController {
            syncCheckoutBillingThenClose()
            return
        }

        // If the selected payment option is a saved card, CVC is enabled, and we are PS, handle CVC specially:
        if case let .saved(paymentMethod, _) = selectedPaymentOption, paymentMethod.type == .card, isCVCRecollectionEnabled, !isFlowController, !isRecollectingCVC {
            let cvcRecollectionViewController = CVCReconfirmationVerticalViewController(
                paymentMethod: paymentMethod,
                intent: intent,
                configuration: configuration,
                elementDelegate: self
            )
            self.cvcRecollectionViewController = cvcRecollectionViewController
            isRecollectingCVC = true
            paymentMethodListContentOffsetPercentage = bottomSheetController?.contentOffsetPercentage
            switchContentIfNecessary(to: cvcRecollectionViewController, containerView: paymentContainerView)
            navigationBar.setStyle(.back(showAdditionalButton: false))
            error = nil
            updateUI()
            return
        }

        pay(with: selectedPaymentOption)
    }

    @objc func didTapPrimaryButtonWhenDisabled() {
        // When the disabled button is tapped, show validation errors on all form fields
#if !os(visionOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
#endif
        if let paymentMethodFormViewController {
            paymentMethodFormViewController.form.showAllValidationErrors()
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
        isPaymentInFlight = true
        updateUI()
        isUserInteractionEnabled = false

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await checkout.syncBillingAddress(from: paymentOption.checkoutBillingDetails)
            } catch {
                self.error = error
            }
            self.isPaymentInFlight = false
            self.isUserInteractionEnabled = true
            self.updateError()
            self.updatePrimaryButton()

            if self.error == nil {
                self.flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            }
        }
    }

    @objc func presentManageScreen() {
        error = nil
        // Special case, only 1 card remaining, skip showing the list and show update view controller
        if savedPaymentMethods.count == 1,
           let paymentMethod = savedPaymentMethods.first {
            let updateConfig = UpdatePaymentMethodViewController.Configuration(paymentMethod: paymentMethod,
                                                                               appearance: configuration.appearance,
                                                                               billingDetailsCollectionConfiguration: configuration.billingDetailsCollectionConfiguration,
                                                                               hostedSurface: .paymentSheet,
                                                                               checkoutSessionID: analyticsHelper.checkoutSessionID,
                                                                               cardBrandFilter: configuration.cardBrandFilter,
                                                                               canRemove: elementsSession.paymentMethodRemoveLast(configuration: configuration) && loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: elementsSession),
                                                                               canUpdate: loadResult.customerProvider.allowsPaymentMethodUpdate(elementsSession: elementsSession),
                                                                               isCBCEligible: paymentMethod.isCoBrandedCard && elementsSession.isCardBrandChoiceEligible,
                                                                               allowsSetAsDefaultPM: elementsSession.paymentMethodSetAsDefaultForPaymentSheet,
                                                                               isDefault: paymentMethod == defaultPaymentMethod)
            let removeSavedPaymentMethodMessage = UpdatePaymentMethodViewController.resolveRemoveMessage(
                removeSavedPaymentMethodMessage: configuration.removeSavedPaymentMethodMessage,
                paymentMethodRemoveIsPartial: elementsSession.paymentMethodRemoveIsPartialForPaymentSheet(),
                merchantName: configuration.merchantDisplayName)
            let updateViewController = UpdatePaymentMethodViewController(removeSavedPaymentMethodMessage: removeSavedPaymentMethodMessage,
                                                                         configuration: updateConfig)
            updateViewController.delegate = self
            bottomSheetController?.pushContentViewController(updateViewController)
            return
        }

        let vc = VerticalSavedPaymentMethodsViewController(
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            // Don't pass `checkout:`, since this sheet syncs billing tax on Continue rather than on selection
            checkoutSavedPaymentMethodUpdater: checkout,
            selectedPaymentMethod: selectedPaymentOption?.savedPaymentMethod,
            paymentMethods: savedPaymentMethods,
            elementsSession: elementsSession,
            analyticsHelper: analyticsHelper,
            defaultPaymentMethod: defaultPaymentMethod
        )
        vc.delegate = self
        bottomSheetController?.pushContentViewController(vc)
    }
}

// MARK: - BottomSheetContentViewController
extension PaymentSheetVerticalViewController: BottomSheetContentViewController {
    var allowsDragToDismiss: Bool {
        return isPaymentInFlight
    }

    func didTapOrSwipeToDismiss() {
        guard !isPaymentInFlight else {
           return
        }
        didCancel()
    }

    var requiresFullScreen: Bool {
        return false
    }
}

// MARK: - VerticalSavedPaymentMethodsViewControllerDelegate

extension PaymentSheetVerticalViewController: VerticalSavedPaymentMethodsViewControllerDelegate {
    func didComplete(
        viewController: VerticalSavedPaymentMethodsViewController,
        with selectedPaymentMethod: STPPaymentMethod?,
        latestPaymentMethods: [STPPaymentMethod],
        didTapToDismiss: Bool,
        defaultPaymentMethod: STPPaymentMethod?
    ) {
        // Update our list of saved payment methods to be the latest from the manage screen in case of updates/removals
        self.savedPaymentMethods = latestPaymentMethods
        // Update our default payment method to be the latest from the manage screen in case of update
        self.defaultPaymentMethod = defaultPaymentMethod
        var selection: RowButtonType?
        if let selectedPaymentMethod {
            selection = .saved(paymentMethod: selectedPaymentMethod)
        }
        regenerateUI(updatedListSelection: selection)

        if didTapToDismiss {
            // Dismiss the entire sheet
            didCancel()
        } else {
            _ = viewController.bottomSheetController?.popContentViewController()
        }
    }
}

// MARK: - VerticalPaymentMethodListViewControllerDelegate

extension PaymentSheetVerticalViewController: VerticalPaymentMethodListViewControllerDelegate {

    func willDisplayForm(_ selection: RowButtonType) -> Bool {
        switch selection {
        case .applePay, .link:
            return false
        case let .new(paymentMethodType: paymentMethodType):
            // Only make payment methods appear selected in the list if they don't push to a form
            return shouldDisplayForm(for: paymentMethodType)
        case .saved:
            return false
        }
    }

    func didTapPaymentMethod(_ selection: RowButtonType) {
        analyticsHelper.logNewPaymentMethodSelected(paymentMethodTypeIdentifier: selection.analyticsIdentifier)
        error = nil
#if !os(visionOS)
        UISelectionFeedbackGenerator().selectionChanged()
#endif
        switch selection {
        case .applePay:
            CustomerPaymentOption.setLocalDefaultPaymentMethod(.applePay, forCustomer: loadResult.customerProvider.customerID)
        case .link:
            CustomerPaymentOption.setLocalDefaultPaymentMethod(.link, forCustomer: loadResult.customerProvider.customerID)
        case .saved(let paymentMethod):
            CustomerPaymentOption.setLocalDefaultPaymentMethod(.stripeId(paymentMethod.stripeId), forCustomer: loadResult.customerProvider.customerID)
        case let .new(paymentMethodType: paymentMethodType):
            let pmFormVC = makeFormVC(paymentMethodType: paymentMethodType)
            if pmFormVC.form.collectsUserInput || paymentMethodType.isBankPayment {
                // The payment method form collects user input, display it
                self.paymentMethodFormViewController = pmFormVC
                paymentMethodListContentOffsetPercentage = bottomSheetController?.contentOffsetPercentage
                switchContentIfNecessary(to: pmFormVC, containerView: paymentContainerView, contentOffsetPercentage: 0)
                navigationBar.setStyle(.back(showAdditionalButton: false))
            }
        }
        updateUI()
    }

    func didTapSavedPaymentMethodAccessoryButton() {
#if !os(visionOS)
        UISelectionFeedbackGenerator().selectionChanged()
#endif
        presentManageScreen()
    }

    private func makeFormVC(paymentMethodType: PaymentSheet.PaymentMethodType) -> PaymentMethodFormViewController {
        let previousLinkInlineSignupAction: LinkInlineSignupViewModel.Action? = {
            if case let .link(confirmOption) = previousPaymentOption {
                return confirmOption.signupAction
            } else {
                return nil
            }
        }()
        let headerView: UIView? = {
            let incentive = paymentMethodListViewController?.incentive?.takeIfAppliesTo(paymentMethodType)
            let currentForm = formCache[paymentMethodType]

            let displayedIncentive = if let instantDebitsForm = currentForm as? InstantDebitsPaymentMethodElement {
                // If we have shown this form before and the incentive has been cleared, make sure we don't show it again
                // when re-rendering the form.
                instantDebitsForm.showIncentiveInHeader ? incentive : nil
            } else {
                incentive
            }

            if shouldDisplayFormOnly, let wallet = makeWalletHeaderView() {
                // Special case: if there is only one payment method type and it's not a card and wallet options are available
                // Display the wallet, then the FormHeaderView below it
                if loadResult.paymentMethodTypes.first != .stripe(.card) {
                    let containerView = UIStackView(arrangedSubviews: [
                        wallet,
                        FormHeaderView(
                            paymentMethodType: paymentMethodType,
                            shouldUseNewCardHeader: savedPaymentMethods.first?.type == .card,
                            appearance: configuration.appearance,
                            currency: intent.currency,
                            incentive: displayedIncentive,
                            showsTitle: !usesNativeSheetStyling
                        ),
                    ])
                    containerView.axis = .vertical
                    containerView.spacing = PaymentSheetUI.defaultPadding
                    return containerView
                }

                return wallet
            } else if usesNativeSheetStyling, displayedIncentive == nil {
                // The sheet's navigation bar shows the form's title, and there's no promo badge to keep.
                return nil
            } else {
                return FormHeaderView(
                    paymentMethodType: paymentMethodType,
                    // Special case: use "New Card" instead of "Card" if the displayed saved PM is a card
                    shouldUseNewCardHeader: savedPaymentMethods.first?.type == .card,
                    appearance: configuration.appearance,
                    currency: intent.currency,
                    incentive: displayedIncentive,
                    showsTitle: !usesNativeSheetStyling
                )
            }
        }()
        return PaymentMethodFormViewController(
            type: paymentMethodType,
            intent: intent,
            elementsSession: elementsSession,
            previousCustomerInput: previousFormConfirmParams,
            formCache: formCache,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            paymentMethodOrientation: loadResult.paymentMethodOrientation,
            headerView: headerView,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts,
            isLinkUI: false,
            delegate: self,
            previousLinkInlineSignupAction: previousLinkInlineSignupAction
        )
    }

    private func shouldDisplayForm(for paymentMethodType: PaymentSheet.PaymentMethodType) -> Bool {
        if paymentMethodType.isBankPayment {
            // We need to show the form for bank payments (even if we don't collect user input) so that we can launch the auth flow.
            return true
        }

        return PaymentSheetFormFactory(
            intent: intent,
            elementsSession: elementsSession,
            configuration: .paymentElement(configuration, customerProvider: loadResult.customerProvider),
            paymentMethod: paymentMethodType,
            paymentMethodOrientation: loadResult.paymentMethodOrientation,
            previousCustomerInput: nil,
            linkAccount: LinkAccountContext.shared.account,
            accountService: LinkAccountService(apiClient: configuration.apiClient, elementsSession: elementsSession, analyticsHelper: analyticsHelper.linkAnalytics),
            analyticsHelper: analyticsHelper
        ).make().collectsUserInput
    }

    func didCancel() {
        if isFlowController {
            flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: true)
        } else {
            paymentSheetDelegate?.paymentSheetViewControllerDidCancel(self)
        }
    }
}

extension PaymentSheetVerticalViewController: SheetNavigationBarDelegate {
    func sheetNavigationBarDidClose(_ sheetNavigationBar: SheetNavigationBar) {
        didCancel()
    }

    func sheetNavigationBarDidBack(_ sheetNavigationBar: SheetNavigationBar) {
        // Hide the keyboard if it appeared and switch back to the vertical list
        view.endEditing(true)
        error = nil
        paymentMethodFormViewController = nil
        cvcRecollectionViewController = nil
        guard let paymentMethodListViewController else {
            stpAssertionFailure("Expected paymentMethodListViewController")
            let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetError, error: Error.missingPaymentMethodListViewController)
            STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
            didCancel()
            return
        }
        isRecollectingCVC = false
        switchContentIfNecessary(to: paymentMethodListViewController, containerView: paymentContainerView, contentOffsetPercentage: paymentMethodListContentOffsetPercentage)
        navigationBar.setStyle(.close(showAdditionalButton: false))
        updateUI()
    }
}

// MARK: UpdatePaymentMethodViewControllerDelegate
extension PaymentSheetVerticalViewController: UpdatePaymentMethodViewControllerDelegate {
    func didRemove(viewController: UpdatePaymentMethodViewController, paymentMethod: STPPaymentMethod) {
        // Detach the payment method from the customer
        loadResult.customerProvider.detach(
            paymentMethod: paymentMethod,
            elementsSession: elementsSession,
            apiClient: configuration.apiClient,
            checkoutSavedPaymentMethodUpdater: checkout
        )
        analyticsHelper.logSavedPaymentMethodRemoved(paymentMethod: paymentMethod)

        // if it's the default pm, unset the default
        if paymentMethod == defaultPaymentMethod {
            defaultPaymentMethod = nil
        }

        // Update savedPaymentMethods
        self.savedPaymentMethods.removeAll(where: { $0.stripeId == paymentMethod.stripeId })

        // Update UI
        regenerateUI()
        _ = viewController.bottomSheetController?.popContentViewController()
    }

    func didUpdate(viewController: UpdatePaymentMethodViewController,
                   paymentMethod: STPPaymentMethod) async -> UpdatePaymentMethodResult {
        var errors: [Swift.Error] = []

        // Perform update if needed
        if let updateParams = viewController.updateParams,
           case .card(let paymentMethodCardParams, let billingDetails) = updateParams {
            let updateParams = STPPaymentMethodUpdateParams(card: paymentMethodCardParams, billingDetails: billingDetails)
            let hasOnlyChangedCardBrand = viewController.hasOnlyChangedCardBrand(originalPaymentMethod: paymentMethod,
                                                                                 updatedPaymentMethodCardParams: paymentMethodCardParams,
                                                                                 updatedBillingDetailsParams: billingDetails)
            if case .failure(let error) = await updateCard(paymentMethod: paymentMethod,
                                                           updateParams: updateParams,
                                                           hasOnlyChangedCardBrand: hasOnlyChangedCardBrand) {
                errors.append(error)
            }
        }

        // Update default payment method if needed
        if viewController.shouldSetAsDefault {
            if case .failure(let error) = await updateDefault(paymentMethod: paymentMethod) {
                errors.append(error)
            }
        }

        guard errors.isEmpty else {
            return .failure(errors)
        }

        // Update UI
        regenerateUI()
        _ = viewController.bottomSheetController?.popContentViewController()
        return .success
    }

    private func updateCard(paymentMethod: STPPaymentMethod, updateParams: STPPaymentMethodUpdateParams, hasOnlyChangedCardBrand: Bool) async -> Result<Void, Swift.Error> {
        do {
            // Update the payment method
            let updatedPaymentMethod = try await loadResult.customerProvider.update(
                paymentMethod: paymentMethod,
                with: updateParams,
                elementsSession: elementsSession,
                apiClient: configuration.apiClient,
                checkoutSavedPaymentMethodUpdater: checkout
            )

            // Update savedPaymentMethods
            if let row = self.savedPaymentMethods.firstIndex(where: { $0.stripeId == updatedPaymentMethod.stripeId }) {
                self.savedPaymentMethods[row] = updatedPaymentMethod
            }
            return .success(())
        } catch {
            return hasOnlyChangedCardBrand ? .failure(NSError.stp_cardBrandNotUpdatedError()) : .failure(NSError.stp_genericErrorOccurredError())
        }
    }

    private func updateDefault(paymentMethod: STPPaymentMethod) async -> Result<Void, Swift.Error> {
        do {
            // Update the payment method
            _ = try await loadResult.customerProvider.setAsDefaultPaymentMethod(
                paymentMethod.stripeId,
                elementsSession: elementsSession,
                apiClient: configuration.apiClient
            )
            defaultPaymentMethod = paymentMethod
            return .success(())
        } catch {
            return .failure(NSError.stp_defaultPaymentMethodNotUpdatedError())
        }
    }

    func shouldCloseSheet(_: UpdatePaymentMethodViewController) {
        didCancel()
    }
}

extension PaymentSheetVerticalViewController: PaymentMethodFormViewControllerDelegate {
    func didUpdate(_ viewController: PaymentMethodFormViewController) {
        error = nil  // clear error
        updateUI()
        if viewController.paymentOption != nil {
            analyticsHelper.logFormCompleted(paymentMethodTypeIdentifier: viewController.paymentMethodType.identifier)
        }

        if let instantDebitsFormElement = viewController.form as? InstantDebitsPaymentMethodElement {
            let incentive = instantDebitsFormElement.displayableIncentive
            paymentMethodListViewController?.setIncentive(incentive)
        }
    }

    func updateErrorLabel(for error: Swift.Error?) {
        self.error = error
        updateError()
    }
}

extension PaymentSheetVerticalViewController: WalletHeaderViewDelegate {
    func walletHeaderViewApplePayButtonTapped(_ header: PaymentSheetViewController.WalletHeaderView) {
        pay(with: .applePay)
    }

    func walletHeaderViewPayWithLinkTapped(_ header: PaymentSheetViewController.WalletHeaderView) {
        guard !isFlowController else {
            if canPresentLinkOnWalletButton {
                presentLinkInFlowController()
            } else {
                // If flow controller, note that the button was tapped and dismiss
                isLinkWalletButtonSelected = true
                flowControllerDelegate?.flowControllerViewControllerShouldClose(self, didCancel: false)
            }
            return
        }

        paymentSheetDelegate?.paymentSheetViewControllerDidSelectPayWithLink(self)
    }
}

// MARK: - ElementDelegate
/// Used for CVC Recollection - we are the delegate of the CVC element
extension PaymentSheetVerticalViewController: ElementDelegate {
    func continueToNextField(element: Element) {
        updateUI()
    }

    func didUpdate(element: Element) {
        self.error = nil
        updateUI()
    }
}
