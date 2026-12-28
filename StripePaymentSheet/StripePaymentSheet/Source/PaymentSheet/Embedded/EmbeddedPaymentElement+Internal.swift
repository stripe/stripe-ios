//
//  EmbeddedPaymentElement+Internal.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 10/10/24.
//
import SafariServices
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension EmbeddedPaymentElement {
    struct PendingBillingAddressSyncSelection {
        let paymentMethod: STPPaymentMethod
        let previousSelection: RowButtonType?
        let previousPaymentOption: PaymentOption?
    }

    @MainActor
    static func makeView(
        configuration: Configuration,
        loadResult: PaymentSheetLoader.LoadResult,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        previousSelection: RowButtonType? = nil,
        selectsCustomerDefault: Bool = true,
        previousSelectedRowChangeButtonState: (shouldShowChangeButton: Bool, sublabel: String?)? = nil,
        placesLinkFirst: Bool = false,
        linkInlineVerificationView: EmbeddedLinkInlineVerificationView? = nil,
        linkOnlyPaymentDetails: ConsumerPaymentDetails? = nil,
        delegate: EmbeddedPaymentMethodsViewDelegate? = nil
    ) -> EmbeddedPaymentMethodsView {
        // Restore the customer's previous payment method.
        // Caveats:
        // - Only payment method details (including checkbox state) and billing details are restored
        // - Only restored if the previous input resulted in a completed form i.e. partial or invalid input is still discarded

        let shouldShowApplePay = PaymentSheet.isApplePayEnabled(elementsSession: loadResult.elementsSession, configuration: configuration)
        let shouldShowLink = PaymentSheet.shouldShowLinkButton(elementsSession: loadResult.elementsSession, configuration: configuration)
        let savedPaymentMethodAccessoryType = RowButton.RightAccessoryButton.getAccessoryButtonType(
            savedPaymentMethodsCount: loadResult.savedPaymentMethods.count,
            isFirstCardCoBranded: loadResult.savedPaymentMethods.first?.isCoBrandedCard ?? false,
            isCBCEligible: loadResult.elementsSession.isCardBrandChoiceEligible,
            allowsRemovalOfLastSavedPaymentMethod: loadResult.elementsSession.paymentMethodRemoveLast(configuration: configuration),
            allowsPaymentMethodRemoval: loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: loadResult.elementsSession),
            allowsPaymentMethodUpdate: loadResult.customerProvider.allowsPaymentMethodUpdate(elementsSession: loadResult.elementsSession),
            omitChevron: configuration.appearance.embeddedPaymentElement.row.style.omitChevronInAccessoryButton
        )
        let initialSelection: RowButtonType? = {
            // First, respect the previous selection
            if let previousSelection {
                return previousSelection
            }
            guard selectsCustomerDefault else { return nil }

            if loadResult.preselectLink {
                return .link
            }

            // If there's no previous customer input, default to the customer's default or the first saved payment method, if any
            let customerDefault = CustomerPaymentOption.selectedPaymentMethod(for: loadResult.customerProvider.customerID, elementsSession: loadResult.elementsSession, surface: .paymentSheet)
            switch customerDefault {
            case .applePay:
                return .applePay
            case .link where shouldShowLink:
                return .link
            case .link, .stripeId, nil:
                return loadResult.savedPaymentMethods.first.map { .saved(paymentMethod: $0) }
            }
        }()
        // The Link row is hidden while it's expanded for verification, so it can't start out selected.
        let resolvedInitialSelection = linkInlineVerificationView != nil && initialSelection == .link ? nil : initialSelection
        let mandateProvider = VerticalListMandateProvider(
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            elementsSession: loadResult.elementsSession,
            intent: loadResult.intent,
            analyticsHelper: analyticsHelper,
            shouldShowForm: {
                EmbeddedPaymentElement.shouldShowForm($0, configuration: configuration)
            }
        )
        return EmbeddedPaymentMethodsView(
            initialSelectedRowType: resolvedInitialSelection,
            initialSelectedRowChangeButtonState: previousSelectedRowChangeButtonState,
            paymentMethodTypes: loadResult.paymentMethodTypes,
            savedPaymentMethod: loadResult.savedPaymentMethods.first,
            appearance: configuration.appearance,
            shouldShowApplePay: shouldShowApplePay,
            shouldShowLink: shouldShowLink,
            linkBrand: configuration.resolvedLinkBrand(elementsSession: loadResult.elementsSession, linkAccount: LinkAccountContext.shared.account),
            linkBrandProvider: { [configuration, elementsSession = loadResult.elementsSession] in
                configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
            },
            placesLinkFirst: placesLinkFirst,
            linkInlineVerificationView: linkInlineVerificationView,
            linkOnlyPaymentDetails: linkOnlyPaymentDetails,
            savedPaymentMethodAccessoryType: savedPaymentMethodAccessoryType,
            mandateProvider: mandateProvider,
            shouldShowMandate: configuration.embeddedViewDisplaysMandateText,
            savedPaymentMethods: loadResult.savedPaymentMethods,
            currency: loadResult.intent.currency,
            incentive: loadResult.elementsSession.incentive,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            featuredInstitutionsLoader: loadResult.featuredInstitutionsLoader,
            analyticsHelper: analyticsHelper,
            delegate: delegate
        )
    }

    /// Helper method to inform delegate only if the payment option changed
    func informDelegateIfPaymentOptionUpdated() {
        // Checkout rebuilds EPE while applying the billing update. Don't publish the tapped
        // payment method until that update finishes and the refreshed view restores its selection.
        guard pendingBillingAddressSyncSelection == nil else { return }
        if lastUpdatedPaymentOption != paymentOption {
            delegate?.embeddedPaymentElementDidUpdatePaymentOption(embeddedPaymentElement: self)
            lastUpdatedPaymentOption = paymentOption
        }
    }

    // Helper method to create Form VC for a payment method row, if applicable.
    static func makeFormViewControllerIfNecessary(
        selection: RowButtonType?,
        previousPaymentOption: PaymentOption?,
        configuration: Configuration,
        customerProvider: CustomerProvider,
        intent: Intent,
        elementsSession: STPElementsSession,
        savedPaymentMethods: [STPPaymentMethod],
        analyticsHelper: PaymentSheetAnalyticsHelper,
        paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper?,
        stripeBalanceFinancialAccounts: StripeBalanceFinancialAccounts?,
        checkoutBillingAddressUpdater: CheckoutSessionBillingAddressUpdater?,
        formCache: PaymentMethodFormCache,
        delegate: EmbeddedFormViewControllerDelegate
    ) -> EmbeddedFormViewController? {
        guard case let .new(paymentMethodType) = selection else {
            return nil
        }

        // The Bank row opens the Link wallet instead.
        if paymentMethodType.isLinkBankPayment && bankRowOpensLinkWallet(elementsSession: elementsSession, configuration: configuration) {
            return nil
        }

        let formViewController = EmbeddedFormViewController(
            configuration: configuration,
            customerProvider: customerProvider,
            intent: intent,
            elementsSession: elementsSession,
            shouldUseNewCardNewCardHeader: savedPaymentMethods.first?.type == .card,
            paymentMethodType: paymentMethodType,
            previousPaymentOption: previousPaymentOption,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: stripeBalanceFinancialAccounts,
            checkoutBillingAddressUpdater: checkoutBillingAddressUpdater,
            formCache: formCache,
            delegate: delegate
        )

        if Self.shouldShowForm(formViewController.form, configuration: configuration) {
            return formViewController
        } else {
            return nil
        }
    }
}

// MARK: - EmbeddedPaymentMethodsViewDelegate

extension EmbeddedPaymentElement: EmbeddedPaymentMethodsViewDelegate {

    func embeddedPaymentMethodsViewDidUpdateHeight() {
        delegate?.embeddedPaymentElementDidUpdateHeight(embeddedPaymentElement: self)
    }

    func embeddedPaymentMethodsViewWillSelect(_ rowButtonType: RowButtonType) {
        linkInlineAuth?.endInlineEntry()
        guard checkout != nil,
              case .saved(let paymentMethod) = rowButtonType else {
            // Link is saved as the default once something is picked in the Link wallet.
            if !(rowButtonType == .link && linkRowSelectionOpensWallet(linkWasSelected: embeddedPaymentMethodsView.selectedRowButton?.type == .link)) {
                persistDefaultPaymentMethodSelection(rowButtonType)
            }
            return
        }
        // Save the current selection now; the tap callback uses it after the selected row changes.
        pendingBillingAddressSyncSelection = .init(
            paymentMethod: paymentMethod,
            previousSelection: embeddedPaymentMethodsView.selectedRowButton?.type,
            previousPaymentOption: _paymentOption
        )
    }

    func embeddedPaymentMethodsViewDidUpdateSelection() {
        let selection = embeddedPaymentMethodsView.selectedRowButton?.type
        if (selection == .link && linkRowOpensWallet) || isBankRowOpeningLinkWallet(selection) {
            // Link has no form, so keep the previous form's accepted option in case the wallet is closed.
            paymentOptionToRestoreAfterLinkWallet = selectedFormViewController?.paymentOptionToRestoreOnCancellation
        }

        // 1. Update the currently selection's form VC to match the selection.
        // Note `paymentOption` derives from this property
        self.selectedFormViewController = Self.makeFormViewControllerIfNecessary(
            selection: embeddedPaymentMethodsView.selectedRowButton?.type,
            // Carry the accepted option into the next form so cancel can restore the previous row.
            previousPaymentOption: selectedFormViewController?.paymentOptionToRestoreOnCancellation,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: savedPaymentMethods,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts,
            checkoutBillingAddressUpdater: checkout,
            formCache: formCache,
            delegate: self
        )

        // 2. Inform the delegate of the updated payment option if there is no form. If there is a form, we don't want to inform the delegate b/c the paymentOption is in an indeterminate state until the customer completes or cancels out of the form.
        // The same goes for a Link or Bank row that opens the Link wallet.
        if self.selectedFormViewController == nil,
           !(selection == .link && linkRowSelectionOpensWallet(linkWasSelected: embeddedPaymentMethodsView.previousSelectedRowButton?.type == .link)),
           !isBankRowOpeningLinkWallet(selection) {
            informDelegateIfPaymentOptionUpdated()
        }
    }

    func embeddedPaymentMethodsViewLinkMandateText() -> NSAttributedString? {
        // The Link wallet already showed the mandate for payment details picked there.
        guard let linkPaymentDetails, linkPaymentDetails.stripeID == preselectedLinkPaymentDetailsID else { return nil }
        return Self.linkMandateText(for: linkPaymentDetails, context: makeLinkContext(linkAccount: LinkAccountContext.shared.account))
    }

    func embeddedPaymentMethodsViewDidTapPaymentMethodRow() {
        // 😓 Note: This method depends on `embeddedPaymentMethodsViewDidUpdateSelection` being called *before* this method is called when a row is tapped.
        guard let selectedFormViewController else {
            handleSelectionWithoutForm()
            return
        }
        // Present the current selection's form VC
        updateCardFormLinkStepUp(for: selectedFormViewController)
        delegate?.embeddedPaymentElementWillPresent(embeddedPaymentElement: self)
        let bottomSheet = bottomSheetController(with: selectedFormViewController)
        stpAssert(selectedFormViewController.delegate != nil)
        presentSheet(bottomSheet)
    }

    private func handleSelectionWithoutForm() {
        // We aren't in Checkout, or this selection doesn't need a billing sync.
        guard let pendingSelection = pendingBillingAddressSyncSelection,
              let checkout else {
            pendingBillingAddressSyncSelection = nil
            if isBankRowOpeningLinkWallet(embeddedPaymentMethodsView.selectedRowButton?.type) {
                switch configuration.formSheetAction {
                case .continue:
                    // The bank account picked in the wallet replaces the list with the Link-only row. Closing the wallet undoes the tap.
                    presentLinkWallet(revertsSelectionOnClose: true, source: .bankRow)
                case .confirm(let completion):
                    // The wallet pays with the bank account the customer picks, the same way the bank form sheet pays.
                    payInLinkWallet(opensFromBankRow: true, completion: completion)
                }
                return
            }
            if embeddedPaymentMethodsView.selectedRowButton?.type == .link {
                let linkWasSelected = embeddedPaymentMethodsView.previousSelectedRowButton?.type == .link
                if linkRowSelectionOpensWallet(linkWasSelected: linkWasSelected) {
                    // A tap that newly selected Link is undone if the customer closes the wallet; "Change" keeps what they had.
                    presentLinkWallet(revertsSelectionOnClose: !linkWasSelected)
                    return
                }
                // Show the Link payment details it pays with again, if any.
                updateChangeButtonAndSublabelState(for: .link)
            }
            persistDefaultPaymentMethodSelection(embeddedPaymentMethodsView.selectedRowButton?.type)
            informDelegateIfPaymentOptionUpdated()
            completeImmediateRowSelectionIfNeeded()
            return
        }
        embeddedPaymentMethodsView.isUserInteractionEnabled = false
        let loadingRow = embeddedPaymentMethodsView.selectedRowButton
        loadingRow?.setLoading(true)

        Task { @MainActor [weak self, weak loadingRow] in
            guard let self else { return }
            do {
                try await checkout.syncBillingAddress(from: pendingSelection.paymentMethod.billingDetails)
                self.finishSelectionAfterBillingAddressSync(
                    for: pendingSelection,
                    loadingRow: loadingRow
                )
            } catch {
                self.restoreSelectionAfterBillingSyncFailure(
                    error,
                    pendingSelection: pendingSelection,
                    loadingRow: loadingRow
                )
            }
        }
    }

    private func finishSelectionAfterBillingAddressSync(
        for pendingSelection: PendingBillingAddressSyncSelection,
        loadingRow: RowButton?
    ) {
        let didReselectPaymentMethod = embeddedPaymentMethodsView.selectSavedPaymentMethod(
            withStripeId: pendingSelection.paymentMethod.stripeId
        )
        let selectedRow = embeddedPaymentMethodsView.selectedRowButton
        loadingRow?.setLoading(false, animated: loadingRow === selectedRow)
        selectedRow?.setLoading(false)
        pendingBillingAddressSyncSelection = nil
        embeddedPaymentMethodsView.isUserInteractionEnabled = true

        guard didReselectPaymentMethod else {
            informDelegateIfPaymentOptionUpdated()
            return
        }
        persistDefaultPaymentMethodSelection(selectedRow?.type)
        informDelegateIfPaymentOptionUpdated()
        completeImmediateRowSelectionIfNeeded()
    }

    private func restoreSelectionAfterBillingSyncFailure(
        _ error: Error,
        pendingSelection: PendingBillingAddressSyncSelection,
        loadingRow: RowButton?
    ) {
        loadingRow?.setLoading(false)
        embeddedPaymentMethodsView.resetSelectionToLastSelection()
        _ = restoreAcceptedForm(
            from: pendingSelection.previousPaymentOption,
            for: pendingSelection.previousSelection
        )
        if let restoredSelection = embeddedPaymentMethodsView.selectedRowButton?.type {
            updateChangeButtonAndSublabelState(for: restoredSelection)
        }
        pendingBillingAddressSyncSelection = nil
        embeddedPaymentMethodsView.isUserInteractionEnabled = true
        informDelegateIfPaymentOptionUpdated()
        embeddedPaymentMethodsView.setError(error)
#if !os(visionOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
#endif
    }

    func completeImmediateRowSelectionIfNeeded() {
        if case .immediateAction(let didSelectPaymentOption) = configuration.rowSelectionBehavior {
            didSelectPaymentOption()
        }
    }

    func persistDefaultPaymentMethodSelection(_ rowButtonType: RowButtonType?) {
        let paymentOption: CustomerPaymentOption
        switch rowButtonType {
        case .applePay:
            paymentOption = .applePay
        case .link:
            paymentOption = .link
        case .saved(let paymentMethod):
            paymentOption = .stripeId(paymentMethod.stripeId)
        case .new, nil:
            return
        }
        CustomerPaymentOption.setLocalDefaultPaymentMethod(
            paymentOption,
            forCustomer: loadResult.customerProvider.customerID
        )
    }

    func embeddedPaymentMethodsViewDidTapViewMoreSavedPaymentMethods(selectedSavedPaymentMethod: STPPaymentMethod?) {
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
            let bottomSheetVC = bottomSheetController(with: updateViewController)
            presentSheet(bottomSheetVC)
            return
        }

        let verticalSavedPaymentMethodsViewController = VerticalSavedPaymentMethodsViewController(
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            checkout: checkout,
            checkoutSavedPaymentMethodUpdater: checkout,
            selectedPaymentMethod: selectedSavedPaymentMethod,
            paymentMethods: savedPaymentMethods,
            elementsSession: elementsSession,
            analyticsHelper: analyticsHelper,
            defaultPaymentMethod: defaultPaymentMethod
        )
        verticalSavedPaymentMethodsViewController.delegate = self
        let bottomSheetVC = bottomSheetController(with: verticalSavedPaymentMethodsViewController)
        presentSheet(bottomSheetVC)
    }

    private func presentSheet(_ sheet: any PaymentSheetContainer) {
        guard let presentingViewController = resolvedPresentingViewController else {
            if checkout != nil {
                // Checkout merchants can't set `presentingViewController`, and we only present in response to the customer interacting with `view`, so we should always find one.
                // Logging an unexpected error also fires an stpAssertionFailure.
                STPAnalyticsClient.sharedClient.log(
                    analytic: UnexpectedCheckoutElementsErrorAnalytic(
                        errorCode: .paymentElementViewPresentingViewControllerUnavailable,
                        errorMessage: "Payment Element couldn't find a view controller to present from."
                    )
                )
            } else {
                assertionFailure("Presenting view controller not found, set EmbeddedPaymentElement.presentingViewController.")
            }
            return
        }
        presentedSheet = sheet
        presentingViewController.presentAsSheet(sheet)
    }

    func willDisplayForm(for rowButtonType: RowButtonType?) -> Bool {
        // Attempt to create a form and return whether one is created
        return Self.makeFormViewControllerIfNecessary(
            selection: rowButtonType,
            previousPaymentOption: nil, // This is just to check if there's a form, so this data isn't necessary
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: savedPaymentMethods,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: nil, // This is just to check if there's a form, so this data isn't necessary
            stripeBalanceFinancialAccounts: nil,
            checkoutBillingAddressUpdater: checkout,
            formCache: .init(),  // Use a fresh form cache to ensure forms aren't re-added to a different view controller's hierarchy
            delegate: self
        ) != nil
    }
}

// MARK: UpdatePaymentMethodViewControllerDelegate
extension EmbeddedPaymentElement: UpdatePaymentMethodViewControllerDelegate {
    func didRemove(viewController: UpdatePaymentMethodViewController, paymentMethod: StripePayments.STPPaymentMethod) {
        // Detach the payment method from the customer
        loadResult.customerProvider.detach(
            paymentMethod: paymentMethod,
            elementsSession: elementsSession,
            apiClient: configuration.apiClient,
            checkoutSavedPaymentMethodUpdater: checkout
        )
        analyticsHelper.logSavedPaymentMethodRemoved(paymentMethod: paymentMethod)

        // if it's the default pm, unset it
        if paymentMethod == defaultPaymentMethod {
            defaultPaymentMethod = nil
        }

        // Update savedPaymentMethods
        self.savedPaymentMethods.removeAll(where: { $0.stripeId == paymentMethod.stripeId })

        let accessoryType = getAccessoryButton(savedPaymentMethods: savedPaymentMethods)
        embeddedPaymentMethodsView.updateSavedPaymentMethodRow(savedPaymentMethods,
                                                               isSelected: false,
                                                               accessoryType: accessoryType)
        presentedSheet?.presentingViewController?.dismiss(animated: true)
    }

    func didUpdate(viewController: UpdatePaymentMethodViewController,
                   paymentMethod: StripePayments.STPPaymentMethod) async -> UpdatePaymentMethodResult {
        var errors: [Error] = []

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

        let accessoryType = getAccessoryButton(savedPaymentMethods: savedPaymentMethods)
        let isSelected = embeddedPaymentMethodsView.selectedRowButton?.type.isSaved ?? false
        embeddedPaymentMethodsView.updateSavedPaymentMethodRow(savedPaymentMethods,
                                                               isSelected: isSelected,
                                                               accessoryType: accessoryType)
        presentedSheet?.presentingViewController?.dismiss(animated: true)
        return .success
    }

    private func updateCard(paymentMethod: StripePayments.STPPaymentMethod,
                            updateParams: StripePayments.STPPaymentMethodUpdateParams,
                            hasOnlyChangedCardBrand: Bool) async -> Result<Void, Error> {
        do {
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

    private func updateDefault(paymentMethod: StripePayments.STPPaymentMethod) async -> Result<Void, Error> {
        do {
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
        presentedSheet?.presentingViewController?.dismiss(animated: true)
    }

    private func getAccessoryButton(savedPaymentMethods: [STPPaymentMethod]) -> RowButton.RightAccessoryButton.AccessoryType? {
        return RowButton.RightAccessoryButton.getAccessoryButtonType(
            savedPaymentMethodsCount: savedPaymentMethods.count,
            isFirstCardCoBranded: savedPaymentMethods.first?.isCoBrandedCard ?? false,
            isCBCEligible: elementsSession.isCardBrandChoiceEligible,
            allowsRemovalOfLastSavedPaymentMethod: elementsSession.paymentMethodRemoveLast(configuration: configuration),
            allowsPaymentMethodRemoval: loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: elementsSession),
            allowsPaymentMethodUpdate: loadResult.customerProvider.allowsPaymentMethodUpdate(elementsSession: elementsSession),
            omitChevron: configuration.appearance.embeddedPaymentElement.row.style.omitChevronInAccessoryButton
        )
    }
}

extension EmbeddedPaymentElement: VerticalSavedPaymentMethodsViewControllerDelegate {
    func didComplete(
        viewController: VerticalSavedPaymentMethodsViewController,
        with selectedPaymentMethod: STPPaymentMethod?,
        latestPaymentMethods: [STPPaymentMethod],
        didTapToDismiss: Bool,
        defaultPaymentMethod: STPPaymentMethod?
    ) {
        self.savedPaymentMethods = latestPaymentMethods
        // Update our default payment method to be the latest from the manage screen in case of update
        self.defaultPaymentMethod = defaultPaymentMethod
        let accessoryType = getAccessoryButton(
            savedPaymentMethods: latestPaymentMethods
        )

        // Select the *saved payment method if we selected a payment method
        // or
        // there are still saved payment methods & the saved payment method was previously selected to presenting
        let isSelected = (latestPaymentMethods.count > 1 && selectedPaymentMethod != nil) ||
        (embeddedPaymentMethodsView.selectedRowButton?.type.isSaved ?? false && latestPaymentMethods.count > 0)
        embeddedPaymentMethodsView.updateSavedPaymentMethodRow(savedPaymentMethods,
                                                               isSelected: isSelected,
                                                               accessoryType: accessoryType)
        presentedSheet?.presentingViewController?.dismiss(animated: true)
    }
}

// MARK: - EmbeddedPaymentElement.PaymentOptionDisplayData

extension EmbeddedPaymentElement.PaymentOptionDisplayData {
    init(paymentOption: PaymentOption, mandateText: NSAttributedString?, currency: String?, iconStyle: PaymentSheet.Appearance.IconStyle, linkBrand: LinkBrand = .link) {
        self.mandateText = mandateText
        self.labels = .init(paymentOption: paymentOption, linkBrand: linkBrand)
        self.image = paymentOption.makeIcon(currency: currency, iconStyle: iconStyle) // TODO: https://jira.corp.stripe.com/browse/MOBILESDK-2604 Refactor this!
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
            paymentMethodType = STPPaymentMethodType.link.identifier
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

extension EmbeddedPaymentElement: EmbeddedFormViewControllerDelegate {
    func embeddedFormViewControllerShouldConfirm(
        _ embeddedFormViewController: EmbeddedFormViewController,
        with paymentOption: PaymentOption,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        Task { @MainActor in
            let (result, deferredIntentConfirmationType) = await _confirm(paymentOption: paymentOption, authContext: embeddedFormViewController)
            completion(result, deferredIntentConfirmationType)
        }
    }

    func embeddedFormViewControllerDidCompleteConfirmation(_ embeddedFormViewController: EmbeddedFormViewController, result: PaymentSheetResult) {
        embeddedFormViewController.dismiss(animated: true) {
            if case let .confirm(completion) = self.configuration.formSheetAction {
                completion(result)
            }
        }
    }

    func restoreAcceptedForm(
        from paymentOption: PaymentOption?,
        for selection: RowButtonType?
    ) -> Bool {
        guard case let .new(paymentMethodType) = selection,
              let paymentOption,
              paymentOption.formConfirmParamsForCancellationRestoration?.paymentMethodType == paymentMethodType else {
            return false
        }

        // The cached form contains the canceled edits. Rebuild it from the last accepted option.
        formCache[paymentMethodType] = nil
        selectedFormViewController = Self.makeFormViewControllerIfNecessary(
            selection: selection,
            previousPaymentOption: paymentOption,
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            intent: intent,
            elementsSession: elementsSession,
            savedPaymentMethods: savedPaymentMethods,
            analyticsHelper: analyticsHelper,
            paymentMethodMessagingPromotionsHelper: loadResult.paymentMethodMessagingPromotionsHelper,
            stripeBalanceFinancialAccounts: loadResult.stripeBalanceFinancialAccounts,
            checkoutBillingAddressUpdater: checkout,
            formCache: formCache,
            delegate: self
        )
        return selectedFormViewController != nil
    }

    func embeddedFormViewControllerDidCancel(_ embeddedFormViewController: EmbeddedFormViewController) {
        let previousSelection = embeddedPaymentMethodsView.previousSelectedRowButton?.type
        let currentSelection = embeddedPaymentMethodsView.selectedRowButton?.type
        let paymentOptionToRestore = embeddedFormViewController.paymentOptionToRestoreOnCancellation

        if previousSelection == currentSelection {
            // Re-selecting the same row doesn't rebuild its form, so restore it explicitly.
            if !restoreAcceptedForm(from: paymentOptionToRestore, for: currentSelection),
               lastUpdatedPaymentOption != paymentOption {
                embeddedPaymentMethodsView.resetSelection()
            }
        } else {
            // Changing rows rebuilds the previous form from `paymentOptionToRestoreOnCancellation`.
            embeddedPaymentMethodsView.resetSelectionToLastSelection()
        }

        // Show change button if the newly selected row needs it
        if let currentSelection = embeddedPaymentMethodsView.selectedRowButton?.type {
            updateChangeButtonAndSublabelState(for: currentSelection)
        }

        embeddedFormViewController.dismiss(animated: true) {
            if case let .confirm(completion) = self.configuration.formSheetAction {
                completion(.canceled)
            }
        }
    }

    func embeddedFormViewControllerDidTapLinkStepUp(_ embeddedFormViewController: EmbeddedFormViewController) {
        presentLinkFromCardForm(embeddedFormViewController)
    }

    func embeddedFormViewControllerDidContinue(_ embeddedFormViewController: EmbeddedFormViewController) {
        embeddedFormViewController.capturePaymentOptionForCancellationRestoration()

        // Show change button if the selected row needs it
        if let newSelectedType = embeddedPaymentMethodsView.selectedRowButton?.type {
            updateChangeButtonAndSublabelState(for: newSelectedType)
        }
        embeddedFormViewController.dismiss(animated: true)
        informDelegateIfPaymentOptionUpdated()
        if case .immediateAction(let didSelectPaymentOption) = configuration.rowSelectionBehavior {
            didSelectPaymentOption()
        }
    }

    // Updates whether or not the change button shows and what sublabel (if any) the selected row button shows
    func updateChangeButtonAndSublabelState(for type: RowButtonType) {
        if type == .link {
            updateLinkChangeButtonAndSublabelState()
            return
        }
        guard let _paymentOption,
              let displayData = paymentOption,
              case .new = type,
              selectedFormViewController != nil else {
            embeddedPaymentMethodsView.selectedRowChangeButtonState = (false, nil)
            return
        }

        // Don't show the change button for the disclosure style
        let shouldShowChangeButton = configuration.appearance.embeddedPaymentElement.row.style != .flatWithDisclosure
        if shouldShowChangeButton {
            embeddedPaymentMethodsView.selectedRowButton?.addChangeButton()
        }

        // Add a sublabel
        let sublabel: String? = {
            switch type.paymentMethodType {
            case .stripe(.card):
                guard case .new(confirmParams: let params) = _paymentOption else {
                    return nil
                }
                let brand = STPCardValidator.brand(for: params.paymentMethodParams.card)
                let brandString = brand == .unknown ? nil : STPCardBrandUtilities.stringFrom(brand)
                return [brandString, displayData.label].compactMap({ $0 }).joined(separator: " ")
            case .stripe(.USBankAccount):
                return displayData.label
            default:
                return nil
            }
        }()
        // Only overwrite the existing sublabel if we have a new one
        if let sublabel {
            embeddedPaymentMethodsView.selectedRowButton?.setSublabel(text: sublabel)
        }

        embeddedPaymentMethodsView.selectedRowChangeButtonState = (shouldShowChangeButton, sublabel)
    }

    /// The selected Link row shows the payment details picked in the Link wallet, e.g. "Visa •••• 4242", and a "Change" button.
    private func updateLinkChangeButtonAndSublabelState() {
        guard let linkRowButton = embeddedPaymentMethodsView.selectedRowButton, linkRowButton.type == .link else { return }
        // The Link-only row shows its payment details itself.
        guard !embeddedPaymentMethodsView.showsOnlyLink else {
            embeddedPaymentMethodsView.selectedRowChangeButtonState = nil
            embeddedPaymentMethodsView.updateMandate()
            return
        }
        // The mandate depends on the payment details too.
        defer { embeddedPaymentMethodsView.updateMandate() }
        let linkBrand = configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: LinkAccountContext.shared.account)
        guard let sublabel = linkConfirmOption?.displayPaymentSheetSubLabel(brand: linkBrand) else {
            embeddedPaymentMethodsView.selectedRowChangeButtonState = (false, nil)
            if linkRowButton.isDisplayingAccessoryView {
                linkRowButton.removeChangeButton(shouldClearSublabel: false)
            }
            embeddedPaymentMethodsView.updateLinkRow(for: LinkAccountContext.shared.account)
            return
        }
        // Don't show the change button for the disclosure style
        let shouldShowChangeButton = configuration.appearance.embeddedPaymentElement.row.style != .flatWithDisclosure
        if shouldShowChangeButton, !linkRowButton.isDisplayingAccessoryView {
            linkRowButton.addChangeButton()
        }
        embeddedPaymentMethodsView.selectedRowChangeButtonState = (shouldShowChangeButton, sublabel)
        linkRowButton.setSublabel(text: sublabel)
    }
}

extension EmbeddedPaymentElement {

    func _confirm(paymentOption: PaymentOption, authContext: STPAuthenticationContext) async -> (
        result: PaymentSheetResult,
        deferredIntentConfirmationType: STPAnalyticsClient.DeferredIntentConfirmationType?
    ) {
        guard !hasConfirmedIntent else {
            return (.failed(error: PaymentSheetError.embeddedPaymentElementAlreadyConfirmedIntent), nil)
        }

        if let latestUpdateContext {
            switch latestUpdateContext.status {
            case .inProgress:
                // Fail confirmation immediately if an update is in progress, rather than waiting for it to complete.
                // This prevents scenarios where the user might confirm an outdated state, such as agreeing to pay X
                // but actually being charged Y due to an in-flight update changing the amount.
                let errorMessage = "confirm was called when an update task is in progress. This is not allowed, wait for updates to complete before calling confirm."
                let error = PaymentSheetError.integrationError(nonPIIDebugDescription: errorMessage)
                return (.failed(error: error), nil)
            case .succeeded:
                // The view is in sync with the intent. Continue on with confirm!
                break
            case .failed(error: let error):
                return (.failed(error: error), nil)
            case .canceled:
                let errorMessage = "confirm was called when the current update task is canceled. This shouldn't be possible; the current update task should only cancel if another task began."
                stpAssertionFailure(errorMessage)
                let error = PaymentSheetError.unknown(debugDescription: errorMessage)
                let errorAnalytic = ErrorAnalytic(event: .unexpectedPaymentSheetError, error: error)
                STPAnalyticsClient.sharedClient.log(analytic: errorAnalytic)
                return (.failed(error: error), nil)
            }
        }

        embeddedPaymentMethodsView.isUserInteractionEnabled = false

        let (result, deferredIntentConfirmationType) = await PaymentSheet.confirm(
            configuration: configuration,
            customerProvider: loadResult.customerProvider,
            nativeSheetPresentation: nativeSheetPresentation,
            authenticationContext: authContext,
            intent: intent,
            elementsSession: elementsSession,
            paymentOption: paymentOption,
            paymentHandler: paymentHandler,
            integrationShape: .embedded,
            confirmationChallenge: confirmationChallenge,
            analyticsHelper: analyticsHelper
        )

        analyticsHelper.logPayment(
            paymentOption: paymentOption,
            result: result,
            deferredIntentConfirmationType: deferredIntentConfirmationType
        )

        if case .completed = result {
            hasConfirmedIntent = true
        } else {
            // Re-enable interaction for failed and canceled results
            embeddedPaymentMethodsView.isUserInteractionEnabled = true
        }

        return (result, deferredIntentConfirmationType)
    }

    func bottomSheetController(with viewController: BottomSheetContentViewController) -> any PaymentSheetContainer {
        return PaymentSheetContainerFactory.make(
            contentViewController: viewController,
            appearance: configuration.appearance,
            usesNativeSheet: nativeSheetPresentation.usesNativeSheet,
            checkoutSessionID: analyticsHelper.checkoutSessionID,
            didCancelNative3DS2: {
            stpAssertionFailure("3DS2 was triggered unexpectedly")
        })
    }

    func clearPaymentOptionIfNeeded() {
        guard case .immediateAction = configuration.rowSelectionBehavior,
           case .confirm = configuration.formSheetAction else {
            return
        }

        clearPaymentOption()
    }

    static func validateRowSelectionConfiguration(
        configuration: Configuration,
        customerProvider: CustomerProvider
    ) throws {
        switch configuration.rowSelectionBehavior {
        case .immediateAction:
            if case .confirm = configuration.formSheetAction, configuration.applePay != nil || customerProvider.hasCustomer {
                // Fail init if the merchant is using immediateAction and confirm form sheet action along w/ either a Customer or Apple Pay configuration
                throw PaymentSheetError.integrationError(nonPIIDebugDescription: "Using .immediateAction with .confirm form sheet action is not supported when Apple Pay or a customer configuration is provided. Use .default row selection behavior or disable Apple Pay and saved payment methods.")
            }
        default:
            if case .flatWithDisclosure = configuration.appearance.embeddedPaymentElement.row.style {
                // Fail init if the merchant is using the flatWithDisclosure style without the immediateAction behavior since flatWithDisclosure does not provide a selected state
                throw PaymentSheetError.integrationError(nonPIIDebugDescription: "Using .flatWithDisclosure row style without .immediateAction row selection behavior is not supported. Use a different style or enable .immediateAction.")
            }
        }
    }

    /// - Returns: Whether or not we should show the given `form` for the given `configuration`.
    nonisolated static func shouldShowForm(_ form: PaymentMethodElement, configuration: EmbeddedPaymentElement.Configuration) -> Bool {
        // If the form collects user input, we definitely show it.
        if form.collectsUserInput {
            return true
        }

        // By default, we don't show or use form VCs if they don't collect user input
        // However: When `rowSelectionBehavior` is `immediateAction` and `embeddedViewDisplaysMandateText` is `true` and the customer selects a PM that has no form but has a mandate, there's a problem.
        // We'd normally show the mandate in the embedded view, but `immediateAction` implies the merchant will immediately confirm or move the customer to a different screen before they can see or consent to the mandate.
        // We therefore show a form with the mandate text and proceed as normal as if it were any other PM with a form (customer can continue or confirm in the sheet).
        let paymentMethodHasNoFormAndHasAMandate = form.collectsUserInput == false && form.getMandateText() != nil
        if
            case .immediateAction = configuration.rowSelectionBehavior,
            configuration.embeddedViewDisplaysMandateText,
            paymentMethodHasNoFormAndHasAMandate
        {
            return true
        } else {
            return false
        }
    }

}

final class PaymentSheetAuthenticationContextViewController: UIViewController {
    let _presentingViewController: UIViewController
    let appearance: PaymentSheet.Appearance

    private var pollingVC: PollingViewController?
    private var shouldPresentPollingVC = false

    init(presentingViewController: UIViewController, appearance: PaymentSheet.Appearance) {
        self._presentingViewController = presentingViewController
        self.appearance = appearance
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension PaymentSheetAuthenticationContextViewController: PaymentSheetAuthenticationContext {

    func present(_ authenticationViewController: UIViewController, completion: @escaping () -> Void) {
        DispatchQueue.main.async {
            self._presentingViewController.present(authenticationViewController, animated: true) {
                completion()
            }
        }
    }

    func dismiss(_ authenticationViewController: UIViewController, completion: (() -> Void)?) {
        DispatchQueue.main.async {
            authenticationViewController.dismiss(animated: true) {
                completion?()
            }
        }
    }

    func presentPollingVCForAction(action: StripePayments.STPPaymentHandlerActionParams, type: StripePayments.STPPaymentMethodType, safariViewController: SFSafariViewController?) {
        let pollingVC = PollingViewController(currentAction: action, viewModel: PollingViewModel(paymentMethodType: type),
                                              appearance: self.appearance, safariViewController: safariViewController)
        // Without a web view in front (e.g. BLIK, MB WAY, Bizum), present the polling view controller right away
        guard safariViewController != nil else {
            self._presentingViewController.present(pollingVC, animated: true)
            return
        }
        // Otherwise, flag it for presentation once the web view is dismissed
        self.pollingVC = pollingVC
        shouldPresentPollingVC = true
    }

    func authenticationContextDidDismiss(_ viewController: UIViewController) {
        // The following code should only be executed if we have dismissed a SFSafariViewController
        guard viewController is SFSafariViewController else { return }

        if let pollingViewController = self.pollingVC, shouldPresentPollingVC {
            self._presentingViewController.present(pollingViewController, animated: true)
            self.shouldPresentPollingVC = false
        }
    }

    public func authenticationPresentingViewController() -> UIViewController {
        return _presentingViewController
    }
}

extension EmbeddedPaymentElement.Configuration.RowSelectionBehavior: Equatable {
   @_spi(InternalOnlyAPI) public static func == (lhs: EmbeddedPaymentElement.Configuration.RowSelectionBehavior, rhs: EmbeddedPaymentElement.Configuration.RowSelectionBehavior) -> Bool {
        switch (lhs, rhs) {
        case (.default, .default):
            return true
        case (.immediateAction, .immediateAction):
            return true
        default:
            return false
        }
    }
}

extension PaymentSheetResult {
    var isCanceledOrFailed: Bool {
        switch self {
        case .canceled, .failed:
            return true
        case .completed:
            return false
        }
    }
}

extension PaymentSheet.Appearance.EmbeddedPaymentElement.Row.Style {
    var omitChevronInAccessoryButton: Bool {
        switch self {
        case .flatWithCheckmark, .flatWithDisclosure:
            return true
        case .flatWithRadio, .floatingButton:
            return false
        }
    }
}
