//
//  PaymentSheetFormFactory.swift
//  StripePaymentSheet
//
//  Created by Yuki Tokuhiro on 6/9/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import SwiftUI
import UIKit

/**
 This class creates a FormElement for a given payment method type and binds the FormElement's field values to an
 `IntentConfirmParams`.
 */
@MainActor
class PaymentSheetFormFactory {
    enum Error: Swift.Error {
        case unexpectedPaymentMethodType
    }

    let paymentMethod: PaymentSheet.PaymentMethodType
    let configuration: PaymentSheetFormFactoryConfig
    let addressSpecProvider: AddressSpecProvider
    let showLinkInlineCardSignup: Bool
    let linkAccount: PaymentSheetLinkAccount?
    let linkAppearance: LinkAppearance?
    let linkBrand: LinkBrand
    let accountService: LinkAccountServiceProtocol?
    let previousCustomerInput: IntentConfirmParams?

    let isPaymentIntent: Bool
    let collectsTaxFromBillingAddress: Bool
    let isSettingUp: Bool
    let countryCode: String?
    let merchantCountryCode: String?
    let currency: String?
    let cardBrandChoiceEligible: Bool
    let savePaymentMethodConsentBehavior: SavePaymentMethodConsentBehavior
    let allowsSetAsDefaultPM: Bool
    let allowsLinkDefaultOptIn: Bool
    let forceSaveFutureUseBehavior: Bool
    let signupOptInFeatureEnabled: Bool
    let signupOptInInitialValue: Bool
    let isFirstSavedPaymentMethod: Bool
    let analyticsHelper: PaymentSheetAnalyticsHelper?
    let paymentMethodIncentive: PaymentMethodIncentive?
    let sellerName: String?
    let previousLinkInlineSignupAction: LinkInlineSignupViewModel.Action?
    let cardFundingFilter: CardFundingFilter
    let paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper?
    let stripeBalanceFinancialAccounts: StripeBalanceFinancialAccounts?
    let paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout

    var shouldDisplaySaveCheckbox: Bool {
        // Don't show the save checkbox in Link
        guard !configuration.linkPaymentMethodsOnly else { return false }
        switch savePaymentMethodConsentBehavior {
        case .legacy:
            return !signupOptInFeatureEnabled && !isSettingUp && configuration.hasCustomer && paymentMethod.supportsSaveForFutureUseCheckbox()
        case .paymentSheetWithCustomerSessionPaymentMethodSaveDisabled:
            return false
        case .paymentSheetWithCustomerSessionPaymentMethodSaveEnabled:
            return !signupOptInFeatureEnabled && configuration.hasCustomer && paymentMethod.supportsSaveForFutureUseCheckbox()
        case .paymentSheetWithCheckoutSessionPaymentMethodSaveDisabled:
            return false
        case .paymentSheetWithCheckoutSessionPaymentMethodSaveEnabled:
            return !signupOptInFeatureEnabled && paymentMethod.supportsSaveForFutureUseCheckbox()
        case .customerSheetWithCustomerSession:
            return false
        }
    }

    var shouldDisplayDefaultCheckbox: Bool {
        return allowsSetAsDefaultPM && !isFirstSavedPaymentMethod
    }

    var theme: ElementsAppearance {
        return configuration.appearance.asElementsTheme
    }

    private static let PayByBankDescriptionText = STPLocalizedString(
        "Pay with your bank account in just a few steps.",
        "US Bank Account copy title for Mobile payment element form"
    )

    convenience init(
        intent: Intent,
        elementsSession: STPElementsSession,
        configuration: PaymentSheetFormFactoryConfig,
        paymentMethod: PaymentSheet.PaymentMethodType,
        paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout,
        previousCustomerInput: IntentConfirmParams? = nil,
        addressSpecProvider: AddressSpecProvider = .shared,
        linkAccount: PaymentSheetLinkAccount? = nil,
        accountService: LinkAccountServiceProtocol,
        analyticsHelper: PaymentSheetAnalyticsHelper?,
        paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper? = nil,
        stripeBalanceFinancialAccounts: StripeBalanceFinancialAccounts? = nil,
        linkAppearance: LinkAppearance? = nil,
        previousLinkInlineSignupAction: LinkInlineSignupViewModel.Action? = nil
    ) {

        /// Whether or not the card form should show the link inline signup checkbox
        let showLinkInlineCardSignup: Bool = {
            guard case .paymentElement(let configuration, _, _) = configuration else {
                return false
            }

            guard PaymentSheet.isLinkSignupEnabled(elementsSession: elementsSession, configuration: configuration) else {
                return false
            }

            let isAccountNotRegisteredOrMissing = linkAccount.flatMap({ !$0.isRegistered }) ?? true
            return isAccountNotRegisteredOrMissing
        }()
        let isSettingUp: Bool = {
            if linkAccount != nil, configuration.linkPaymentMethodsOnly, !elementsSession.linkPassthroughModeEnabled {
                return intent.isSetupFutureUsageSet(for: .link)
            }
            switch paymentMethod {
            case .stripe(let paymentMethodType):
                return intent.isSetupFutureUsageSet(for: paymentMethodType)
            case .serverDriven:
                // TODO: Server-driven PMs don't support SFU/SI yet.
                return false
            case .external, .instantDebits, .linkCardBrand:
                return intent.isSetupFutureUsageSet(for: .unknown)
            }
        }()
        let linkBrand: LinkBrand = {
            switch configuration {
            case .paymentElement(let configuration, _, _):
                return configuration.resolvedLinkBrand(elementsSession: elementsSession, linkAccount: linkAccount)
            case .customerSheet:
                return .link
            }
        }()
        self.init(configuration: configuration,
                  paymentMethod: paymentMethod,
                  paymentMethodOrientation: paymentMethodOrientation,
                  previousCustomerInput: previousCustomerInput,
                  addressSpecProvider: addressSpecProvider,
                  showLinkInlineCardSignup: showLinkInlineCardSignup,
                  linkAccount: linkAccount,
                  accountService: accountService,
                  cardBrandChoiceEligible: elementsSession.isCardBrandChoiceEligible,
                  isPaymentIntent: intent.isPaymentIntent,
                  collectsTaxFromBillingAddress: intent.collectsTaxFromBillingAddress,
                  isSettingUp: isSettingUp,
                  countryCode: elementsSession.countryCode,
                  merchantCountryCode: elementsSession.merchantCountryCode,
                  currency: intent.currency,
                  savePaymentMethodConsentBehavior: Self.makeSavePaymentMethodConsentBehavior(
                    configuration: configuration,
                    elementsSession: elementsSession
                  ),
                  allowsSetAsDefaultPM: elementsSession.paymentMethodSetAsDefaultForPaymentSheet,
                  allowsLinkDefaultOptIn: elementsSession.allowsLinkDefaultOptIn,
                  forceSaveFutureUseBehavior: elementsSession.forceSaveFutureUseBehaviorAndNewMandateText,
                  signupOptInFeatureEnabled: elementsSession.linkSignupOptInFeatureEnabled,
                  signupOptInInitialValue: elementsSession.linkSignupOptInInitialValue,
                  isFirstSavedPaymentMethod: configuration.savedPaymentMethods(
                    elementsSession: elementsSession
                  ).isEmpty,
                  analyticsHelper: analyticsHelper,
                  paymentMethodMessagingPromotionsHelper: paymentMethodMessagingPromotionsHelper,
                  stripeBalanceFinancialAccounts: stripeBalanceFinancialAccounts,
                  paymentMethodIncentive: elementsSession.incentive,
                  linkAppearance: linkAppearance,
                  linkBrand: linkBrand,
                  sellerName: intent.sellerDetails?.businessName,
                  previousLinkInlineSignupAction: previousLinkInlineSignupAction,
                  cardFundingFilter: configuration.cardFundingFilter(for: elementsSession)
        )
    }

    required init(
        configuration: PaymentSheetFormFactoryConfig,
        paymentMethod: PaymentSheet.PaymentMethodType,
        paymentMethodOrientation: PaymentSheet.PaymentMethodLayout.ResolvedLayout,
        previousCustomerInput: IntentConfirmParams? = nil,
        addressSpecProvider: AddressSpecProvider = .shared,
        showLinkInlineCardSignup: Bool = false,
        linkAccount: PaymentSheetLinkAccount? = nil,
        accountService: LinkAccountServiceProtocol?,
        cardBrandChoiceEligible: Bool = false,
        isPaymentIntent: Bool,
        collectsTaxFromBillingAddress: Bool,
        isSettingUp: Bool,
        countryCode: String?,
        merchantCountryCode: String? = nil,
        currency: String? = nil,
        savePaymentMethodConsentBehavior: SavePaymentMethodConsentBehavior,
        allowsSetAsDefaultPM: Bool = false,
        allowsLinkDefaultOptIn: Bool = false,
        forceSaveFutureUseBehavior: Bool = false,
        signupOptInFeatureEnabled: Bool = false,
        signupOptInInitialValue: Bool = false,
        isFirstSavedPaymentMethod: Bool = true,
        analyticsHelper: PaymentSheetAnalyticsHelper?,
        paymentMethodMessagingPromotionsHelper: PaymentMethodMessagingPromotionsHelper? = nil,
        stripeBalanceFinancialAccounts: StripeBalanceFinancialAccounts? = nil,
        paymentMethodIncentive: PaymentMethodIncentive?,
        linkAppearance: LinkAppearance? = nil,
        linkBrand: LinkBrand = .link,
        sellerName: String? = nil,
        previousLinkInlineSignupAction: LinkInlineSignupViewModel.Action? = nil,
        cardFundingFilter: CardFundingFilter = .default
    ) {
        self.configuration = configuration
        self.paymentMethod = paymentMethod
        self.paymentMethodOrientation = paymentMethodOrientation
        self.addressSpecProvider = addressSpecProvider
        self.showLinkInlineCardSignup = showLinkInlineCardSignup
        self.linkAccount = linkAccount
        self.accountService = accountService
        // Restore the previous customer input if its the same type
        if previousCustomerInput?.paymentMethodType == paymentMethod {
            self.previousCustomerInput = previousCustomerInput
        } else {
            self.previousCustomerInput = nil
        }
        self.isPaymentIntent = isPaymentIntent
        self.collectsTaxFromBillingAddress = collectsTaxFromBillingAddress
        self.isSettingUp = isSettingUp
        self.countryCode = countryCode
        self.merchantCountryCode = merchantCountryCode
        self.currency = currency
        self.cardBrandChoiceEligible = cardBrandChoiceEligible
        self.savePaymentMethodConsentBehavior = savePaymentMethodConsentBehavior
        self.allowsSetAsDefaultPM = allowsSetAsDefaultPM
        self.allowsLinkDefaultOptIn = allowsLinkDefaultOptIn
        self.forceSaveFutureUseBehavior = forceSaveFutureUseBehavior
        self.signupOptInFeatureEnabled = signupOptInFeatureEnabled
        self.signupOptInInitialValue = signupOptInInitialValue
        self.isFirstSavedPaymentMethod = isFirstSavedPaymentMethod
        self.analyticsHelper = analyticsHelper
        self.paymentMethodMessagingPromotionsHelper = paymentMethodMessagingPromotionsHelper
        self.stripeBalanceFinancialAccounts = stripeBalanceFinancialAccounts
        self.paymentMethodIncentive = paymentMethodIncentive
        self.linkAppearance = linkAppearance
        self.linkBrand = linkBrand
        self.sellerName = sellerName
        self.previousLinkInlineSignupAction = previousLinkInlineSignupAction
        self.cardFundingFilter = cardFundingFilter
    }

    func make() -> PaymentMethodElement {
        let form = makePaymentMethodForm()
        return appendingAutomaticTaxAddressIfNecessary(to: form)
    }

    private func makePaymentMethodForm() -> PaymentMethodElement {
        switch paymentMethod {
        case .instantDebits, .linkCardBrand:
            return makeInstantDebits()
        case .external(let externalPaymentOption):
            return makeExternalPaymentMethodForm(
                subtitle: externalPaymentOption.displaySubtext,
                disableBillingDetailCollection: externalPaymentOption.disableBillingDetailCollection
            )
        case .serverDriven:
            // Server-driven payments don't have forms yet
            return makeContactInformationAndBillingAddressForm()
        case .stripe(let paymentMethod):
            switch paymentMethod {
            case .card:
                return makeCard(linkAppearance: linkAppearance)
            case .USBankAccount:
                return makeUSBankAccount(merchantName: configuration.merchantDisplayName)
            case .bancontact:
                return makeBancontact()
            case .bacsDebit:
                return makeBacsDebit()
            case .blik:
                return makeBLIK()
            case .OXXO:
                return makeOXXO()
            case .konbini:
                return makeKonbini()
            case .boleto:
                return makeBoleto()
            case .swish:
                return makeSwish()
            case .afterpayClearpay:
                return makeAfterpayClearpay()
            case .affirm:
                return makeAffirm()
            case .klarna:
                return makeKlarna()
            case .iDEAL:
                return makeiDEAL()
            case .wero:
                return makeWero()
            case .naverPay:
                return makeNaverPay()
            case .SEPADebit:
                return makeSepaDebit()
            case .shopeePay, .qris:
                return makeContactInformationAndBillingAddressForm(allowedBillingCountries: ["US", "ID"])
            case .ngCard, .ngBankTransfer, .ngUSSD:
                return makeContactInformationAndBillingAddressForm(
                    defaultBillingCountry: "NG",
                    additionalElements: [makeNigerianPaymentMethodMandate()]
                )
            case .gcash:
                return makeContactInformationAndBillingAddressForm(
                    allowedBillingCountries: ["PH"],
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .touchNGo:
                return makeContactInformationAndBillingAddressForm(
                    allowedBillingCountries: ["MY"],
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .trueMoney:
                return makeContactInformationAndBillingAddressForm(
                    allowedBillingCountries: ["TH"],
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .ngWallet:
                return makeContactInformationAndBillingAddressForm(
                    defaultBillingCountry: "NG",
                    additionalElements: [makeNigerianPaymentMethodMandate(terms: String.Localized.nigerian_wallet_terms)]
                )
            case .mondu:
                return makeMondu()
            case .stripeBalance:
                return makeStripeBalance()
            case .momo, .goPay, .grabPay, .paynow, .payPay, .mobilePay, .vipps, .zip, .crypto,
                 .billie, .sunbit, .alma, .payByBank, .payco, .sequra, .scalapay:
                return makeContactInformationAndBillingAddressForm()
            case .pix:
                return makePix()
            case .alipay:
                return makeContactInformationAndBillingAddressForm(
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .promptPay, .multibanco:
                return makeContactInformationAndBillingAddressForm(
                    emailRequired: true,
                    emailAPIPath: "billing_details[email]"
                )
            case .kakaoPay:
                return makeContactInformationAndBillingAddressForm(
                    emailRequired: true,
                    emailAPIPath: "billing_details[email]",
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .mbWay, .bizum:
                return makeContactInformationAndBillingAddressForm(phoneRequired: true)
            case .cashApp, .payPal, .revolutPay, .amazonPay, .satispay, .twint, .krCard:
                return makeContactInformationAndBillingAddressForm(
                    additionalElements: makeSetupMandateElements(for: paymentMethod)
                )
            case .EPS:
                return makeEPS()
            case .przelewy24:
                return makePrzelewy24()
            case .AUBECSDebit:
                return makeAUBECSDebit()
            case .FPX:
                return makeFPX()
            case .netBanking, .weChatPay, .link, .cardPresent, .unknown:
                return makeUnexpectedEmptyForm(for: paymentMethod)
            @unknown default:
                return makeUnexpectedEmptyForm(for: paymentMethod)
            }
        }
    }

    private func makeUnexpectedEmptyForm(for paymentMethod: STPPaymentMethodType) -> PaymentMethodElement {
        let errorAnalytic = ErrorAnalytic(
            event: .unexpectedPaymentSheetFormFactoryError,
            error: Error.unexpectedPaymentMethodType,
            additionalNonPIIParams: ["payment_method": paymentMethod.identifier]
        )
        analyticsHelper?.analyticsClient.log(analytic: errorAnalytic)
        return FormElement(elements: [], theme: theme)
    }

    private func makeSetupMandateElements(for paymentMethod: STPPaymentMethodType) -> [Element] {
        guard isSettingUp else { return [] }
        switch paymentMethod {
        case .trueMoney:
            return [makeTrueMoneyMandate()]
        case .touchNGo:
            return [makeTouchNGoMandate()]
        case .gcash:
            return [makeGCashMandate()]
        case .alipay:
            return [makeAlipayMandate()]
        case .cashApp:
            return [makeCashAppMandate()]
        case .payPal:
            return [makePaypalMandate()]
        case .revolutPay:
            return [makeRevolutPayMandate()]
        case .amazonPay:
            return [makeAmazonPayMandate()]
        case .satispay:
            return [makeSatispayMandate()]
        case .twint:
            return [makeTwintMandate()]
        case .naverPay:
            return [makeKoreanPaymentMethodMandate()]
        case .krCard:
            return [makeKoreanPaymentMethodMandate()]
        case .kakaoPay:
            return [makeKoreanPaymentMethodMandate()]
        default:
            return []
        }
    }
}

extension PaymentSheetFormFactory {
    // MARK: - DRY Helper funcs

    /// For each field in PaymentSheet.BillingDetails, determines the default value by looking at (in order of preference):
    /// 1. the given API Path (only for name, email, and country fields),
    /// 2. `previousCustomerInput`
    /// 3. the merchant provided`configuration`
    func defaultBillingDetails(nameAPIPath: String? = nil, emailAPIPath: String? = nil, countryAPIPath: String? = nil) -> PaymentSheet.BillingDetails {
        let previous = previousCustomerInput?.paymentMethodParams.billingDetails
        let configuration = configuration.defaultBillingDetails
        var details = PaymentSheet.BillingDetails()
        details.name = getPreviousCustomerInput(for: nameAPIPath ?? "") ?? previous?.name ?? configuration.name
        details.phone = previous?.phone ?? configuration.phone
        details.email = getPreviousCustomerInput(for: emailAPIPath ?? "") ?? previous?.email ?? configuration.email
        details.address.line1 = previous?.address?.line1 ?? configuration.address.line1
        details.address.line2 = previous?.address?.line2 ?? configuration.address.line2
        details.address.city = previous?.address?.city ?? configuration.address.city
        details.address.state = previous?.address?.state ?? configuration.address.state
        details.address.postalCode = previous?.address?.postalCode ?? configuration.address.postalCode
        details.address.country = getPreviousCustomerInput(for: countryAPIPath ?? "") ?? previous?.address?.country ?? configuration.address.country
        return details
    }

    /// Some fields write their values to arbitrary keys (`apiPath`) in `additionalAPIParameters`.
    func getPreviousCustomerInput(for apiPath: String?) -> String? {
        guard let apiPath = apiPath else {
            return nil
        }
        return previousCustomerInput?.paymentMethodParams.additionalAPIParameters[apiPath] as? String
    }

    func makeName(label: String? = nil, apiPath: String? = nil) -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = defaultBillingDetails(nameAPIPath: apiPath).name
        let element = TextFieldElement.makeName(
            label: label,
            defaultValue: defaultValue,
            theme: theme
        )
        return PaymentMethodElementWrapper(element) { textField, params in
            if let apiPath = apiPath {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = textField.text
            } else {
                params.paymentMethodParams.nonnil_billingDetails.name = textField.text
            }
            return params
        }
    }

    func makeEmail(apiPath: String? = nil) -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = defaultBillingDetails(emailAPIPath: apiPath).email
        let element = TextFieldElement.makeEmail(defaultValue: defaultValue, theme: theme)
        return PaymentMethodElementWrapper(element) { textField, params in
            if let apiPath = apiPath {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = textField.text
            } else {
                params.paymentMethodParams.nonnil_billingDetails.email = textField.text
            }
            return params
        }
    }

    func makeDropdown(
        label: String,
        apiPath: String,
        options: [(name: String, value: String)],
        defaultValue: String? = nil,
        paramsUpdater: ((String, IntentConfirmParams) -> Void)? = nil
    ) -> PaymentMethodElementWrapper<DropdownFieldElement> {
        let items = options.map {
            DropdownFieldElement.DropdownItem(
                pickerDisplayName: $0.name,
                labelDisplayName: $0.name,
                accessibilityValue: $0.name,
                rawData: $0.value
            )
        }
        let previousValue = defaultValue ?? getPreviousCustomerInput(for: apiPath)
        let defaultIndex = items.firstIndex { $0.rawData == previousValue } ?? 0
        let dropdown = DropdownFieldElement(
            items: items,
            defaultIndex: defaultIndex,
            label: label,
            theme: theme
        )
        return PaymentMethodElementWrapper(dropdown) { dropdown, params in
            if let paramsUpdater {
                paramsUpdater(dropdown.selectedItem.rawData, params)
            } else {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = dropdown.selectedItem.rawData
            }
            return params
        }
    }

    func makePhone() -> PaymentMethodElementWrapper<PhoneNumberElement> {
        let element = PhoneNumberElement(
            defaultCountryCode: defaultBillingDetails().address.country,
            defaultPhoneNumber: defaultBillingDetails().phone,
            theme: theme)
        return PaymentMethodElementWrapper(element) { phoneField, params in
            guard case .valid = phoneField.validationState else { return nil }
            params.paymentMethodParams.nonnil_billingDetails.phone = phoneField.phoneNumber?.string(as: .e164)
            return params
        }
    }

    func makeBSB(apiPath: String? = nil) -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = getPreviousCustomerInput(for: apiPath) ?? previousCustomerInput?.paymentMethodParams.auBECSDebit?.bsbNumber
        let element = TextFieldElement.Account.makeBSB(defaultValue: defaultValue, theme: theme)
        return PaymentMethodElementWrapper(element) { textField, params in
            let bsbNumberText = BSBNumber(number: textField.text).bsbNumberText()
            if let apiPath = apiPath {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = bsbNumberText
            } else {
                params.paymentMethodParams.nonnil_auBECSDebit.bsbNumber = bsbNumberText
            }
            return params
        }
    }

    func makeAUBECSAccountNumber(apiPath: String? = nil) -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = getPreviousCustomerInput(for: apiPath) ?? previousCustomerInput?.paymentMethodParams.auBECSDebit?.accountNumber
        let element = TextFieldElement.Account.makeAUBECSAccountNumber(defaultValue: defaultValue, theme: theme)
        return PaymentMethodElementWrapper(element) { textField, params in
            if let apiPath = apiPath {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = textField.text
            } else {
                params.paymentMethodParams.nonnil_auBECSDebit.accountNumber = textField.text
            }
            return params
        }
    }

    func makeSortCode() -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = previousCustomerInput?.paymentMethodParams.bacsDebit?.sortCode
        let element = TextFieldElement.Account.makeSortCode(defaultValue: defaultValue, theme: theme)
        return PaymentMethodElementWrapper(element) { textField, params in
            let sortCodeText = BSBNumber(number: textField.text).bsbNumberText()
            params.paymentMethodParams.nonnil_bacsDebit.sortCode = sortCodeText
            return params
        }
    }

    func makeBacsAccountNumber() -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = previousCustomerInput?.paymentMethodParams.bacsDebit?.accountNumber
        let element = TextFieldElement.Account.makeBacsAccountNumber(defaultValue: defaultValue, theme: theme)
        return PaymentMethodElementWrapper(element) { textField, params in
            params.paymentMethodParams.nonnil_bacsDebit.accountNumber = textField.text
            return params
        }
    }

    func makeSaveCheckbox(
        label: String = String.Localized.save_for_future_payments,
        didToggle: ((Bool) -> Void)? = nil
    ) -> PaymentMethodElementWrapper<CheckboxElement> {
        let isSelectedByDefault: Bool = {
            if let previousCustomerInput = previousCustomerInput, previousCustomerInput.saveForFutureUseCheckboxState != .hidden {
                // Use the previous customer input checkbox state if it was shown
                return previousCustomerInput.saveForFutureUseCheckboxState == .selected
            } else {
                // Otherwise, use the default selected state
                return configuration.savePaymentMethodOptInBehavior.isSelectedByDefault
            }
        }()
        let element = CheckboxElement(
            theme: configuration.appearance.asElementsTheme,
            label: label,
            isSelectedByDefault: isSelectedByDefault,
            didToggle: didToggle
        )
        return PaymentMethodElementWrapper(element) { checkbox, params in
            if checkbox.checkboxButton.isHidden {
                params.saveForFutureUseCheckboxState = .hidden
            } else {
                params.saveForFutureUseCheckboxState = checkbox.checkboxButton.isSelected ? .selected : .deselected
            }
            return params
        }
    }

    func makeDefaultCheckbox(
        didToggle: ((Bool) -> Void)? = nil
    ) -> PaymentMethodElementWrapper<CheckboxElement> {
        let isSelectedByDefault: Bool = {
            if isFirstSavedPaymentMethod {
                return true
            }
            if let previousCustomerInput = previousCustomerInput, let setAsDefaultPM = previousCustomerInput.setAsDefaultPM {
                // Use the previous customer input checkbox state if it was shown
                return setAsDefaultPM
            }
            return false
        }()
        let element = CheckboxElement(
            theme: configuration.appearance.asElementsTheme,
            label: String.Localized.set_as_default_payment_method,
            isSelectedByDefault: isSelectedByDefault,
            didToggle: didToggle
        )
        return PaymentMethodElementWrapper(element) { checkbox, params in
            if checkbox.checkboxButton.isHidden {
                params.setAsDefaultPM = nil
            } else {
                params.setAsDefaultPM = checkbox.checkboxButton.isSelected
            }
            return params
        }
    }

    func makeBillingAddressSection(
        defaultFieldsToCollect: AddressSectionElement.FieldsToCollect = .all,
        minimumFieldsToCollectByCountry: [String: AddressSectionElement.FieldsToCollect] = [:],
        countries: [String]? = nil,
        defaultCountry: String? = nil,
        countryAPIPath: String? = nil,
        includeEmail: Bool = false,
        includePhone: Bool = false
    ) -> PaymentMethodElementWrapper<AddressSectionElement> {
        let displayBillingSameAsShippingCheckbox: Bool
        var defaultAddress: AddressSectionElement.AddressDetails
        if let shippingDetails = configuration.shippingDetails() {
            // If defaultBillingDetails and shippingDetails are both populated, prefer defaultBillingDetails
            displayBillingSameAsShippingCheckbox = defaultBillingDetails() == .init()
            defaultAddress =
                displayBillingSameAsShippingCheckbox
                ? .init(shippingDetails) : defaultBillingDetails().address.addressSectionDefaults
        } else {
            displayBillingSameAsShippingCheckbox = false
            defaultAddress = defaultBillingDetails().address.addressSectionDefaults
        }

        if defaultAddress.address.country == nil {
            defaultAddress.address.country = defaultCountry
        }

        if includePhone {
            defaultAddress.phone = defaultBillingDetails().phone
        }

        if includeEmail {
            defaultAddress.email = defaultBillingDetails().email
        }

        let effectiveMinimumFieldsToCollectByCountry = minimumFieldsIncludingAutomaticTax(
            minimumFieldsToCollectByCountry
        )
        let availableCountries = countries ?? addressSpecProvider.countries
        let collectsOnlyCountry = defaultFieldsToCollect == .country
            && effectiveMinimumFieldsToCollectByCountry
                .filter { availableCountries.caseInsensitiveContains($0.key) }
                .allSatisfy { $0.value == .country }

        let section = AddressSectionElement(
            // A lone country dropdown doesn't need a "Billing address" header
            title: collectsOnlyCountry ? nil : String.Localized.billing_address_lowercase,
            countries: countries,
            addressSpecProvider: addressSpecProvider,
            defaults: defaultAddress,
            defaultFieldsToCollect: defaultFieldsToCollect,
            minimumFieldsToCollectByCountry: effectiveMinimumFieldsToCollectByCountry,
            additionalFields: .init(
                phone: includePhone ? .enabled(isOptional: false) : .disabled,
                email: includeEmail ? .enabled(isOptional: false) : .disabled,
                billingSameAsShippingCheckbox: displayBillingSameAsShippingCheckbox
                ? .enabled(isOptional: false) : .disabled
            ),
            theme: theme
        )
        return PaymentSheetFormFactory.makeBillingAddressPaymentMethodWrapper(section: section, countryAPIPath: countryAPIPath)
    }

    static func makeBillingAddressPaymentMethodWrapper(section: AddressSectionElement, countryAPIPath: String?) -> PaymentMethodElementWrapper<AddressSectionElement> {
        return PaymentMethodElementWrapper(section) { section, params in
            guard case .valid = section.validationState else {
                return nil
            }
            if let line1 = section.line1 {
                params.paymentMethodParams.nonnil_billingDetails.nonnil_address.line1 = line1.text
            }
            if let line2 = section.line2 {
                params.paymentMethodParams.nonnil_billingDetails.nonnil_address.line2 = line2.text
            }
            if let city = section.city {
                params.paymentMethodParams.nonnil_billingDetails.nonnil_address.city = city.text
            }
            if let state = section.state {
                params.paymentMethodParams.nonnil_billingDetails.nonnil_address.state = state.rawData
            }
            if let postalCode = section.postalCode {
                params.paymentMethodParams.nonnil_billingDetails.nonnil_address.postalCode = postalCode.text
            }
            params.paymentMethodParams.nonnil_billingDetails.nonnil_address.country = section.selectedCountryCode
            if let countryAPIPath {
                params.paymentMethodParams.additionalAPIParameters[countryAPIPath] = section.selectedCountryCode
            }
            if let phone = section.phone {
                params.paymentMethodParams.nonnil_billingDetails.phone = phone.phoneNumber?.string(as: .e164)
            }
            if let email = section.email {
                params.paymentMethodParams.nonnil_billingDetails.email = email.text
            }
            if let name = section.name {
                params.paymentMethodParams.nonnil_billingDetails.name = name.text
            }
            return params
        }
    }

    nonisolated static func makeBankMandateText(
        isSettingUp: Bool,
        merchantName: String,
        sellerName: String?,
        brand: LinkBrand
    ) -> NSAttributedString {
        let links = ["terms": brand.achAuthorizationURL]

        let string = if let sellerName, isSettingUp {
            String(
                format: String.Localized.bank_continue_mandate_and_reuse_text_with_seller,
                merchantName,
                sellerName,
                merchantName
            )
        } else if let sellerName {
            String(
                format: String.Localized.bank_continue_mandate_text_with_seller,
                sellerName
            )
        } else {
            String.Localized.bank_continue_mandate_text
        }

        return STPStringUtils.applyLinksToString(
            template: string,
            links: links
        )
    }

    // MARK: - PaymentMethod form definitions

    func makeSepaDebit() -> PaymentMethodElement {
        let contactSection: Element? = makeContactInformationSection(
            nameRequiredByPaymentMethod: true,
            emailRequiredByPaymentMethod: true,
            phoneRequiredByPaymentMethod: false
        )
        let iban: Element = makeIban()
        let addressSection: Element? = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: true)
        let checkboxElement: Element? = makeSepaBasedPMCheckbox()
        let mandate: Element? = makeSepaMandate()
        let elements: [Element?] = [contactSection, iban, addressSection, checkboxElement, mandate]
        return FormElement(
            autoSectioningElements: elements.compactMap { $0 },
            theme: theme
        )
    }

    func makeBancontact() -> PaymentMethodElement {
        let contactSection: Element? = makeContactInformationSection(
            nameRequiredByPaymentMethod: true,
            emailRequiredByPaymentMethod: isSettingUp,
            phoneRequiredByPaymentMethod: false
        )
        let addressSection: Element? = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        let checkboxElement: Element? = makeSepaBasedPMCheckbox()
        let mandate: Element? = isSettingUp ? makeSepaMandate() : nil // Note: We show a SEPA mandate b/c iDEAL saves bank details as a SEPA Direct Debit Payment Method
        let elements: [Element?] = [contactSection, addressSection, checkboxElement, mandate]
        return FormElement(
            autoSectioningElements: elements.compactMap { $0 },
            theme: theme
        )
    }

    func makeBacsDebit() -> PaymentMethodElement {
        let contactSection: Element? = makeContactInformationSection(
            nameRequiredByPaymentMethod: true,
            emailRequiredByPaymentMethod: true,
            phoneRequiredByPaymentMethod: false
        )
        let addressSection: Element? = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: true)
        let sortCodeField = makeSortCode()
        let accountNumberField = makeBacsAccountNumber()
        let mandate = makeBacsMandate()
        let bacsAccountSection = SectionElement(
            title: String.Localized.bank_account_sentence_case,
            elements: [sortCodeField, accountNumberField],
            theme: theme
        )
        let elements: [Element?] = [contactSection, bacsAccountSection, addressSection, mandate]
        return FormElement(
            autoSectioningElements: elements.compactMap { $0 },
            theme: theme
        )
    }

    func makeUSBankAccount(merchantName: String) -> PaymentMethodElement {
        let isSaving = BoolReference()
        let defaultCheckbox: Element? = {
            guard allowsSetAsDefaultPM else {
                return nil
            }
            let defaultCheckbox = makeDefaultCheckbox()
            return shouldDisplayDefaultCheckbox ? defaultCheckbox : SectionElement.HiddenElement(defaultCheckbox)
        }()
        let saveCheckbox = makeSaveCheckbox(
            label: String(
                format: .Localized.save_this_account_for_future_payments,
                merchantName
            )
        ) { value in
            isSaving.value = value
            if let defaultCheckbox {
                UIView.transition(with: defaultCheckbox.view, duration: 0.2,
                                  options: .transitionCrossDissolve,
                                  animations: {
                    defaultCheckbox.view.isHidden = !value
                })
            }
        }

        isSaving.value =
            shouldDisplaySaveCheckbox
            ? (configuration.savePaymentMethodOptInBehavior.isSelectedByDefault || isSettingUp) : isSettingUp

        let phoneElement = configuration.billingDetailsCollectionConfiguration.phone == .always ? makePhone() : nil
        let addressElement = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
            as? PaymentMethodElementWrapper<AddressSectionElement>
        connectBillingDetailsFields(
            addressElement: addressElement,
            phoneElement: phoneElement)

        return USBankAccountPaymentMethodElement(
            configuration: configuration,
            subtitleElement: makeUSBankAccountCopyLabel(),
            nameElement: configuration.billingDetailsCollectionConfiguration.name != .never ? makeName() : nil,
            emailElement: configuration.billingDetailsCollectionConfiguration.email != .never ? makeEmail() : nil,
            phoneElement: phoneElement,
            addressElement: addressElement,
            saveCheckboxElement: shouldDisplaySaveCheckbox ? saveCheckbox : nil,
            defaultCheckboxElement: defaultCheckbox,
            savingAccount: isSaving,
            isSettingUp: isSettingUp,
            merchantName: merchantName,
            initialLinkedBank: previousCustomerInput?.financialConnectionsLinkedBank,
            appearance: configuration.appearance
        )
    }

    func makeKonbini() -> PaymentMethodElement {
        let contactInfoSection = makeContactInformationSection(nameRequiredByPaymentMethod: true, emailRequiredByPaymentMethod: true, phoneRequiredByPaymentMethod: false)
        let billingDetails = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        let konbiniPhoneNumber = PaymentMethodElementWrapper(TextFieldElement.makeKonbini(theme: theme)) { textField, params in
            let confirmationNumber = textField.text
            if !confirmationNumber.isEmpty {
                params.confirmPaymentMethodOptions.konbiniOptions = .init()
                params.confirmPaymentMethodOptions.konbiniOptions?.confirmationNumber = confirmationNumber
            }
            return params
        }
        let elements = [contactInfoSection, konbiniPhoneNumber, billingDetails].compactMap { $0 }
        return FormElement(autoSectioningElements: elements, theme: theme)
    }

    /// All external payment methods use the same form that collects no user input except for any details the merchant configured PaymentSheet to collect (name, email, phone, billing address).
    func makeExternalPaymentMethodForm(subtitle: String?, disableBillingDetailCollection: Bool) -> PaymentMethodElement {
        let subtitleElement: SubtitleElement? = {
            guard let subtitle, !subtitle.isEmpty else { return nil }
            return makeCopyLabel(text: subtitle)
        }()

        let contactInfoSection: Element? = {
            guard !disableBillingDetailCollection else { return nil }
            return makeContactInformationSection(nameRequiredByPaymentMethod: false, emailRequiredByPaymentMethod: false, phoneRequiredByPaymentMethod: false)
        }()

        let billingDetails: Element? = {
            guard !disableBillingDetailCollection else { return nil }
            return makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        }()

        let elements = [subtitleElement, contactInfoSection, billingDetails].compactMap { $0 }
        return FormElement(elements: elements, theme: theme)
    }

    func makeSwish() -> PaymentMethodElement {
        let contactInfoSection = makeContactInformationSection(
            nameRequiredByPaymentMethod: false,
            emailRequiredByPaymentMethod: false,
            phoneRequiredByPaymentMethod: false
        )
        let billingDetails = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        return FormElement(elements: [contactInfoSection, billingDetails], theme: theme)
    }

    /// Creates a form that collects configured contact information and billing address details.
    func makeContactInformationAndBillingAddressForm(
        emailRequired: Bool = false,
        emailAPIPath: String? = nil,
        phoneRequired: Bool = false,
        allowedBillingCountries: [String]? = nil,
        defaultBillingCountry: String? = nil,
        additionalElements: [Element] = []
    ) -> PaymentMethodElement {
        let contactInfoSection = makeContactInformationSection(
            nameRequiredByPaymentMethod: false,
            emailRequiredByPaymentMethod: emailRequired,
            phoneRequiredByPaymentMethod: phoneRequired,
            emailAPIPath: emailAPIPath
        )
        let billingDetails = makeBillingAddressSectionIfNecessary(
            requiredByPaymentMethod: false,
            allowedCountries: allowedBillingCountries,
            defaultCountry: defaultBillingCountry
        )
        let elements = [contactInfoSection, billingDetails].compactMap { $0 } + additionalElements
        return makeDefaultsApplierWrapper(
            for: FormElement(autoSectioningElements: elements, theme: theme)
        )
    }

    func makeMondu() -> PaymentMethodElement {
        let description = makeSectionTitleLabelWith(
            text: String.Localized.mondu_buyer_message
        )
        return makeContactInformationAndBillingAddressForm(
            additionalElements: [description]
        )
    }
    func makeStripeBalance() -> PaymentMethodElement {
        let financialAccounts = StripeBalanceFinancialAccountsElement(
            financialAccounts: stripeBalanceFinancialAccounts,
            defaultFinancialAccountID: getPreviousCustomerInput(for: StripeBalanceFinancialAccountsElement.apiPath),
            appearance: configuration.appearance
        )
        let contactInfoSection = makeContactInformationSection(
            nameRequiredByPaymentMethod: false,
            emailRequiredByPaymentMethod: false,
            phoneRequiredByPaymentMethod: false
        )
        let billingDetails = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        // The account picker goes first since it's the one thing the buyer has to choose
        let elements = ([financialAccounts, contactInfoSection, billingDetails] as [Element?]).compactMap { $0 }
        return makeDefaultsApplierWrapper(
            for: FormElement(autoSectioningElements: elements, theme: theme)
        )
    }

    func makeNaverPay() -> PaymentMethodElement {
        let funding = makeDropdown(
            label: String.Localized.naver_pay_funding_label,
            apiPath: "naver_pay[funding]",
            options: [
                (String.Localized.naver_pay_card, "card"),
                (String.Localized.naver_pay_money_point, "points"),
            ],
            defaultValue: previousCustomerInput?.paymentMethodParams.naverPay?.funding.stringValue,
            paramsUpdater: { funding, params in
                params.paymentMethodParams.naverPay?.funding = STPPaymentMethodNaverPayFunding(string: funding)
            }
        )
        let contactInfoSection = makeContactInformationSection(
            nameRequiredByPaymentMethod: false,
            emailRequiredByPaymentMethod: false,
            phoneRequiredByPaymentMethod: false
        )
        let billingDetails = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
        let elements = ([funding, contactInfoSection, billingDetails] as [Element?]).compactMap { $0 }
            + makeSetupMandateElements(for: .naverPay)
        return makeDefaultsApplierWrapper(
            for: FormElement(autoSectioningElements: elements, theme: theme)
        )
    }

    func makeWero() -> PaymentMethodElement {
        // Wero requires a country; collect the full address only if the config requires it
        let addressElement = makeCountryOrAddressSection(countries: ["DE", "BE", "FR"])
        let contactInfoSection = makeContactInformationSection(
            nameRequiredByPaymentMethod: false,
            emailRequiredByPaymentMethod: false,
            phoneRequiredByPaymentMethod: false
        )
        let phoneElement = contactInfoSection?.elements.compactMap {
            $0 as? PaymentMethodElementWrapper<PhoneNumberElement>
        }.first
        connectBillingDetailsFields(
            addressElement: addressElement,
            phoneElement: phoneElement
        )
        let allElements: [Element?] = [addressElement, contactInfoSection]
        return FormElement(autoSectioningElements: allElements.compactMap { $0 }, theme: theme)
    }

    /// Country dropdown, or a full address section when billing address collection is `.full`.
    /// - Parameter countryAPIPath: Optional form-spec API path that also receives the selected country
    ///   (in addition to `billing_details[address][country]`).
    func makeCountryOrAddressSection(
        countries: [String]?,
        countryAPIPath: String? = nil
    ) -> PaymentMethodElementWrapper<AddressSectionElement> {
        makeBillingAddressSection(
            defaultFieldsToCollect: configuration.billingDetailsCollectionConfiguration.address == .full ? .all : .country,
            countries: countries,
            countryAPIPath: countryAPIPath
        )
    }

    // Only show checkbox for PI+SFU & Setup Intent
    func makeSepaBasedPMCheckbox() -> Element? {
        let isSaving = BoolReference()
        let saveCheckbox = makeSaveCheckbox(
            label: String(
                format: .Localized.save_this_account_for_future_payments,
                configuration.merchantDisplayName
            )
        ) { value in
            isSaving.value = value
        }
        isSaving.value = shouldDisplaySaveCheckbox && isSettingUp
            ? configuration.savePaymentMethodOptInBehavior.isSelectedByDefault : isSettingUp

        return shouldDisplaySaveCheckbox && isSettingUp ? saveCheckbox : nil
    }

    func makeIban(apiPath: String? = nil) -> PaymentMethodElementWrapper<TextFieldElement> {
        let defaultValue = getPreviousCustomerInput(for: apiPath) ?? previousCustomerInput?.paymentMethodParams.sepaDebit?.iban
        return PaymentMethodElementWrapper(TextFieldElement.makeIBAN(defaultValue: defaultValue, theme: theme)) { iban, params in
            if let apiPath = apiPath {
                params.paymentMethodParams.additionalAPIParameters[apiPath] = iban.text
            } else {
                let sepa = params.paymentMethodParams.sepaDebit ?? STPPaymentMethodSEPADebitParams()
                sepa.iban = iban.text
                params.paymentMethodParams.sepaDebit = sepa
            }
            return params
        }
    }

    func makeKlarnaHeader() -> SubtitleElement {
        let legacyAffirmHeader = makeCopyLabel(text: .Localized.buy_now_or_pay_later_with_klarna)
        return makeBNPLHeader(fallback: legacyAffirmHeader)
    }

    func makeAffirmHeader() -> SubtitleElement {
        let legacyAffirmHeader = SubtitleElement(
            view: AffirmCopyLabel(theme: theme),
            isHorizontalMode: paymentMethodOrientation == .horizontal
        )
        return makeBNPLHeader(fallback: legacyAffirmHeader)
    }

    func makeBNPLHeader(fallback: SubtitleElement) -> SubtitleElement {
        // If we have a promotions helper, use it to construct the BNPL header.
        // If not (we are not the PMM in MPE experiment or an unsupported case) we use the fallback header.
        // We still pass the fallback through in case promotion content is not available.
        // In that case it is important to still use the BNPLFormHeaderView for the purpose of experiment analytics logging.
        if let paymentMethodMessagingPromotionsHelper {
            let headerView = BNPLFormHeaderView(
                appearance: configuration.appearance,
                paymentMethod: paymentMethod,
                promotionsHelper: paymentMethodMessagingPromotionsHelper,
                fallback: fallback
            )
            return SubtitleElement(view: headerView, isHorizontalMode: paymentMethodOrientation == .horizontal)
        } else {
            return fallback
        }
    }

    func makeCopyLabel(text: String) -> SubtitleElement {
        let label = UILabel()
        label.text = text
        label.font = theme.fonts.subheadline
        label.textColor = theme.colors.bodyText
        label.numberOfLines = 0
        return SubtitleElement(view: label, isHorizontalMode: paymentMethodOrientation == .horizontal)
    }

    func makeInstantDebits() -> PaymentMethodElement {
        let titleElement: SubtitleElement? = if case .paymentElement = configuration {
            makeSectionTitleLabelWith(text: Self.PayByBankDescriptionText)
        } else {
            nil
        }

        let billingConfiguration = configuration.billingDetailsCollectionConfiguration
        let nameElement = billingConfiguration.name == .always ? makeName() : nil
        let phoneElement = billingConfiguration.phone == .always ? makePhone() : nil

        let addressElement = makeBillingAddressSectionIfNecessary(requiredByPaymentMethod: false)
            as? PaymentMethodElementWrapper<AddressSectionElement>

        // An email is required, so only hide the email field iff:
        // The configuration specifies never collecting email, and a default (non-empty) email is provided.
        let shouldHideEmailField = billingConfiguration.email == .never &&
            configuration.defaultBillingDetails.email?.isEmpty == false
        let emailElement = shouldHideEmailField ? nil : makeEmail()

        let incentive = paymentMethodIncentive?.takeIfAppliesTo(paymentMethod)

        let element = InstantDebitsPaymentMethodElement(
            configuration: configuration,
            subtitleElement: titleElement,
            nameElement: nameElement,
            emailElement: emailElement,
            phoneElement: phoneElement,
            addressElement: addressElement,
            incentive: incentive,
            isPaymentIntent: isPaymentIntent,
            sellerName: sellerName,
            isSettingUp: isSettingUp || forceSaveFutureUseBehavior,
            linkBrand: linkBrand,
            initialLinkedBank: previousCustomerInput?.instantDebitsLinkedBank,
            appearance: configuration.appearance
        )

        return element
    }

    private func makeUSBankAccountCopyLabel() -> SubtitleElement {
        switch configuration {
        case .customerSheet:
            return makeSectionTitleLabelWith(
                text: STPLocalizedString(
                    "Save your bank account in just a few steps.",
                    "US Bank Account copy title for Mobile payment element form"
                )
            )
        case .paymentElement:
            return makeSectionTitleLabelWith(
                text: Self.PayByBankDescriptionText
            )
        }
    }

    func makeSectionTitleLabelWith(text: String) -> SubtitleElement {
        let label = UILabel()
        label.text = text
        label.font = theme.fonts.subheadline
        label.textColor = theme.colors.secondaryText
        label.numberOfLines = 0
        return SubtitleElement(view: label, isHorizontalMode: paymentMethodOrientation == .horizontal)
    }

    /// This method returns a "Contact information" Section containing a name, email, and phone field depending on the `PaymentSheet.Configuration.billingDetailsCollectionConfiguration` and your payment method's required fields.
    /// - Parameter nameRequiredByPaymentMethod: Whether your payment method requires the name field.
    /// - Parameter emailRequiredByPaymentMethod: Whether your payment method requires the email field.
    /// - Parameter phoneRequiredByPaymentMethod: Whether your payment method requires the phone field.
    func makeContactInformationSection(
        nameRequiredByPaymentMethod: Bool,
        emailRequiredByPaymentMethod: Bool,
        phoneRequiredByPaymentMethod: Bool,
        emailAPIPath: String? = nil
    ) -> SectionElement? {
        let config = configuration.billingDetailsCollectionConfiguration
        let nameElement = config.name == .always
            || (config.name == .automatic && nameRequiredByPaymentMethod) ? makeName() : nil
        let emailElement = config.email == .always
            || (config.email == .automatic && emailRequiredByPaymentMethod)
            ? makeEmail(apiPath: emailAPIPath) : nil
        let phoneElement = config.phone == .always
            || (config.phone == .automatic && phoneRequiredByPaymentMethod) ? makePhone() : nil
        let elements = ([nameElement, emailElement, phoneElement] as [Element?]).compactMap { $0 }
        guard !elements.isEmpty else { return nil }

        return SectionElement(
            title: elements.count > 1 ? .Localized.contact_information : nil,
            elements: elements,
            theme: theme)
    }

    func makeBillingAddressSectionIfNecessary(
        requiredByPaymentMethod: Bool,
        allowedCountries: [String]? = nil,
        defaultCountry: String? = nil
    ) -> Element? {
        let defaultFieldsToCollect: AddressSectionElement.FieldsToCollect? = {
            switch (configuration.billingDetailsCollectionConfiguration.address, requiredByPaymentMethod) {
            case (.automatic, true):
                return .all
            case (.automatic, false) where collectsTaxFromBillingAddress:
                // Tax always needs the country; country overrides collect any additional fields required for that country.
                return .country
            case (.full, _):
                return .all
            case (.automatic, false), (.never, _):
                return nil
            }
        }()
        guard let defaultFieldsToCollect else { return nil }

        let countries = billingCountries(allowedByPaymentMethod: allowedCountries)
        return makeBillingAddressSection(
            defaultFieldsToCollect: defaultFieldsToCollect,
            countries: countries,
            defaultCountry: defaultCountry
        )
    }

    /// Prefers countries allowed by both lists, falling back to merchant restrictions when there is no overlap.
    private func billingCountries(allowedByPaymentMethod paymentMethodCountries: [String]?) -> [String]? {
        let merchantCountries = configuration.billingDetailsCollectionConfiguration.allowedCountriesArray
        guard let paymentMethodCountries else {
            return merchantCountries
        }
        guard !paymentMethodCountries.isEmpty else { return merchantCountries }
        guard let merchantCountries else { return paymentMethodCountries }
        let countries = paymentMethodCountries.filter { merchantCountries.contains($0.uppercased()) }
        guard !countries.isEmpty else {
            stpAssertionFailure("Merchant billing countries do not overlap with the payment method's supported countries.")
            return merchantCountries
        }
        return countries // Both the merchant and the payment method allow these countries.
    }

    func makeDefaultsApplierWrapper<T: PaymentMethodElement>(for element: T) -> PaymentMethodElementWrapper<T> {
        return PaymentMethodElementWrapper(
            updatingParamsFrom: element,
            defaultsApplier: { [configuration] _, params in
                // Only apply defaults when the flag is on.
                guard configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod else {
                    return params
                }

                if let name = configuration.defaultBillingDetails.name {
                    params.paymentMethodParams.nonnil_billingDetails.name = name
                }
                if let phone = configuration.defaultBillingDetails.phone {
                    params.paymentMethodParams.nonnil_billingDetails.phone = phone
                }
                if let email = configuration.defaultBillingDetails.email {
                    params.paymentMethodParams.nonnil_billingDetails.email = email
                }
                if configuration.defaultBillingDetails.address != .init() {
                    params.paymentMethodParams.nonnil_billingDetails.address =
                    STPPaymentMethodAddress(address: configuration.defaultBillingDetails.address)
                }
                return params
            },
            paramsUpdater: { _, params in
                return params
            })
    }

    func connectBillingDetailsFields(
        addressElement: PaymentMethodElementWrapper<AddressSectionElement>?,
        phoneElement: PaymentMethodElementWrapper<PhoneNumberElement>?
    ) {
        // Using a closure because a function would require capturing self, which will be deallocated by the time
        // the closures below are called.
        let defaultBillingDetails = defaultBillingDetails()
        let updatePhone = { (phoneElement: PhoneNumberElement, countryCode: String) in
            // Only update the phone country if:
            // 1. It's different from the selected one,
            // 2. A default phone number was not provided.
            // 3. The phone field hasn't been modified yet.
            guard countryCode != phoneElement.selectedCountryCode
                    && defaultBillingDetails.phone == nil
                    && !phoneElement.hasBeenModified
            else {
                return
            }

            phoneElement.setSelectedCountryCode(countryCode, shouldUpdateDefaultNumber: true)
        }

        if let addressElement = addressElement {
            addressElement.element.didUpdate = { [updatePhone] addressDetails in
                if let countryCode = addressDetails.address.country,
                   let phoneElement = phoneElement
                {
                    updatePhone(phoneElement.element, countryCode)
                }
            }
        }
    }
}

extension PaymentSheetFormFactory {
    enum SavePaymentMethodConsentBehavior: Equatable {
        case legacy
        case paymentSheetWithCustomerSessionPaymentMethodSaveDisabled
        case paymentSheetWithCustomerSessionPaymentMethodSaveEnabled
        case paymentSheetWithCheckoutSessionPaymentMethodSaveDisabled
        case paymentSheetWithCheckoutSessionPaymentMethodSaveEnabled
        case customerSheetWithCustomerSession
    }

    static func makeSavePaymentMethodConsentBehavior(
        configuration: PaymentSheetFormFactoryConfig,
        elementsSession: STPElementsSession
    ) -> SavePaymentMethodConsentBehavior {
        guard case .paymentElement(_, let customerProvider, _) = configuration else {
            return elementsSession.savePaymentMethodConsentBehavior
        }
        return customerProvider.savePaymentMethodConsentBehavior(
            elementsSession: elementsSession
        )
    }
}

// MARK: - Extension helpers

extension FormElement {
    /// Conveniently nests single TextField, PhoneNumber, and DropdownFields in a Section
    convenience init(autoSectioningElements: [Element], theme: ElementsAppearance = .default) {
        let elements: [Element] = autoSectioningElements.map {
            if $0 is PaymentMethodElementWrapper<TextFieldElement>
                || $0 is PaymentMethodElementWrapper<DropdownFieldElement>
                || $0 is PaymentMethodElementWrapper<PhoneNumberElement>
            {
                return SectionElement($0, theme: theme)
            }
            return $0
        }
        self.init(elements: elements, theme: theme)
    }
}

extension STPPaymentMethodBillingDetails {
    var nonnil_address: STPPaymentMethodAddress {
        guard let address = address else {
            let address = STPPaymentMethodAddress()
            self.address = address
            return address
        }
        return address
    }
}

extension AddressSectionElement.AddressDetails {
    init(_ addressDetails: AddressViewController.AddressDetails) {
        self.init(name: addressDetails.name, phone: addressDetails.phone, address: .init(addressDetails.address))
    }
}

extension AddressSectionElement.AddressDetails.Address {
    init(_ address: AddressViewController.AddressDetails.Address) {
        self.init(
            city: address.city,
            country: address.country,
            line1: address.line1,
            line2: address.line2,
            postalCode: address.postalCode,
            state: address.state
        )
    }
}

private extension PaymentSheet.Address {
    var addressSectionDefaults: AddressSectionElement.AddressDetails {
        return .init(
            address: .init(
                city: city,
                country: country,
                line1: line1,
                line2: line2,
                postalCode: postalCode,
                state: state
            )
        )
    }
}

extension PaymentSheet.Appearance {

    /// Creates an `ElementsUITheme` based on this PaymentSheet appearance
    var asElementsTheme: ElementsAppearance {
        var theme = ElementsAppearance.default

        var colors = ElementsAppearance.Color()
        colors.primary = self.colors.primary
        colors.parentBackground = self.colors.background
        colors.componentBackground = self.colors.componentBackground
        colors.bodyText = self.colors.text
        colors.border = self.colors.componentBorder
        colors.divider = self.colors.componentDivider
        colors.textFieldText = self.colors.componentText
        colors.secondaryText = self.colors.textSecondary
        colors.placeholderText = self.colors.componentPlaceholderText
        colors.danger = self.colors.danger

        theme.borderWidth = borderWidth
        theme.cornerRadius = cornerRadius
        theme.shadow = shadow.asElementThemeShadow
        theme.textFieldInsets = textFieldInsets
        theme.sectionSpacing = sectionSpacing

        var fonts = ElementsAppearance.Font()
        fonts.subheadline = scaledFont(for: font.base.regular, style: .subheadline, maximumPointSize: 20)
        fonts.subheadlineBold = scaledFont(for: font.base.bold, style: .subheadline, maximumPointSize: 20)
        fonts.sectionHeader = scaledFont(for: font.base.medium, style: .footnote, maximumPointSize: 18)
        fonts.caption = scaledFont(for: font.base.regular, style: .caption1, maximumPointSize: 20)
        fonts.footnote = scaledFont(for: font.base.regular, style: .footnote, maximumPointSize: 20)
        fonts.error = scaledFont(for: font.base.regular, style: .caption2, maximumPointSize: 20)
        fonts.smallFootnote = scaledFont(for: font.base.medium, style: .caption2, maximumPointSize: 18)
        fonts.footnoteEmphasis = scaledFont(for: font.base.medium, style: .footnote, maximumPointSize: 20)

        theme.colors = colors
        theme.fonts = fonts
        theme.iconStyle = iconStyle.asElementsThemeIconStyle
        return theme
    }
}

extension PaymentSheet.Appearance.IconStyle {
    var asElementsThemeIconStyle: ElementsAppearance.IconStyle {
        switch self {
        case .filled:
            return .filled
        case .outlined:
            return .outlined
        }
    }
}

extension PaymentSheet.Appearance.Shadow {

    /// Creates an `ElementsUITheme.Shadow` based on this PaymentSheet appearance shadow
    var asElementThemeShadow: ElementsAppearance.Shadow? {
        return ElementsAppearance.Shadow(color: color, opacity: opacity, offset: offset, radius: radius)
    }

    init(elementShadow: ElementsAppearance.Shadow) {
        self.color = elementShadow.color
        self.opacity = elementShadow.opacity
        self.offset = elementShadow.offset
        self.radius = elementShadow.radius
    }
}

extension STPPaymentMethodAddress {
    /// Convenience initializer to create a `STPPaymentMethodAddress` from a `PaymentSheet.Address`
    convenience init(address: PaymentSheet.Address) {
        self.init()
        city = address.city
        country = address.country
        line1 = address.line1
        line2 = address.line2
        postalCode = address.postalCode
        state = address.state
    }
}

extension PaymentSheet.BillingDetailsCollectionConfiguration {
    var allowedCountriesArray: [String]? {
        allowedCountries.isEmpty ? nil : Array(allowedCountries)
    }
}
