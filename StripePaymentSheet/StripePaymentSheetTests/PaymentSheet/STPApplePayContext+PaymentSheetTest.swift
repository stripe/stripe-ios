//
//  STPApplePayContext+PaymentSheetTest.swift
//  StripeiOSTests
//
//  Created by Yuki Tokuhiro on 8/2/23.
//

@testable @_spi(InternalOnlyAPI) import StripeApplePay
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(PaymentMethodOptionsSetupFutureUsagePreview) @_spi(SharedPaymentToken) @_spi(CardFundingFilteringPrivatePreview) import StripePaymentSheet
@testable import StripePaymentsTestUtils
import XCTest

@MainActor
final class STPApplePayContext_PaymentSheetTest: XCTestCase {
    let dummyDeferredConfirmHandler: PaymentSheet.IntentConfiguration.ConfirmHandler = { _, _ in return "" /* no-op */ }
    let dummyConfirmationTokenConfirmHandler: PaymentSheet.IntentConfiguration.ConfirmationTokenConfirmHandler = { _ in return "" }
    let applePayConfiguration = PaymentSheet.ApplePayConfiguration(merchantId: "merchant_id", merchantCountryCode: "GB")
    lazy var configuration: PaymentSheet.Configuration = {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        return config
    }()

    func testCreatePaymentRequest_PaymentIntent() {
        let intent = Intent._testValue()
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .available)
            }
#endif
        }
    }

    func testCreatePaymentRequest_LBP() {
        // Given an amount of 23.45 LBP in each supported intent type
        let intents = [
            Intent._testPaymentIntent(paymentMethodTypes: [.card], currency: "lbp"),
            Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "LBP", captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler)),
        ]
        for intent in intents {
            // When building the Apple Pay request
            let request = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)

            // Then the displayed total rounds up to whole pounds without changing the amount to charge
            XCTAssertEqual(request.paymentSummaryItems.last?.amount, NSDecimalNumber(string: "24"))
            XCTAssertEqual(request.currencyCode, "LBP")
            XCTAssertEqual(intent.amount, 2345)
        }
    }

    func testCreatePaymentRequest_roundsFractionalApplePayAmounts() {
        for currency in ["cop", "huf", "idr", "isk", "lak", "lbp", "pkr", "rsd"] {
            for (amount, expected) in [(0, "0"), (1, "1"), (2300, "23"), (2301, "24"), (2345, "24"), (2399, "24")] {
                let intent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: amount, currency: currency, captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
                let request = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
                XCTAssertEqual(request.paymentSummaryItems.last?.amount, NSDecimalNumber(string: expected), "\(amount) \(currency)")
            }
        }
    }

    func testCreatePaymentRequest_ISK() {
        // Given a valid ISK amount with zero fractional minor units
        for currency in ["isk", "ISK"] {
            let intent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 199400, currency: currency, captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))

            // When building the Apple Pay request
            let request = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)

            // Then conversion and rounding preserve the whole-krona amount and the amount to charge
            XCTAssertEqual(request.paymentSummaryItems.last?.amount, NSDecimalNumber(string: "1994"))
            XCTAssertEqual(request.currencyCode, "ISK")
            XCTAssertEqual(intent.amount, 199400)
        }
    }

    func testCreatePaymentRequest_preservesOtherCurrencyPrecision() {
        for (currency, expected) in [("usd", "23.45"), ("jpy", "2345"), ("kwd", "2.345")] {
            let intent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: currency, captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
            let request = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(request.paymentSummaryItems.last?.amount, NSDecimalNumber(string: expected), currency)
        }
    }

    func testCreatePaymentRequest_PaymentIntentWithSetupFutureUsage() {
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession)
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", setupFutureUsage: .offSession, captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
            }
#endif
        }
    }

    func testCreatePaymentRequest_PaymentIntentWithPMOSetupFutureUsage() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card], paymentMethodOptionsSetupFutureUsage: [.card: "off_session"])
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic, paymentMethodOptions: PaymentSheet.IntentConfiguration.Mode.PaymentMethodOptions(setupFutureUsageValues: [.card: .offSession])), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
            }
#endif
        }
    }

    func testCreatePaymentRequest_PaymentIntentWithTopLevelSetupFutureUsagePMOSetupFutureUsageNone() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        let intent = Intent._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession, paymentMethodOptionsSetupFutureUsage: [.card: "none"])
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", setupFutureUsage: .offSession, captureMethod: .automatic, paymentMethodOptions: PaymentSheet.IntentConfiguration.Mode.PaymentMethodOptions(setupFutureUsageValues: [.card: .none])), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .available)
            }
#endif
        }
    }

    func testCreatePaymentRequest_SetupIntent() {
        let intent = Intent.setupIntent(STPFixtures.setupIntent())
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .setup(currency: "USD"), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, .zero)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .pending)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
            }
#endif
        }
    }

    func testCreatePaymentRequest_brandAcceptance_all() {
        var configuration = configuration
        configuration.cardBrandAcceptance = .all
        let intent = Intent._testValue()
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
            XCTAssertEqual(sut.supportedNetworks, StripeAPI.supportedPKPaymentNetworks())
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .available)
            }
            }
        }

    func testCreatePaymentRequest_brandAcceptance_disallowedBrands() {
        var configuration = configuration
        configuration.cardBrandAcceptance = .disallowed(brands: [.amex, .visa])
        let intent = Intent._testValue()
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
            XCTAssertEqual(sut.supportedNetworks, [.masterCard, .maestro, .discover])
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
            }
            }
        }

    func testCreatePaymentRequest_brandAcceptance_allowedBrands() {
        var configuration = configuration
        configuration.cardBrandAcceptance = .allowed(brands: [.visa])
        let intent = Intent._testValue()
        let deferredIntent = Intent.deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler))
        for intent in [intent, deferredIntent] {
            let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
            XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
            XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
            XCTAssertEqual(sut.currencyCode, "USD")
            XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
            XCTAssertEqual(sut.countryCode, "GB")
            XCTAssertEqual(sut.supportedNetworks, [.visa])
            if #available(macOS 14.0, iOS 17.0, *) {
                XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
            }
        }
    }

    // MARK: - Merchant Capabilities Tests

    func testChinaUnionPayEligibilityRespectsEffectiveCardFutureUsage() {
        let originalNetworks = StripeAPI.additionalEnabledApplePayNetworks
        StripeAPI.additionalEnabledApplePayNetworks = [.chinaUnionPay, .cartesBancaires]
        defer { StripeAPI.additionalEnabledApplePayNetworks = originalNetworks }

        // Given both intent integration styles with top-level and per-card future usage
        let usages: [(PaymentSheet.IntentConfiguration.SetupFutureUsage?, PaymentSheet.IntentConfiguration.SetupFutureUsage?, Bool)] = [
            (nil, nil, true),
            (.onSession, nil, true),
            (.offSession, nil, false),
            (nil, .offSession, false),
            (.onSession, .offSession, false),
            (.offSession, .some(.none), true),
            (.offSession, .onSession, true),
        ]
        for (topLevel, cardOverride, allowsChinaUnionPay) in usages {
            let intent = Intent._testPaymentIntent(
                paymentMethodTypes: [.card],
                setupFutureUsage: topLevel == .offSession ? .offSession : topLevel == .onSession ? .onSession : .none,
                paymentMethodOptionsSetupFutureUsage: cardOverride.map { [.card: $0.rawValue] }
            )
            let deferredIntent = Intent.deferredIntent(intentConfig: .init(
                mode: .payment(
                    amount: 2345, currency: "USD", setupFutureUsage: topLevel, captureMethod: .automatic,
                    paymentMethodOptions: .init(setupFutureUsageValues: cardOverride.map { [.card: $0] })
                ),
                confirmHandler: dummyDeferredConfirmHandler
            ))
            for intent in [intent, deferredIntent] {
                // When building the request
                let request = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)

                // Then only effective off-session card setup excludes UnionPay
                XCTAssertEqual(request.supportedNetworks.contains(.chinaUnionPay), allowsChinaUnionPay)
                XCTAssertEqual(request.merchantCapabilities.contains(.emv), allowsChinaUnionPay)
                XCTAssertTrue(request.supportedNetworks.contains(.cartesBancaires))
            }
        }
    }

    func testChinaUnionPayCannotBeReenabledByCustomHandlerForUnsupportedIntents() {
        // Given setup-only and future off-session intents, including setup with on-session usage
        var setupIntentResponse = STPFixtures.setupIntent().allResponseFields
        setupIntentResponse["usage"] = "on_session"
        let intents: [Intent] = [
            .setupIntent(STPFixtures.setupIntent()),
            .setupIntent(STPSetupIntent.decodedObject(fromAPIResponse: setupIntentResponse)!),
            .deferredIntent(intentConfig: .init(mode: .setup(currency: "USD", setupFutureUsage: .onSession), confirmHandler: dummyDeferredConfirmHandler)),
            .deferredIntent(intentConfig: .init(mode: .setup(currency: "USD"), confirmHandler: dummyDeferredConfirmHandler)),
            ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession),
            .deferredIntent(intentConfig: .init(mode: .payment(amount: 2345, currency: "USD", setupFutureUsage: .offSession, captureMethod: .automatic), confirmHandler: dummyDeferredConfirmHandler)),
        ]
        for intent in intents {
            // When a merchant replaces the entire request and attempts to re-enable UnionPay
            let request = paymentRequestAfterCustomHandler(intent: intent) { _ in
                let replacement = StripeAPI.paymentRequest(withMerchantIdentifier: "merchant_id", country: "GB", currency: "USD")
                replacement.paymentSummaryItems = [PKPaymentSummaryItem(label: "Custom positive total", amount: 10)]
                replacement.supportedNetworks = [.visa, .chinaUnionPay, .cartesBancaires]
                replacement.merchantCapabilities = [.capability3DS, .emv, .capabilityCredit]
                return replacement
            }

            // Then final filtering still excludes UnionPay and preserves other networks and capability bits
            XCTAssertEqual(request.supportedNetworks, [.visa, .cartesBancaires])
            XCTAssertEqual(request.merchantCapabilities, [.capability3DS, .capabilityCredit])
        }
    }

    func testChinaUnionPayEligibilityUsesIntentRatherThanCustomSummaryItems() {
        for summaryItems in [
            [PKPaymentSummaryItem(label: "Total", amount: .zero, type: .pending)],
            [PKRecurringPaymentSummaryItem(label: "Subscription", amount: 10), PKPaymentSummaryItem(label: "Total", amount: 10)],
        ] {
            let request = paymentRequestAfterCustomHandler { request in
                request.supportedNetworks = [.visa, .chinaUnionPay]
                request.paymentSummaryItems = summaryItems
                return request
            }

            XCTAssertEqual(request.supportedNetworks, [.visa, .chinaUnionPay])
            XCTAssertTrue(request.merchantCapabilities.contains(.emv))
        }
    }

    func testCreate_removesEMVWhenBrandFilterRemovesChinaUnionPay() {
        // Given UnionPay is enabled globally but excluded by PaymentSheet's brand filter
        let originalNetworks = StripeAPI.additionalEnabledApplePayNetworks
        StripeAPI.additionalEnabledApplePayNetworks = [.chinaUnionPay]
        defer { StripeAPI.additionalEnabledApplePayNetworks = originalNetworks }
        configuration.cardBrandAcceptance = .allowed(brands: [.visa])

        // When PaymentSheet hands the filtered request to the Apple Pay context
        let paymentRequest = paymentRequestAfterCustomHandler { $0 }

        // Then the builder's EMV capability is removed with UnionPay
        XCTAssertEqual(paymentRequest.supportedNetworks, [.visa])
        XCTAssertEqual(paymentRequest.merchantCapabilities, .threeDSecure)
    }

    func testCreate_normalizesEMVAfterMerchantHandler() {
        let cases: [(networks: [PKPaymentNetwork], capabilities: PKMerchantCapability, expected: PKMerchantCapability)] = [
            ([.visa, .chinaUnionPay], [.threeDSecure, .credit], [.threeDSecure, .emv, .credit]),
            ([.visa], [.threeDSecure, .emv, .debit], [.threeDSecure, .debit]),
        ]

        for testCase in cases {
            let paymentRequest = paymentRequestAfterCustomHandler { paymentRequest in
                paymentRequest.supportedNetworks = testCase.networks
                paymentRequest.merchantCapabilities = testCase.capabilities
                return paymentRequest
            }

            XCTAssertEqual(paymentRequest.supportedNetworks, testCase.networks)
            XCTAssertEqual(paymentRequest.merchantCapabilities, testCase.expected, "\(testCase.networks)")
        }
    }

    func testCreate_restoresEMVAfterDebitFiltering() {
        // Given UnionPay is enabled and PaymentSheet only accepts debit cards
        let originalNetworks = StripeAPI.additionalEnabledApplePayNetworks
        StripeAPI.additionalEnabledApplePayNetworks = [.chinaUnionPay]
        defer { StripeAPI.additionalEnabledApplePayNetworks = originalNetworks }
        configuration.allowedCardFundingTypes = .debit
        var capabilitiesAfterFiltering: PKMerchantCapability?

        // When PaymentSheet hands the filtered request to the Apple Pay context
        let paymentRequest = paymentRequestAfterCustomHandler({ paymentRequest in
            capabilitiesAfterFiltering = paymentRequest.merchantCapabilities
            return paymentRequest
        }, elementsSession: ._testCardValue(flags: ["elements_mobile_card_funding_filtering": true]))

        // Then intent filtering restores EMV before the handler, preserving the debit-only restriction
        XCTAssertEqual(capabilitiesAfterFiltering, [.threeDSecure, .emv, .debit])
        XCTAssertTrue(paymentRequest.supportedNetworks.contains(.chinaUnionPay))
        XCTAssertEqual(paymentRequest.merchantCapabilities, [.threeDSecure, .emv, .debit])
    }

    private func paymentRequestAfterCustomHandler(
        intent: Intent = ._testValue(),
        _ paymentRequestHandler: @escaping (PKPaymentRequest) -> PKPaymentRequest,
        elementsSession: STPElementsSession = ._testValue()
    ) -> PKPaymentRequest {
        var handledPaymentRequest: PKPaymentRequest?
        let handlers = PaymentSheet.ApplePayConfiguration.Handlers(paymentRequestHandler: { paymentRequest in
            let paymentRequest = paymentRequestHandler(paymentRequest)
            handledPaymentRequest = paymentRequest
            return paymentRequest
        })
        var configuration = configuration
        configuration.applePay = PaymentSheet.ApplePayConfiguration(
            merchantId: "merchant_id",
            merchantCountryCode: "GB",
            customHandlers: handlers
        )
        let clientAttributionMetadata = STPClientAttributionMetadata.makeClientAttributionMetadata(
            intent: intent,
            elementsSession: elementsSession
        )

        _ = STPApplePayContext.create(
            intent: intent,
            elementsSession: elementsSession,
            configuration: configuration,
            clientAttributionMetadata: clientAttributionMetadata,
            completion: { _, _ in }
        )

        return handledPaymentRequest!
    }

    // MARK: - Card Funding Acceptance Tests

    func testCreatePaymentRequest_fundingAcceptance_all() {
        // Don't set allowedCardFundingTypes - default accepts all funding types
        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
        // When all funding types are accepted, the default merchant capabilities from StripeAPI.paymentRequest are preserved (.capability3DS)
        XCTAssertEqual(sut.merchantCapabilities, .capability3DS)
    }

    func testCreatePaymentRequest_fundingAcceptance_debitOnly() {
        let intent = Intent._testValue()
        let cardFundingFilter = CardFundingFilter(allowedFundingTypes: .debit, filteringEnabled: true)
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration, cardFundingFilter: cardFundingFilter)
        XCTAssertTrue(sut.merchantCapabilities.contains(.capability3DS))
        XCTAssertTrue(sut.merchantCapabilities.contains(.capabilityDebit))
        XCTAssertFalse(sut.merchantCapabilities.contains(.capabilityCredit))
    }

    func testCreatePaymentRequest_fundingAcceptance_creditOnly() {
        let intent = Intent._testValue()
        let cardFundingFilter = CardFundingFilter(allowedFundingTypes: .credit, filteringEnabled: true)
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration, cardFundingFilter: cardFundingFilter)
        XCTAssertTrue(sut.merchantCapabilities.contains(.capability3DS))
        XCTAssertFalse(sut.merchantCapabilities.contains(.capabilityDebit))
        XCTAssertTrue(sut.merchantCapabilities.contains(.capabilityCredit))
    }

    func testCreatePaymentRequest_fundingAcceptance_debitAndCredit() {
        let intent = Intent._testValue()
        let cardFundingFilter = CardFundingFilter(allowedFundingTypes: [.debit, .credit], filteringEnabled: true)
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration, cardFundingFilter: cardFundingFilter)
        XCTAssertTrue(sut.merchantCapabilities.contains(.capability3DS))
        XCTAssertTrue(sut.merchantCapabilities.contains(.capabilityDebit))
        XCTAssertTrue(sut.merchantCapabilities.contains(.capabilityCredit))
    }

    func testCreatePaymentRequest_fundingAcceptance_filteringDisabled() {
        // Even with restrictive funding types, if filtering is disabled, capabilities should not be modified
        let intent = Intent._testValue()
        let cardFundingFilter = CardFundingFilter(allowedFundingTypes: .debit, filteringEnabled: false)
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration, cardFundingFilter: cardFundingFilter)
        // When filtering is disabled, the default merchant capabilities from StripeAPI.paymentRequest are preserved (.capability3DS)
        XCTAssertEqual(sut.merchantCapabilities, .capability3DS)
    }

    func testCreatePaymentRequest_requiredContactFields_billingOnly() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        config.billingDetailsCollectionConfiguration.name = .always
        config.billingDetailsCollectionConfiguration.address = .full
        config.billingDetailsCollectionConfiguration.email = .never
        config.billingDetailsCollectionConfiguration.phone = .never

        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)

        XCTAssertTrue(sut.requiredBillingContactFields.contains(.name))
        XCTAssertTrue(sut.requiredBillingContactFields.contains(.postalAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.emailAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.phoneNumber))
        XCTAssertTrue(sut.requiredShippingContactFields.isEmpty)
    }

    func testCreatePaymentRequest_requiredContactFields_phoneAndEmailToShipping() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        config.billingDetailsCollectionConfiguration.name = .always
        config.billingDetailsCollectionConfiguration.address = .full
        config.billingDetailsCollectionConfiguration.email = .always
        config.billingDetailsCollectionConfiguration.phone = .always

        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)

        // Billing should only have name and address
        XCTAssertTrue(sut.requiredBillingContactFields.contains(.name))
        XCTAssertTrue(sut.requiredBillingContactFields.contains(.postalAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.emailAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.phoneNumber))

        // Phone and email should go to shipping
        XCTAssertTrue(sut.requiredShippingContactFields.contains(.emailAddress))
        XCTAssertTrue(sut.requiredShippingContactFields.contains(.phoneNumber))
    }

    func testCreatePaymentRequest_requiredContactFields_emailOnly() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        config.billingDetailsCollectionConfiguration.email = .always
        config.billingDetailsCollectionConfiguration.phone = .never

        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)

        XCTAssertFalse(sut.requiredBillingContactFields.contains(.emailAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.phoneNumber))
        XCTAssertTrue(sut.requiredShippingContactFields.contains(.emailAddress))
        XCTAssertFalse(sut.requiredShippingContactFields.contains(.phoneNumber))
    }

    func testCreatePaymentRequest_requiredContactFields_phoneOnly() {
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration
        config.billingDetailsCollectionConfiguration.email = .never
        config.billingDetailsCollectionConfiguration.phone = .always

        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: config, applePay: applePayConfiguration)

        XCTAssertFalse(sut.requiredBillingContactFields.contains(.emailAddress))
        XCTAssertFalse(sut.requiredBillingContactFields.contains(.phoneNumber))
        XCTAssertFalse(sut.requiredShippingContactFields.contains(.emailAddress))
        XCTAssertTrue(sut.requiredShippingContactFields.contains(.phoneNumber))
    }

    func testCreatePaymentRequest_label_normalIntent() {
        var configuration = configuration
        configuration.merchantDisplayName = "Merchant Name"
        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
        XCTAssertEqual(sut.paymentSummaryItems[0].label, "Merchant Name")
    }

    func testCreatePaymentRequest_label_deferredIntentWithoutSellerDetails() {
        var configuration = configuration
        configuration.merchantDisplayName = "Merchant Name"
        let deferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                confirmHandler: dummyDeferredConfirmHandler
            )
        )
        let sut = STPApplePayContext.createPaymentRequest(intent: deferredIntent, configuration: configuration, applePay: applePayConfiguration)
        XCTAssertEqual(sut.paymentSummaryItems[0].label, "Merchant Name")
    }

    func testCreatePaymentRequest_label_sptDeferredIntentWithoutSellerDetails() {
        var configuration = configuration
        configuration.merchantDisplayName = "Merchant Name"
        let deferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                sharedPaymentTokenSessionWithMode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                sellerDetails: nil,
                preparePaymentMethodHandler: { _, _ in /* no-op */ }
            )
        )
        let sut = STPApplePayContext.createPaymentRequest(intent: deferredIntent, configuration: configuration, applePay: applePayConfiguration)
        XCTAssertEqual(sut.paymentSummaryItems[0].label, "Merchant Name")
    }

    func testCreatePaymentRequest_label_sptDeferredIntentWithSellerDetails() {
        var configuration = configuration
        configuration.merchantDisplayName = "Merchant Name"
        let deferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                sharedPaymentTokenSessionWithMode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                sellerDetails: .init(
                    networkId: "networkID",
                    externalId: "externalID",
                    businessName: "Something different from the merchant name"
                ),
                preparePaymentMethodHandler: { _, _ in /* no-op */ }
            )
        )
        let sut = STPApplePayContext.createPaymentRequest(intent: deferredIntent, configuration: configuration, applePay: applePayConfiguration)
        XCTAssertEqual(sut.paymentSummaryItems[0].label, "Something different from the merchant name")
    }

    // MARK: - ConfirmationToken Tests

    func testCreatePaymentRequest_ConfirmationTokenDeferred() {
        // Test that confirmation token deferred intents create proper payment requests
        let confirmationTokenDeferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                confirmationTokenConfirmHandler: dummyConfirmationTokenConfirmHandler
            )
        )

        let sut = STPApplePayContext.createPaymentRequest(intent: confirmationTokenDeferredIntent, configuration: configuration, applePay: applePayConfiguration)

        // Should create identical payment request as regular deferred intent
        XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
        XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
        XCTAssertEqual(sut.currencyCode, "USD")
        XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
        XCTAssertEqual(sut.countryCode, "GB")
    }

    func testCreatePaymentRequest_ConfirmationTokenSetup() {
        // Test that confirmation token setup intents work
        let confirmationTokenSetupIntent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .setup(currency: "USD"),
                confirmationTokenConfirmHandler: dummyConfirmationTokenConfirmHandler
            )
        )

        let sut = STPApplePayContext.createPaymentRequest(intent: confirmationTokenSetupIntent, configuration: configuration, applePay: applePayConfiguration)

        // Should create setup intent payment request
        XCTAssertEqual(sut.paymentSummaryItems[0].amount, .zero)
        XCTAssertEqual(sut.paymentSummaryItems[0].type, .pending)
        XCTAssertEqual(sut.currencyCode, "USD")
        XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
        XCTAssertEqual(sut.countryCode, "GB")
    }

    func testCreatePaymentRequest_ConfirmationTokenWithSetupFutureUsage() {
        // Test that confirmation token deferred intents with setup future usage work
        let confirmationTokenDeferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(amount: 2345, currency: "USD", setupFutureUsage: .offSession, captureMethod: .automatic),
                confirmationTokenConfirmHandler: dummyConfirmationTokenConfirmHandler
            )
        )

        let sut = STPApplePayContext.createPaymentRequest(intent: confirmationTokenDeferredIntent, configuration: configuration, applePay: applePayConfiguration)

        // Should create payment request with setup future usage
        XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
        XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
        XCTAssertEqual(sut.currencyCode, "USD")
        XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
        XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
        if #available(macOS 14.0, iOS 17.0, *) {
            XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
        }
#endif
    }

    func testCreatePaymentRequest_ConfirmationTokenWithPMOSetupFutureUsage() {
        // Test that confirmation token deferred intents with PMO setup future usage work
        var config = PaymentSheet.Configuration._testValue_MostPermissive()
        config.applePay = applePayConfiguration

        let confirmationTokenDeferredIntent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(
                    amount: 2345,
                    currency: "USD",
                    captureMethod: .automatic,
                    paymentMethodOptions: PaymentSheet.IntentConfiguration.Mode.PaymentMethodOptions(
                        setupFutureUsageValues: [.card: .offSession]
                    )
                ),
                confirmationTokenConfirmHandler: dummyConfirmationTokenConfirmHandler
            )
        )

        let sut = STPApplePayContext.createPaymentRequest(intent: confirmationTokenDeferredIntent, configuration: config, applePay: applePayConfiguration)

        // Should create payment request with PMO setup future usage
        XCTAssertEqual(sut.paymentSummaryItems[0].amount, 23.45)
        XCTAssertEqual(sut.paymentSummaryItems[0].type, .final)
        XCTAssertEqual(sut.currencyCode, "USD")
        XCTAssertEqual(sut.merchantIdentifier, "merchant_id")
        XCTAssertEqual(sut.countryCode, "GB")
#if compiler(>=5.9)
        if #available(macOS 14.0, iOS 17.0, *) {
            XCTAssertEqual(sut.applePayLaterAvailability, .unavailable(.recurringTransaction))
        }
#endif
    }

    private func makeApplePayContext(
        for intent: Intent,
        configuration: PaymentSheet.Configuration? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> STPApplePayContext {
        let elementsSession = STPElementsSession._testValue()
        let clientAttributionMetadata = STPClientAttributionMetadata.makeClientAttributionMetadata(
            intent: intent,
            elementsSession: elementsSession
        )
        guard let context = STPApplePayContext.create(
            intent: intent,
            elementsSession: elementsSession,
            configuration: configuration ?? self.configuration,
            clientAttributionMetadata: clientAttributionMetadata,
            completion: { _, _ in }
        ) else {
            XCTFail("Failed to create Apple Pay context", file: file, line: line)
            fatalError("Unreachable")
        }
        return context
    }

    func testCreatePaymentRequestDoesNotPopulateBillingContact() {
        let intent = Intent._testValue()
        let sut = STPApplePayContext.createPaymentRequest(intent: intent, configuration: configuration, applePay: applePayConfiguration)
        XCTAssertNil(sut.billingContact)
    }

    // MARK: - Billing details
    func testCreate_DeferredIntentAttachesDefaultBillingDetailsToApplePayFallback() {
        var configuration = configuration
        configuration.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "San Francisco",
                country: "US",
                line1: "510 Townsend St",
                line2: "Apt 2",
                postalCode: "94103",
                state: "CA"
            ),
            email: "default@example.com",
            name: "Default Customer",
            phone: "+14155551234"
        )
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        let intent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                confirmHandler: dummyDeferredConfirmHandler
            )
        )

        let applePayContext = makeApplePayContext(for: intent, configuration: configuration)

        XCTAssertEqual(applePayContext.fallbackBillingDetails?.email, "default@example.com")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.name, "Default Customer")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.phone, "+14155551234")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.line1, "510 Townsend St")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.line2, "Apt 2")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.city, "San Francisco")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.state, "CA")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.postalCode, "94103")
        XCTAssertEqual(applePayContext.fallbackBillingDetails?.address?.country, "US")
    }

    func testCreate_DefaultBillingDetailsAreNotApplePayFallbackWhenAttachDefaultsDisabled() {
        var configuration = configuration
        configuration.defaultBillingDetails.email = "default@example.com"
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = false
        let intent = Intent.deferredIntent(
            intentConfig: .init(
                mode: .payment(amount: 2345, currency: "USD", captureMethod: .automatic),
                confirmHandler: dummyDeferredConfirmHandler
            )
        )

        let applePayContext = makeApplePayContext(for: intent, configuration: configuration)

        XCTAssertNil(applePayContext.fallbackBillingDetails)
    }
    func testCreate_paymentIntent_doesNotSetAdditionalBillingDetails() {
        let intent = Intent._testValue()
        let applePayContext = makeApplePayContext(for: intent)
        XCTAssertNil(applePayContext.fallbackBillingDetails)
    }

}

#if compiler(>=5.9)
@available(macOS 14.0, iOS 17.0, *)
extension PKPaymentRequest.ApplePayLaterAvailability: Equatable {
    public static func == (lhs: PKPaymentRequest.ApplePayLaterAvailability, rhs: PKPaymentRequest.ApplePayLaterAvailability) -> Bool {
        switch (lhs, rhs) {
        case (.available, .available):
            return true
        case (.unavailable(.itemIneligible), .unavailable(.itemIneligible)):
            return true
        case (.unavailable(.recurringTransaction), .unavailable(.recurringTransaction)):
            return true
        default:
            return false
        }
    }
}
#endif
