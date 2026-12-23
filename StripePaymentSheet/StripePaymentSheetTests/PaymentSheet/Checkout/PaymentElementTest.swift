//
//  PaymentElementTest.swift
//  StripePaymentSheetTests
//
//  Created by Yuki Tokuhiro on 7/15/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(AppearanceAPIAdditionsPreview) @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import XCTest

@MainActor
final class PaymentElementTest: XCTestCase {

    override func setUp() {
        super.setUp()
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
    }

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        super.tearDown()
    }

    func testLinkPreselectionTreatmentSetsInitialCheckoutPaymentOption() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given Checkout has no higher-priority selection and a Link treatment assignment
        let checkout = try await makeLinkPreselectionCheckout(assignment: "treatment")

        // Then the merchant receives Link before presenting or interacting with either UI
        let element = checkout.getPaymentElement()
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "link")
        XCTAssertEqual(checkout.session.paymentOption?.label, "Link")
        XCTAssertEqual(element.paymentSheetFlowController.paymentOption?.paymentMethodType, "link")
        XCTAssertEqual(element.embeddedPaymentElement.paymentOption?.paymentMethodType, "link")
        XCTAssertTrue(element.paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertTrue(element.embeddedPaymentElement.loadResult.preselectLink)
        XCTAssertNil(CustomerPaymentOption.localDefaultPaymentMethod(for: nil))
    }

    func testLinkPreselectionControlLeavesCheckoutUnselected() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given the same eligible Checkout in the control group
        let checkout = try await makeLinkPreselectionCheckout(assignment: "control")

        // Then neither presentation nor the merchant receives an initial selection
        let element = checkout.getPaymentElement()
        XCTAssertNil(checkout.session.paymentOption)
        XCTAssertNil(element.paymentSheetFlowController.paymentOption)
        XCTAssertNil(element.embeddedPaymentElement.paymentOption)
        XCTAssertFalse(element.paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertFalse(element.embeddedPaymentElement.loadResult.preselectLink)
    }

    func testLinkPreselectionControlDoesNotLogExposureOnUpdate() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given an eligible control session that has logged its initial exposure
        let analyticsClient = MockAnalyticsClientV2()
        let checkout = try await makeLinkPreselectionCheckout(assignment: "control", analyticsClientV2: analyticsClient)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.filter {
            $0["experiment_retrieved"] as? String == "ocs_mobile_preselect_link"
        }.count, 1)

        // When Checkout refreshes without a selected payment option
        try await checkout.runServerUpdate { }

        // Then the update does not log another exposure or preselect Link
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.filter {
            $0["experiment_retrieved"] as? String == "ocs_mobile_preselect_link"
        }.count, 1)
        XCTAssertNil(checkout.session.paymentOption)
        XCTAssertFalse(checkout.getPaymentElement().paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertFalse(checkout.getPaymentElement().embeddedPaymentElement.loadResult.preselectLink)
    }

    func testCheckoutUpdateDoesNotEnterLinkPreselectionExperiment() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given a treatment session that does not initially support Link
        let analyticsClient = MockAnalyticsClientV2()
        let checkout = try await makeLinkPreselectionCheckout(
            assignment: "treatment",
            paymentMethodTypes: ["card"],
            analyticsClientV2: analyticsClient
        )
        XCTAssertNil(checkout.session.paymentOption)
        var json = Self.openSessionJSON(paymentMethodTypes: ["card", "link"])
        json["experiments_data"] = [
            "arb_id": "arb_checkout",
            "experiment_assignments": ["ocs_mobile_preselect_link": "treatment"],
        ]
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: checkout.session.id,
            requestRecorder: CheckoutSessionRequestRecorder(),
            sessionJSON: { json }
        )

        // When an update makes Link available
        try await checkout.runServerUpdate { }

        // Then neither presentation applies the experiment, and no exposure is logged
        let element = checkout.getPaymentElement()
        XCTAssertTrue(PaymentSheet.shouldShowLinkButton(elementsSession: checkout.session.elementsSession, configuration: element.paymentSheetFlowController.configuration))
        XCTAssertFalse(element.paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertFalse(element.embeddedPaymentElement.loadResult.preselectLink)
        XCTAssertNil(checkout.session.paymentOption)
        XCTAssertFalse(analyticsClient.loggedAnalyticsPayloads.contains {
            $0["experiment_retrieved"] as? String == "ocs_mobile_preselect_link"
        })
    }

    func testLinkPreselectionPreservesCheckoutSelectionDuringUpdate() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given treatment Checkout with a customer-selected payment method
        let checkout = try await makeLinkPreselectionCheckout(assignment: "treatment", paymentMethodTypes: ["card", "link", "paynow"], currency: "sgd")
        let element = checkout.getPaymentElement()
        let row = try XCTUnwrap(element.embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first {
            $0.type == .new(paymentMethodType: .stripe(.paynow))
        })
        element.embeddedPaymentElement.embeddedPaymentMethodsView.didTap(rowButton: row)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")

        // When Checkout refreshes the same eligible session
        try await checkout.runServerUpdate { }

        // Then the fallback is not reapplied over the customer's selection
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
        XCTAssertFalse(element.paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertFalse(element.embeddedPaymentElement.loadResult.preselectLink)
    }

    func testHorizontalLinkPreselectionSurvivesCheckoutUpdate() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = nil
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given Checkout initially selected Link in a horizontal Payment Element
        let checkout = try await makeLinkPreselectionCheckout(assignment: "treatment", layout: .horizontal)
        let element = checkout.getPaymentElement()
        XCTAssertEqual(element.paymentSheetFlowController.paymentOption?.paymentMethodType, "link")

        // When Checkout refreshes without reapplying the initial fallback
        try await checkout.runServerUpdate { }

        // Then both presentations retain the existing Link selection
        XCTAssertFalse(element.paymentSheetFlowController.viewController.loadResult.preselectLink)
        XCTAssertEqual(element.paymentSheetFlowController.paymentOption?.paymentMethodType, "link")
        XCTAssertEqual(element.embeddedPaymentElement.paymentOption?.paymentMethodType, "link")
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "link")
        XCTAssertNil(CustomerPaymentOption.localDefaultPaymentMethod(for: nil))
    }

    func testLinkPreselectionExposureUsesLookedUpAccount() async throws {
        let previousAccount = LinkAccountContext.shared.account
        let previousNativeLinkOverride = PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride
        LinkAccountContext.shared.account = nil
        PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = true
        defer {
            LinkAccountContext.shared.account = previousAccount
            PaymentSheet.LinkFeatureFlags.nativeLinkEnabledOverride = previousNativeLinkOverride
        }
        // Given a returning Link customer who has not been looked up yet
        let analyticsClient = MockAnalyticsClientV2()

        // When Checkout loads the account and evaluates preselection
        _ = try await makeLinkPreselectionCheckout(
            assignment: "treatment",
            email: "test@example.com",
            analyticsClientV2: analyticsClient
        )

        // Then exposure reflects the resolved account instead of the empty initial context
        XCTAssertEqual(LinkAccountContext.shared.account?.sessionState, .requiresVerification)
        let exposures = analyticsClient.loggedAnalyticsPayloads.filter {
            $0["experiment_retrieved"] as? String == "ocs_mobile_preselect_link"
        }
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposures.first?["dimensions-link_login_state"] as? String, "needs_verification")
        XCTAssertEqual(exposures.first?["dimensions-in_app_elements_integration_type"] as? String, "checkoutelements")
    }

    func testLinkPreselectionExposureIgnoresPreviousAccount() async throws {
        let previousAccount = LinkAccountContext.shared.account
        LinkAccountContext.shared.account = LinkStubs.account()
        defer { LinkAccountContext.shared.account = previousAccount }
        // Given an account remains from another checkout, but the new checkout has no email
        let analyticsClient = MockAnalyticsClientV2()

        // When Checkout resolves the new account context
        _ = try await makeLinkPreselectionCheckout(assignment: "treatment", analyticsClientV2: analyticsClient)

        // Then the stale account is not used to classify the exposure
        XCTAssertNil(LinkAccountContext.shared.account)
        let exposures = analyticsClient.loggedAnalyticsPayloads.filter {
            $0["experiment_retrieved"] as? String == "ocs_mobile_preselect_link"
        }
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposures.first?["dimensions-link_login_state"] as? String, "logged_out")
    }

    private func makeLinkPreselectionCheckout(
        assignment: String,
        paymentMethodTypes: [String] = ["card", "link"],
        currency: String = "usd",
        layout: PaymentElement.PaymentMethodLayout = .automatic,
        email: String? = nil,
        analyticsClientV2: AnalyticsClientV2Protocol? = nil
    ) async throws -> CheckoutElementsController {
        var json = Self.openSessionJSON(paymentMethodTypes: paymentMethodTypes)
        json["presentment_currency"] = currency
        json["integration_currency"] = currency
        json["items"] = CheckoutTestHelpers.makeOneTimePriceCheckoutItems(currency: currency)
        json["customer_email"] = email
        json["experiments_data"] = [
            "arb_id": "arb_checkout",
            "experiment_assignments": ["ocs_mobile_preselect_link": assignment],
        ]
        let response = try CheckoutClientAPIResponse.decode(fromAPIResponse: json)
        var configuration = CheckoutTestHelpers.makeConfiguration(apiResponse: response)
        configuration.paymentElement?.paymentMethodLayout = layout
        if let analyticsClientV2 {
            return try await CheckoutElementsController(
                configuration: configuration,
                experimentAnalyticsHelper: ExperimentAnalyticsHelper(integrationShape: .checkoutElements, analyticsClientV2: analyticsClientV2)
            )
        }
        return try await CheckoutElementsController(configuration: configuration)
    }

    func testConfigurationSetsCheckoutDefaultBillingDetails() async throws {
        // Given Checkout billing defaults
        var checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        checkoutConfiguration.defaults.email = "test@example.com"
        checkoutConfiguration.defaults.phone = "+15555550123"
        var billingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        billingDetails.name = "Jane Doe"
        billingDetails.address = .init(
            country: "US",
            line1: "123 Main St",
            line2: "Apt 4",
            city: "San Francisco",
            state: "CA",
            postalCode: "94105"
        )
        checkoutConfiguration.defaults.billingDetails = billingDetails

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(configuration: checkoutConfiguration)
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetConfiguration = paymentElement.paymentSheetFlowController.configuration
        let embeddedConfiguration = paymentElement.embeddedPaymentElement.configuration

        // Then both configurations receive the Checkout defaults for prefill
        XCTAssertEqual(checkout.configuration.returnURL, "stripe-ios-test://checkout-return")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.email, "test@example.com")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.phone, "+15555550123")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.name, "Jane Doe")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.country, "US")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.line1, "123 Main St")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.line2, "Apt 4")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.city, "San Francisco")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.state, "CA")
        XCTAssertEqual(paymentSheetConfiguration.defaultBillingDetails.address.postalCode, "94105")
        XCTAssertEqual(checkout.session.email, "test@example.com")

        XCTAssertEqual(embeddedConfiguration.defaultBillingDetails, paymentSheetConfiguration.defaultBillingDetails)
    }

    func testUpdateEmailUpdatesPaymentElementPrefill() async throws {
        // Given Checkout with Payment Element
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration()
        )

        // When the Checkout email is updated
        try await checkout.updateEmail("updated@example.com")
        let paymentElement = checkout.getPaymentElement()

        // Then both Payment Element presentations receive the updated email for prefill
        XCTAssertEqual(
            paymentElement.paymentSheetFlowController.configuration.defaultBillingDetails.email,
            "updated@example.com"
        )
        XCTAssertEqual(
            paymentElement.embeddedPaymentElement.configuration.defaultBillingDetails.email,
            "updated@example.com"
        )
    }

    func testServerUpdatePreservesEmbeddedSelectionAndRefreshesBothPresentations() async throws {
        // Given a loaded Checkout with PayNow selected in Embedded
        let analyticsClient = STPAnalyticsClient.sharedClient
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = [] }
        var configuration = PaymentElement.Configuration()
        configuration.paymentMethodLayout = .horizontal
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card", "paynow"]),
            paymentElementConfiguration: configuration
        ))
        let element = checkout.getPaymentElement()
        let embedded = element.embeddedPaymentElement
        let flowController = element.paymentSheetFlowController
        let row = try XCTUnwrap(embedded.embeddedPaymentMethodsView.rowButtons.first {
            $0.type == .new(paymentMethodType: .stripe(.paynow))
        })
        embedded.embeddedPaymentMethodsView.didTap(rowButton: row)
        var json = Self.openSessionJSON(paymentMethodTypes: ["card", "paynow"])
        json["presentment_currency"] = "sgd"
        json["integration_currency"] = "sgd"
        json["items"] = CheckoutTestHelpers.makeOneTimePriceCheckoutItems(currency: "sgd", unitAmount: 2500)
        json["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(subtotal: 2500)
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: checkout.session.id,
            requestRecorder: CheckoutSessionRequestRecorder(),
            sessionJSON: { json }
        )

        // When the merchant refreshes Checkout after changing amount and currency on the server
        try await checkout.runServerUpdate { }

        // Then both UIs and their analytics context reflect the response, retaining Embedded's selection
        XCTAssertEqual(flowController.intent.amount, 2500)
        XCTAssertEqual(embedded.intent.amount, 2500)
        XCTAssertEqual(flowController.intent.currency?.lowercased(), "sgd")
        XCTAssertEqual(embedded.intent.currency?.lowercased(), "sgd")
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
        XCTAssertEqual(flowController.analyticsHelper.intent?.amount, 2500)
        XCTAssertEqual(embedded.analyticsHelper.intent?.amount, 2500)
        XCTAssertEqual(flowController.viewController.loadResult.paymentMethodOrientation, .horizontal)
        XCTAssertEqual(embedded.loadResult.paymentMethodOrientation, .vertical)
        XCTAssertEqual(flowController.analyticsHelper.paymentMethodOrientation, .horizontal)
        XCTAssertEqual(embedded.analyticsHelper.paymentMethodOrientation, .vertical)

        // Initial loading and updates don't emit standalone PaymentSheet load/update events
        let excludedEvents: Set<String> = [
            STPAnalyticEvent.paymentSheetLoadStarted.rawValue,
            STPAnalyticEvent.paymentSheetLoadSucceeded.rawValue,
            STPAnalyticEvent.paymentSheetLoadFailed.rawValue,
            STPAnalyticEvent.mcUpdateStartedEmbedded.rawValue,
            STPAnalyticEvent.mcUpdateFinishedEmbedded.rawValue,
        ]
        let events = analyticsClient._testLogHistory.compactMap { $0["event"] as? String }
        XCTAssertTrue(excludedEvents.isDisjoint(with: events), "Unexpected load/update events: \(events)")
    }

    func testPromotionCodeUpdateDoesNotLookUpLink() async throws {
        // Given Link is enabled and an unverified account is already loaded
        var json = Self.openSessionJSON(paymentMethodTypes: ["card", "link"])
        json["customer_email"] = "customer@example.com"
        let response = try CheckoutClientAPIResponse.decode(fromAPIResponse: json)
        let previousAccount = LinkAccountContext.shared.account
        defer { LinkAccountContext.shared.account = previousAccount }
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: response))
        let element = checkout.getPaymentElement()
        XCTAssertTrue(PaymentSheet.isLinkEnabled(
            elementsSession: checkout.session.elementsSession,
            configuration: element.paymentSheetFlowController.configuration
        ))
        let account = PaymentSheetLinkAccount(
            email: "customer@example.com",
            session: nil,
            publishableKey: nil,
            displayablePaymentDetails: nil,
            apiClient: checkout.apiClient,
            useMobileEndpoints: false,
            canSyncAttestationState: false
        )
        LinkAccountContext.shared.account = account
        let lookup = expectation(description: "Session update does not look up Link")
        lookup.isInverted = true
        HTTPStubs.stubRequests(passingTest: { $0.url?.path == "/v1/consumers/sessions/lookup" }) { _ in
            lookup.fulfill()
            return HTTPStubsResponse(data: Data(), statusCode: 500, headers: nil)
        }

        // When a normal Checkout mutation updates the session
        try await checkout.applyPromotionCode("SAVE10")

        // Then the account is retained and no lookup is scheduled in the background either
        await fulfillment(of: [lookup], timeout: 0.2)
        XCTAssertEqual(LinkAccountContext.shared.account?.email, account.email)
    }

    func testConfigurationSetsCheckoutMerchantDisplayName() async throws {
        // Given Checkout merchant display name
        var checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        checkoutConfiguration.merchantDisplayName = "Configured Merchant"
        checkoutConfiguration.userInterfaceStyle = .alwaysDark

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card"], businessName: "Dashboard Merchant"),
                configuration: checkoutConfiguration
            )
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetConfiguration = paymentElement.paymentSheetFlowController.configuration
        let embeddedConfiguration = paymentElement.embeddedPaymentElement.configuration

        // Then both configurations use the configured merchant display name
        XCTAssertEqual(paymentSheetConfiguration.merchantDisplayName, "Configured Merchant")
        XCTAssertEqual(embeddedConfiguration.merchantDisplayName, "Configured Merchant")
        XCTAssertEqual(paymentSheetConfiguration.style, .alwaysDark)
        XCTAssertEqual(embeddedConfiguration.style, .alwaysDark)
    }

    func testConfigurationDefaultsMerchantDisplayNameToCheckoutSessionBusinessName() async throws {
        // Given Checkout Session business name
        let checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")

        // When Checkout creates PaymentElement without an explicit merchant display name
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card"], businessName: "Dashboard Merchant"),
                configuration: checkoutConfiguration
            )
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetConfiguration = paymentElement.paymentSheetFlowController.configuration
        let embeddedConfiguration = paymentElement.embeddedPaymentElement.configuration

        // Then both configurations use the Checkout Session business name
        XCTAssertEqual(paymentSheetConfiguration.merchantDisplayName, "Dashboard Merchant")
        XCTAssertEqual(embeddedConfiguration.merchantDisplayName, "Dashboard Merchant")
    }

    func testConfigurationSetsApplePayFromCheckoutSessionMerchantCountry() async throws {
        // Given Apple Pay configured for a Checkout Session with a non-US merchant country
        var checkoutConfiguration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.applePayConfiguration = PaymentElement.Configuration.ApplePayConfiguration(
            buttonType: .donate
        )
        checkoutConfiguration.paymentElement = paymentElementConfiguration
        checkoutConfiguration.applePayMerchantId = "merchant.com.example"
        var sessionJSON = Self.openSessionJSON(paymentMethodTypes: ["card"])
        sessionJSON["merchant_info"] = ["country": "GB"]

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON),
                configuration: checkoutConfiguration
            )
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetApplePay = try XCTUnwrap(paymentElement.paymentSheetFlowController.configuration.applePay)
        let embeddedApplePay = try XCTUnwrap(paymentElement.embeddedPaymentElement.configuration.applePay)

        // Then both presentations use the merchant-provided settings and server-provided country
        XCTAssertEqual(paymentSheetApplePay.merchantId, "merchant.com.example")
        XCTAssertEqual(paymentSheetApplePay.buttonType, .donate)
        XCTAssertEqual(paymentSheetApplePay.merchantCountryCode, "GB")
        XCTAssertEqual(embeddedApplePay.merchantId, "merchant.com.example")
        XCTAssertEqual(embeddedApplePay.buttonType, .donate)
        XCTAssertEqual(embeddedApplePay.merchantCountryCode, "GB")
        XCTAssertEqual(paymentElement.paymentSheetFlowController.paymentOption?.paymentMethodType, "apple_pay")
        XCTAssertEqual(paymentElement.embeddedPaymentElement.paymentOption?.paymentMethodType, "apple_pay")
    }

    func testApplePayHiddenInPaymentElementWhenDisplayIsNever() async throws {
        // Given a shared Apple Pay merchant ID, but Payment Element opts out via display = .never
        var checkoutConfiguration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.applePayConfiguration = PaymentElement.Configuration.ApplePayConfiguration(display: .never)
        checkoutConfiguration.paymentElement = paymentElementConfiguration
        checkoutConfiguration.applePayMerchantId = "merchant.com.example"

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card"]),
                configuration: checkoutConfiguration
            )
        )
        let paymentElement = checkout.getPaymentElement()

        // Then neither presentation configures Apple Pay
        XCTAssertNil(paymentElement.paymentSheetFlowController.configuration.applePay)
        XCTAssertNil(paymentElement.embeddedPaymentElement.configuration.applePay)
    }

    func testConfigurationAllowsAllCheckoutPaymentMethodRequirements() async throws {
        // Given a Checkout configuration
        let checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(configuration: checkoutConfiguration)
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetConfiguration = paymentElement.paymentSheetFlowController.configuration
        let embeddedConfiguration = paymentElement.embeddedPaymentElement.configuration

        // Then both presentations allow payment methods supported by Checkout
        XCTAssertTrue(paymentSheetConfiguration.allowsDelayedPaymentMethods)
        XCTAssertTrue(embeddedConfiguration.allowsDelayedPaymentMethods)
    }

    func testConfigurationSetsCheckoutDefaultShippingDetails() async throws {
        // Given Checkout shipping defaults
        var checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        var shippingDetails = CheckoutElementsController.Configuration.Defaults.ShippingDetails()
        shippingDetails.name = "Jane Doe"
        shippingDetails.address = .init(
            country: "US",
            line1: "123 Main St",
            line2: "Apt 4",
            city: "San Francisco",
            state: "CA",
            postalCode: "94105"
        )
        checkoutConfiguration.defaults.shippingDetails = shippingDetails

        // When Checkout creates PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(configuration: checkoutConfiguration)
        )
        let paymentElement = checkout.getPaymentElement()
        let paymentSheetShipping = paymentElement.paymentSheetFlowController.configuration.shippingDetails()
        let embeddedShipping = paymentElement.embeddedPaymentElement.configuration.shippingDetails()

        // Then both configurations receive the same default shipping details
        XCTAssertEqual(paymentSheetShipping?.name, "Jane Doe")
        XCTAssertEqual(paymentSheetShipping?.address.country, "US")
        XCTAssertEqual(paymentSheetShipping?.address.line1, "123 Main St")
        XCTAssertEqual(paymentSheetShipping?.address.line2, "Apt 4")
        XCTAssertEqual(paymentSheetShipping?.address.city, "San Francisco")
        XCTAssertEqual(paymentSheetShipping?.address.state, "CA")
        XCTAssertEqual(paymentSheetShipping?.address.postalCode, "94105")

        XCTAssertEqual(embeddedShipping?.name, paymentSheetShipping?.name)
        XCTAssertEqual(embeddedShipping?.address.country, paymentSheetShipping?.address.country)
        XCTAssertEqual(embeddedShipping?.address.line1, paymentSheetShipping?.address.line1)
        XCTAssertEqual(embeddedShipping?.address.line2, paymentSheetShipping?.address.line2)
        XCTAssertEqual(embeddedShipping?.address.city, paymentSheetShipping?.address.city)
        XCTAssertEqual(embeddedShipping?.address.state, paymentSheetShipping?.address.state)
        XCTAssertEqual(embeddedShipping?.address.postalCode, paymentSheetShipping?.address.postalCode)
    }

    func testConfigurationSetsFullBillingAddressCollectionWhenCheckoutRequiresBillingAddress() async throws {
        // Given automatic billing address collection in PaymentElement
        let checkoutConfiguration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        let session = CheckoutTestHelpers.makeOpenSession(billingAddressCollection: "required")

        // When Checkout requires billing address collection
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: session,
                configuration: checkoutConfiguration
            )
        )
        let paymentElement = checkout.getPaymentElement()

        // Then both configurations collect full billing address
        XCTAssertEqual(paymentElement.paymentSheetFlowController.configuration.billingDetailsCollectionConfiguration.address, .full)
        XCTAssertEqual(paymentElement.embeddedPaymentElement.configuration.billingDetailsCollectionConfiguration.address, .full)
    }

    func testConfigurationUsesAutomaticBillingAddressCollectionWhenCheckoutBillingAddressCollectionIsAutomatic() async throws {
        // Given a Checkout Session with automatic billing address collection
        let session = CheckoutTestHelpers.makeOpenSession(billingAddressCollection: "auto")

        // When Checkout loads its PaymentElement
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: session)
        )
        let paymentElement = checkout.getPaymentElement()

        // Then both configurations use automatic billing address collection
        XCTAssertEqual(paymentElement.paymentSheetFlowController.configuration.billingDetailsCollectionConfiguration.address, .automatic)
        XCTAssertEqual(paymentElement.embeddedPaymentElement.configuration.billingDetailsCollectionConfiguration.address, .automatic)
    }

    func testInitialSavedPaymentOptionUpdatesCheckoutBillingTaxRegion() async throws {
        // Given a Checkout Session with automatic tax sourced from billing and a saved card...
        let (configuration, requestRecorder) = try stubAutomaticTaxSavedCardCheckout()

        // When Checkout loads its PaymentElement...
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Then the saved card's billing address is used to update the tax region...
        let requests = requestRecorder.requests
        XCTAssertEqual(requests.map(\.kind), [.initSession, .updateSession])
        let updateRequest = try XCTUnwrap(requests.first { $0.kind == .updateSession })
        XCTAssertEqual(updateRequest.params["tax_region[country]"], "US")
        XCTAssertEqual(updateRequest.params["tax_region[line1]"], "354 Oyster Point Blvd")
        XCTAssertEqual(updateRequest.params["tax_region[city]"], "South San Francisco")
        XCTAssertEqual(updateRequest.params["tax_region[state]"], "CA")
        XCTAssertEqual(updateRequest.params["tax_region[postal_code]"], "94080")

        // ...and the saved card remains selected after PaymentElement refreshes.
        XCTAssertEqual(checkout.session.paymentOption?.label, "Visa")
        XCTAssertEqual(checkout.session.paymentOption?.sublabel, "•••• 4242")
        let billingDetails = try XCTUnwrap(checkout.session.paymentOption?.billingDetails)
        XCTAssertEqual(billingDetails.name, "Jenny Rosen")
        XCTAssertEqual(billingDetails.email, "jenny.rosen@example.com")
        XCTAssertEqual(billingDetails.phone, "+15555555555")
        XCTAssertEqual(billingDetails.address?.country, "US")
        XCTAssertEqual(billingDetails.address?.line1, "354 Oyster Point Blvd")
        XCTAssertEqual(billingDetails.address?.city, "South San Francisco")
        XCTAssertEqual(billingDetails.address?.state, "CA")
        XCTAssertEqual(billingDetails.address?.postalCode, "94080")
    }

    func testPaymentOptionLabelsForBothPresentations() {
        // Given new and saved payment options, including methods with no additional details
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = cardParams
        let bankConfirmParams = IntentConfirmParams(type: .instantDebits)
        bankConfirmParams.instantDebitsLinkedBank = InstantDebitsLinkedBank(
            paymentMethod: .init(id: "pm_1234"),
            bankName: "Stripe Bank",
            last4: "6789",
            linkMode: nil,
            incentiveEligible: false,
            linkAccountSessionId: "fcsess_"
        )
        let cases: [(PaymentSheet.PaymentOption, String, String?)] = [
            (.new(confirmParams: confirmParams), "Visa", "•••• 4242"),
            (.saved(paymentMethod: STPPaymentMethod._testCard(), confirmParams: nil), "Visa", "•••• 4242"),
            (.saved(paymentMethod: STPPaymentMethod._testUSBankAccount(), confirmParams: nil), "STRIPE TEST BANK", "••••6789"),
            (.saved(paymentMethod: STPPaymentMethod._testLink(displayName: "My Personal Card"), confirmParams: nil), "Link", "My Personal Card •••• 4242"),
            (.saved(paymentMethod: STPPaymentMethod._testCard(), confirmParams: bankConfirmParams), "Stripe Bank", "••••6789"),
            (.new(confirmParams: IntentConfirmParams(type: .stripe(.USBankAccount))), "US bank account", nil),
            (.link(option: .wallet(brand: .link)), "Link", nil),
            (.applePay, "Apple Pay", nil),
            (.new(confirmParams: IntentConfirmParams(type: .stripe(.payPal))), "PayPal", nil),
        ]

        for (paymentOption, label, sublabel) in cases {
            // When converting sheet and embedded selections to Checkout display data
            let sheetData = CheckoutElementsController.Session.PaymentOptionDisplayData(
                PaymentSheet.FlowController.PaymentOptionDisplayData(
                    paymentOption: paymentOption, currency: "usd", iconStyle: .filled
                )
            )
            let mandateText = NSAttributedString(string: "Mandate")
            let embeddedData = CheckoutElementsController.Session.PaymentOptionDisplayData(
                EmbeddedPaymentElement.PaymentOptionDisplayData(
                    paymentOption: paymentOption, mandateText: mandateText, currency: "usd", iconStyle: .filled
                )
            )

            // Then both presentations expose the primary label and optional details
            for displayData in [sheetData, embeddedData] {
                XCTAssertEqual(displayData.label, label)
                XCTAssertEqual(displayData.sublabel, sublabel)
            }
            XCTAssertNil(sheetData.mandateText)
            XCTAssertEqual(embeddedData.mandateText, mandateText)
        }
    }

    func testPaymentOptionLabelsUseResolvedLinkBrand() {
        // Given a saved Link card using Onelink branding
        let paymentMethod = STPPaymentMethod._testCard()
        paymentMethod.isLinkOrigin = true
        let paymentOption = PaymentSheet.PaymentOption.saved(paymentMethod: paymentMethod, confirmParams: nil)

        // When converting either Payment Element presentation to Checkout display data
        let sheetData = CheckoutElementsController.Session.PaymentOptionDisplayData(
            PaymentSheet.FlowController.PaymentOptionDisplayData(
                paymentOption: paymentOption, currency: "usd", iconStyle: .filled, linkBrand: .onelink
            )
        )
        let embeddedData = CheckoutElementsController.Session.PaymentOptionDisplayData(
            EmbeddedPaymentElement.PaymentOptionDisplayData(
                paymentOption: paymentOption, mandateText: nil, currency: "usd", iconStyle: .filled, linkBrand: .onelink
            )
        )

        // Then both presentations preserve the resolved brand and card details
        for displayData in [sheetData, embeddedData] {
            XCTAssertEqual(displayData.label, "Onelink")
            XCTAssertEqual(displayData.sublabel, "•••• 4242")
        }
    }

    func testFlowControllerPublishesSeparateLabelsToCheckout() async throws {
        // Given Checkout with a saved card selected
        let (configuration, _) = try stubAutomaticTaxSavedCardCheckout()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let paymentElement = checkout.getPaymentElement()
        XCTAssertFalse(paymentElement.paymentOptionSourceOfTruthIsFlowController)

        // When the customer closes the FlowController sheet, which publishes its selection
        presentAndContinue(paymentElement)

        // Then Checkout receives the separate labels from FlowController
        XCTAssertTrue(paymentElement.paymentOptionSourceOfTruthIsFlowController)
        XCTAssertEqual(checkout.session.paymentOption?.label, "Visa")
        XCTAssertEqual(checkout.session.paymentOption?.sublabel, "•••• 4242")
        XCTAssertEqual(paymentElement.paymentSheetFlowController.paymentOption?.label, "•••• 4242")
    }

    func testLinkAccountChangeKeepsEmbeddedSelection() async throws {
        // Given PayNow selected in Embedded, while the hidden FlowController has nothing selected
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card", "paynow"])
        ))
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        let row = try XCTUnwrap(embedded.embeddedPaymentMethodsView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.paynow)) })
        embedded.embeddedPaymentMethodsView.didTap(rowButton: row)

        // When the Link account changes (e.g. opening Link looks up the email), making FlowController republish on the next main queue turn
        let originalLinkAccount = LinkAccountContext.shared.account
        addTeardownBlock { @MainActor in LinkAccountContext.shared.account = originalLinkAccount }
        LinkAccountContext.shared.account = PaymentSheetLinkAccount._testValue(email: "patrick@example.com", isRegistered: false)
        let republished = expectation(description: "FlowController republished")
        DispatchQueue.main.async { republished.fulfill() }
        await fulfillment(of: [republished], timeout: 1)

        // Then Checkout keeps the Embedded selection
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
    }

    func testCancelingSheetKeepsEmbeddedSelection() async throws {
        // Given PayNow selected in Embedded
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card", "paynow"])
        ))
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        let row = try XCTUnwrap(embedded.embeddedPaymentMethodsView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.paynow)) })
        embedded.embeddedPaymentMethodsView.didTap(rowButton: row)

        // When the customer opens the FlowController sheet and cancels it
        let closed = expectation(description: "PaymentElement sheet closed")
        paymentElement.present(from: UIViewController()) { closed.fulfill() }
        let flowController = paymentElement.paymentSheetFlowController
        flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: true)
        await fulfillment(of: [closed], timeout: 2)

        // Then Checkout keeps the Embedded selection
        XCTAssertFalse(paymentElement.paymentOptionSourceOfTruthIsFlowController)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
    }

    func testEmbeddedPublishesChangesToLinkSublabel() async throws {
        // Given Checkout with a Link card selected
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        let account = PaymentSheetLinkAccount._testValue(email: "patrick@example.com", isRegistered: true)
        let paymentDetails = LinkStubs.paymentMethods()
        embedded._test_paymentOption = .link(option: .withPaymentDetails(
            brand: .link, account: account, paymentDetails: paymentDetails[LinkStubs.PaymentMethodIndices.card],
            confirmationExtras: nil, shippingAddress: nil
        ))
        embedded.informDelegateIfPaymentOptionUpdated()
        let previousSublabel = checkout.session.paymentOption?.sublabel
        XCTAssertEqual(embedded.paymentOption?.label, "Link")

        // When Link selects a bank account, the legacy label stays the same
        embedded._test_paymentOption = .link(option: .withPaymentDetails(
            brand: .link, account: account, paymentDetails: paymentDetails[LinkStubs.PaymentMethodIndices.bankAccount],
            confirmationExtras: nil, shippingAddress: nil
        ))
        XCTAssertEqual(embedded.paymentOption?.label, "Link")
        embedded.informDelegateIfPaymentOptionUpdated()

        // Then the changed sublabel still triggers an update to Checkout
        XCTAssertEqual(checkout.session.paymentOption?.label, "Link")
        XCTAssertEqual(checkout.session.paymentOption?.sublabel, "Patrick's bank •••• 1234")
        XCTAssertNotEqual(checkout.session.paymentOption?.sublabel, previousSublabel)
    }

    func testLinkSelectionSetsSessionShippingAddress() async throws {
        // Given Checkout with a session that requires a shipping address
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(apiResponse: CheckoutTestHelpers.makeOpenSession(allowedCountries: ["US"]))
        )
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        XCTAssertNil(checkout.session.shippingAddress)

        // When the customer selects a Link card and shipping address
        let shippingAddress = ShippingAddressesResponse.ShippingAddress(
            id: "csmrshpad_123",
            address: .init(
                administrativeArea: "CA",
                countryCode: "US",
                dependentLocality: nil,
                line1: "510 Townsend St",
                line2: nil,
                locality: "San Francisco",
                name: "Jane Doe",
                postalCode: "94103",
                sortingCode: nil
            ),
            isDefault: true,
            nickname: nil
        )
        embedded._test_paymentOption = .link(option: .withPaymentDetails(
            brand: .link,
            account: PaymentSheetLinkAccount._testValue(email: "jane@example.com", isRegistered: true),
            paymentDetails: LinkStubs.paymentMethods()[LinkStubs.PaymentMethodIndices.card],
            confirmationExtras: nil,
            shippingAddress: shippingAddress
        ))
        embedded.informDelegateIfPaymentOptionUpdated()

        // Then the session's shipping address is set to the Link shipping address
        let shippingAddressSet = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { checkout.session.shippingAddress != nil }
        }, evaluatedWith: nil)
        await fulfillment(of: [shippingAddressSet], timeout: 2)
        XCTAssertEqual(
            checkout.session.shippingAddress,
            .init(
                name: "Jane Doe",
                address: .init(country: "US", line1: "510 Townsend St", city: "San Francisco", state: "CA", postalCode: "94103")
            )
        )
    }

    func testPaymentOptionBillingDetailsOmitsEmptyAddress() {
        // Given a payment option whose PaymentSheet billing details have no address fields
        let paymentOption = EmbeddedPaymentElement.PaymentOptionDisplayData(
            image: UIImage(),
            label: "•••• 4242",
            labels: .init(label: "Visa", sublabel: "•••• 4242"),
            billingDetails: .init(),
            paymentMethodType: "card",
            mandateText: nil,
            shippingDetails: nil
        )

        // When converting it to Checkout display data
        let displayData = CheckoutElementsController.Session.PaymentOptionDisplayData(paymentOption)

        // Then Checkout represents the absent address as nil, not an empty Address()
        XCTAssertNil(displayData.billingDetails?.address)
    }

    func testClearPaymentOptionSendsEmptyBillingTaxRegion() async throws {
        // Given a selected saved card supplies the billing address for automatic tax
        let (configuration, requestRecorder) = try stubAutomaticTaxSavedCardCheckout()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        XCTAssertNotNil(checkout.session.paymentOption)
        XCTAssertNotNil(embeddedPaymentElement.paymentOption)

        // When the payment option is cleared
        try await checkout.clearPaymentOption()

        // Then Checkout lets the backend select the default tax country and clears the selection
        let requests = requestRecorder.requests
        XCTAssertEqual(requests.map(\.kind), [.initSession, .updateSession, .updateSession])
        let updateRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(updateRequest.params["tax_region"], "")
        XCTAssertNil(updateRequest.params["tax_region[country]"])
        XCTAssertNil(updateRequest.params["tax_region[line1]"])
        XCTAssertNil(updateRequest.params["tax_region[line2]"])
        XCTAssertNil(updateRequest.params["tax_region[city]"])
        XCTAssertNil(updateRequest.params["tax_region[state]"])
        XCTAssertNil(updateRequest.params["tax_region[postal_code]"])
        XCTAssertNil(checkout.session.paymentOption)
        XCTAssertNil(embeddedPaymentElement.paymentOption)
    }

    func testClearPaymentOptionPreservesSelectionWhenTaxUpdateFails() async throws {
        // Given a selected saved card supplies the billing address for automatic tax
        // and the next Checkout Session update will fail
        let (configuration, _) = try stubAutomaticTaxSavedCardCheckout(clearUpdateStatusCode: 500)
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        let selectedPaymentOption = try XCTUnwrap(checkout.session.paymentOption)
        let selectedEmbeddedPaymentOption = try XCTUnwrap(embeddedPaymentElement.paymentOption)

        // When the payment option is cleared
        do {
            try await checkout.clearPaymentOption()
            XCTFail("Expected clearing the payment option to throw")
        } catch {
            guard case .apiError = error as? CheckoutError else {
                return XCTFail("Expected .apiError, got \(error)")
            }
        }

        // Then the selection remains available for the merchant to recover
        XCTAssertEqual(checkout.session.paymentOption, selectedPaymentOption)
        XCTAssertEqual(embeddedPaymentElement.paymentOption, selectedEmbeddedPaymentOption)
    }

    func testCheckoutSessionUpdatePreservesFlowControllerPaymentOption() async throws {
        // Given a Checkout PaymentElement with PayNow available in the real FlowController sheet UI...
        var configuration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.paymentMethodLayout = .vertical
        configuration.paymentElement = paymentElementConfiguration
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(
                apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card", "paynow"]),
                configuration: configuration
            )
        )
        let paymentElement = checkout.getPaymentElement()
        let viewController = try XCTUnwrap(
            paymentElement.paymentSheetFlowController.viewController as? PaymentSheetVerticalViewController
        )
        let paymentMethodListViewController = try XCTUnwrap(viewController.paymentMethodListViewController)
        XCTAssertNil(paymentMethodListViewController.currentSelection)
        XCTAssertNil(checkout.session.paymentOption)

        // When the customer selects PayNow in FlowController and Checkout commits a session update...
        let payNowRowButton = try XCTUnwrap(
            paymentMethodListViewController.rowButtons.first { $0.accessibilityIdentifier == "PayNow" },
            "Available rows: \(paymentMethodListViewController.rowButtons.compactMap(\.accessibilityIdentifier))"
        )
        presentAndContinue(paymentElement) {
            paymentMethodListViewController.didTap(
                rowButton: payNowRowButton,
                selection: .new(paymentMethodType: .stripe(.paynow))
            )
        }
        XCTAssertEqual(checkout.session.paymentOption?.label, "PayNow")
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")

        let completedSession = try CheckoutClientAPIResponse.decode(fromAPIResponse: {
            var json = Self.openSessionJSON(paymentMethodTypes: ["card", "paynow"])
            json["status"] = "complete"
            json["payment_status"] = "paid"
            return json
        }())
        checkout.commitSession(completedSession)

        // Then the Checkout payment option still reflects FlowController's selected payment option.
        XCTAssertEqual(checkout.session.paymentOption?.label, "PayNow")
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
    }

    func testSelectingSavedPaymentMethodInEmbeddedViewSyncsBillingAddress() async throws {
        // Given an unselected saved payment method and a Checkout Session using billing address for automatic tax
        let didSelectPaymentOption = expectation(description: "Saved payment method selection completes")
        let (checkout, embeddedPaymentElement, savedPaymentMethodRow, requestRecorder) =
            try await makeSavedPaymentMethodSelectionFixture(
            didSelectPaymentOption: {
                didSelectPaymentOption.fulfill()
            }
        )
        let embeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        let paymentMethodID = try XCTUnwrap(savedPaymentMethodRow.type.savedPaymentMethod?.stripeId)

        // When the customer selects the saved payment method directly, without opening a sheet
        embeddedView.didTap(rowButton: savedPaymentMethodRow)

        // Then the row shows a loader and Checkout keeps the previous selection while billing syncs
        XCTAssertTrue(savedPaymentMethodRow.isLoading)
        XCTAssertNil(checkout.session.paymentOption)
        await fulfillment(of: [didSelectPaymentOption])

        // ...and the billing country is synced before selection completes
        XCTAssertFalse(savedPaymentMethodRow.isLoading)
        let currentEmbeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        XCTAssertTrue(currentEmbeddedView.isUserInteractionEnabled)
        XCTAssertEqual(currentEmbeddedView.selectedRowButton?.type.savedPaymentMethod?.stripeId, paymentMethodID)
        let requests = requestRecorder.requests
        XCTAssertEqual(requests.map(\.kind), [.initSession, .updateSession, .updateSession])
        XCTAssertEqual(try XCTUnwrap(requests.last).params["tax_region[country]"], "US")
    }

    func testSelectingSavedPaymentMethodInEmbeddedViewRevertsSelectionAndDisplaysBillingSyncError() async throws {
        // Given PayNow is selected and the Checkout billing address update will fail
        var didSelectPaymentOption = false
        let (checkout, embeddedPaymentElement, savedPaymentMethodRow, _) =
            try await makeSavedPaymentMethodSelectionFixture(
            paymentMethodTypes: ["card", "paynow"],
            updateStatusCode: 500,
            didSelectPaymentOption: {
                didSelectPaymentOption = true
            }
        )
        let embeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        let payNowRow = try XCTUnwrap(
            embeddedView.rowButtons.first {
                $0.type == .new(paymentMethodType: .stripe(.paynow))
            }
        )
        embeddedPaymentElement.presentingViewController = UIViewController()
        embeddedView.didTap(rowButton: payNowRow)
        embeddedPaymentElement._test_paymentOption = .new(
            confirmParams: IntentConfirmParams(type: .stripe(.paynow))
        )
        embeddedPaymentElement.informDelegateIfPaymentOptionUpdated()

        // When the customer selects a saved payment method
        let errorExpectation = notNullExpectation(for: embeddedView, keyPath: \.errorLabel.text)
        embeddedView.didTap(rowButton: savedPaymentMethodRow)
        await fulfillment(of: [errorExpectation])

        // Then the previous selection is restored and the error is displayed under EPE
        XCTAssertFalse(didSelectPaymentOption)
        XCTAssertFalse(savedPaymentMethodRow.isLoading)
        XCTAssertTrue(embeddedView.isUserInteractionEnabled)
        XCTAssertEqual(
            embeddedView.selectedRowButton?.type,
            .new(paymentMethodType: .stripe(.paynow))
        )
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow")
        XCTAssertFalse(try XCTUnwrap(embeddedView.errorLabel.text).isEmpty)
    }

    func testEmbeddedViewPresentsFromNewHostAfterOriginalHostIsDismissed() async throws {
        // Given a Payment Element view hosted in a sheet that was used to present a form
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration()
        )
        let paymentElement = checkout.getPaymentElement()
        let window = try await makeWindow(isKey: true)
        let firstHost = UIViewController()
        firstHost.view.addSubview(paymentElement.uiView)
        await present(firstHost, from: try XCTUnwrap(window.rootViewController))
        XCTAssertIdentical(paymentElement.embeddedPaymentElement.resolvedPresentingViewController, firstHost)

        // When the merchant dismisses that sheet and hosts the view in a new sheet
        await dismiss(firstHost)
        let secondHost = UIViewController()
        secondHost.view.addSubview(paymentElement.uiView)
        await present(secondHost, from: try XCTUnwrap(window.rootViewController))

        // Then forms present from the new sheet instead of the dismissed one
        XCTAssertIdentical(paymentElement.embeddedPaymentElement.resolvedPresentingViewController, secondHost)
        // ...and the merchant-facing property is never set on their behalf
        XCTAssertNil(paymentElement.embeddedPaymentElement.presentingViewController)
        await dismiss(secondHost)
    }

    func testEmbeddedViewPresentsFromItsOwnWindowInsteadOfKeyWindow() async throws {
        // Given a Payment Element view in a window that isn't the key window
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration()
        )
        let paymentElement = checkout.getPaymentElement()
        _ = try await makeWindow(isKey: true)
        let window = try await makeWindow(isKey: false)
        let host = try XCTUnwrap(window.rootViewController)
        host.view.addSubview(paymentElement.uiView)

        // When the Payment Element resolves its presenting view controller
        let resolvedPresentingViewController = paymentElement.embeddedPaymentElement.resolvedPresentingViewController

        // Then it uses the window displaying the Payment Element view
        XCTAssertIdentical(resolvedPresentingViewController, host)
    }

    func testTappingFormRowOutsideWindowAssertsAndSendsAnalytic() async throws {
        // Given a Payment Element view that isn't in a window
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration()
        )
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        let embeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        let cardRow = try XCTUnwrap(embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) })
        let analyticsClient = STPAnalyticsClient.sharedClient
        analyticsClient._testLogHistory = []
        defer { analyticsClient._testLogHistory = [] }
        STPAssertTestUtil.shouldSuppressNextSTPAlert = true

        // When the customer taps a row with a form
        embeddedView.didTap(rowButton: cardRow)

        // Then nothing is presented, and it asserts and reports the unexpected error
        XCTAssertNil(embeddedPaymentElement.presentedSheet)
        XCTAssertTrue(STPAssertTestUtil.lastAssertMessage.contains("payment_element_view_presenting_view_controller_unavailable"))
        let errorPayload = try XCTUnwrap(analyticsClient._testLogHistory.last {
            $0["event"] as? String == STPAnalyticEvent.unexpectedCheckoutElementsError.rawValue
        })
        XCTAssertEqual(errorPayload["error_code"] as? String, "payment_element_view_presenting_view_controller_unavailable")
    }

    func testConfirmPresentsFromHostWhileFormIsDismissing() async throws {
        // Given a Payment Element view whose card form is open
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration()
        )
        let paymentElement = checkout.getPaymentElement()
        let embeddedPaymentElement = paymentElement.embeddedPaymentElement
        let window = try await makeWindow(isKey: true)
        let host = try XCTUnwrap(window.rootViewController)
        host.view.addSubview(paymentElement.uiView)
        let embeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        let cardRow = try XCTUnwrap(embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) })
        embeddedView.didTap(rowButton: cardRow)
        let formSheet = try XCTUnwrap(embeddedPaymentElement.presentedSheet)

        // When the form starts dismissing, e.g. right after the customer taps Continue
        let dismissed = expectation(description: "Form dismissed")
        formSheet.dismiss(animated: true) { dismissed.fulfill() }

        // Then confirming presents from the host instead of the dismissing form
        XCTAssertIdentical(embeddedPaymentElement.confirmPresentingViewController, host)
        await fulfillment(of: [dismissed], timeout: 5)
    }

    func testCheckoutAndElementsDoNotRetainEachOther() async throws {
        weak var weakCheckout: CheckoutElementsController?
        weak var weakPaymentElement: PaymentElement?
        weak var weakCurrencySelectorElement: CurrencySelectorElement?
        weak var weakCurrencySelectorUIView: CurrencySelectorElementUIView?
        weak var weakFlowController: PaymentSheet.FlowController?
        weak var weakEmbeddedPaymentElement: EmbeddedPaymentElement?

        do {
            let checkout = try await CheckoutElementsController(
                configuration: CheckoutTestHelpers.makeCurrencySelectorConfiguration(
                    apiResponse: Self.makeOpenSession(paymentMethodTypes: ["card"])
                )
            )
            let paymentElement = checkout.getPaymentElement()
            let currencySelectorElement = checkout.getCurrencySelectorElement()

            weakCheckout = checkout
            weakPaymentElement = paymentElement
            weakCurrencySelectorElement = currencySelectorElement
            weakCurrencySelectorUIView = currencySelectorElement?.uiView
            weakFlowController = paymentElement.paymentSheetFlowController
            weakEmbeddedPaymentElement = paymentElement.embeddedPaymentElement
        }

        XCTAssertNil(weakCheckout)
        XCTAssertNil(weakPaymentElement)
        XCTAssertNil(weakCurrencySelectorElement)
        XCTAssertNil(weakCurrencySelectorUIView)
        XCTAssertNil(weakFlowController)
        XCTAssertNil(weakEmbeddedPaymentElement)
    }

    private func makeWindow(isKey: Bool) async throws -> UIWindow {
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIViewController()
        if isKey {
            window.makeKeyAndVisible()
        } else {
            window.isHidden = false
        }
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        return window
    }

    private func present(_ viewController: UIViewController, from presenter: UIViewController) async {
        await withCheckedContinuation { continuation in
            presenter.present(viewController, animated: false) {
                continuation.resume()
            }
        }
    }

    private func dismiss(_ viewController: UIViewController) async {
        await withCheckedContinuation { continuation in
            viewController.dismiss(animated: false) {
                continuation.resume()
            }
        }
    }

    /// `CheckoutSession.json` already has automatic tax sourced from billing and a saved card with a full billing address.
    private func stubAutomaticTaxSavedCardCheckout(
        clearUpdateStatusCode: Int32 = 200
    ) throws -> (
        configuration: CheckoutElementsController.Configuration,
        requestRecorder: CheckoutSessionRequestRecorder
    ) {
        var sessionJSON = STPTestUtils.jsonNamed("CheckoutSession")!
        sessionJSON["automatic_tax"] = ["enabled": true, "status": "requires_address", "address_source": "billing"]
        let session = try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON)
        let requestRecorder = CheckoutSessionRequestRecorder()
        let configuration = CheckoutTestHelpers.makeConfiguration(apiResponse: session)
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: session.sessionId,
            requestRecorder: requestRecorder,
            sessionJSON: { sessionJSON },
            updateStatusCode: { updateRequestNumber in
                // Checkout syncs the initially selected card during setup. Only apply the
                // configured status code to the update made while clearing it.
                return updateRequestNumber == 1 ? 200 : clearUpdateStatusCode
            }
        )
        return (configuration, requestRecorder)
    }

    private static func makeOpenSession(paymentMethodTypes: [String], businessName: String? = nil) -> CheckoutClientAPIResponse {
        return try! CheckoutClientAPIResponse.decode(
            fromAPIResponse: openSessionJSON(paymentMethodTypes: paymentMethodTypes, businessName: businessName)
        )
    }

    private static func openSessionJSON(paymentMethodTypes: [String], businessName: String? = nil) -> [AnyHashable: Any]
    {
        var json = CheckoutTestHelpers.openSessionJSON
        json["ordered_payment_method_types_and_wallets"] = paymentMethodTypes
        json["merchant_info"] = ["country": "US", "display_name": businessName as Any? ?? NSNull()]
        return json
    }

    private func makeSavedPaymentMethodSelectionFixture(
        paymentMethodTypes: [String] = ["card"],
        updateStatusCode: Int32 = 200,
        didSelectPaymentOption: @escaping () -> Void
    ) async throws -> (
        checkout: CheckoutElementsController,
        embeddedPaymentElement: EmbeddedPaymentElement,
        savedPaymentMethodRow: RowButton,
        requestRecorder: CheckoutSessionRequestRecorder
    ) {
        let requestRecorder = CheckoutSessionRequestRecorder()
        var sessionJSON = Self.openSessionJSON(paymentMethodTypes: paymentMethodTypes)
        // Keep the saved card and its billing address on the Checkout customer.
        sessionJSON["customer"] = [
            "id": "cus_123",
            "payment_methods": [
                STPPaymentMethod._testCard(
                    line1: "123 Main St",
                    city: "San Francisco",
                    state: "CA",
                    postalCode: "94105",
                    countryCode: "US"
                ).allResponseFields,
            ],
        ]
        sessionJSON["automatic_tax"] = ["enabled": true, "status": "requires_address", "address_source": "billing"]
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: "cs_test_123",
            requestRecorder: requestRecorder,
            sessionJSON: { sessionJSON },
            updateStatusCode: { updateRequestNumber in
                // Checkout syncs the initially selected card during setup. Only fail the re-selection.
                return updateRequestNumber == 1 ? 200 : updateStatusCode
            }
        )

        var configuration = CheckoutElementsController.Configuration(
            clientSecret: "cs_test_123_secret_abc",
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.rowSelectionBehavior = .immediateAction(
            didSelectPaymentOption: didSelectPaymentOption
        )
        configuration.paymentElement = paymentElementConfiguration

        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        let savedPaymentMethodRow = try XCTUnwrap(
            embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first {
                $0.type.isSaved
            }
        )
        embeddedPaymentElement.clearPaymentOption()

        return (checkout, embeddedPaymentElement, savedPaymentMethodRow, requestRecorder)
    }

}
