//
//  PayWithLinkViewController-WalletViewModel.swift
//  StripePaymentSheet
//
//  Created by Ramon Torres on 3/30/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore

@MainActor
protocol PayWithLinkWalletViewModelDelegate: AnyObject {
    func viewModelDidChange(_ viewModel: PayWithLinkViewController.WalletViewModel)
}

extension PayWithLinkViewController {

    @MainActor
    final class WalletViewModel {
        let context: Context
        let linkAccount: PaymentSheetLinkAccount
        private(set) var paymentMethods: [ConsumerPaymentDetails]

        weak var delegate: PayWithLinkWalletViewModelDelegate?

        /// Index of currently selected payment method.
        var selectedPaymentMethodIndex: Int {
            didSet {
                if oldValue != selectedPaymentMethodIndex {
                    delegate?.viewModelDidChange(self)
                }
            }
        }

        var supportedPaymentMethodTypes: Set<ParsedEnum<ConsumerPaymentDetails.DetailsType>> {
            return context.getSupportedPaymentDetailsTypes(linkAccount: linkAccount)
        }

        var cvc: String? {
            didSet {
                if oldValue != cvc {
                    delegate?.viewModelDidChange(self)
                }
            }
        }

        var expiryDate: CardExpiryDate? {
            didSet {
                if oldValue != expiryDate {
                    delegate?.viewModelDidChange(self)
                }
            }
        }

        /// Currently selected payment method.
        var selectedPaymentMethod: ConsumerPaymentDetails? {
            guard paymentMethods.indices.contains(selectedPaymentMethodIndex) else {
                return nil
            }

            return paymentMethods[selectedPaymentMethodIndex]
        }

        /// The mandate text to show.
        var mandate: NSAttributedString? {
            Self.mandate(for: selectedPaymentMethod, context: context)
        }

        /// Whether or not the view should show the mandate text.
        var shouldShowMandate: Bool {
            mandate != nil
        }

        /// The data-sharing consent message to show when a linked bank account is selected.
        var bankAccountDataConsent: NSAttributedString? {
            Self.bankAccountDataConsent(for: selectedPaymentMethod, context: context)
        }

        /// Whether or not the view should show the data-sharing consent message.
        var shouldShowBankAccountDataConsent: Bool {
            bankAccountDataConsent != nil
        }

        /// Client attribution metadata for analytics
        var clientAttributionMetadata: STPClientAttributionMetadata? {
            context.analyticsHelper.shouldIncludeClientAttributionMetadata
                ? STPClientAttributionMetadata.makeClientAttributionMetadata(
                    intent: context.intent,
                    elementsSession: context.elementsSession,
                    checkoutAttribution: context.analyticsHelper.checkoutAttribution
                ) : nil
        }

        /// Returns a hint message, if it is supported.
        /// - The `link_show_prefer_debit_card_hint` flag must be enabled.
        /// - A non-empty hint message must exist in the `LinkConfiguration`.
        /// - Cards are a supported payment types.
        func debitCardHintIfSupported(for linkAccount: PaymentSheetLinkAccount) -> String? {
            let flagEnabled = context.elementsSession.shouldShowPreferDebitCardHint
            let hintMessage = context.linkConfiguration?.hintMessage
            let hasHintMessage = hintMessage?.isEmpty == false
            let supportedPaymentDetailTypes = context.getSupportedPaymentDetailsTypes(linkAccount: linkAccount)
            let supportsCards = supportedPaymentDetailTypes.contains(.card)

            if flagEnabled && hasHintMessage && supportsCards {
                return hintMessage
            } else {
                return nil
            }
        }

        var shouldShowRecollectionSection: Bool {
            return (
                shouldRecollectCardCVC ||
                shouldRecollectCardExpiryDate
            )
        }

        var shouldShowApplePayButton: Bool {
            return context.shouldOfferApplePay
        }

        var shouldUseCompactConfirmButton: Bool {
            // We should use a compact confirm button whenever we display the Apple Pay button.
            return shouldShowApplePayButton
        }

        var linkAppearance: LinkAppearance? {
            return context.linkAppearance
        }

        var cancelButtonConfiguration: Button.Configuration? {
            context.canContinueWithoutLink ? .linkPlain(foregroundColor: linkAppearance?.colors?.primary ?? .linkTextPrimary) : nil
        }

        /// Whether or not we must re-collect the card CVC.
        var shouldRecollectCardCVC: Bool {
            switch selectedPaymentMethod?.details {
            case .card(let card):
                return card.shouldRecollectCardCVC || card.hasExpired
            default:
                // Only cards have CVC.
                return false
            }
        }

        var shouldRecollectCardExpiryDate: Bool {
            switch selectedPaymentMethod?.details {
            case .card(let card):
                return card.hasExpired
            case .bankAccount, .generic, .none:
                // Only cards have expiry date.
                return false
            }
        }

        /// CTA
        var confirmButtonCallToAction: ConfirmButton.CallToActionType {
            context.callToAction
        }

        var confirmButtonStatus: ConfirmButton.Status {
            if context.totalUpdater?.isUpdating == true {
                // Keep showing the current total with a spinner until it reflects the selected billing or shipping address.
                return .spinnerWithInteractionDisabled
            }

            if !selectedPaymentMethodIsSupported {
                // Selected payment method not supported
                return .disabled
            }

            if shouldRecollectCardCVC && cvc == nil {
                return .disabled
            }

            if shouldRecollectCardExpiryDate && expiryDate == nil {
                return .disabled
            }

            if shouldShowShippingAddressPicker && context.selectedShippingAddress == nil {
                return .disabled
            }

            return .enabled
        }

        var cardBrand: STPCardBrand? {
            switch selectedPaymentMethod?.details {
            case .card(let card):
                return card.stpBrand
            default:
                return nil
            }
        }

        var selectedPaymentMethodIsSupported: Bool {
            isPaymentMethodSupported(paymentMethod: selectedPaymentMethod)
        }

        init(
            linkAccount: PaymentSheetLinkAccount,
            context: Context,
            paymentMethods: [ConsumerPaymentDetails]
        ) {
            self.linkAccount = linkAccount
            self.context = context
            self.paymentMethods = paymentMethods
            self.selectedPaymentMethodIndex = Self.determineInitiallySelectedPaymentMethod(
                context: context,
                paymentMethods: paymentMethods
            )
        }

        func deletePaymentMethod(at index: Int, completion: @escaping (Result<Void, Error>) -> Void) {
            let paymentMethod = paymentMethods[index]

            linkAccount.deletePaymentDetails(id: paymentMethod.stripeID) { [self] result in
                switch result {
                case .success:
                    let previouslySelectedPaymentMethod = self.selectedPaymentMethod
                    paymentMethods.remove(at: index)

                    var defaultPaymentMethodIndex: Int {
                        Self.determineInitiallySelectedPaymentMethod(
                            context: context,
                            paymentMethods: paymentMethods)
                    }

                    var updatedPaymentMethodIndex: Int? {
                        paymentMethods.firstIndex(where: {
                            $0.stripeID == previouslySelectedPaymentMethod?.stripeID
                        })
                    }

                    selectedPaymentMethodIndex = updatedPaymentMethodIndex ?? defaultPaymentMethodIndex
                    delegate?.viewModelDidChange(self)
                case .failure:
                    break
                }

                completion(result)
            }
        }

        // MARK: Shipping addresses

        /// Whether to let the customer pick a shipping address.
        var shouldShowShippingAddressPicker: Bool {
            context.requiresShippingAddress
        }

        var shippingAddresses: [ShippingAddressesResponse.ShippingAddress] {
            context.shippingAddresses
        }

        var selectedShippingAddressIndex: Int? {
            shippingAddresses.firstIndex { $0.id == context.selectedShippingAddressID }
        }

        func isShippingAddressSupported(at index: Int) -> Bool {
            context.isShippingAddressSupported(shippingAddresses[index])
        }

        /// Only addresses saved to the Link account can be removed, not the Checkout Session's shipping address.
        func canRemoveShippingAddress(at index: Int) -> Bool {
            context.isShippingAddressSaved(shippingAddresses[index])
        }

        func selectShippingAddress(at index: Int) {
            guard isShippingAddressSupported(at: index) else {
                return
            }
            context.selectedShippingAddressID = shippingAddresses[index].id
            delegate?.viewModelDidChange(self)
        }

        /// Adds a shipping address the customer just saved to their Link account, and selects it if the session ships to it.
        func addShippingAddress(_ shippingAddress: ShippingAddressesResponse.ShippingAddress) {
            context.shippingAddresses.append(shippingAddress)
            if context.isShippingAddressSupported(shippingAddress) {
                context.selectedShippingAddressID = shippingAddress.id
            }
            delegate?.viewModelDidChange(self)
        }

        func deleteShippingAddress(at index: Int, completion: @escaping (Result<Void, Error>) -> Void) {
            let shippingAddress = shippingAddresses[index]

            linkAccount.deleteShippingAddress(id: shippingAddress.id) { [self] result in
                if case .success = result {
                    context.shippingAddresses.removeAll { $0.id == shippingAddress.id }
                    context.selectDefaultShippingAddressIfNeeded()
                }

                completion(result)
            }
        }

        func setDefaultPaymentMethod(
            at index: Int,
            completion: @escaping (Result<ConsumerPaymentDetails, Error>) -> Void
        ) {
            let paymentMethod = paymentMethods[index]

            linkAccount.updatePaymentDetails(
                id: paymentMethod.stripeID,
                updateParams: UpdatePaymentDetailsParams(isDefault: true),
                clientAttributionMetadata: clientAttributionMetadata
            ) { [self] result in
                if case let .success(updatedPaymentDetails) = result {
                    paymentMethods.forEach({ $0.isDefault = false })
                    paymentMethods[index] = updatedPaymentDetails
                }

                completion(result)
            }
        }

        // Updates the list of payment methods, and selects the newly added payment method, if supported.
        func updatePaymentMethods(_ paymentMethods: [ConsumerPaymentDetails]) {
            let existingIDs = Set(self.paymentMethods.map { $0.stripeID })
            let newPaymentMethod = paymentMethods.first { !existingIDs.contains($0.stripeID) }

            self.paymentMethods = paymentMethods

            if let newPaymentMethod, isPaymentMethodSupported(paymentMethod: newPaymentMethod),
               let newIndex = paymentMethods.firstIndex(where: { $0.stripeID == newPaymentMethod.stripeID }) {
                selectedPaymentMethodIndex = newIndex
            }

            delegate?.viewModelDidChange(self)
        }

        func updatePaymentMethod(_ paymentMethod: ConsumerPaymentDetails) {
            guard let index = paymentMethods.firstIndex(where: { $0.stripeID == paymentMethod.stripeID }) else {
                return
            }

            if paymentMethod.isDefault {
                paymentMethods.forEach({ $0.isDefault = false })
            }

            paymentMethods[index] = paymentMethod

            if isPaymentMethodSupported(paymentMethod: paymentMethod) {
                selectedPaymentMethodIndex = index
            }

            delegate?.viewModelDidChange(self)
        }

        func updateExpiryDate(completion: @escaping (Result<ConsumerPaymentDetails, Error>) -> Void) {
            guard
                let id = selectedPaymentMethod?.stripeID,
                let expiryDate = self.expiryDate
            else {
                stpAssertionFailure("Called with no selected payment method or expiry date provided.")
                return
            }

            linkAccount.updatePaymentDetails(
                id: id,
                updateParams: UpdatePaymentDetailsParams(metadata: .card(expiryDate: expiryDate)),
                clientAttributionMetadata: clientAttributionMetadata,
                completion: completion
            )
        }

        func isPaymentMethodSupported(paymentMethod: ConsumerPaymentDetails?) -> Bool {
            paymentMethod?.isSupported(linkAccount: linkAccount, elementsSession: context.elementsSession, configuration: context.configuration, cardBrandFilter: context.configuration.cardBrandFilter, cardFundingFilter: context.configuration.cardFundingFilter(for: context.elementsSession)) ?? false
        }
    }
}

extension PayWithLinkViewController.WalletViewModel {

    /// The mandate text to show when paying with `paymentDetails`.
    static func mandate(
        for paymentDetails: ConsumerPaymentDetails?,
        context: PayWithLinkViewController.Context
    ) -> NSAttributedString? {
        let isSettingUp = context.intent.isSetupFutureUsageSet(for: context.elementsSession.linkPassthroughModeEnabled ? .card : .link)

        switch paymentDetails?.details {
        case .card:
            if context.elementsSession.forceSaveFutureUseBehaviorAndNewMandateText {
                // Use the updated mandate text that can mention both payment method reuse and Link signup.
                // Since the user is already signed up for Link, we don't need to save to Link.
                return PaymentSheetFormFactory.makeMandateText(
                    variant: .updated(shouldSignUpToLink: false),
                    merchantName: context.configuration.merchantDisplayName
                )
            } else if isSettingUp {
                let string = String(format: .Localized.by_providing_your_card_information_text, context.configuration.merchantDisplayName)
                return NSMutableAttributedString(string: string)
            } else {
                return nil
            }
        case .bankAccount:
            // Instant debit mandate should be shown when paying with bank account.
            return PaymentSheetFormFactory.makeBankMandateText(
                isSettingUp: isSettingUp || context.elementsSession.forceSaveFutureUseBehaviorAndNewMandateText,
                merchantName: context.configuration.merchantDisplayName,
                sellerName: context.intent.sellerDetails?.businessName,
                brand: context.linkBrand
            )
        default:
            return nil
        }
    }

    /// The data-sharing consent message to show when `paymentDetails` is a linked bank account.
    static func bankAccountDataConsent(
        for paymentDetails: ConsumerPaymentDetails?,
        context: PayWithLinkViewController.Context
    ) -> NSAttributedString? {
        guard let consentText = bankAccountDataConsentText(for: paymentDetails, elementsSession: context.elementsSession) else {
            return nil
        }
        return STPStringUtils.attributedStringFromMarkdownLinks(in: consentText)
    }

    /// Records that the customer agreed to the data-sharing consent shown for a linked bank account.
    /// Consent recording must never block or fail payment confirmation, so errors are ignored.
    static func recordBankAccountConsentIfNeeded(
        for paymentDetails: ConsumerPaymentDetails,
        linkAccount: PaymentSheetLinkAccount,
        elementsSession: STPElementsSession
    ) async {
        guard let consentText = bankAccountDataConsentText(for: paymentDetails, elementsSession: elementsSession) else {
            return
        }
        _ = try? await linkAccount.recordConnectionsConsentAcquired(localizedConsentText: consentText)
    }

    private static func bankAccountDataConsentText(
        for paymentDetails: ConsumerPaymentDetails?,
        elementsSession: STPElementsSession
    ) -> String? {
        guard case .bankAccount = paymentDetails?.details,
              let consentText = elementsSession.linkPaymentMethodBankAccountDataConsent,
              !consentText.isEmpty
        else {
            return nil
        }
        return consentText
    }
}

private extension PayWithLinkViewController.WalletViewModel {

    static func determineInitiallySelectedPaymentMethod(
        context: PayWithLinkViewController.Context,
        paymentMethods: [ConsumerPaymentDetails]
    ) -> Int {
        var indexOfLastAddedPaymentMethod: Int? {
            guard let lastAddedID = context.lastAddedPaymentDetails?.stripeID else {
                return nil
            }

            return paymentMethods.firstIndex(where: { $0.stripeID == lastAddedID })
        }

        var indexOfDefaultPaymentMethod: Int? {
            return paymentMethods.firstIndex(where: { $0.isDefault })
        }

        var indexOfPreviouslySelectedPaymentMethod: Int? {
            guard let previouslySelectedID = context.initiallySelectedPaymentDetailsID else {
                return nil
            }

            return paymentMethods.firstIndex(where: { $0.stripeID == previouslySelectedID })
        }

        return indexOfLastAddedPaymentMethod ?? indexOfPreviouslySelectedPaymentMethod ?? indexOfDefaultPaymentMethod ?? 0
    }
}
