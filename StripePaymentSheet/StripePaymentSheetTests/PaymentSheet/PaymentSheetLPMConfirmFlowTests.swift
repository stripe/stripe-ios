//
//  PaymentSheet+LPMConfirmFlowTests.swift
//  StripeiOSTests
//
//  Created by Yuki Tokuhiro on 7/18/23.
//

import SafariServices
@testable@_spi(InternalOnlyAPI) import StripeApplePay
@testable@_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(PaymentMethodOptionsSetupFutureUsagePreview) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable@_spi(InternalOnlyAPI) import StripeUICore
import SwiftUI
import XCTest

/// These tests exercise confirm flows based on the combination of:
/// - The Stripe Intent: PaymentIntent, PaymentIntent+SFU, PaymentIntent+PMO-SFU, or SetupIntent
/// - The confirmation type: intent-first, deferred, or Checkout Session
/// They can also test the presence/absence of particular fields for a payment method form e.g. the SEPA test asserts that there's a mandate element.
/// 👀  See `testiDEALConfirmFlows` for an example with comments.
@MainActor
final class PaymentSheetLPMConfirmFlowTests: STPNetworkStubbingTestCase {
    // MARK: Select which confirm flows to record

    // All entries should remain enabled in committed code so CI exercises the full matrix.
    // To record a smaller slice, temporarily comment out entries in either list. For example:
    // - Leave only `.checkoutSession` to record Checkout Session flows.
    // - Leave only `.deferredIntent` to record all deferred flows (client-side, server-side,
    //   and confirmation-token variants).
    // - Combine either of those with only `.setupIntent` to record just that intent-kind slice.
    //
    // Restore every entry before committing.
    static let intentKindsToTest: Set<IntentKind> = [
        .paymentIntent,
        .paymentIntentWithSetupFutureUsage,
        .paymentIntentWithPMOSetupFutureUsage,
        .setupIntent,
    ]

    static let confirmationTypesToTest: Set<ConfirmationType> = [
        .intentFirst,
        .deferredIntent,
        .checkoutSession,
    ]

    let window: UIWindow = UIWindow(frame: .init(x: 0, y: 0, width: 428, height: 926))

    enum ConfirmationType: Hashable {
        case intentFirst
        case deferredIntent
        case checkoutSession
    }

    struct TestIntent {
        let description: String
        let intent: Intent
        let checkout: CheckoutSessionBillingAddressUpdater?
        let checkoutAPIClient: STPAPIClient?

        init(_ description: String, _ intent: Intent, checkout: CheckoutSessionBillingAddressUpdater? = nil, checkoutAPIClient: STPAPIClient? = nil) {
            self.description = description
            self.intent = intent
            self.checkout = checkout
            self.checkoutAPIClient = checkoutAPIClient
        }
    }

    /// Mock stand-in for a full `CheckoutElementsController` object.
    final class TestCheckoutSessionUpdater: CheckoutSessionBillingAddressUpdater {
        private(set) var session: CheckoutElementsController.Session

        init(session: CheckoutElementsController.Session) {
            self.session = session
        }

        func updateBillingTaxRegionIfNecessaryForPaymentSheet(
            address: CheckoutElementsController.Address,
            canUpdateWhileSheetPresented: Bool
        ) async throws -> CheckoutElementsController.Session {
            return session
        }
    }

    struct CompletedCheckoutSessionPoller: CheckoutSessionPolling {
        func poll(checkoutSessionId: String, clientSecret: String) async -> CheckoutSessionPoller.Outcome {
            let data = try! JSONSerialization.data(withJSONObject: [
                "id": checkoutSessionId,
                "confirmation_status": "succeeded",
                "status": "complete",
                "payment_status": "unpaid",
            ])
            return .succeeded(try! StripeJSONDecoder().decode(CheckoutClientPollResponse.self, from: data))
        }
    }

    enum MerchantCountry: String {
        case US = "us"
        case SG = "sg"
        case MY = "my"
        case BE = "be"
        case GB = "gb"
        case MX = "mex"  // The CI Backend uses "mex" instead of "mx"
        case AU = "au"
        case JP = "jp"
        case BR = "br"
        case FR = "fr"
        case ES = "es"
        case TH = "th"
        case DE = "de"
        case IT = "it"
        case NG = "ng"
        case NGWallet = "ng_wallet"
        case Mondu = "mondu"

        var publishableKey: String {
            switch self {
            case .US:
                return STPTestingDefaultPublishableKey
            case .SG:
                return STPTestingSGPublishableKey
            case .MY:
                return STPTestingMYPublishableKey
            case .BE:
                return STPTestingBEPublishableKey
            case .GB:
                return STPTestingGBPublishableKey
            case .MX:
                return STPTestingMEXPublishableKey
            case .AU:
                return STPTestingAUPublishableKey
            case .JP:
                return STPTestingJPPublishableKey
            case .BR:
                return STPTestingBRPublishableKey
            case .FR:
                return STPTestingFRPublishableKey
            case .ES:
                return STPTestingESPublishableKey
            case .TH:
                return STPTestingTHPublishableKey
            case .DE:
                return STPTestingDEPublishableKey
            case .IT:
                return STPTestingITPublishableKey
            case .NG:
                return STPTestingNGPublishableKey
            case .NGWallet:
                return STPTestingNGWalletPublishableKey
            case .Mondu:
                return STPTestingMonduPublishableKey
            }
        }
    }

    override func setUp() async throws {
        await PaymentSheetLoader.loadMiscellaneousSingletons()
        // Don't follow redirects for this specific tests, as we want to record
        // the body of the redirect request for UnredirectableSessionDelegate.
        self.followRedirects = false
    }

    func testSEPADebitConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"
        configuration.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "South San Francisco",
                country: "US",
                line1: "354 Oyster Point Blvd",
                postalCode: "94080",
                state: "CA"
            )
        )

        try await _testConfirm(intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent], currency: "EUR", paymentMethodType: .SEPADebit, configuration: configuration,
                               expectedHierarchy: ExpectedFormHierarchy.SEPADebit.all) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            form.getTextFieldElement("Email").setText("f@z.c")
            form.getTextFieldElement("IBAN").setText("DE89370400440532013000")

            // With default billing details, individual address fields should be shown and pre-populated
            XCTAssertEqual(form.getTextFieldElement("Address line 1")?.text, "354 Oyster Point Blvd")
            XCTAssertEqual(form.getTextFieldElement("City")?.text, "South San Francisco")
            XCTAssertEqual(form.getTextFieldElement("ZIP")?.text, "94080")
        }
    }

    func testAUBecsDebitConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent], currency: "AUD", paymentMethodType: .AUBECSDebit, merchantCountry: .AU,
                               expectedHierarchy: ExpectedFormHierarchy.AUBECSDebit.all) { form in
            form.getTextFieldElement("Name on account").setText("Tester McTesterface")
            form.getTextFieldElement("Email").setText("example@link.com")
            form.getTextFieldElement("BSB number").setText("000000")
            form.getTextFieldElement("Account number").setText("000123456")
        }
    }

    func testBancontactConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "EUR", paymentMethodType: .bancontact,
                               expectedHierarchy: ExpectedFormHierarchy.Bancontact.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("Foo")
        }

        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent], currency: "EUR", paymentMethodType: .bancontact,
                               expectedHierarchy: ExpectedFormHierarchy.Bancontact.settingUp) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            form.getTextFieldElement("Email").setText("f@z.c")
        }
    }

    func testGrabPayConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: SG test key was deleted after the playground key leak (MOBILESDK-5230)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "SGD",
                               paymentMethodType: .grabPay,
                               merchantCountry: .SG,
                               expectedHierarchy: ExpectedFormHierarchy.GrabPay.paymentIntent) { _ in }
    }

    func testFPXConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: MY test key was deleted after the playground key leak (MOBILESDK-5229)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "MYR",
                               paymentMethodType: .FPX,
                               merchantCountry: .MY,
                               expectedHierarchy: ExpectedFormHierarchy.FPX.paymentIntent) { _ in }
    }

    func testBLIKConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "PLN", paymentMethodType: .blik, merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.BLIK.paymentIntent) { form in
            form.getTextFieldElement("BLIK code").setText("123456")
        }
    }

    func testBacsDDConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"
        configuration.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "South San Francisco",
                country: "US",
                line1: "354 Oyster Point Blvd",
                postalCode: "94080",
                state: "CA"
            )
        )

        try await _testConfirm(intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage], currency: "GBP", paymentMethodType: .bacsDebit, merchantCountry: .GB, configuration: configuration,
                               expectedHierarchy: ExpectedFormHierarchy.BacsDebit.all) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            form.getTextFieldElement("Email").setText("f@z.c")
            form.getTextFieldElement("Sort code").setText("108800")
            form.getTextFieldElement("Account number").setText("00012345")

            // With default billing details, individual address fields should be shown and pre-populated
            XCTAssertEqual(form.getTextFieldElement("Address line 1")?.text, "354 Oyster Point Blvd")
            XCTAssertEqual(form.getTextFieldElement("City")?.text, "South San Francisco")
            XCTAssertEqual(form.getTextFieldElement("ZIP")?.text, "94080")

            form.getCheckboxElement(startingWith: "I understand that Stripe will be collecting Direct Debits")!.isSelected = true
        }
    }

    func testAmazonPayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "USD",
                               paymentMethodType: .amazonPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.AmazonPay.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "USD",
                               paymentMethodType: .amazonPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.AmazonPay.settingUp) { _ in }
    }

    func testAlmaConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               amount: 5000, // Alma requires minimum €50.00
                               paymentMethodType: .alma,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.Alma.paymentIntent) { _ in }
    }

    func testSunbitConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "USD",
                               amount: 100000,
                               paymentMethodType: .sunbit,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Sunbit.paymentIntent) { _ in }
    }

    func testBillieConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: DE test key was deleted after the playground key leak (MOBILESDK-5228)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .billie,
                               merchantCountry: .DE,
                               expectedHierarchy: ExpectedFormHierarchy.Billie.paymentIntent) { _ in }
    }

    func testSatispayConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: IT test key was deleted after the playground key leak (MOBILESDK-5239)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .satispay,
                               merchantCountry: .IT,
                               expectedHierarchy: ExpectedFormHierarchy.Satispay.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "EUR",
                               paymentMethodType: .satispay,
                               merchantCountry: .IT,
                               expectedHierarchy: ExpectedFormHierarchy.Satispay.settingUp) { _ in }
    }

    func testWeroConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: DE test key was deleted after the playground key leak (MOBILESDK-5242)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .wero,
                               merchantCountry: .DE,
                               defaultCountry: "DE",
                               expectedHierarchy: ExpectedFormHierarchy.Wero.paymentIntent) { _ in }
    }

    func testPayByBankConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.returnURL = "example-app-scheme://unused"
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "GBP",
                               paymentMethodType: .payByBank,
                               merchantCountry: .GB,
                               configuration: configuration,
                               expectedHierarchy: ExpectedFormHierarchy.PayByBank.paymentIntent) { _ in }
    }

    func testCryptoConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "USD",
                               paymentMethodType: .crypto,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Crypto.paymentIntent) { _ in }
    }

    func testAlipayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "USD",
                               paymentMethodType: .alipay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Alipay.paymentIntent) { _ in }

        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "USD",
                               paymentMethodType: .alipay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Alipay.settingUp) { _ in }
    }

    func testOXXOConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: MX test key was deleted after the playground key leak (MOBILESDK-5236)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "MXN",
                               paymentMethodType: .OXXO,
                               merchantCountry: .MX,
                               expectedHierarchy: ExpectedFormHierarchy.OXXO.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("Jane Doe")
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testKonbiniConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "JPY",
                               paymentMethodType: .konbini,
                               merchantCountry: .JP,
                               expectedHierarchy: ExpectedFormHierarchy.Konbini.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("Jane Doe")
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testPayNowConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: SG test key was deleted after the playground key leak (MOBILESDK-5237)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "SGD",
                               paymentMethodType: .paynow,
                               merchantCountry: .SG,
                               expectedHierarchy: ExpectedFormHierarchy.PayNow.paymentIntent) { _ in }
    }

    func testBoletoConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"
        configuration.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "São Paulo",
                country: "BR",
                line1: "Rua das Flores, 123",
                postalCode: "01234567",
                state: "SP"
            )
        )

        try await _testConfirm(
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
            currency: "BRL",
            paymentMethodType: .boleto,
            merchantCountry: .BR,
            configuration: configuration,
            defaultCountry: "BR",
            expectedHierarchy: ExpectedFormHierarchy.Boleto.all
        ) { form in
            form.getTextFieldElement("Full name").setText("Jane Doe")
            form.getTextFieldElement("Email").setText("foo@bar.com")
            form.getTextFieldElement("CPF/CPNJ").setText("00000000000")

            // With default billing details, individual address fields should be shown and pre-populated
            XCTAssertEqual(form.getTextFieldElement("Address line 1")?.text, "Rua das Flores, 123")
            XCTAssertEqual(form.getTextFieldElement("City")?.text, "São Paulo")
            XCTAssertEqual(form.getDropdownFieldElement("State")?.selectedItem.rawData, "SP")
            XCTAssertEqual(form.getTextFieldElement("Postal code")?.text, "01234567")
        }
    }

    func testPromptPayConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: TH test key was deleted after the playground key leak (MOBILESDK-5238)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "THB",
                               paymentMethodType: .promptPay,
                               merchantCountry: .TH,
                               expectedHierarchy: ExpectedFormHierarchy.PromptPay.paymentIntent) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testPixConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.returnURL = "https://foo.com"

        try await _testConfirm(
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .setupIntent],
            currency: "BRL",
            paymentMethodType: .pix,
            merchantCountry: .US,
            configuration: configuration,
            expectedHierarchy: ExpectedFormHierarchy.Pix.international
        ) { form in
            form.getTextFieldElement("Full name").setText("Jane Doe")
            form.getTextFieldElement("Email").setText("jane@example.com")
            form.getTextFieldElement("CPF/CPNJ").setText("00000000000")
        }
    }

    func testSwishConfirmFlows() async throws {
        try await _testConfirm(
            intentKinds: [.paymentIntent],
            currency: "SEK",
            paymentMethodType: .swish,
            merchantCountry: .FR,
            expectedHierarchy: ExpectedFormHierarchy.Swish.paymentIntent
        ) { _ in }
    }

    func testAfterpayConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"

        try await _testConfirm(
            intentKinds: [.paymentIntent],
            currency: "USD",
            paymentMethodType: .afterpayClearpay,
            merchantCountry: .US,
            configuration: configuration,
            expectedHierarchy: ExpectedFormHierarchy.Afterpay.paymentIntent
        ) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testMobilePayConfirmFlows() async throws {
        try await _testConfirm(
            intentKinds: [.paymentIntent],
            currency: "DKK",
            paymentMethodType: .mobilePay,
            merchantCountry: .FR,
            expectedHierarchy: ExpectedFormHierarchy.MobilePay.paymentIntent
        ) { _ in }
    }

    func testVippsConfirmFlows() async throws {
        try await _testConfirm(
            intentKinds: [.paymentIntent],
            currency: "NOK",
            paymentMethodType: .vipps,
            merchantCountry: .FR,
            expectedHierarchy: ExpectedFormHierarchy.Vipps.paymentIntent
        ) { _ in }
    }

    func testTwintConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "CHF",
                               paymentMethodType: .twint,
                               merchantCountry: .GB,
                               expectedHierarchy: ExpectedFormHierarchy.Twint.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "CHF",
                               paymentMethodType: .twint,
                               merchantCountry: .GB,
                               expectedHierarchy: ExpectedFormHierarchy.Twint.settingUp) { _ in }
    }

    func testSavedSEPA() async throws {
        let intentKinds = selectedIntentKinds(from: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .setupIntent])
        guard !intentKinds.isEmpty, !Self.confirmationTypesToTest.isEmpty else {
            return
        }

        let merchantCountry = MerchantCountry.GB
        let apiClient = STPAPIClient(publishableKey: merchantCountry.publishableKey)

        // Confirm saved SEPA with every confirm variation
        // Use a fresh customer per intent kind to avoid lock contention on the Customer object
        // from async server-side processing (mandate creation, PM attachment) across iterations.
        for intentKind in intentKinds {
            // Create customer session for confirmation token support
            let customerAndCustomerSession = try await STPTestingAPIClient.shared().fetchCustomerAndCustomerSessionClientSecret(
                customerID: nil,
                merchantCountry: merchantCountry.rawValue,
                paymentMethodSave: true
            )
            let customer = customerAndCustomerSession.customer

            // Create a SEPA payment method and attach it to the customer via a confirmed SetupIntent
            let savedSepaPM = try await apiClient.createPaymentMethod(with: ._testSEPA())
            _ = try await STPTestingAPIClient.shared.fetchSetupIntent(
                types: ["sepa_debit"],
                merchantCountry: merchantCountry.rawValue,
                paymentMethodID: savedSepaPM.stripeId,
                customerID: customer,
                confirm: true,
                otherParams: [
                    "mandate_data": [
                        "customer_acceptance": [
                            "type": "online",
                            "online": [
                                "user_agent": "123",
                                "ip_address": "172.18.117.125",
                            ],
                        ] as [String: Any],
                    ],
                ]
            )

            let configuration: PaymentSheet.Configuration = {
                var config = PaymentSheet.Configuration()
                config.apiClient = apiClient
                config.allowsDelayedPaymentMethods = true
                config.returnURL = "https://foo.com"
                config.customer = PaymentSheet.CustomerConfiguration(
                    id: customer,
                    customerSessionClientSecret: customerAndCustomerSession.customerSessionClientSecret
                )
                return config
            }()

            for testIntent in try await makeTestIntents(intentKind: intentKind, currency: "eur", paymentMethod: .SEPADebit, merchantCountry: merchantCountry, customer: customer, apiClient: apiClient) {
                let description = testIntent.description
                let intent = testIntent.intent
                if case .checkout(let session) = intent {
                    XCTAssertEqual(testIntent.checkoutAPIClient?.publishableKey, apiClient.publishableKey)
                    XCTAssertEqual(session.customerId, customer)
                }

                // Create elements session with customer configuration for proper ephemeral keys
                let elementsSession: STPElementsSession
                switch intent {
                case .paymentIntent, .setupIntent:
                    // For regular intents, use test value
                    elementsSession = ._testValue(intent: intent)
                case .deferredIntent(let intentConfig):
                    // For deferred intents, create real elements session with customer config
                    elementsSession = try await apiClient.retrieveDeferredElementsSession(
                        withIntentConfig: intentConfig,
                        clientDefaultPaymentMethod: nil,
                        configuration: configuration,
                        customerProvider: CustomerProvider(customer: configuration.customer)
                    )
                case .checkout:
                    elementsSession = ._testValue(intent: intent)
                }

                let e = expectation(description: "")
                var didFail = false
                // Confirm the intent with the form details
                let paymentHandler = STPPaymentHandler(apiClient: apiClient)
                confirm(
                    testIntent: testIntent,
                    configuration: configuration,
                    elementsSession: elementsSession,
                    paymentOption: .saved(paymentMethod: savedSepaPM, confirmParams: nil),
                    paymentHandler: paymentHandler,
                    analyticsHelper: ._testValue()
                ) { result, _  in
                    e.fulfill()
                    switch result {
                    case .failed(error: let error):
                        didFail = true
                        XCTFail("❌ \(description): PaymentSheet.confirm failed - \(error.nonGenericDescription)")
                    case .canceled:
                        didFail = true
                        XCTFail()
                    case .completed:
                        print("✅ \(description): PaymentSheet.confirm completed")
                    }
                }
                await fulfillment(of: [e], timeout: 30)
                if didFail {
                    // Avoid starting another confirmation while the previous handler is still cleaning up.
                    return
                }
            }
        }
    }

    func testKlarnaConfirmFlows() async throws {
        // Use the French merchant shared by both backends so all Klarna flows use the same account.
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .klarna,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.Klarna.paymentIntent) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
            XCTAssertNotNil(form.getDropdownFieldElement("Country or region"))
        }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "EUR",
                               paymentMethodType: .klarna,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.Klarna.settingUp) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
            // Klarna SetupIntents take their currency from the billing country, so pick a country whose currency Klarna accepts.
            let country: DropdownFieldElement = form.getDropdownFieldElement("Country or region")
            if let franceIndex = country.items.firstIndex(where: { $0.rawData == "FR" }) {
                country.select(index: franceIndex)
            } else {
                XCTFail("France isn't in the Klarna country dropdown")
            }
        }
    }

    func testMultibancoConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .multibanco,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Multibanco.paymentIntent) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testMBWayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .mbWay,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.MBWay.paymentIntent) { form in
            form.getPhoneNumberElement().setSelectedCountryCode("PT")
            form.getPhoneNumberElement().setPhoneNumber("911111112")
        }
    }

    func testBizumConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .bizum,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.Bizum.paymentIntent) { form in
            form.getPhoneNumberElement().setSelectedCountryCode("ES")
            form.getPhoneNumberElement().setPhoneNumber("600000001")
        }
    }

    func testRevolutPayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "GBP",
                               paymentMethodType: .revolutPay,
                               merchantCountry: .GB,
                               expectedHierarchy: ExpectedFormHierarchy.RevolutPay.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "GBP",
                               paymentMethodType: .revolutPay,
                               merchantCountry: .GB,
                               expectedHierarchy: ExpectedFormHierarchy.RevolutPay.settingUp) { _ in }
    }

    func testKakaoPayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "KRW",
                               paymentMethodType: .kakaoPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.KakaoPay.paymentIntent) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "KRW",
                               paymentMethodType: .kakaoPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.KakaoPay.settingUp) { form in
            form.getTextFieldElement("Email").setText("foo@bar.com")
        }
    }

    func testNaverPayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "KRW",
                               paymentMethodType: .naverPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.NaverPay.paymentIntent) { form in
            let funding: DropdownFieldElement = form.getDropdownFieldElement(String.Localized.naver_pay_funding_label)
            funding.selectedIndex = 1
        }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "KRW",
                               paymentMethodType: .naverPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.NaverPay.settingUp) { form in
            let funding: DropdownFieldElement = form.getDropdownFieldElement(String.Localized.naver_pay_funding_label)
            funding.selectedIndex = 1
        }
    }
    func testKoreanCardsConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "KRW",
                               paymentMethodType: .krCard,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.KoreanCards.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "KRW",
                               paymentMethodType: .krCard,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.KoreanCards.settingUp) { _ in }
    }
    func testSequraConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               amount: 60000,
                               paymentMethodType: .sequra,
                               merchantCountry: .ES,
                               expectedHierarchy: ExpectedFormHierarchy.Sequra.paymentIntent) { _ in }
    }
    func testScalapayConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: IT test key was deleted after the playground key leak (MOBILESDK-5240)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               amount: 10000,
                               paymentMethodType: .scalapay,
                               merchantCountry: .IT,
                               expectedHierarchy: ExpectedFormHierarchy.Scalapay.paymentIntent) { _ in }
    }

    func testGoPayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "IDR",
                               amount: 1000000,
                               paymentMethodType: .goPay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.GoPay.paymentIntent) { _ in }
    }
    func testNairaCardConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: NG test key was deleted after the playground key leak (MOBILESDK-5233)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "NGN",
                               amount: 100000,
                               paymentMethodType: .ngCard,
                               merchantCountry: .NG,
                               expectedHierarchy: ExpectedFormHierarchy.NairaCard.paymentIntent) { _ in }
    }
    func testNairaBankTransferConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: NG test key was deleted after the playground key leak (MOBILESDK-5232)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "NGN",
                               amount: 100000,
                               paymentMethodType: .ngBankTransfer,
                               merchantCountry: .NG,
                               expectedHierarchy: ExpectedFormHierarchy.NairaBankTransfer.paymentIntent) { _ in }
    }
    func testMomoConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "VND",
                               amount: 100000,
                               paymentMethodType: .momo,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Momo.paymentIntent) { _ in }
    }
    func testShopeePayConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "IDR",
                               amount: 1000000,
                               paymentMethodType: .shopeePay,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.ShopeePay.paymentIntent) { _ in }
    }
    func testQRISConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "IDR",
                               amount: 1000000,
                               paymentMethodType: .qris,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.QRIS.paymentIntent) { _ in }
    }
    func testGCashConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "PHP",
                               amount: 10000,
                               paymentMethodType: .gcash,
                               merchantCountry: .US,
                               defaultCountry: "PH",
                               expectedHierarchy: ExpectedFormHierarchy.GCash.paymentIntent) { _ in }
        // TODO(porter): Add `.paymentIntentWithPMOSetupFutureUsage` once Confirmation Tokens
        // accepts `client_context[payment_method_options][gcash]`.
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .setupIntent],
                               currency: "PHP",
                               amount: 10000,
                               paymentMethodType: .gcash,
                               merchantCountry: .US,
                               defaultCountry: "PH",
                               expectedHierarchy: ExpectedFormHierarchy.GCash.settingUp) { _ in }
    }
    func testTouchNGoConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "MYR",
                               amount: 1000,
                               paymentMethodType: .touchNGo,
                               merchantCountry: .US,
                               defaultCountry: "MY",
                               expectedHierarchy: ExpectedFormHierarchy.TouchNGo.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "MYR",
                               amount: 1000,
                               paymentMethodType: .touchNGo,
                               merchantCountry: .US,
                               defaultCountry: "MY",
                               expectedHierarchy: ExpectedFormHierarchy.TouchNGo.settingUp) { _ in }
    }
    func testTrueMoneyConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "THB",
                               amount: 10000,
                               paymentMethodType: .trueMoney,
                               merchantCountry: .US,
                               defaultCountry: "TH",
                               expectedHierarchy: ExpectedFormHierarchy.TrueMoney.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "THB",
                               amount: 10000,
                               paymentMethodType: .trueMoney,
                               merchantCountry: .US,
                               defaultCountry: "TH",
                               expectedHierarchy: ExpectedFormHierarchy.TrueMoney.settingUp) { _ in }
    }
    func testNgUSSDConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: NG test key was deleted after the playground key leak (MOBILESDK-5234)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "NGN",
                               amount: 100000,
                               paymentMethodType: .ngUSSD,
                               merchantCountry: .NG,
                               expectedHierarchy: ExpectedFormHierarchy.NgUSSD.paymentIntent) { _ in }
    }
    func testNgWalletConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: NG_WALLET test key was deleted after the playground key leak (MOBILESDK-5235)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "NGN",
                               amount: 100000,
                               paymentMethodType: .ngWallet,
                               merchantCountry: .NGWallet,
                               expectedHierarchy: ExpectedFormHierarchy.NgWallet.paymentIntent) { _ in }
    }
    func testMonduConfirmFlows() async throws {
        try skipIfReachingTestBackends("Disabled: MONDU test key was deleted after the playground key leak (MOBILESDK-5231)")
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               amount: 3500,
                               paymentMethodType: .mondu,
                               merchantCountry: .Mondu,
                               expectedHierarchy: ExpectedFormHierarchy.Mondu.paymentIntent) { _ in }
    }
    func testPaycoConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "KRW",
                               paymentMethodType: .payco,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Payco.paymentIntent) { _ in }
    }

    func testPayPalConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "EUR",
                               paymentMethodType: .payPal,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.PayPal.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage],
                               currency: "EUR",
                               paymentMethodType: .payPal,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.PayPal.paymentIntentWithSetupFutureUsage) { _ in }
        try await _testConfirm(intentKinds: [.setupIntent],
                               currency: "EUR",
                               paymentMethodType: .payPal,
                               merchantCountry: .FR,
                               expectedHierarchy: ExpectedFormHierarchy.PayPal.setupIntent) { _ in }
    }

    func testCashAppConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent],
                               currency: "USD",
                               paymentMethodType: .cashApp,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.CashApp.paymentIntent) { _ in }
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
                               currency: "USD",
                               paymentMethodType: .cashApp,
                               merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.CashApp.settingUp) { _ in }
    }

    func testCardConfirmFlowsSetAsDefault() async throws {
        let intentKinds = selectedIntentKinds(from: [.paymentIntentWithSetupFutureUsage, .setupIntent])
        guard !intentKinds.isEmpty, !Self.confirmationTypesToTest.isEmpty else {
            return
        }

        // Create a new customer with customer session
        let merchantCountry = MerchantCountry.US
        let apiClient = STPAPIClient(publishableKey: merchantCountry.publishableKey)

        // Create customer session for confirmation token support
        let customerAndCustomerSession = try await STPTestingAPIClient.shared().fetchCustomerAndCustomerSessionClientSecret(
            customerID: nil,
            merchantCountry: merchantCountry.rawValue,
            paymentMethodSave: true
        )

        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = apiClient
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.phone = .never
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.name = .never
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"
        configuration.customer = PaymentSheet.CustomerConfiguration(
            id: customerAndCustomerSession.customer,
            customerSessionClientSecret: customerAndCustomerSession.customerSessionClientSecret
        )
        try await _testConfirm(
            intentKinds: intentKinds,
            currency: "USD",
            paymentMethodType: .card,
            merchantCountry: merchantCountry,
            configuration: configuration,
            allowsSetAsDefaultPM: true
        ) { form in
            form.getCardSection().panElement.setText("4242424242424242")
            form.getCardSection().expiryElement.setText("1228")
            form.getCardSection().cvcElement.setText("123")
            form.getCheckboxElement(startingWith: "Save")?.isSelected = true
            form.getCheckboxElement(startingWith: "Set as default")?.isSelected = true
        }
    }

    func testEPSConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "EUR", paymentMethodType: .EPS,
                               expectedHierarchy: ExpectedFormHierarchy.EPS.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("John Doe")
        }
    }

    func testPrzelewy24ConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "EUR", paymentMethodType: .przelewy24,
                               expectedHierarchy: ExpectedFormHierarchy.Przelewy24.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("John Doe")
            form.getTextFieldElement("Email").setText("test@test.com")
        }
    }

    func testAffirmConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "USD", amount: 5000, paymentMethodType: .affirm, merchantCountry: .US,
                               expectedHierarchy: ExpectedFormHierarchy.Affirm.paymentIntent) { _ in }  // Affirm requires minimum $50.00
    }

    func testZipConfirmFlows() async throws {
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "AUD", paymentMethodType: .zip, merchantCountry: .AU,
                               expectedHierarchy: ExpectedFormHierarchy.Zip.paymentIntent) { _ in }
    }

    func testPayPayConfirmFlows() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.returnURL = "example-app-scheme://unused"
        try await _testConfirm(
            intentKinds: [.paymentIntent],
            currency: "JPY",
            paymentMethodType: .payPay,
            merchantCountry: .JP,
            configuration: configuration,
            expectedHierarchy: ExpectedFormHierarchy.PayPay.paymentIntent
        ) { _ in }
    }

    func testLinkCardConfirmFlows() async throws {
        try await _testLinkConfirm(
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent],
            currency: "USD",
            intentPaymentMethodType: .card,
            merchantCountry: .GB,
            linkFundingSources: [ParsedEnum(.card)],
            makeLinkPaymentMethod: { apiClient in
                let params = STPPaymentMethodParams._testCardValue(email: "paymentsheet-link-card-confirm-flows@example.com")
                params.card?.expMonth = 12
                params.card?.expYear = 2030
                return try await apiClient.createPaymentMethod(
                    with: params
                )
            }
        )
    }

    func testLinkBankConfirmFlows() async throws {
        try await _testLinkConfirm(
            // We intentionally exclude SetupIntent for Link bank accounts in this suite.
            // In this network-recorded test harness, Link bank SetupIntents can transition
            // into out-of-band verification (for example verify_with_microdeposits) and other
            // asynchronous next-action states that are not reliably representable in this
            // single-pass confirm + redirect-shim flow.
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage],
            currency: "USD",
            intentPaymentMethodType: .USBankAccount,
            merchantCountry: .GB,
            linkFundingSources: [ParsedEnum(.bankAccount)],
            makeLinkPaymentMethod: { apiClient in
                let params = STPPaymentMethodParams._testUSBankAccountValue(
                    name: "Link Bank Test",
                    email: "paymentsheet-link-bank-confirm-flows@example.com"
                )
                // International ACH requires the US account holder's billing address.
                let address = STPPaymentMethodAddress()
                address.line1 = "354 Oyster Point Blvd"
                address.city = "South San Francisco"
                address.state = "CA"
                address.postalCode = "94080"
                address.country = "US"
                params.billingDetails?.address = address
                return try await apiClient.createPaymentMethod(with: params)
            }
        )
    }

    func testApplePayConfirmFlows() async throws {
        let intentKinds = selectedIntentKinds(from: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent])
        guard !intentKinds.isEmpty, !Self.confirmationTypesToTest.isEmpty else {
            return
        }

        // Initialize PaymentSheet at least once to set the correct payment_user_agent for this process:
        let intentConfiguration = PaymentSheet.IntentConfiguration(mode: .setup(), confirmHandler: { _, _ in return "" })
        _ = PaymentSheet(mode: .deferredIntent(intentConfiguration), configuration: PaymentSheet.Configuration())

        let merchantCountry: MerchantCountry = .US
        let apiClient = STPAPIClient(publishableKey: merchantCountry.publishableKey)
        var configuration = PaymentSheet.Configuration()
        configuration.applePay = .init(merchantId: "foo", merchantCountryCode: "US")
        configuration.returnURL = "https://foo.com"
        configuration.allowsDelayedPaymentMethods = true
        configuration.apiClient = apiClient

        for intentKind in intentKinds {
            let intents = try await makeTestIntents(
                intentKind: intentKind,
                currency: "USD",
                paymentMethod: .card,
                merchantCountry: merchantCountry,
                apiClient: apiClient
            )
            for testIntent in intents {
                let description = testIntent.description
                let intent = testIntent.intent
                var configuration = configuration
                configuration.apiClient = testIntent.checkoutAPIClient ?? apiClient
                if case .checkout(let session) = intent {
                    await confirmCheckoutApplePay(session: session, configuration: configuration, description: description)
                    continue
                }
                let e = expectation(description: "Confirm Apple Pay (\(description))")
                let elementsSession = STPElementsSession._testValue(intent: intent)
                let clientAttributionMetadata = STPClientAttributionMetadata.makeClientAttributionMetadata(
                    intent: intent,
                    elementsSession: elementsSession
                )

                guard let applePayContext = STPApplePayContext.create(
                    intent: intent,
                    elementsSession: elementsSession,
                    configuration: configuration,
                    clientAttributionMetadata: clientAttributionMetadata,
                    completion: { result, _ in
                    switch result {
                    case .failed(error: let error):
                        XCTFail("❌ \(description): Apple Pay confirm failed - \(error.nonGenericDescription)")
                    case .canceled:
                        XCTFail("❌ \(description): Apple Pay confirm canceled")
                    case .completed:
                        print("✅ \(description): Apple Pay confirm completed")
                    }
                    e.fulfill()
                }) else {
                    XCTFail("❌ \(description): Failed to create Apple Pay context")
                    continue
                }

                applePayContext.authorizationController = STPTestPKPaymentAuthorizationController()
                let payment = STPFixtures.testPKPaymentWithContactDetails()
                applePayContext.paymentAuthorizationController(
                    applePayContext.authorizationController,
                    didAuthorizePayment: payment
                ) { _ in
                    DispatchQueue.main.async {
                        applePayContext.paymentAuthorizationControllerDidFinish(applePayContext.authorizationController)
                    }
                }

                await fulfillment(of: [e], timeout: 25)
            }
        }
    }

    private func confirmCheckoutApplePay(
        session: CheckoutElementsController.Session,
        configuration: PaymentSheet.Configuration,
        description: String
    ) async {
        let parameters = CheckoutElementsController.ApplePayConfirmationParameters.makeMock(
            apiClient: configuration.apiClient,
            returnURL: configuration.returnURL!,
            confirmationHandler: { requestParameters in
                await CheckoutElementsController.confirmCheckoutSession(
                    with: requestParameters,
                    apiClient: configuration.apiClient,
                    authenticationContext: self,
                    paymentHandler: STPPaymentHandler(apiClient: configuration.apiClient),
                    poller: CompletedCheckoutSessionPoller()
                )
            }
        )
        let controller = MockPKPaymentAuthorizationController()
        let updater = MockCheckoutSessionWalletUpdater(sessionToReturn: session)
        let context = CheckoutApplePayContext(
            checkoutSession: session,
            applePayConfirmationParameters: parameters,
            authorizationController: controller,
            checkoutWalletUpdater: updater
        )
        let completion = expectation(description: "Confirm Apple Pay (\(description))")
        Task {
            let result = await context.presentApplePay()
            switch result {
            case .failed(let error, _):
                XCTFail("❌ \(description): Apple Pay confirm failed - \(error.nonGenericDescription)")
            case .canceled:
                XCTFail("❌ \(description): Apple Pay confirm canceled")
            case .completed:
                print("✅ \(description): Apple Pay confirm completed")
            }
            completion.fulfill()
        }
        context.paymentAuthorizationController(
            controller,
            didAuthorizePayment: STPFixtures.testPKPaymentWithContactDetails()
        ) { _ in
            context.paymentAuthorizationControllerDidFinish(controller)
        }
        await fulfillment(of: [completion], timeout: 25)
    }

    // MARK: Add tests above this line
    // MARK: - 👋 👨‍🏫  Look at this test to understand how to write your own tests in this file
    func testiDEALConfirmFlows() async throws {
        // Fill out your payment method form in here.
        // Note: Each required field you fill out implicitly tests that the field exists; if the field doesn't exist, the test will fail because the form is incomplete.
        // The expectedHierarchy parameter verifies the form structure, replacing manual element count and mandate assertions.
        try await _testConfirm(intentKinds: [.paymentIntent], currency: "EUR", paymentMethodType: .iDEAL,
                               expectedHierarchy: ExpectedFormHierarchy.iDEAL.paymentIntent) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            // Tip: To help you debug, run `po form` in the debug console or `call debugPrint(form)`
        }

        // If your payment method shows different fields depending on the kind of intent, you can call `_testConfirm` multiple times with different intents.
        // e.g. iDEAL should show an email field and mandate for PI+SFU and SIs, so we test those separately here:
        try await _testConfirm(intentKinds: [.paymentIntentWithSetupFutureUsage, .paymentIntentWithPMOSetupFutureUsage, .setupIntent], currency: "EUR", paymentMethodType: .iDEAL,
                               expectedHierarchy: ExpectedFormHierarchy.iDEAL.settingUp) { form in
            form.getTextFieldElement("Full name").setText("Foo")
            form.getTextFieldElement("Email").setText("f@z.c")
        }
    }
}

// MARK: - Billing detail configuration tests
extension PaymentSheetLPMConfirmFlowTests {
    func testCard_OnlyCardInfo_WithDefaults() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.returnURL = "https://foo.com"
        configuration.billingDetailsCollectionConfiguration.address = .never
        configuration.billingDetailsCollectionConfiguration.phone = .never
        configuration.billingDetailsCollectionConfiguration.email = .never
        configuration.billingDetailsCollectionConfiguration.name = .never

        try await _testConfirm(
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .setupIntent],
            currency: "USD",
            paymentMethodType: .card,
            configuration: configuration
        ) { form in
            form.getCardSection().panElement.setText("4242424242424242")
            form.getCardSection().expiryElement.setText("1228")
            form.getCardSection().cvcElement.setText("123")
            // No ZIP or country fields
            XCTAssertNil(form.getTextFieldElement("ZIP"))
            XCTAssertNil(form.getDropdownFieldElement("Country or region"))
        }
    }

    func testCard_AllFields_WithDefaults() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.returnURL = "https://foo.com"
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.billingDetailsCollectionConfiguration.phone = .always
        configuration.billingDetailsCollectionConfiguration.email = .always
        configuration.billingDetailsCollectionConfiguration.name = .always
        configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod = true
        configuration.defaultBillingDetails.name = "Jane Doe"
        configuration.defaultBillingDetails.email = "foo@bar.com"
        configuration.defaultBillingDetails.phone = "(310) 555-1234"
        configuration.defaultBillingDetails.address.line1 = "123 Main Street"
        configuration.defaultBillingDetails.address.line2 = "line 2"
        configuration.defaultBillingDetails.address.city = "San Francisco"
        configuration.defaultBillingDetails.address.state = "California"
        configuration.defaultBillingDetails.address.country = "US"
        configuration.defaultBillingDetails.address.postalCode = "12345"

        try await _testConfirm(
            intentKinds: [.paymentIntent, .paymentIntentWithSetupFutureUsage, .setupIntent],
            currency: "USD",
            paymentMethodType: .card,
            configuration: configuration
        ) { form in
            form.getCardSection().panElement.setText("4242424242424242")
            form.getCardSection().expiryElement.setText("1228")
            form.getCardSection().cvcElement.setText("123")

            // Check billing details
            XCTAssertEqual(form.getTextFieldElement("Name on card").text, "Jane Doe")
            XCTAssertEqual(form.getPhoneNumberElement().phoneNumber, .fromE164("+13105551234"))
            XCTAssertEqual(form.getTextFieldElement("Email").text, "foo@bar.com")
            XCTAssertEqual(form.getTextFieldElement("Address line 1").text, "123 Main Street")
            XCTAssertEqual(form.getTextFieldElement("Address line 2").text, "line 2")
            XCTAssertEqual(form.getTextFieldElement("City").text, "San Francisco")
            XCTAssertEqual(form.getDropdownFieldElement("State").rawData, "CA")
            XCTAssertEqual(form.getDropdownFieldElement("Country or region").rawData, "US")
            XCTAssertEqual(form.getTextFieldElement("ZIP").text, "12345")
        }
    }
}

// MARK: - Helper methods
extension PaymentSheetLPMConfirmFlowTests {
    enum IntentKind: CaseIterable, Hashable {
        case paymentIntent
        case paymentIntentWithSetupFutureUsage
        case paymentIntentWithPMOSetupFutureUsage
        case setupIntent
    }

    func selectedIntentKinds(from intentKinds: [IntentKind]) -> [IntentKind] {
        intentKinds.filter(Self.intentKindsToTest.contains)
    }

    func shouldTest(_ confirmationType: ConfirmationType) -> Bool {
        Self.confirmationTypesToTest.contains(confirmationType)
    }

    func _testConfirm(
        intentKinds: [IntentKind],
        currency: String,
        amount: Int? = nil,
        paymentMethodType: STPPaymentMethodType,
        merchantCountry: MerchantCountry = .US,
        configuration: PaymentSheet.Configuration? = nil,
        defaultCountry: String = "US",
        allowsSetAsDefaultPM: Bool = false,
        expectedHierarchy: FormHierarchyNode? = nil,
        formCompleter: (PaymentMethodElement) -> Void
    ) async throws {
        for intentKind in selectedIntentKinds(from: intentKinds) {
            try await _testConfirm(
                intentKind: intentKind,
                currency: currency,
                amount: amount,
                paymentMethodType: paymentMethodType,
                merchantCountry: merchantCountry,
                configuration: configuration,
                defaultCountry: defaultCountry,
                allowsSetAsDefaultPM: allowsSetAsDefaultPM,
                expectedHierarchy: expectedHierarchy,
                formCompleter: formCompleter
            )
        }
    }

    /// A helper method that creates a form for the given `paymentMethodType` and tests three confirmation flows successfully complete:
    /// 1. normal" client-side confirmation
    /// 2. deferred client-side confirmation
    /// 3. deferred server-side
    /// - Parameter intentKind: Which kind of Intent you want to test.
    /// - Parameter currency: A valid currency for the payment method you're testing
    /// - Parameter merchantCountry: An enum representing the merchant's country
    /// - Parameter paymentMethodType: The payment method type you're testing
    /// - Parameter expectedHierarchy: Optional expected form hierarchy to verify
    /// - Parameter formCompleter: A closure that takes the form for your payment method. Your implementaiton should fill in the form's textfields etc. You can also perform additional checks e.g. to ensure certain fields are shown/hidden.
    @MainActor
    func _testConfirm(
        intentKind: IntentKind,
        currency: String,
        amount: Int? = nil,
        paymentMethodType: STPPaymentMethodType,
        merchantCountry: MerchantCountry = .US,
        configuration: PaymentSheet.Configuration? = nil,
        defaultCountry: String,
        allowsSetAsDefaultPM: Bool = false,
        expectedHierarchy: FormHierarchyNode? = nil,
        formCompleter: (PaymentMethodElement) -> Void
    ) async throws {
        // Initialize PaymentSheet at least once to set the correct payment_user_agent for this process:
        let intentConfiguration = PaymentSheet.IntentConfiguration(mode: .setup(), confirmHandler: { _, _ in return "" })
        _ = PaymentSheet(mode: .deferredIntent(intentConfiguration), configuration: PaymentSheet.Configuration())

        // Update the API client based on the merchant country
        let apiClient = STPAPIClient(publishableKey: merchantCountry.publishableKey)
        if paymentMethodType == .vipps {
            apiClient.betas = ["vipps_preview=v1"]
        }

        var configuration: PaymentSheet.Configuration = {
            // Use argument if non-nil, otherwise create a default
            if let configuration {
                return configuration
            }
            var config = PaymentSheet.Configuration()
            config.allowsDelayedPaymentMethods = true
            config.returnURL = "https://foo.com"
            return config
        }()
        configuration.apiClient = apiClient

        let intents = try await makeTestIntents(intentKind: intentKind, currency: currency, amount: amount, paymentMethod: paymentMethodType, merchantCountry: merchantCountry, customer: configuration.customer?.id, apiClient: apiClient)

        // Check that the form respects billingDetailsCollection
        verifyFormRespectsBillingDetailsCollectionConfiguration(paymentMethodType: paymentMethodType, defaultCountry: defaultCountry)

        for testIntent in intents {
            let description = testIntent.description
            let intent = testIntent.intent
            var configuration = configuration
            let apiClient = testIntent.checkoutAPIClient ?? apiClient
            configuration.apiClient = apiClient
            let customerProvider: CustomerProvider
            if case .checkout(let session) = intent {
                customerProvider = CustomerProvider(checkoutSession: session)
            } else {
                customerProvider = CustomerProvider(customer: configuration.customer)
            }

            func makeFormVC(previousCustomerInput: IntentConfirmParams?) -> PaymentMethodFormViewController {
                return PaymentMethodFormViewController(type: .stripe(paymentMethodType), intent: intent, elementsSession: ._testValue(intent: intent, allowsSetAsDefaultPM: allowsSetAsDefaultPM), previousCustomerInput: previousCustomerInput, formCache: .init(), configuration: configuration, customerProvider: customerProvider, paymentMethodOrientation: .vertical, headerView: nil, analyticsHelper: ._testValue(), delegate: self)
            }
            // Make the form
            let formVC = makeFormVC(previousCustomerInput: nil)
            let paymentMethodForm = formVC.form

            // Add to window to avoid layout errors due to zero size and presentation errors
            window.rootViewController = formVC

            // Simulate view appearance. This makes SimpleMandateElement mark its mandate as having been displayed.
            formVC.viewDidAppear(false)

            // Fill out the form
            formCompleter(paymentMethodForm)

            // Assert form hierarchy if expected value provided
            if let expectedHierarchy {
                let actualHierarchy = paymentMethodForm.toHierarchyNode()
                if actualHierarchy != expectedHierarchy {
                    print("❌ Form hierarchy mismatch for \(description)")
                    print("📋 Copy this Swift code for the expected hierarchy:")
                    print(actualHierarchy.asSwiftCode())
                }
                XCTAssertEqual(actualHierarchy, expectedHierarchy, "Form hierarchy mismatch for \(description)")
            }

            // Generate params from the form
            guard let intentConfirmParams = paymentMethodForm.updateParams(params: IntentConfirmParams(type: .stripe(paymentMethodType))) else {
                XCTFail("Form failed to create params. Validation state: \(paymentMethodForm.validationState) \n Form: \(paymentMethodForm)")
                return
            }

            // Re-generate the form and validate that it carries over all previous customer input
            let regeneratedFormVC = makeFormVC(previousCustomerInput: intentConfirmParams)
            guard let regeneratedIntentConfirmParams = regeneratedFormVC.form.updateParams(params: IntentConfirmParams(type: .stripe(paymentMethodType))) else {
                XCTFail("Regenerated form failed to create params. Validation state: \(regeneratedFormVC.form.validationState) \n Form: \(regeneratedFormVC.form)")
                return
            }
            XCTAssertEqual(regeneratedIntentConfirmParams, intentConfirmParams)

            // Checkout sessions require a billing email on the payment method
            if case .checkout = intent {
                intentConfirmParams.paymentMethodParams.nonnil_billingDetails.email = "test@example.com"
            }

            let e = expectation(description: "Confirm")
            let paymentHandler = STPPaymentHandler(apiClient: apiClient)
            var redirectShimCalled = false
            paymentHandler._redirectShim = { _, _, _ in
                // This gets called instead of the PaymentSheet.confirm callback if the Intent is successfully confirmed and requires next actions.
                print("✅ \(description): Successfully confirmed the intent and saw a redirect attempt.")
                // Defer this until after the `.succeeded` call is made in the below PaymentSheetAuthenticationContext
                // if applicable, so that we don't re-fetch the PI unintentionally
                DispatchQueue.main.async {
                    if paymentHandler.isInProgress {
                        paymentHandler._handleWillForegroundNotification()
                    }
                }
                redirectShimCalled = true
            }

            // Hack to PaymentSheet-specific local actions that happen before control is handed over to STPPaymentHandler.
            PaymentSheet._preconfirmShim = { viewController in
                if paymentMethodType == .bacsDebit {
                    ((viewController as! UIHostingController<BacsDDMandateView>).rootView).confirmAction()
                }
            }

            // Confirm the intent with the form details
            confirm(
                testIntent: testIntent,
                configuration: configuration,
                elementsSession: ._testValue(intent: intent),
                paymentOption: .new(confirmParams: intentConfirmParams),
                paymentHandler: paymentHandler,
                analyticsHelper: ._testValue()
            ) { result, _  in
                switch result {
                case .failed(error: let error):
                    XCTFail("❌ \(description): PaymentSheet.confirm failed - \(error.nonGenericDescription)")
                case .canceled:
                    XCTAssertTrue(redirectShimCalled, "❌ \(description): PaymentSheet.confirm canceled")
                case .completed:
                    print("✅ \(description): PaymentSheet.confirm completed")
                }
                e.fulfill()
            }
            await fulfillment(of: [e], timeout: 25)
        }
    }

    func makeTestIntents(
        intentKind: IntentKind,
        currency: String,
        amount: Int? = nil,
        paymentMethod: STPPaymentMethodType,
        merchantCountry: MerchantCountry,
        customer: String? = nil,
        apiClient: STPAPIClient
    ) async throws -> [TestIntent] {
        let paramsForServerSideConfirmation: [String: Any] = [ // We require merchants to set some extra parameters themselves for server-side confirmation
            "return_url": "foo://bar",
            "mandate_data": [
                "customer_acceptance": [
                    "type": "online",
                    "online": [
                        "user_agent": "123",
                        "ip_address": "172.18.117.125",
                    ],
                ] as [String: Any],
            ],
        ]
        func makeDeferredIntent(_ intentConfig: PaymentSheet.IntentConfiguration) -> Intent {
            return .deferredIntent(intentConfig: intentConfig)
        }

        var intents: [TestIntent] = []
        let paymentMethodTypes = [paymentMethod.identifier].compactMap { $0 }
        guard !Self.confirmationTypesToTest.isEmpty else {
            return []
        }
        switch intentKind {
        case .paymentIntent:
            let paymentIntent: STPPaymentIntent? = try await {
                guard shouldTest(.intentFirst) else {
                    return nil
                }
                let clientSecret = try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer
                )
                return try await apiClient.retrievePaymentIntent(clientSecret: clientSecret)
            }()

            // Deferred PaymentIntents are created with the same capture method as their IntentConfiguration, because
            // PaymentIntents use `automatic_async` by default on the SDK's API version.
            let deferredCSC = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, captureMethod: .automatic)) { _, _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["capture_method": "automatic"]
                )
            }

            if let paymentIntent {
                intents.append(TestIntent("PaymentIntent", .paymentIntent(paymentIntent)))
            }
            if shouldTest(.deferredIntent) {
                intents.append(TestIntent("Deferred PaymentIntent - client side confirmation", makeDeferredIntent(deferredCSC)))
            }
            // TODO(porter) BLIK: CheckoutClient /confirm rejects BLIK's blik_code. Re-enable this Checkout Session flow when supported.
            // TODO(porter) Vipps: Re-enable Vipps Checkout Session coverage when CheckoutClient accepts inline Vipps data.
            if paymentMethod != .blik && paymentMethod != .vipps && shouldTest(.checkoutSession) {
                let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer
                )
                let csApiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
                csApiClient.betas = apiClient.betas
                let checkoutSession = try await csApiClient.initCheckoutSession(
                    checkoutSessionId: checkoutSessionResponse.id,
                    clientSecret: checkoutSessionResponse.clientSecret,
                    adaptivePricingAllowed: true
                )
                let checkout = TestCheckoutSessionUpdater(session: checkoutSession.makePublicSession(clientSecret: checkoutSessionResponse.clientSecret))
                intents.append(TestIntent("CheckoutSession", .checkout(checkout.session), checkout: checkout, checkoutAPIClient: csApiClient))
            }
            guard paymentMethod != .blik else {
                // Blik doesn't support server-side confirmation
                return intents
            }
            let deferredSSC = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, captureMethod: .automatic)) { paymentMethod, _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    paymentMethodID: paymentMethod.stripeId,
                    customerID: customer,
                    confirm: true,
                    otherParams: paramsForServerSideConfirmation.merging(["capture_method": "automatic"]) { _, b in b }
                )
            }

            guard shouldTest(.deferredIntent) else {
                return intents
            }

            intents.append(TestIntent("Deferred PaymentIntent - server side confirmation", makeDeferredIntent(deferredSSC)))

            // Confirmation token variations
            let deferredCSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, captureMethod: .automatic), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["capture_method": "automatic"]
                )
            })

            let deferredSSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, captureMethod: .automatic), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { confirmationToken in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    confirm: true,
                    otherParams: ["confirmation_token": confirmationToken.stripeId, "capture_method": "automatic"]
                )
            })

            intents += [
                TestIntent("Deferred PaymentIntent - client side confirmation with confirmation token", makeDeferredIntent(deferredCSCWithConfirmationToken)),
                TestIntent("Deferred PaymentIntent - server side confirmation with confirmation token", makeDeferredIntent(deferredSSCWithConfirmationToken)),
            ]

            return intents
        case .paymentIntentWithSetupFutureUsage:
            let paymentIntent: STPPaymentIntent? = try await {
                guard shouldTest(.intentFirst) else {
                    return nil
                }
                let clientSecret = try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["setup_future_usage": "off_session"]
                )
                return try await apiClient.retrievePaymentIntent(clientSecret: clientSecret)
            }()
            let deferredCSC = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, setupFutureUsage: .offSession, captureMethod: .automatic)) { _, _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["setup_future_usage": "off_session", "capture_method": "automatic"]
                )
            }
            let deferredSSC = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, setupFutureUsage: .offSession, captureMethod: .automatic)) { paymentMethod, _ in
                let otherParams = [
                    "setup_future_usage": "off_session",
                    "capture_method": "automatic",
                ].merging(paramsForServerSideConfirmation) { _, b in b }
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    paymentMethodID: paymentMethod.stripeId,
                    customerID: customer,
                    confirm: true,
                    otherParams: otherParams
                )
            }
            // Confirmation token variations
            let deferredCSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, setupFutureUsage: .offSession, captureMethod: .automatic), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["capture_method": "automatic"]
                )
            })

            let deferredSSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .payment(amount: amount ?? 1099, currency: currency, setupFutureUsage: .offSession, captureMethod: .automatic), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { confirmationToken in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    confirm: true,
                    otherParams: [
                        "confirmation_token": confirmationToken.stripeId,
                        "capture_method": "automatic",
                    ]
                )
            })

            var intents: [TestIntent] = []
            if let paymentIntent {
                intents.append(TestIntent("PaymentIntent", .paymentIntent(paymentIntent)))
            }
            if shouldTest(.deferredIntent) {
                intents += [
                    TestIntent("Deferred PaymentIntent w/ setup_future_usage - client side confirmation with payment method flow", makeDeferredIntent(deferredCSC)),
                    TestIntent("Deferred PaymentIntent w/ setup_future_usage - server side confirmation with payment method flow", makeDeferredIntent(deferredSSC)),
                    TestIntent("Deferred PaymentIntent w/ setup_future_usage - client side confirmation with confirmation token", makeDeferredIntent(deferredCSCWithConfirmationToken)),
                    TestIntent("Deferred PaymentIntent w/ setup_future_usage - server side confirmation with confirmation token", makeDeferredIntent(deferredSSCWithConfirmationToken)),
                ]
            }

            // TODO(porter): Checkout rejects `payment_intent_data` (and thus `setup_future_usage`)
            // in modeless sessions. Re-enable once unified mode supports saving payment methods.
            // if shouldTest(.checkoutSession) {
            //     let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            //         types: paymentMethodTypes,
            //         currency: currency,
            //         amount: amount,
            //         merchantCountry: merchantCountry.rawValue,
            //         customerID: customer,
            //         additionalParameters: ["payment_intent_data": ["setup_future_usage": "off_session"]]
            //     )
            //     let csApiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
            //     let checkoutSession = try await csApiClient.initCheckoutSession(
            //         checkoutSessionId: checkoutSessionResponse.id,
            //         adaptivePricingAllowed: true
            //     )
            //     let checkout = TestCheckoutSessionUpdater(session: checkoutSession.makePublicSession())
            //     intents.append(TestIntent("CheckoutSession w/ setup_future_usage", .checkout(checkout.session), checkout: checkout))
            // }

            return intents
        case .paymentIntentWithPMOSetupFutureUsage:
            // This tests the scenario where IntentConfiguration has PMO setup_future_usage.
            let paymentIntent: STPPaymentIntent? = try await {
                guard shouldTest(.intentFirst) else {
                    return nil
                }
                // Regular PI: Backend DOES have PMO SFU set
                let clientSecret = try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: [
                        "payment_method_options": [
                            paymentMethod.identifier: [
                                "setup_future_usage": "off_session"
                            ],
                        ],
                    ]
                )
                return try await apiClient.retrievePaymentIntent(clientSecret: clientSecret)
            }()

            // Backend PI does NOT have PMO SFU
            let mode = PaymentSheet.IntentConfiguration.Mode.payment(
                amount: amount ?? 1099,
                currency: currency,
                captureMethod: .automatic,
                paymentMethodOptions: .init(setupFutureUsageValues: [paymentMethod: .offSession])
            )

            let deferredCSC = PaymentSheet.IntentConfiguration(mode: mode) { _, _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    customerID: customer,
                    otherParams: ["capture_method": "automatic"]
                )
            }

            let deferredSSC = PaymentSheet.IntentConfiguration(mode: mode) { paymentMethod, _ in
                return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                    types: paymentMethodTypes,
                    currency: currency,
                    amount: amount,
                    merchantCountry: merchantCountry.rawValue,
                    paymentMethodID: paymentMethod.stripeId,
                    customerID: customer,
                    confirm: true,
                    otherParams: paramsForServerSideConfirmation.merging(["capture_method": "automatic"]) { _, b in b }
                )
            }

            // Confirmation token variations
            let deferredCSCWithConfirmationToken = PaymentSheet.IntentConfiguration(
                mode: mode,
                allowedPaymentMethodTypes: [paymentMethod.identifier], // Passing this avoids a validation error where the IntentConfig is auto PM and the PI has explicit PM types
                confirmationTokenConfirmHandler: { _ in
                    return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                        types: paymentMethodTypes,
                        currency: currency,
                        amount: amount,
                        merchantCountry: merchantCountry.rawValue,
                        customerID: customer,
                        otherParams: ["capture_method": "automatic"]
                    )
                }
            )

            let deferredSSCWithConfirmationToken = PaymentSheet.IntentConfiguration(
                mode: mode,
                allowedPaymentMethodTypes: [paymentMethod.identifier], // Passing this avoids a validation error where the IntentConfig is auto PM and the PI has explicit PM types
                confirmationTokenConfirmHandler: { confirmationToken in
                    return try await STPTestingAPIClient.shared.fetchPaymentIntent(
                        types: paymentMethodTypes,
                        currency: currency,
                        amount: amount,
                        merchantCountry: merchantCountry.rawValue,
                        customerID: customer,
                        confirm: true,
                        otherParams: ["confirmation_token": confirmationToken.stripeId, "capture_method": "automatic"]
                    )
                }
            )

            var intents: [TestIntent] = []
            if let paymentIntent {
                intents.append(TestIntent("PaymentIntent", .paymentIntent(paymentIntent)))
            }
            if shouldTest(.deferredIntent) {
                intents += [
                    TestIntent("Deferred PaymentIntent w/ PMO setup_future_usage - client side confirmation", makeDeferredIntent(deferredCSC)),
                    TestIntent("Deferred PaymentIntent w/ PMO setup_future_usage - server side confirmation", makeDeferredIntent(deferredSSC)),
                ]
                // Confirmation Tokens does not accept payment_method_options for Touch n Go or TrueMoney.
                // Keep testing PMO future usage through the supported PaymentMethod flows.
                if ![.touchNGo, .trueMoney].contains(paymentMethod) {
                    intents += [
                        TestIntent("Deferred PaymentIntent w/ PMO setup_future_usage - client side confirmation with confirmation token", makeDeferredIntent(deferredCSCWithConfirmationToken)),
                        TestIntent("Deferred PaymentIntent w/ PMO setup_future_usage - server side confirmation with confirmation token", makeDeferredIntent(deferredSSCWithConfirmationToken)),
                    ]
                }
            }
            // TODO(porter): Checkout rejects `payment_intent_data`/`payment_method_options`
            // setup_future_usage in modeless sessions. Re-enable once unified mode supports
            // saving payment methods.
            // if shouldTest(.checkoutSession) {
            //     let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            //         types: paymentMethodTypes,
            //         currency: currency,
            //         amount: amount,
            //         merchantCountry: merchantCountry.rawValue,
            //         customerID: customer,
            //         additionalParameters: ["payment_method_options": [paymentMethod.identifier: ["setup_future_usage": "off_session"]]]
            //     )
            //     let csApiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
            //     let checkoutSession = try await csApiClient.initCheckoutSession(
            //         checkoutSessionId: checkoutSessionResponse.id,
            //         adaptivePricingAllowed: true
            //     )
            //     let checkout = TestCheckoutSessionUpdater(session: checkoutSession.makePublicSession())
            //     intents.append(TestIntent("CheckoutSession w/ PMO setup_future_usage", .checkout(checkout.session), checkout: checkout))
            // }

            return intents
        case .setupIntent:
            let requiresSetupCurrency = paymentMethod == .alipay || paymentMethod == .klarna
            let setupCurrency = requiresSetupCurrency ? currency : nil
            let setupIntentParameters: [String: Any] = requiresSetupCurrency
                ? ["payment_method_options": [paymentMethod.identifier: ["currency": currency]]]
                : [:]
            let setupIntent: STPSetupIntent? = try await {
                guard shouldTest(.intentFirst) else {
                    return nil
                }
                let clientSecret = try await STPTestingAPIClient.shared.fetchSetupIntent(types: paymentMethodTypes, merchantCountry: merchantCountry.rawValue, customerID: customer, otherParams: setupIntentParameters)
                return try await apiClient.retrieveSetupIntent(clientSecret: clientSecret)
            }()
            let deferredCSC = PaymentSheet.IntentConfiguration(mode: .setup(currency: setupCurrency, setupFutureUsage: .offSession)) { _, _ in
                return try await STPTestingAPIClient.shared.fetchSetupIntent(types: paymentMethodTypes, merchantCountry: merchantCountry.rawValue, customerID: customer, otherParams: setupIntentParameters)
            }
            let deferredSSC = PaymentSheet.IntentConfiguration(mode: .setup(currency: setupCurrency, setupFutureUsage: .offSession)) { paymentMethod, _ in
                let otherParams = setupIntentParameters.merging(paramsForServerSideConfirmation) { _, b in b }
                return try await STPTestingAPIClient.shared.fetchSetupIntent(types: paymentMethodTypes, merchantCountry: merchantCountry.rawValue, paymentMethodID: paymentMethod.stripeId, customerID: customer, confirm: true, otherParams: otherParams)
            }
            // Confirmation token variations
            let deferredCSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .setup(currency: setupCurrency, setupFutureUsage: .offSession), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { _ in
                return try await STPTestingAPIClient.shared.fetchSetupIntent(types: paymentMethodTypes, merchantCountry: merchantCountry.rawValue, customerID: customer, otherParams: setupIntentParameters)
            })

            let deferredSSCWithConfirmationToken = PaymentSheet.IntentConfiguration(mode: .setup(currency: setupCurrency, setupFutureUsage: .offSession), allowedPaymentMethodTypes: [paymentMethod.identifier], confirmationTokenConfirmHandler: { confirmationToken in
                let otherParams = setupIntentParameters.merging(["confirmation_token": confirmationToken.stripeId]) { _, b in b }
                return try await STPTestingAPIClient.shared.fetchSetupIntent(types: paymentMethodTypes, merchantCountry: merchantCountry.rawValue, customerID: customer, confirm: true, otherParams: otherParams)
            })

            var intents: [TestIntent] = []
            if let setupIntent {
                intents.append(TestIntent("SetupIntent", .setupIntent(setupIntent)))
            }
            if shouldTest(.deferredIntent) {
                intents += [
                    TestIntent("Deferred SetupIntent - client side confirmation", makeDeferredIntent(deferredCSC)),
                    TestIntent("Deferred SetupIntent - server side confirmation", makeDeferredIntent(deferredSSC)),
                    TestIntent("Deferred SetupIntent - client side confirmation with confirmation token", makeDeferredIntent(deferredCSCWithConfirmationToken)),
                    TestIntent("Deferred SetupIntent - server side confirmation with confirmation token", makeDeferredIntent(deferredSSCWithConfirmationToken)),
                ]
            }
            // TODO(porter): Setup mode is out of scope for unified-mode private preview.
            // Re-enable once unified mode supports setup mode.
            // if shouldTest(.checkoutSession) {
            //     let checkoutSessionResponse = try await STPTestingAPIClient.shared().createCheckoutSession(
            //         types: paymentMethodTypes,
            //         currency: currency,
            //         merchantCountry: merchantCountry.rawValue,
            //         customerID: customer
            //     )
            //     let csApiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
            //     let checkoutSession = try await csApiClient.initCheckoutSession(checkoutSessionId: checkoutSessionResponse.id, adaptivePricingAllowed: true)
            //     let checkout = TestCheckoutSessionUpdater(session: checkoutSession.makePublicSession())
            //     intents.append(TestIntent("CheckoutSession", .checkout(checkout.session), checkout: checkout))
            // }
            return intents
        }
    }

    @MainActor
    func _testLinkConfirm(
        intentKinds: [IntentKind],
        currency: String,
        amount: Int? = nil,
        intentPaymentMethodType: STPPaymentMethodType,
        merchantCountry: MerchantCountry = .US,
        linkFundingSources: Set<ParsedEnum<LinkSettings.FundingSource>>,
        makeLinkPaymentMethod: (STPAPIClient) async throws -> STPPaymentMethod
    ) async throws {
        let intentKinds = selectedIntentKinds(from: intentKinds)
        guard !intentKinds.isEmpty, !Self.confirmationTypesToTest.isEmpty else {
            return
        }

        // Initialize PaymentSheet at least once to set the correct payment_user_agent for this process:
        let intentConfiguration = PaymentSheet.IntentConfiguration(mode: .setup(), confirmHandler: { _, _ in return "" })
        _ = PaymentSheet(mode: .deferredIntent(intentConfiguration), configuration: PaymentSheet.Configuration())

        let apiClient = STPAPIClient(publishableKey: merchantCountry.publishableKey)
        // Create a fresh customer so we don't accumulate payment methods on a shared customer
        let customerAndEphemeralKey = try await STPTestingAPIClient.shared().fetchCustomerAndEphemeralKey(
            customerID: nil,
            merchantCountry: merchantCountry.rawValue.lowercased()
        )

        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = apiClient
        configuration.allowsDelayedPaymentMethods = true
        configuration.returnURL = "https://foo.com"
        configuration.customer = PaymentSheet.CustomerConfiguration(
            id: customerAndEphemeralKey.customer,
            ephemeralKeySecret: customerAndEphemeralKey.ephemeralKeySecret
        )

        for intentKind in intentKinds {
            let intents = try await makeTestIntents(
                intentKind: intentKind,
                currency: currency,
                amount: amount,
                paymentMethod: intentPaymentMethodType,
                merchantCountry: merchantCountry,
                customer: customerAndEphemeralKey.customer,
                apiClient: apiClient
            )

            for testIntent in intents {
                let description = testIntent.description
                let intent = testIntent.intent
                if case .checkout(let session) = intent {
                    XCTAssertEqual(testIntent.checkoutAPIClient?.publishableKey, apiClient.publishableKey)
                    XCTAssertEqual(session.customerId, customerAndEphemeralKey.customer)
                }
                let linkPaymentMethod = try await makeLinkPaymentMethod(apiClient)

                let e = expectation(description: "Confirm Link (\(description))")
                let paymentHandler = STPPaymentHandler(apiClient: apiClient)
                var redirectShimCalled = false
                paymentHandler._redirectShim = { _, _, _ in
                    print("✅ \(description): Successfully confirmed the intent and saw a redirect attempt.")
                    DispatchQueue.main.async {
                        if paymentHandler.isInProgress {
                            paymentHandler._handleWillForegroundNotification()
                        }
                    }
                    redirectShimCalled = true
                }

                confirm(
                    testIntent: testIntent,
                    configuration: configuration,
                    elementsSession: ._testValue(intent: intent, linkFundingSources: linkFundingSources),
                    paymentOption: .link(
                        option: .withPaymentMethod(
                            brand: .link,
                            paymentMethod: linkPaymentMethod
                        )
                    ),
                    paymentHandler: paymentHandler,
                    analyticsHelper: ._testValue()
                ) { result, _ in
                    switch result {
                    case .failed(error: let error):
                        XCTFail("❌ \(description): Link confirm failed - \(error.nonGenericDescription)")
                    case .canceled:
                        XCTAssertTrue(redirectShimCalled, "❌ \(description): Link confirm canceled")
                    case .completed:
                        print("✅ \(description): Link confirm completed")
                    }
                    e.fulfill()
                }
                await fulfillment(of: [e], timeout: 25)
            }
        }
    }

    func verifyFormRespectsBillingDetailsCollectionConfiguration(paymentMethodType: STPPaymentMethodType, defaultCountry: String) {
        let addressSpec = AddressSpecProvider.shared.addressSpec(for: defaultCountry)
        func getName(from form: PaymentMethodElement) -> TextFieldElement? {
            switch paymentMethodType {
            case .card:
                return form.getTextFieldElement("Name on card")
            case .AUBECSDebit:
                return form.getTextFieldElement("Name on account")
            default:
                return form.getTextFieldElement("Full name")
            }
        }

        func getState(from form: PaymentMethodElement) -> TextOrDropdownElement? {
            let label = addressSpec.stateNameType.localizedLabel // e.g. "State", "Province"
            // Most countries use a text field for state but some (e.g. US) use a dropdown
            return form.getTextFieldElement(label) ?? form.getDropdownFieldElement(label)
        }

        // When set to .never, should not show any billing fields
        var noFieldsConfig = PaymentSheet.Configuration()
        noFieldsConfig.billingDetailsCollectionConfiguration.name = .never
        noFieldsConfig.billingDetailsCollectionConfiguration.email = .never
        noFieldsConfig.billingDetailsCollectionConfiguration.phone = .never
        noFieldsConfig.billingDetailsCollectionConfiguration.address = .never
        var form = PaymentSheetFormFactory(intent: ._testPaymentIntent(paymentMethodTypes: [paymentMethodType]), elementsSession: .emptyElementsSession, configuration: .paymentElement(noFieldsConfig, customerProvider: CustomerProvider(customer: noFieldsConfig.customer)), paymentMethod: .stripe(paymentMethodType)).make()

        XCTAssertNil(getName(from: form))
        XCTAssertNil(form.getTextFieldElement("Email"))
        XCTAssertNil(form.getPhoneNumberElement())
        XCTAssertNil(form.getTextFieldElement("Address line 1"))
        XCTAssertNil(form.getTextFieldElement("Address line 2"))
        XCTAssertNil(form.getTextFieldElement(addressSpec.cityNameType.localizedLabel))
        XCTAssertNil(getState(from: form))
        // Wero's country dropdown is a required payment method field (selects which country's banking system to redirect to),
        // not a billing detail, so it's always shown regardless of billing details collection configuration.
        if paymentMethodType != .wero {
            XCTAssertNil(form.getDropdownFieldElement("Country or region"))
        }
        XCTAssertNil(form.getTextFieldElement(addressSpec.zipNameType.localizedLabel))

        // When set to .always, should show all billing fields
        var allFieldsConfig = PaymentSheet.Configuration()
        allFieldsConfig.billingDetailsCollectionConfiguration.name = .always
        allFieldsConfig.billingDetailsCollectionConfiguration.email = .always
        allFieldsConfig.billingDetailsCollectionConfiguration.phone = .always
        allFieldsConfig.billingDetailsCollectionConfiguration.address = .full
        allFieldsConfig.defaultBillingDetails = PaymentSheet.BillingDetails(
            address: PaymentSheet.Address(
                city: "South San Francisco",
                country: "US",
                line1: "354 Oyster Point Blvd",
                postalCode: "94080",
                state: "CA"
            )
        )
        form = PaymentSheetFormFactory(intent: ._testPaymentIntent(paymentMethodTypes: [paymentMethodType]), elementsSession: .emptyElementsSession, configuration: .paymentElement(allFieldsConfig, customerProvider: CustomerProvider(customer: allFieldsConfig.customer)), paymentMethod: .stripe(paymentMethodType)).make()
        XCTAssertNotNil(getName(from: form))
        XCTAssertNotNil(form.getTextFieldElement("Email"))
        XCTAssertNotNil(form.getPhoneNumberElement())
        XCTAssertNotNil(form.getTextFieldElement("Address line 1"))
        XCTAssertNotNil(form.getTextFieldElement("Address line 2"))
        XCTAssertNotNil(form.getTextFieldElement(addressSpec.cityNameType.localizedLabel))
        // Some countries don't have states/provinces
        if addressSpec.fieldOrdering.contains(.state) {
            XCTAssertNotNil(getState(from: form))
        }
        // These payment methods restrict billing addresses to one country, so there is no country selector.
        if ![.gcash, .touchNGo, .trueMoney].contains(paymentMethodType) {
            XCTAssertNotNil(form.getDropdownFieldElement("Country or region"))
        }
        XCTAssertNotNil(form.getTextFieldElement(addressSpec.zipNameType.localizedLabel))
    }

    func confirm(
        testIntent: TestIntent,
        configuration: PaymentElementConfiguration,
        elementsSession: STPElementsSession,
        paymentOption: PaymentOption,
        paymentHandler: STPPaymentHandler,
        analyticsHelper: PaymentSheetAnalyticsHelper,
        completion: @escaping (PaymentSheetResult, STPAnalyticsClient.DeferredIntentConfirmationType?) -> Void
    ) {
        guard case .checkout(let checkoutSession) = testIntent.intent else {
            PaymentSheet.confirm(
                configuration: configuration,
                customerProvider: CustomerProvider(customer: configuration.customer),
                authenticationContext: self,
                intent: testIntent.intent,
                elementsSession: elementsSession,
                paymentOption: paymentOption,
                paymentHandler: paymentHandler,
                analyticsHelper: analyticsHelper,
                completion: completion
            )
            return
        }

        let returnURL = configuration.returnURL!

        Task { @MainActor in
            let result: CheckoutElementsController.InternalConfirmResult
            switch paymentOption {
            case .new(let confirmParams):
                let parameters = CheckoutElementsController.PaymentMethodConfirmationParameters(
                    option: .new(confirmParams),
                    configuration: configuration,
                    returnURL: returnURL,
                    nativeSheetPresentation: nil,
                    confirmationChallenge: nil,
                    authenticationContext: self,
                    paymentHandler: paymentHandler,
                    attribution: .init(confirmingElement: .paymentElement, configuredElements: [.paymentElement])
                )
                let preconfirmResult = await CheckoutElementsController.handlePaymentMethodPreconfirmActions(
                    checkoutSession: checkoutSession,
                    parameters: parameters,
                    preconfirmIntegrationShape: .complete
                )
                switch preconfirmResult {
                case .succeeded(let intentConfirmParams):
                    let confirmRequestParameters = await CheckoutElementsController.makeConfirmationRequestParameters(
                        for: parameters,
                        checkoutSession: checkoutSession,
                        preconfirmedIntentParams: intentConfirmParams
                    )
                    result = await CheckoutElementsController.confirmCheckoutSession(
                        with: confirmRequestParameters,
                        apiClient: configuration.apiClient,
                        authenticationContext: self,
                        paymentHandler: paymentHandler,
                        poller: CompletedCheckoutSessionPoller()
                    )
                case .canceled:
                    result = .canceled()
                case .failed(let error):
                    result = .failed(error)
                }
            case .saved(let paymentMethod, let confirmParams):
                let parameters = CheckoutElementsController.PaymentMethodConfirmationParameters(
                    option: .saved(paymentMethod, confirmParams),
                    configuration: configuration,
                    returnURL: returnURL,
                    nativeSheetPresentation: nil,
                    confirmationChallenge: nil,
                    authenticationContext: self,
                    paymentHandler: paymentHandler,
                    attribution: .init(confirmingElement: .paymentElement, configuredElements: [.paymentElement])
                )
                let preconfirmResult = await CheckoutElementsController.handlePaymentMethodPreconfirmActions(
                    checkoutSession: checkoutSession,
                    parameters: parameters,
                    preconfirmIntegrationShape: .complete
                )
                switch preconfirmResult {
                case .succeeded(let intentConfirmParams):
                    let confirmRequestParameters = await CheckoutElementsController.makeConfirmationRequestParameters(
                        for: parameters,
                        checkoutSession: checkoutSession,
                        preconfirmedIntentParams: intentConfirmParams
                    )
                    result = await CheckoutElementsController.confirmCheckoutSession(
                        with: confirmRequestParameters,
                        apiClient: configuration.apiClient,
                        authenticationContext: self,
                        paymentHandler: paymentHandler,
                        poller: CompletedCheckoutSessionPoller()
                    )
                case .canceled:
                    result = .canceled()
                case .failed(let error):
                    result = .failed(error)
                }
            case .link(let confirmOption):
                let parameters = CheckoutElementsController.LinkConfirmationParameters(
                    confirmOption: confirmOption,
                    canContinueWithoutLink: true,
                    configuration: configuration,
                    returnURL: returnURL,
                    nativeSheetPresentation: nil,
                    confirmationChallenge: nil,
                    analyticsHelper: analyticsHelper,
                    authenticationContext: self,
                    paymentHandler: paymentHandler,
                    attribution: .init(confirmingElement: .paymentElement, configuredElements: [.paymentElement])
                )
                result = await CheckoutElementsController.confirmLink(
                    checkoutSession: checkoutSession,
                    parameters: parameters
                )
            case .applePay, .external:
                completion(.failed(error: PaymentSheetError.confirmingWithInvalidPaymentOption), nil)
                return
            }
            completion(result.paymentSheetResult, nil)
        }
    }
}

extension PaymentSheetLPMConfirmFlowTests: PaymentSheetAuthenticationContext {
    func authenticationPresentingViewController() -> UIViewController {
        return window.rootViewController!
    }

    func present(_ authenticationViewController: UIViewController, completion: @escaping () -> Void) {
        // no-op
    }

    func dismiss(_ authenticationViewController: UIViewController, completion: (() -> Void)?) {
        completion?()
    }

    func presentPollingVCForAction(action: STPPaymentHandlerActionParams, type: STPPaymentMethodType, safariViewController: SFSafariViewController?) {
        // Simulate that the intent transitioned to succeeded
        // If we don't update the status to succeeded, completing the action with .succeeded may fail due to invalid state
        if let action = action as? STPPaymentHandlerPaymentIntentActionParams {
            action.paymentIntent = STPFixtures.paymentIntent(paymentMethodTypes: [type.identifier], status: .succeeded)
        } else if let action = action as? STPPaymentHandlerSetupIntentActionParams {
            action.setupIntent = STPFixtures.setupIntent(paymentMethodTypes: [type.identifier], status: .succeeded)
        } else {
            XCTFail("Unexpected PaymentHandler action type: \(Swift.type(of: action))")
        }
        action.complete(with: .succeeded, error: nil)
    }
}

extension PaymentSheetLPMConfirmFlowTests: PaymentMethodFormViewControllerDelegate {
    nonisolated func didUpdate(_ viewController: StripePaymentSheet.PaymentMethodFormViewController) {
    }

    nonisolated func updateErrorLabel(for error: (any Error)?) {
    }
}

private class STPTestPKPaymentAuthorizationController: PKPaymentAuthorizationController {
    override func dismiss(completion: (() -> Void)? = nil) {
        completion?()
    }
}

// MARK: - IntentConfirmParams

extension PaymentSheetLPMConfirmFlowTests {
    func testIntentConfirmParamsEquatable_linkSignupInteraction() {
        // Given params with matching checkbox interaction history
        let lhs = IntentConfirmParams(type: .stripe(.card))
        let rhs = IntentConfirmParams(type: .stripe(.card))
        XCTAssertEqual(lhs, rhs)

        // When only one records customer interaction
        lhs.linkInlineSignupDidInteractWithSaveCheckbox = true

        // Then they differ until both record that interaction
        XCTAssertNotEqual(lhs, rhs)
        rhs.linkInlineSignupDidInteractWithSaveCheckbox = true
        XCTAssertEqual(lhs, rhs)
    }

    func testIntentConfirmParamsEquatable() {
        let lhs = IntentConfirmParams(type: .stripe(.card))
        let rhs = IntentConfirmParams(type: .stripe(.card))
        // When lhs has an obscure difference w/ rhs...
        lhs.confirmPaymentMethodOptions.setSetupFutureUsageIfNecessary(true, paymentMethodType: .card, customerProvider: CustomerProvider(customer: .init(id: "", ephemeralKeySecret: "")))
        // ...they should not be equal
        XCTAssertNotEqual(lhs, rhs)
    }
}

extension IntentConfirmParams: Equatable {
    static public func == (lhs: StripePaymentSheet.IntentConfirmParams, rhs: StripePaymentSheet.IntentConfirmParams) -> Bool {
        // Hack to compare `paymentMethodParams` objects; consider them equal if their serialized versions are the same
        let lhsPaymentMethodParams = URLEncoder.queryString(from: STPFormEncoder.dictionary(forObject: lhs.paymentMethodParams))
        let rhsPaymentMethodParams = URLEncoder.queryString(from: STPFormEncoder.dictionary(forObject: rhs.paymentMethodParams))
        if lhsPaymentMethodParams != rhsPaymentMethodParams {
            print("Params not equal: \(lhsPaymentMethodParams) vs \(rhsPaymentMethodParams)")
            return false
        }
        if lhs.paymentMethodType != rhs.paymentMethodType {
            print("Payment method types not equal: \(lhs.paymentMethodType) vs \(rhs.paymentMethodType)")
            return false
        }

        let lhsConfirmPaymentMethodOptions = URLEncoder.queryString(from: STPFormEncoder.dictionary(forObject: lhs.confirmPaymentMethodOptions))
        let rhsConfirmPaymentMethodOptions = URLEncoder.queryString(from: STPFormEncoder.dictionary(forObject: rhs.confirmPaymentMethodOptions))
        if lhsConfirmPaymentMethodOptions != rhsConfirmPaymentMethodOptions {
            print("Confirm payment method options not equal: \(lhs.confirmPaymentMethodOptions) vs \(rhs.confirmPaymentMethodOptions)")
            return false
        }

        if lhs.saveForFutureUseCheckboxState != rhs.saveForFutureUseCheckboxState {
            print("Save for future use checkbox states not equal: \(lhs.saveForFutureUseCheckboxState) vs \(rhs.saveForFutureUseCheckboxState)")
            return false
        }

        if lhs.didDisplayMandate != rhs.didDisplayMandate {
            print("Did display mandate states not equal: \(lhs.didDisplayMandate) vs \(rhs.didDisplayMandate)")
            return false
        }

        if lhs.linkInlineSignupCheckboxState != rhs.linkInlineSignupCheckboxState {
            print("Link inline signup checkbox states not equal: \(lhs.linkInlineSignupCheckboxState) vs \(rhs.linkInlineSignupCheckboxState)")
            return false
        }

        if lhs.linkInlineSignupDidInteractWithSaveCheckbox != rhs.linkInlineSignupDidInteractWithSaveCheckbox {
            print("Link inline signup checkbox interaction states not equal: \(lhs.linkInlineSignupDidInteractWithSaveCheckbox) vs \(rhs.linkInlineSignupDidInteractWithSaveCheckbox)")
            return false
        }

        if lhs.financialConnectionsLinkedBank != rhs.financialConnectionsLinkedBank {
            print("Financial connections linked banks not equal: \(lhs.financialConnectionsLinkedBank.debugDescription) vs \(rhs.financialConnectionsLinkedBank.debugDescription)")
            return false
        }

        if lhs.instantDebitsLinkedBank != rhs.instantDebitsLinkedBank {
            print("Instant debits linked banks not equal: \(lhs.instantDebitsLinkedBank.debugDescription) vs \(rhs.instantDebitsLinkedBank.debugDescription)")
            return false
        }

        // Sanity check to make sure when we add new properties, we check them here
        let mirror = Mirror(reflecting: lhs)
        let propertyCount = mirror.children.count
        XCTAssertEqual(propertyCount, 10)

        return true
    }
}
