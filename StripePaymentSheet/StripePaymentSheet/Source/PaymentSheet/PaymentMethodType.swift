//
//  PaymentMethodType.swift
//  StripePaymentSheet
//
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

extension PaymentSheet {
    enum PaymentMethodType: Equatable, Hashable {
        case stripe(STPPaymentMethodType)
        case external(ExternalPaymentOption)
        /// A payment method described by the server's `mobile_session.payment_methods`. The server's description wins,
        /// so this can also be a type PaymentSheet supports natively.
        case serverDriven(ServerDrivenPaymentMethod)

        // Synthetic payment methods. These are payment methods which don't have an `STPPaymentMethodType` defined for the same name.
        // That is, the payment method manifest for a synthetic PMT will show a PMT that doesn't match the form name.
        case instantDebits
        case linkCardBrand

        var displayName: String {
            switch self {
            case .stripe(let paymentMethodType):
                return paymentMethodType.displayName
            case .external(let externalPaymentMethod):
                return externalPaymentMethod.displayText
            case .serverDriven(let serverDrivenPaymentMethod):
                return serverDrivenPaymentMethod.label
            case .instantDebits, .linkCardBrand:
                return String.Localized.bank
            }
        }

        /// Returns the Stripe API value for the payment method type e.g. as it is represented on an Intent
        /// - Note: `STPPaymentMethodType.unknown` returns "unknown".
        var identifier: String {
            switch self {
            case .stripe(let paymentMethodType):
                return paymentMethodType.identifier
            case .external(let externalPaymentMethod):
                return externalPaymentMethod.type
            case .serverDriven(let serverDrivenPaymentMethod):
                return serverDrivenPaymentMethod.type
            case .instantDebits:
                return "instant_debits"
            case .linkCardBrand:
                return "link_card_brand"
            }
        }

        /// Returns the Stripe API identifier used for incentives for this payment method type, which can be different from `identifier`.
        var incentiveIdentifier: String? {
            switch self {
            case .stripe, .external, .serverDriven:
                return nil
            case .instantDebits, .linkCardBrand:
                return "link_instant_debits"
            }
        }

        /// makeImage will immediately return an UImage that is either the image or a placeholder.
        /// If the image is immediately available, the updateHandler will not be called.
        /// If the image is not immediately available, the updateHandler will be called if we are able
        /// to download the image.
        func makeImage(forDarkBackground: Bool, currency: String? = nil, iconStyle: PaymentSheet.Appearance.IconStyle = .filled, updateHandler: DownloadManager.UpdateImageHandler?) -> UIImage {
            // TODO(RUN_MOBILESDK-3167): Make this return a dynamic UIImage
            // TODO: Refactor this out of PaymentMethodType. Users shouldn't have to convert STPPaymentMethodType to PaymentMethodType in order to get its image.
            switch self {
            case .external(let paymentMethod):
                let url = forDarkBackground ? paymentMethod.darkImageUrl : paymentMethod.lightImageUrl
                return DownloadManager.sharedManager.downloadImage(
                    url: url ?? paymentMethod.lightImageUrl,
                    placeholder: nil,
                    updateHandler: updateHandler
                )
            case .serverDriven(let serverDrivenPaymentMethod):
                return serverDrivenPaymentMethod.makeImage(forDarkBackground: forDarkBackground, iconStyle: iconStyle, updateHandler: updateHandler)
            case .stripe(let paymentMethodType):
                let localImage = paymentMethodType.makeImage(forDarkBackground: forDarkBackground, currency: currency, iconStyle: iconStyle)
                if let localImage {
                    return localImage
                } else {
                    assertionFailure()
                    return DownloadManager.sharedManager.imagePlaceHolder()
                }
            case .instantDebits, .linkCardBrand:
                return STPPaymentMethodType.USBankAccount.makeImage(forDarkBackground: forDarkBackground, iconStyle: iconStyle) ?? UIImage()
            }
        }

        var iconRequiresTinting: Bool {
            switch self {
            case .stripe(let stpPaymentMethodType):
                return stpPaymentMethodType.iconRequiresTinting
            case .external:
                return false
            case .serverDriven(let serverDrivenPaymentMethod):
                return serverDrivenPaymentMethod.icon.isTemplate
            case .instantDebits, .linkCardBrand:
                return true
            }
        }

        /// Returns an ordered list of `PaymentMethodType`s to display to the customer in PaymentSheet.
        /// - Parameters:
        ///   - intent: An `intent` to extract `PaymentMethodType`s from.
        ///   - configuration: A `PaymentSheet` configuration.
        ///   - stripeBalanceFinancialAccounts: The buyer's financial accounts loaded with PaymentSheet. Stripe balance isn't offered if they didn't load or there are none, since there'd be nothing to pay from.
        @MainActor
        static func filteredPaymentMethodTypes(
            from intent: Intent,
            elementsSession: STPElementsSession,
            configuration: PaymentElementConfiguration,
            stripeBalanceFinancialAccounts: StripeBalanceFinancialAccounts? = nil,
            logAvailability: Bool = false
        ) -> [PaymentMethodType] {
            let paymentMethodTypes = serverOrLocalPaymentMethodTypes(from: intent, elementsSession: elementsSession, configuration: configuration, logAvailability: logAvailability)
            guard let stripeBalanceFinancialAccounts, !stripeBalanceFinancialAccounts.accounts.isEmpty else {
                return paymentMethodTypes.filter { $0 != .stripe(.stripeBalance) }
            }
            return paymentMethodTypes
        }

        /// The server's `payment_method_availability` if it sent one, otherwise the local availability logic's.
        @MainActor
        private static func serverOrLocalPaymentMethodTypes(from intent: Intent, elementsSession: STPElementsSession, configuration: PaymentElementConfiguration, logAvailability: Bool) -> [PaymentMethodType]
        {
            guard let serverPaymentMethodAvailability = elementsSession.serverPaymentMethodAvailability else {
                return locallyFilteredPaymentMethodTypes(from: intent, elementsSession: elementsSession, configuration: configuration, logAvailability: logAvailability)
            }
            // The server already applied `paymentMethodOrder`, so use its list as-is.
            let availablePaymentMethodTypes = paymentMethodTypes(fromServerAvailability: serverPaymentMethodAvailability.paymentMethodTypes, intent: intent, elementsSession: elementsSession, configuration: configuration)

            // Shadow the local logic so we can find where it disagrees with the server before deleting it.
            // This runs once per load, so it also covers Link, whose `isLinkEnabled` is called too often to compare there.
            // It doesn't log availability; the server's `log_messages` explain its decision instead.
            // Only the server can offer server-driven payment methods, so leave their types out of both lists.
            let serverDrivenTypes = Set(availablePaymentMethodTypes.compactMap { paymentMethodType -> String? in
                guard case .serverDriven(let serverDrivenPaymentMethod) = paymentMethodType else { return nil }
                return serverDrivenPaymentMethod.type
            })
            let serverIdentifiers = availablePaymentMethodTypes.map { $0.identifier }.filter { !serverDrivenTypes.contains($0) }
            let localIdentifiers = locallyFilteredPaymentMethodTypes(from: intent, elementsSession: elementsSession, configuration: configuration)
                .map { $0.identifier }
                .filter { !serverDrivenTypes.contains($0) }
            let serverLinkEnabled = serverPaymentMethodAvailability.linkEnabled
            let localLinkEnabled = PaymentSheet.linkDisabledReasons(elementsSession: elementsSession, configuration: configuration).isEmpty
            if serverIdentifiers != localIdentifiers || serverLinkEnabled != localLinkEnabled {
                STPAnalyticsClient.sharedClient.logPaymentSheetEvent(
                    event: .paymentSheetMobileSessionAvailabilityMismatch,
                    params: [
                        "server_payment_method_types": serverIdentifiers,
                        "local_payment_method_types": localIdentifiers,
                        "server_link_enabled": serverLinkEnabled,
                        "local_link_enabled": localLinkEnabled,
                    ]
                )
            }
            return availablePaymentMethodTypes
        }

        /// Maps the server's `payment_method_availability` to `PaymentMethodType`s.
        /// A type described in `mobile_session.payment_methods` maps to `.serverDriven`, even if PaymentSheet supports it natively.
        /// The server should only return payment methods the client can render, so anything else is a Stripe bug.
        private static func paymentMethodTypes(fromServerAvailability serverPaymentMethodTypes: [String], intent: Intent, elementsSession: STPElementsSession, configuration: PaymentElementConfiguration) -> [PaymentMethodType] {
            let (serverDrivenPaymentMethods, unrenderableServerDrivenTypes) = serverDrivenPaymentMethods(intent: intent, elementsSession: elementsSession)
            return serverPaymentMethodTypes.compactMap { type in
                if let serverDrivenPaymentMethod = serverDrivenPaymentMethods[type] {
                    return .serverDriven(serverDrivenPaymentMethod)
                }
                // A type whose description this client can't render falls back to native support, if there is any.
                let paymentMethodType: PaymentMethodType? = {
                    switch type {
                    case "instant_debits":
                        return .instantDebits
                    case "link_card_brand":
                        return .linkCardBrand
                    case _ where type.hasPrefix("external_"):
                        guard
                            !configuration._externalPaymentMethods.isEmpty,
                            let externalPaymentMethod = elementsSession.externalPaymentMethods.first(where: { $0.type == type }),
                            let externalPaymentOption = ExternalPaymentOption.from(externalPaymentMethod, confirmHandler: configuration._externalPaymentMethodConfirmHandler)
                        else {
                            return nil
                        }
                        return .external(externalPaymentOption)
                    case _ where type.hasPrefix("cpmt_"):
                        guard
                            configuration.customPaymentMethodConfiguration?.customPaymentMethods.contains(where: { $0.id == type }) == true,
                            let customPaymentMethod = elementsSession.customPaymentMethods.first(where: { $0.type == type }),
                            let externalPaymentOption = ExternalPaymentOption.from(customPaymentMethod, configuration: configuration.customPaymentMethodConfiguration)
                        else {
                            return nil
                        }
                        return .external(externalPaymentOption)
                    default:
                        let stripePaymentMethodType = STPPaymentMethod.type(from: type)
                        guard PaymentSheet.supportedPaymentMethods.contains(stripePaymentMethodType) else {
                            return nil
                        }
                        return .stripe(stripePaymentMethodType)
                    }
                }()
                // An unrenderable description was already reported, without asserting.
                if paymentMethodType == nil, !unrenderableServerDrivenTypes.contains(type) {
                    stpAssertionFailure("Server returned a payment method type the client can't render: \(type)")
                    STPAnalyticsClient.sharedClient.logPaymentSheetEvent(
                        event: .paymentSheetMobileSessionPaymentMethodDropped,
                        params: ["payment_method_type": type]
                    )
                }
                return paymentMethodType
            }
        }

        static func logLinkAvailability(_ diagnostic: @autoclosure () -> LinkAvailabilityDiagnostic?, logAvailability: Bool = true) {
            #if DEBUG
            guard logAvailability, let diagnostic = diagnostic() else { return }
            PaymentSheetLoader.availabilityLogger("[Stripe SDK]: \(diagnostic.debugDescription)")
            #endif
        }

        /// Returns the payment methods in `mobile_session.payment_methods` this client can render, by type, and the types of the
        /// ones it can't. It reports each one it can't render, since the server should only send what this SDK version supports.
        static func serverDrivenPaymentMethods(intent: Intent, elementsSession: STPElementsSession) -> (renderable: [String: ServerDrivenPaymentMethod], unrenderableTypes: Set<String>) {
            var renderable: [String: ServerDrivenPaymentMethod] = [:]
            var unrenderableTypes: Set<String> = []
            for paymentMethod in elementsSession.mobileSession?.paymentMethods ?? [] {
                guard renderable[paymentMethod.type] == nil, !unrenderableTypes.contains(paymentMethod.type) else {
                    // The first description of a type wins.
                    continue
                }
                do {
                    // Checkout Sessions don't support server-driven payment methods yet, and the server doesn't send them.
                    if case .checkout = intent {
                        throw ServerDrivenPaymentMethod.UnsupportedValue(value: "intent:checkout")
                    }
                    renderable[paymentMethod.type] = try ServerDrivenPaymentMethod(paymentMethod)
                } catch {
                    unrenderableTypes.insert(paymentMethod.type)
                    STPAnalyticsClient.sharedClient.logPaymentSheetEvent(
                        event: .paymentSheetMobileSessionPaymentMethodDropped,
                        params: [
                            "payment_method_type": paymentMethod.type,
                            "unsupported_value": (error as? ServerDrivenPaymentMethod.UnsupportedValue)?.value ?? "unknown",
                        ]
                    )
                }
            }
            return (renderable, unrenderableTypes)
        }

        @MainActor
        private static func locallyFilteredPaymentMethodTypes(from intent: Intent, elementsSession: STPElementsSession, configuration: PaymentElementConfiguration, logAvailability: Bool = false) -> [PaymentMethodType]
        {
            func logIfNecessary(_ message: String) {
                if logAvailability {
                    #if DEBUG
                    PaymentSheetLoader.availabilityLogger("[Stripe SDK]: \(message)")
                    #endif
                }
            }

            let elementName: String
            if case .checkout = intent {
                elementName = "Payment Element"
            } else {
                elementName = "PaymentSheet"
            }
            logLinkAvailability(
                .paymentElementAvailability(elementsSession: elementsSession, configuration: configuration, elementName: elementName),
                logAvailability: logAvailability
            )

            var recommendedStripePaymentMethodTypes = elementsSession.orderedPaymentMethodTypes
            recommendedStripePaymentMethodTypes = recommendedStripePaymentMethodTypes.filter { paymentMethodType in
                let availabilityStatus = PaymentSheet.PaymentMethodType.supportsAdding(
                    paymentMethod: paymentMethodType,
                    configuration: configuration,
                    intent: intent,
                    elementsSession: elementsSession,
                    supportedPaymentMethods: PaymentSheet.supportedPaymentMethods
                )

                // Link is offered as a wallet, with separate availability diagnostics.
                if availabilityStatus != .supported && paymentMethodType != .link {
                    // This payment method is being filtered out, log the reason/s why
                    logIfNecessary("PaymentSheet could not offer \(paymentMethodType.displayName):\n\t* \(availabilityStatus.debugDescription)")
                }

                return availabilityStatus == .supported
            }

            // Log a warning if elements session doesn't contain all the merchant's desired external payment methods
            let missingExternalPaymentMethods = Set(configuration._externalPaymentMethods.map { $0.lowercased() })
                .subtracting(Set(elementsSession.externalPaymentMethods.map { $0.type }))
            if !missingExternalPaymentMethods.isEmpty {
                logIfNecessary("PaymentSheet could not offer these external payment methods: \(missingExternalPaymentMethods). See https://stripe.com/docs/payments/external-payment-methods#available-external-payment-methods")
            }

            // The full ordered list of recommended payment method types:
            var recommendedPaymentMethodTypes: [PaymentMethodType] =
                // Stripe PaymentMethod types
                recommendedStripePaymentMethodTypes.map { PaymentMethodType.stripe($0) }
                // External Payment Methods
                + elementsSession.externalPaymentMethods.compactMap {
                    guard let externalPaymentOption = ExternalPaymentOption.from($0, confirmHandler: configuration._externalPaymentMethodConfirmHandler) else { return nil }
                    return PaymentMethodType.external(externalPaymentOption)
                }
                // Custom Payment Methods
                + elementsSession.customPaymentMethods.compactMap {
                    guard let externalPaymentOption = ExternalPaymentOption.from($0, configuration: configuration.customPaymentMethodConfiguration) else { return nil }
                    return PaymentMethodType.external(externalPaymentOption)
                }

            // We support Instant Bank Payments as a payment method when:
            // - (Primary condition) Link is an available payment method.
            // - The Financial Connections SDK is available.
            // - US Bank Account is *not* an available payment method.
            // - Link Funding Sources contains Bank Account.
            // - We collect an email, or a default non-empty email has been provided.
            let instantBankPaymentsAvailability = PaymentSheet.PaymentMethodType.supportsInstantBankPayments(
                configuration: configuration,
                intent: intent,
                elementsSession: elementsSession
            )

            // We support Link Card Brand as a payment method when:
            // - (Primary condition) Link is an available payment method.
            // - The Financial Connections SDK is available.
            // - Link Funding Sources contains Bank Account.
            // - US Bank Account is *not* an available payment method.
            // - We collect an email, or a default non-empty email has been provided.
            let linkCardBrandAvailability = PaymentSheet.PaymentMethodType.supportsLinkCardIntegration(
                configuration: configuration,
                intent: intent,
                elementsSession: elementsSession
            )

            let eligibleForInstantDebits: Bool
            switch instantBankPaymentsAvailability {
            case .supported:
                eligibleForInstantDebits = true
            case .missingRequirements:
                logIfNecessary("PaymentSheet could not offer the 'Bank' payment method type. See https://docs.stripe.com/payments/link/instant-bank-payments. Missing requirements: \(instantBankPaymentsAvailability.debugDescription)")
                fallthrough
            default:
                eligibleForInstantDebits = false
            }

            let eligibleForLinkCardBrand: Bool
            switch linkCardBrandAvailability {
            case .supported:
                eligibleForLinkCardBrand = true

                // Instant Bank Payments take precedence over the Link Card integration,
                // so this payment won't be shown even though all other requirements are met.
                if eligibleForInstantDebits {
                    logIfNecessary("PaymentSheet could not offer the Link Card integration: This configuration supports Instant Bank Payments, which takes precedence over the Link Card integration")
                }
            case .missingRequirements:
                logIfNecessary("PaymentSheet could not offer the Link Card integration. See https://docs.stripe.com/payments/link/link-payment-integrations?link-integrations=link-card-integrations. Missing requirements: \(linkCardBrandAvailability.debugDescription)")
                fallthrough
            default:
                eligibleForLinkCardBrand = false
            }

            if eligibleForInstantDebits {
                recommendedPaymentMethodTypes.append(.instantDebits)
            } else if eligibleForLinkCardBrand {
                // Else if here so we don't show both Instant Debits and Link Card Brand together.
                recommendedPaymentMethodTypes.append(.linkCardBrand)
            }

            if let merchantPaymentMethodOrder = configuration.paymentMethodOrder {
                // Order the payment methods according to the merchant's `paymentMethodOrder` configuration:
                var reorderedPaymentMethodTypes = [PaymentMethodType]()

                // 1. Add each PM in paymentMethodOrder first
                for pmIdentifier in merchantPaymentMethodOrder {
                    guard
                        // Ignore the PM if it's not in allPaymentMethodTypes
                        let index = recommendedPaymentMethodTypes.firstIndex(where: { $0.identifier.caseInsensitiveCompare(pmIdentifier) == .orderedSame }),
                        let paymentMethod = recommendedPaymentMethodTypes.stp_boundSafeObject(at: index),
                        // Ignore duplicate PMs
                        !reorderedPaymentMethodTypes.contains(paymentMethod)
                    else {
                        continue
                    }
                    // 2. Remove each PM we add from recommendedPaymentMethodTypes
                    recommendedPaymentMethodTypes.remove(at: index)
                    reorderedPaymentMethodTypes.append(paymentMethod)
                }
                // 3. Append the remaining PMs in recommendedPaymentMethodTypes
                reorderedPaymentMethodTypes.append(contentsOf: recommendedPaymentMethodTypes)
                return reorderedPaymentMethodTypes
            } else {
                return recommendedPaymentMethodTypes
            }
        }

        /// Returns whether or not PaymentSheet should display the given `paymentMethod` as an option to the customer.
        /// Note: This doesn't affect the availability of saved PMs.
        /// - Parameters:
        ///   - paymentMethod: the `STPPaymentMethodType` in question
        ///   - requirementProviders: a list of [PaymentMethodRequirementProvider] who satisfy payment requirements
        ///   - intent: a intent object
        ///   - supportedPaymentMethods: the payment methods that PaymentSheet can display UI for
        /// - Returns: a `PaymentMethodAvailabilityStatus` detailing why or why not this payment method can be added
        @MainActor
        static func supportsAdding(
            paymentMethod: STPPaymentMethodType,
            configuration: PaymentElementConfiguration,
            intent: Intent,
            elementsSession: STPElementsSession,
            supportedPaymentMethods: [STPPaymentMethodType] = PaymentSheet.supportedPaymentMethods
        ) -> PaymentMethodAvailabilityStatus {
            // TODO(porter) Vipps: CheckoutClient rejects inline Vipps confirmation.
            // TODO(porter) BLIK: CheckoutClient does not support BLIK codes yet.
            if case .checkout = intent, paymentMethod == .vipps || paymentMethod == .blik {
                return .notSupported
            }

            let requirements: [PaymentMethodTypeRequirement]

            // We have different requirements depending on whether or not the intent is setting up the payment method for future use
            if intent.isSetupFutureUsageSet(for: paymentMethod) {
                requirements = {
                    switch paymentMethod {
                    case .card, .pix:
                        return []
                    case .gcash, .touchNGo, .trueMoney, .alipay, .payPal, .cashApp, .revolutPay, .amazonPay, .klarna, .satispay, .twint, .kakaoPay, .naverPay, .krCard:
                        return [.returnURL]
                    case .USBankAccount, .boleto:
                        return [.userSupportsDelayedPaymentMethods]
                    case .stripeBalance:
                        // The buyer's financial accounts are listed using the CustomerSession
                        return [.customerSession]
                    case .iDEAL, .bancontact:
                        // n.b. While iDEAL and bancontact are themselves not delayed, they turn into SEPA upon save, which IS delayed.
                        return [.returnURL, .userSupportsDelayedPaymentMethods]
                    case .SEPADebit, .AUBECSDebit:
                        return [.userSupportsDelayedPaymentMethods]
                    case .bacsDebit:
                        return [.returnURL, .userSupportsDelayedPaymentMethods]
                    case .momo, .shopeePay, .qris, .ngCard, .ngBankTransfer, .ngUSSD, .ngWallet, .mondu, .goPay, .cardPresent, .blik, .weChatPay, .grabPay, .FPX, .przelewy24, .EPS,
                        .netBanking, .OXXO, .afterpayClearpay, .link, .affirm, .paynow, .zip, .alma,
                        .mobilePay, .vipps, .unknown, .konbini, .promptPay, .swish, .multibanco,
                        .sunbit, .billie, .crypto, .payPay, .wero, .payByBank, .mbWay, .bizum,
                        .payco, .sequra, .scalapay:
                        return [.unsupportedForSetup]
                    @unknown default:
                        return [.unsupportedForSetup]
                    }
                }()
            } else {
                requirements = {
                    switch paymentMethod {
                    case .blik, .card, .cardPresent, .weChatPay, .paynow, .promptPay, .mbWay, .bizum, .pix:
                        return []
                    case .stripeBalance:
                        // The buyer's financial accounts are listed using the CustomerSession
                        return [.customerSession]
                    case .momo, .shopeePay, .qris, .gcash, .ngCard, .ngBankTransfer, .ngUSSD, .ngWallet, .mondu, .touchNGo, .trueMoney, .goPay, .alipay, .EPS, .FPX, .grabPay, .netBanking, .payPal, .przelewy24, .klarna,
                            .bancontact, .iDEAL, .cashApp, .affirm, .zip, .revolutPay, .amazonPay, .alma,
                            .mobilePay, .vipps, .swish, .twint, .sunbit, .billie, .satispay, .crypto, .afterpayClearpay, .payPay,
                            .wero, .payByBank, .kakaoPay, .krCard, .naverPay, .payco, .sequra, .scalapay:
                        return [.returnURL]
                    case .USBankAccount:
                        return [
                            .userSupportsDelayedPaymentMethods, .financialConnectionsSDK,
                            .validUSBankVerificationMethod,
                        ]
                    case .OXXO, .boleto, .AUBECSDebit, .SEPADebit, .konbini, .multibanco:
                        return [.userSupportsDelayedPaymentMethods]
                    case .bacsDebit:
                        return [.returnURL, .userSupportsDelayedPaymentMethods]
                    case .link, .unknown:
                        return [.unsupported]
                    @unknown default:
                        return [.unsupported]
                    }
                }()
            }

            return configurationSupports(
                paymentMethod: paymentMethod,
                requirements: requirements,
                configuration: configuration,
                intent: intent,
                elementsSession: elementsSession,
                supportedPaymentMethods: supportedPaymentMethods
            )
        }

        /// We support Instant Bank Payments as a payment method when:
        /// - (Primary condition) Link is an available payment method.
        /// - The Financial Connections SDK is available.
        /// - US Bank Account is *not* an available payment method.
        /// - Link Funding Sources contains Bank Account.
        /// - We collect an email, or a default non-empty email has been provided.
        @MainActor
        static func supportsInstantBankPayments(
            configuration: PaymentElementConfiguration,
            intent: Intent,
            elementsSession: STPElementsSession
        ) -> PaymentMethodAvailabilityStatus {
            // Primary requirement:
            // - Link is an available payment method.
            guard elementsSession.orderedPaymentMethodTypes.contains(.link), configuration.link.shouldDisplay else {
                return .notSupported
            }

            var missingRequirements: Set<PaymentMethodTypeRequirement> = []

            // Instant Debits is supported when:
            // - The Financial Connections SDK is available.
            let configurationAvailabilityStatus = configurationSatisfiesRequirements(
                requirements: [.financialConnectionsSDK],
                configuration: configuration,
                intent: intent
            )

            if case .missingRequirements(let requirements) = configurationAvailabilityStatus {
                missingRequirements.formUnion(requirements)
            }

            if elementsSession.linkSettings?.instantDebitsOnboardingEnabled != true {
                missingRequirements.insert(.instantDebitsDisabledForOnboarding)
            }

            // - We collect an email, or a default non-empty email has been provided.
            if !configuration.isEligibleForBankTab {
                missingRequirements.insert(.invalidEmailCollectionConfiguration)
            }

            let hasMissingRequirements = !missingRequirements.isEmpty
            return hasMissingRequirements ? .missingRequirements(missingRequirements) : .supported
        }

        /// We support Link Card Brand as a payment method when:
        /// - (Primary condition) Link is an available payment method.
        /// - The Financial Connections SDK is available.
        /// - Link Funding Sources contains Bank Account.
        /// - US Bank Account is *not* an available payment method.
        /// - We collect an email, or a default non-empty email has been provided.
        @MainActor
        static func supportsLinkCardIntegration(
            configuration: PaymentElementConfiguration,
            intent: Intent,
            elementsSession: STPElementsSession
        ) -> PaymentMethodAvailabilityStatus {
            // Primary:
            // - Link Mode is set to Link Card Brand.
            guard elementsSession.isLinkCardBrand, configuration.link.shouldDisplay else {
                return .notSupported
            }

            var missingRequirements: Set<PaymentMethodTypeRequirement> = []

            // Instant Debits is supported when:
            // - The Financial Connections SDK is available.
            let configurationAvailabilityStatus = configurationSatisfiesRequirements(
                requirements: [.financialConnectionsSDK],
                configuration: configuration,
                intent: intent
            )

            if case .missingRequirements(let requirements) = configurationAvailabilityStatus {
                missingRequirements.formUnion(requirements)
            }

            if elementsSession.linkSettings?.instantDebitsOnboardingEnabled != true {
                missingRequirements.insert(.instantDebitsDisabledForOnboarding)
            }

            // - We collect an email, or a default non-empty email has been provided.
            if !configuration.isEligibleForBankTab {
                missingRequirements.insert(.invalidEmailCollectionConfiguration)
            }

            let hasMissingRequirements = !missingRequirements.isEmpty
            return hasMissingRequirements ? .missingRequirements(missingRequirements) : .supported
        }

        /// Returns whether or not we can show a "☑️ Save for future use" checkbox to the customer
        func supportsSaveForFutureUseCheckbox() -> Bool {
            guard case let .stripe(paymentMethodType) = self else {
                // At the time of writing, we only support cards and us bank accounts.
                // These should both have an `stpPaymentMethodType`, so I'm avoiding handling this guard condition
                return false
            }
            // This payment method and its requirements are hardcoded on the client
            switch paymentMethodType {
            case .card, .USBankAccount, .iDEAL, .bancontact, .SEPADebit:
                return true
            default:
                return false
            }
        }

        /// Returns true if the passed configuration satisfies the passed in `requirements`
        /// This function is to be used with dynamic payment method types that do not have bindings support and cannot be represented as a `STPPaymentMethodType`.
        /// It's required for the client to specify dynamic payment method type requirements (rather than being server driven) because dynamically delivering new LPMS to clients that don't know about them is no longer/currently a priority.
        /// - Note: Use this function over `configurationSupports` when the payment method does not have bindings support e.g. cannot be represented as
        /// a `STPPaymentMethodType`.
        /// - Parameters:
        ///   - requirements: a list of requirements to be satisfied
        ///   - configuration: a configuration to satisfy requirements
        ///   - intent: an intent object
        /// - Returns: a `PaymentMethodAvailabilityStatus` detailing why or why not this payment method can be added
        @MainActor
        static func configurationSatisfiesRequirements(
            requirements: [PaymentMethodTypeRequirement],
            configuration: PaymentElementConfiguration,
            intent: Intent
        ) -> PaymentMethodAvailabilityStatus {
            let fulfilledRequirements = [configuration, intent].reduce([]) {
                (accumulator: [PaymentMethodTypeRequirement], element: PaymentMethodRequirementProvider) in
                return accumulator + element.fulfilledRequirements
            }
            let supports = Set(requirements).isSubset(of: fulfilledRequirements)
            if !supports {
                let missingRequirements = Set(requirements).subtracting(fulfilledRequirements)
                return .missingRequirements(missingRequirements)
            }

            return .supported
        }

        /// Returns true if the passed configuration satisfies the passed in `requirements` and this payment method is in the list of supported payment methods
        /// This function is to be used with payment method types thar have bindings support and can be represented as a `STPPaymentMethodType`
        /// Use this function over `configurationSatisfiesRequirements` when the payment method in quesiton can be represented as a `STPPaymentMethodType`
        /// - Parameters:
        ///   - paymentMethod: the payment method type in question
        ///   - requirements: a list of requirements to be satisfied
        ///   - configuration: a configuration to satisfy requirements
        ///   - intent: an intent object
        ///   - supportedPaymentMethods: a list of supported payment method types
        /// - Returns: a `PaymentMethodAvailabilityStatus` detailing why or why not this payment method is supported
        @MainActor
        static func configurationSupports(
            paymentMethod: STPPaymentMethodType,
            requirements: [PaymentMethodTypeRequirement],
            configuration: PaymentElementConfiguration,
            intent: Intent,
            elementsSession: STPElementsSession,
            supportedPaymentMethods: [STPPaymentMethodType]
        ) -> PaymentMethodAvailabilityStatus {
            guard supportedPaymentMethods.contains(paymentMethod) else {
                return .notSupported
            }

            // Hide a payment method type if we are in live mode and it is unactivated
            if !configuration.apiClient.isTestmode && elementsSession.unactivatedPaymentMethodTypes.contains(paymentMethod) {
                return .unactivated
            }

            let fulfilledRequirements = [configuration, intent].reduce([]) {
                (accumulator: [PaymentMethodTypeRequirement], element: PaymentMethodRequirementProvider) in
                return accumulator + element.fulfilledRequirements
            }

            let supports = Set(requirements).isSubset(of: fulfilledRequirements)
            if paymentMethod == .USBankAccount {
                if !fulfilledRequirements.contains(.financialConnectionsSDK) {
                    print(
                        "[Stripe SDK] Warning: us_bank_account requires the StripeConnections SDK. See https://stripe.com/docs/payments/ach-debit/accept-a-payment?platform=ios"
                    )
                }
            }

            if !supports {
                let missingRequirements = Set(requirements).subtracting(fulfilledRequirements)
                return .missingRequirements(missingRequirements)
            }

            return .supported
        }
    }
}
extension STPPaymentMethod {
    /// Returns whether or not saved PaymentMethods of this type should be displayed as an option to customers
    /// This should only return true if saved PMs of this type can be successfully used to `/confirm` the given `intent`
    /// - Warning: This doesn't quite work as advertised. We've hardcoded `PaymentSheet+API.swift` to only fetch saved cards and us bank accounts.
    @MainActor
    func supportsSavedPaymentMethod(configuration: PaymentElementConfiguration, intent: Intent, elementsSession: STPElementsSession) -> Bool {
        let requirements: [PaymentMethodTypeRequirement] = {
            switch type {
            case .card:
                return []
            case .USBankAccount, .SEPADebit:
                return [.userSupportsDelayedPaymentMethods]
            case .link:
                return isLinkPaymentMethod ? [] : [.unsupportedForReuse]
            default:
                return [.unsupportedForReuse]
            }
        }()
        var supportedPaymentMethods = PaymentSheet.supportedPaymentMethods
        if elementsSession.enableLinkInSPM {
            supportedPaymentMethods.append(.link)
        }
        return PaymentSheet.PaymentMethodType.configurationSupports(
            paymentMethod: type,
            requirements: requirements,
            configuration: configuration,
            intent: intent,
            elementsSession: elementsSession,
            supportedPaymentMethods: supportedPaymentMethods
        ) == .supported
    }
}

extension STPPaymentMethodParams {
    var paymentSheetLabel: String {
        switch type {
        case .card:
            return "•••• \(card?.last4 ?? "")"
        case .FPX:
            if let fpx = fpx {
                return STPFPXBank.stringFrom(fpx.bank) ?? ""
            } else {
                return "FPX"
            }
        case .momo, .shopeePay, .qris, .gcash, .ngCard, .ngBankTransfer, .ngUSSD, .ngWallet, .mondu, .touchNGo, .trueMoney, .goPay, .paynow, .zip, .amazonPay, .alma, .mobilePay, .vipps, .konbini, .promptPay, .swish, .sunbit, .billie, .satispay, .crypto, .iDEAL, .SEPADebit, .bacsDebit, .AUBECSDebit, .przelewy24, .EPS, .bancontact, .netBanking, .OXXO, .grabPay, .payPal, .afterpayClearpay, .blik, .weChatPay, .boleto, .link, .klarna, .affirm, .USBankAccount, .cashApp, .revolutPay, .twint, .multibanco, .alipay, .cardPresent, .payPay, .wero, .payByBank, .mbWay, .bizum, .kakaoPay, .krCard, .naverPay, .payco, .sequra, .scalapay, .pix, .stripeBalance:
            // Use the label already defined in STPPaymentMethodType; the params object for these types don't contain additional information that affect the display label (like cards do)
            return type.displayName
        case .unknown:
            fallthrough
        default:
            assertionFailure()
            return rawTypeString ?? ""
        }
    }
}

extension PaymentElementConfiguration {
    var isEligibleForBankTab: Bool {
        billingDetailsCollectionConfiguration.email != .never ||
        (defaultBillingDetails.email?.isEmpty == false && billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod)
    }
}

extension PaymentSheet.PaymentMethodType {

    var isLinkBankPayment: Bool {
        switch self {
        case .stripe, .external, .serverDriven:
            return false
        case .instantDebits, .linkCardBrand:
            return true
        }
    }

    var isBankPayment: Bool {
        switch self {
        case .stripe(let type):
            return type == .USBankAccount
        case .external, .serverDriven:
            return false
        case .instantDebits, .linkCardBrand:
            return true
        }
    }
}
