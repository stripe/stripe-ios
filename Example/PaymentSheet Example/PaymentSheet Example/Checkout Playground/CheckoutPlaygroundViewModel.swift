//
//  CheckoutPlaygroundViewModel.swift
//  PaymentSheet Example
//
//  Created by Nick Porter on 2/24/26.

import Combine
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import SwiftUI

extension CheckoutPlayground {
    @MainActor
    final class ViewModel: ObservableObject, STPAnalyticsClientDelegate {

        // Unified mode currently supports card and Link.
        static let availablePaymentMethods = [
            "card", "link",
        ]

        @Published var uiFramework: UIFramework
        @Published var integrationType: IntegrationType {
            didSet {
                if let presentation = PaymentElementPresentation(integrationType: integrationType) {
                    lastPaymentElementPresentation = presentation
                }
                if integrationType == .eceOnly && !expressCheckoutElement.isEnabled {
                    expressCheckoutElement.isEnabled = true
                }
            }
        }
        /// Restored when Payment Element is shown again after being hidden.
        private var lastPaymentElementPresentation: PaymentElementPresentation = .sheet
        var showsPaymentElement: Bool {
            get { integrationType != .eceOnly }
            set { integrationType = newValue ? lastPaymentElementPresentation.integrationType : .eceOnly }
        }
        var paymentElementPresentation: PaymentElementPresentation {
            get { PaymentElementPresentation(integrationType: integrationType) ?? lastPaymentElementPresentation }
            set { integrationType = newValue.integrationType }
        }
        @Published var expressCheckoutElement = ExpressCheckoutElementSettings() {
            didSet {
                if !expressCheckoutElement.isEnabled && integrationType == .eceOnly {
                    integrationType = .flowController
                }
            }
        }
        @Published var applePayEnabled: Bool
        @Published var paymentElementApplePayDisplay: PaymentElementApplePayDisplay
        @Published var linkMode: LinkMode {
            didSet {
                if isLinkModeOverrideActive {
                    PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = linkMode == .native
                }
            }
        }
        @Published var currency: Currency
        @Published var customerType: CustomerType {
            didSet {
                // Like the PaymentSheet playground, changing the customer type starts over with a fresh New customer.
                if customerType != oldValue {
                    storedNewCustomer = nil
                }
            }
        }
        @Published var email: EmailSettings
        @Published var cartScenario: CartScenario
        @Published var shippingAddressCollection: Bool
        @Published var defaultShippingAddressOption: DefaultAddressOption
        @Published var customDefaultShippingAddress: DefaultAddress
        @Published var billingAddressCollection: BillingAddressCollection
        @Published var defaultBillingAddressOption: DefaultAddressOption
        @Published var customDefaultBillingAddress: DefaultAddress
        @Published var defaultPhone: String
        @Published var automaticTax: Bool
        @Published var allowPromotionCodes: Bool
        @Published var checkoutSessionPaymentMethodSave: Bool
        @Published var checkoutSessionPaymentMethodRemove: Bool
        @Published var adaptivePricingCountry: AdaptivePricingCountry
        @Published var automaticPaymentMethods: Bool
        @Published var paymentMethodTypes: Set<String>
        @Published var currencySelectorAppearance: CurrencySelectorElement.Configuration.Appearance
        @Published var paymentElementAppearance: PaymentSheet.Appearance
        @Published var checkoutEndpointOption: EndpointOption
        @Published var checkoutEndpoint: String
        @Published var delayCheckoutClientRequests: Bool

        @Published var isCreating = false
        @Published var errorMessage: String?
        @Published var clientSecret: String?
        @Published var navigateToCheckout = false

        /// The New customer from the last completed checkout, persisted so later sessions can reuse it.
        @Published private(set) var storedNewCustomer: NewCustomer? {
            didSet {
                if let storedNewCustomer, let data = try? JSONEncoder().encode(storedNewCustomer) {
                    UserDefaults.standard.set(data, forKey: NewCustomer.nsUserDefaultsKey)
                } else {
                    Self.resetNewCustomer()
                }
            }
        }
        /// The New customer of the session in checkout, stored for reuse if the checkout completes.
        private var newCustomerInCheckout: (id: String, backendURL: String)?

        private var settingsSaveSubscription: AnyCancellable?
        private var isLinkModeOverrideActive = false

        init(settings: Settings? = nil) {
            let settings = settings ?? Self.settingsFromDefaults() ?? Settings()
            uiFramework = settings.uiFramework
            integrationType = settings.integrationType
            lastPaymentElementPresentation = PaymentElementPresentation(integrationType: settings.integrationType) ?? .sheet
            expressCheckoutElement = settings.expressCheckoutElement
            applePayEnabled = settings.applePayEnabled
            paymentElementApplePayDisplay = settings.paymentElementApplePayDisplay
            linkMode = settings.linkMode
            currency = settings.currency
            customerType = settings.customerType
            email = settings.email ?? Self.legacyEmailSettings(settings)
            cartScenario = settings.cartScenario
            shippingAddressCollection = settings.shippingAddressCollection
            defaultShippingAddressOption = settings.defaultShippingAddressOption
            customDefaultShippingAddress = settings.customDefaultShippingAddress
            billingAddressCollection = settings.billingAddressCollection
            defaultBillingAddressOption = settings.defaultBillingAddressOption ?? .none
            customDefaultBillingAddress = settings.customDefaultBillingAddress ?? .usTestAddress
            defaultPhone = settings.defaultPhone ?? ""
            automaticTax = settings.automaticTax
            allowPromotionCodes = settings.allowPromotionCodes ?? false
            checkoutSessionPaymentMethodSave = settings.checkoutSessionPaymentMethodSave
            checkoutSessionPaymentMethodRemove = settings.checkoutSessionPaymentMethodRemove
            adaptivePricingCountry = settings.adaptivePricingCountry
            automaticPaymentMethods = settings.automaticPaymentMethods
            paymentMethodTypes = settings.paymentMethodTypes
            currencySelectorAppearance = settings.currencySelectorAppearance
            paymentElementAppearance = settings.paymentElementAppearance ?? .default
            checkoutEndpointOption = settings.checkoutEndpointOption
            checkoutEndpoint = EndpointOption.normalizedBaseURL(from: settings.checkoutEndpoint)
            delayCheckoutClientRequests = settings.delayCheckoutClientRequests
            storedNewCustomer = UserDefaults.standard.data(forKey: NewCustomer.nsUserDefaultsKey)
                .flatMap { try? JSONDecoder().decode(NewCustomer.self, from: $0) }
            settingsSaveSubscription = objectWillChange.sink { [weak self] _ in
                guard let self else {
                    return
                }

                // @Published sends objectWillChange before updating the property.
                DispatchQueue.main.async {
                    self.serializeSettingsToNSUserDefaults()
                }
            }
        }

        func activateLinkModeOverride() {
            isLinkModeOverrideActive = true
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = linkMode == .native
        }

        func deactivateLinkModeOverride() {
            isLinkModeOverrideActive = false
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = nil
        }

        var isButtonDisabled: Bool {
            isCreating || (!automaticPaymentMethods && paymentMethodTypes.isEmpty) || lineItems.isEmpty || emailConfigurationError != nil
        }

        var emailConfigurationError: String? {
            if email.source == .checkoutSession && customerType != .guest {
                return "Checkout Session server email requires Guest. Choose Guest or a different email source."
            }
            if email.source == .customer && customerType == .guest {
                return "Customer server email requires a New or Returning Customer."
            }
            if adaptivePricingCountry != .none && !email.source.isServer {
                return "AP location simulation requires server email. Set Adaptive Pricing Location to No Override, or select a server email source."
            }
            if email.source.isServer && resolvedEmail.email == nil {
                return "Enter a server email, or choose Local and clear the email field."
            }
            return nil
        }

        var resolvedEmail: EmailSettings {
            var resolved = email
            if email.source.isServer && adaptivePricingCountry != .none {
                resolved.value = "test+location_\(adaptivePricingCountry.rawValue.uppercased())@example.com"
            }
            return resolved
        }

        /// The stored New customer, if the next session will reuse it. It's only reused through the backend that
        /// created it and while the Server — Customer email matches its email, so the email setting stays accurate.
        var reusableNewCustomer: NewCustomer? {
            guard customerType == .new,
                  let storedNewCustomer,
                  storedNewCustomer.backendURL == EndpointOption.normalizedBaseURL(from: checkoutEndpoint),
                  storedNewCustomer.email == resolvedEmail.customerEmail
            else {
                return nil
            }
            return storedNewCustomer
        }

        private static func legacyEmailSettings(_ settings: Settings) -> EmailSettings {
            // Preserve saved playground behavior when loading settings created before the email picker.
            if settings.customerType == .guest {
                return .init()
            }
            return settings.adaptivePricingCountry == .none
                ? .init(source: .local, value: "") : .init(source: .customer)
        }

        var lineItems: [LineItemConfig] {
            cartScenario.lineItems
        }

        var defaultShippingAddress: DefaultAddress? {
            switch defaultShippingAddressOption {
            case .none:
                return nil
            case .usTestAddress:
                return .usTestAddress
            case .custom:
                return customDefaultShippingAddress
            }
        }

        var resolvedDefaultPhone: String? {
            let trimmed = defaultPhone.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        var defaultBillingAddress: DefaultAddress? {
            switch defaultBillingAddressOption {
            case .none:
                return nil
            case .usTestAddress:
                return .usTestAddress
            case .custom:
                return customDefaultBillingAddress
            }
        }

        func createSession() async {
            if let emailConfigurationError {
                errorMessage = emailConfigurationError
                return
            }
            serializeSettingsToNSUserDefaults()
            AnalyticsLogObserver.shared.analyticsLog.removeAll()
            STPAnalyticsClient.sharedClient.delegate = self
            isCreating = true
            errorMessage = nil
            defer {
                isCreating = false
            }

            do {
                guard let backendURL = URL(string: EndpointOption.normalizedBaseURL(from: checkoutEndpoint)) else {
                    throw NSError(domain: "CheckoutPlayground", code: 0, userInfo: [
                        NSLocalizedDescriptionKey: "Invalid backend URL: \(checkoutEndpoint)",
                    ])
                }
                let backend = PlaygroundBackend(baseURL: backendURL)
                let publishableKey = try await backend.fetchPublishableKey()
                let apiClient = STPAPIClient(publishableKey: publishableKey)
                let (clientSecret, customerID) = try await SessionFactory(backend: backend, apiClient: apiClient).create(
                    currency: currency,
                    customerType: customerType,
                    lineItems: lineItems,
                    shippingAddressCollection: shippingAddressCollection,
                    billingAddressCollection: billingAddressCollection,
                    automaticTax: automaticTax,
                    allowPromotionCodes: allowPromotionCodes,
                    paymentMethodSave: checkoutSessionPaymentMethodSave,
                    paymentMethodRemove: checkoutSessionPaymentMethodRemove,
                    email: resolvedEmail,
                    automaticPaymentMethods: automaticPaymentMethods,
                    paymentMethodTypes: paymentMethodTypes,
                    newCustomerID: reusableNewCustomer?.id
                )

                // Remember the New customer so it can be stored for reuse if this checkout completes.
                if customerType == .new, let customerID {
                    newCustomerInCheckout = (id: customerID, backendURL: EndpointOption.normalizedBaseURL(from: checkoutEndpoint))
                } else {
                    newCustomerInCheckout = nil
                }

                // Example app behavior: the local backend response controls the Stripe publishable key.
                STPAPIClient.shared.publishableKey = publishableKey
                self.clientSecret = clientSecret
                navigateToCheckout = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        /// Stores the New customer of a completed checkout so that later sessions reuse it.
        /// - Parameter email: The email the checkout completed with.
        func checkoutDidComplete(email: String?) {
            guard let newCustomerInCheckout else {
                return
            }

            storedNewCustomer = NewCustomer(id: newCustomerInCheckout.id, backendURL: newCustomerInCheckout.backendURL, email: email)
            // Checkout saved this email to the Customer if it had none, so later sessions get it from the Customer.
            // Switch to the matching Server — Customer email so the next session reuses the Customer.
            if let email, resolvedEmail.customerEmail != email {
                self.email = EmailSettings(source: .customer, value: email)
            }
        }

        func analyticsClientDidLog(analyticsClient: STPAnalyticsClient, payload: [String: Any]) {
            DispatchQueue.main.async {
                AnalyticsLogObserver.shared.analyticsLog.append(payload)
            }
        }

        func reset() {
            apply(Settings())
        }

        var exportURL: URL? {
            settings.exportURL
        }

        private var settings: Settings {
            Settings(
                uiFramework: uiFramework,
                integrationType: integrationType,
                expressCheckoutElement: expressCheckoutElement,
                applePayEnabled: applePayEnabled,
                paymentElementApplePayDisplay: paymentElementApplePayDisplay,
                linkMode: linkMode,
                currency: currency,
                customerType: customerType,
                email: email,
                cartScenario: cartScenario,
                shippingAddressCollection: shippingAddressCollection,
                defaultShippingAddressOption: defaultShippingAddressOption,
                customDefaultShippingAddress: customDefaultShippingAddress,
                billingAddressCollection: billingAddressCollection,
                defaultBillingAddressOption: defaultBillingAddressOption,
                customDefaultBillingAddress: customDefaultBillingAddress,
                defaultPhone: resolvedDefaultPhone,
                automaticTax: automaticTax,
                allowPromotionCodes: allowPromotionCodes,
                checkoutSessionPaymentMethodSave: checkoutSessionPaymentMethodSave,
                checkoutSessionPaymentMethodRemove: checkoutSessionPaymentMethodRemove,
                adaptivePricingCountry: adaptivePricingCountry,
                automaticPaymentMethods: automaticPaymentMethods,
                paymentMethodTypes: paymentMethodTypes,
                currencySelectorAppearance: currencySelectorAppearance,
                paymentElementAppearance: paymentElementAppearance,
                checkoutEndpointOption: checkoutEndpointOption,
                checkoutEndpoint: checkoutEndpoint,
                delayCheckoutClientRequests: delayCheckoutClientRequests
            )
        }

        private func apply(_ settings: Settings) {
            uiFramework = settings.uiFramework
            integrationType = settings.integrationType
            lastPaymentElementPresentation = PaymentElementPresentation(integrationType: settings.integrationType) ?? .sheet
            expressCheckoutElement = settings.expressCheckoutElement
            applePayEnabled = settings.applePayEnabled
            paymentElementApplePayDisplay = settings.paymentElementApplePayDisplay
            linkMode = settings.linkMode
            currency = settings.currency
            customerType = settings.customerType
            email = settings.email ?? Self.legacyEmailSettings(settings)
            cartScenario = settings.cartScenario
            shippingAddressCollection = settings.shippingAddressCollection
            defaultShippingAddressOption = settings.defaultShippingAddressOption
            customDefaultShippingAddress = settings.customDefaultShippingAddress
            billingAddressCollection = settings.billingAddressCollection
            defaultBillingAddressOption = settings.defaultBillingAddressOption ?? .none
            customDefaultBillingAddress = settings.customDefaultBillingAddress ?? .usTestAddress
            defaultPhone = settings.defaultPhone ?? ""
            automaticTax = settings.automaticTax
            allowPromotionCodes = settings.allowPromotionCodes ?? false
            checkoutSessionPaymentMethodSave = settings.checkoutSessionPaymentMethodSave
            checkoutSessionPaymentMethodRemove = settings.checkoutSessionPaymentMethodRemove
            adaptivePricingCountry = settings.adaptivePricingCountry
            automaticPaymentMethods = settings.automaticPaymentMethods
            paymentMethodTypes = settings.paymentMethodTypes
            currencySelectorAppearance = settings.currencySelectorAppearance
            paymentElementAppearance = settings.paymentElementAppearance ?? .default
            checkoutEndpointOption = settings.checkoutEndpointOption
            checkoutEndpoint = settings.checkoutEndpoint
            delayCheckoutClientRequests = settings.delayCheckoutClientRequests
        }

        private func serializeSettingsToNSUserDefaults() {
            do {
                let data = try JSONEncoder().encode(settings)
                UserDefaults.standard.set(data, forKey: Settings.nsUserDefaultsKey)
            } catch {
                print("Unable to serialize Checkout playground settings: \(error)")
            }
        }

        /// Forgets the stored New customer, so the next New session creates a fresh one.
        static func resetNewCustomer() {
            UserDefaults.standard.removeObject(forKey: NewCustomer.nsUserDefaultsKey)
        }

        private static func settingsFromDefaults() -> Settings? {
            guard let data = UserDefaults.standard.data(forKey: Settings.nsUserDefaultsKey) else {
                return nil
            }

            do {
                return try JSONDecoder().decode(Settings.self, from: data)
            } catch {
                print("Unable to deserialize Checkout playground settings: \(error)")
                UserDefaults.standard.removeObject(forKey: Settings.nsUserDefaultsKey)
                return nil
            }
        }

    }
}
