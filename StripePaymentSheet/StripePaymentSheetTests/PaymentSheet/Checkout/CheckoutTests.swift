//
//  CheckoutTests.swift
//  StripePaymentSheetTests
//
//  Created by Nick Porter on 2/25/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

@MainActor
final class CheckoutTests: STPNetworkStubbingTestCase {
    func testLoadCheckoutSession() async throws {
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession()
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        let session = checkout.session
        XCTAssertEqual(session.id, checkoutSessionResponse.id)
        XCTAssertEqual(session.status, .open)
        XCTAssertEqual(session.currency, "usd")
        XCTAssertFalse(session.livemode)
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 2000)
        XCTAssertFalse(checkout.isUpdating)
    }

    func testCheckoutSessionWithEmailOnCustomer() async throws {
        // Given a Checkout Session whose Customer has an email
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "customer@example.com"
        )
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            customerID: customerID
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: checkoutSessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)

        // When initializing CheckoutElementsController
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Then Customer.email becomes the server-backed effective Session email
        XCTAssertEqual(checkout.session.serverEmail, "customer@example.com")
        XCTAssertNil(checkout.session.localState.email)
        XCTAssertEqual(checkout.session.email, "customer@example.com")
    }

    // TODO(porter): unified mode does not yet support promo codes.
    func disabled_testPromotionCodeApplyEmitsSessionUpdates() async throws {
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowPromotionCodes: true
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        let recorder = CheckoutEmissionRecorder(checkout)

        try await checkout.applyPromotionCode("SAVE25")

        // Applying the promotion code emits once for the server-backed Checkout session update
        // and once when PaymentElement re-syncs its local payment option.
        XCTAssertEqual(recorder.sessions.count, 2)
        XCTAssertEqual(promotionCode(in: recorder.sessions.last), "SAVE25")
        XCTAssertEqual(recorder.loading, [true, false])
    }

    // TODO(porter): see disabled_testPromotionCodeApplyEmitsSessionUpdates above.
    func disabled_testApplyPromotionCode() async throws {
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowPromotionCodes: true
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        XCTAssertTrue(checkout.session.discountAmounts.isEmpty)
        XCTAssertNil(promotionCode(in: checkout.session))
        XCTAssertEqual(2000, checkout.session.totals.total.minorUnitsAmount)

        try await checkout.applyPromotionCode("SAVE25")

        let session = checkout.session
        XCTAssertFalse(session.discountAmounts.isEmpty)
        XCTAssertEqual(promotionCode(in: session), "SAVE25")
        XCTAssertEqual(1500, session.totals.total.minorUnitsAmount)
    }

    // TODO(porter): see disabled_testPromotionCodeApplyEmitsSessionUpdates above.
    func disabled_testRemovePromotionCode() async throws {
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowPromotionCodes: true
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Apply first
        try await checkout.applyPromotionCode("SAVE25")
        XCTAssertFalse(checkout.session.discountAmounts.isEmpty)
        XCTAssertEqual(promotionCode(in: checkout.session), "SAVE25")
        XCTAssertEqual(1500, checkout.session.totals.total.minorUnitsAmount)

        // Then remove
        try await checkout.removePromotionCode()
        let session = checkout.session
        XCTAssertTrue(session.discountAmounts.isEmpty)
        XCTAssertNil(promotionCode(in: session))
        XCTAssertEqual(2000, session.totals.total.minorUnitsAmount)
    }

    // TODO(porter): see disabled_testPromotionCodeApplyEmitsSessionUpdates above.
    func disabled_testApplyInvalidPromotionCode() async throws {
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowPromotionCodes: true
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        do {
            try await checkout.applyPromotionCode("BOGUS_CODE_123")
            XCTFail("Expected CheckoutError.apiError")
        } catch let error as CheckoutError {
            guard case .apiError = error else {
                XCTFail("Expected .apiError, got \(error)")
                return
            }
        }
    }

    func testUpdateBillingTaxRegionIfNecessary() async throws {
        try skipIfReachingTestBackends("Disabled: US_TAX test key was deleted after the playground key leak (MOBILESDK-5224)")
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            amount: 5050,
            merchantCountry: "us_tax",
            collectBillingAddress: true,
            automaticTax: true
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        // Pre-tax price, CA sales has not yet been applied
        XCTAssertEqual(checkout.session.totals.subtotal.minorUnitsAmount, 5050)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 5050)

        // Update the billing tax region to get tax applied
        try await checkout.updateBillingTaxRegionIfNecessary(
            address: .init(
                country: "US",
                line1: "123 Main St",
                city: "San Francisco",
                state: "CA",
                postalCode: "94105"
            )
        )

        // Session should be refreshed (tax_region was sent to the server)
        XCTAssertEqual(checkout.session.status, .open)

        // Post-tax price, CA sales tax was applied; subtotal unchanged proves the increase is purely tax
        XCTAssertEqual(checkout.session.totals.subtotal.minorUnitsAmount, 5050)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 5486)

        // When the billing address is removed, let CheckoutClient resolve the default tax country.
        try await checkout.updateBillingTaxRegionIfNecessary(address: nil)

        // Then the previous street address no longer supplies the tax calculation.
        XCTAssertEqual(checkout.session.status, .open)
        XCTAssertEqual(checkout.session.tax?.status, .requiresBillingAddress)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 5050)
    }

    func testLoadUnifiedModeCheckoutSession() async throws {
        try skipIfReachingTestBackends("Disabled: US_TAX test key was deleted after the playground key leak (MOBILESDK-5223)")
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax"
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        let session = checkout.session
        XCTAssertEqual(session.id, checkoutSessionResponse.id)
        XCTAssertEqual(session.status, .open)
        XCTAssertEqual(session.totals.total.minorUnitsAmount, 2000)
        XCTAssertEqual(session.amount, 2000)
        XCTAssertEqual(session.orderSummaryItems.count, 1)
        guard case .oneTimePrice(let oneTimePrice) = session.orderSummaryItems.first else {
            return XCTFail("Expected one-time price order summary item")
        }
        XCTAssertFalse(oneTimePrice.key.isEmpty)
        XCTAssertNil(oneTimePrice.description)
        XCTAssertEqual(oneTimePrice.items.count, 1)
        let item = try XCTUnwrap(oneTimePrice.items.first)
        XCTAssertFalse(item.key.isEmpty)
        XCTAssertEqual(item.displayName, "Test")
        XCTAssertEqual(item.images, [])
        XCTAssertEqual(item.unitAmount.minorUnitsAmount, 2000)
        XCTAssertEqual(item.unitAmountDecimal?.minorUnitsAmount, 2000)
        XCTAssertNil(item.unitLabel)
        XCTAssertEqual(item.quantity, 1)
        XCTAssertNil(item.adjustableQuantity)
        XCTAssertEqual(item.amountDetails.subtotal.minorUnitsAmount, 2000)
        XCTAssertEqual(item.amountDetails.total.minorUnitsAmount, 2000)
        XCTAssertNil(item.amountDetails.taxAmounts)
        XCTAssertEqual(item.amountDetails.taxInclusive.minorUnitsAmount, 0)
        XCTAssertEqual(item.amountDetails.taxExclusive.minorUnitsAmount, 0)
    }

    func testUpdateShippingAddress() async throws {
        try skipIfReachingTestBackends("Disabled: US_TAX test key was deleted after the playground key leak (MOBILESDK-5225)")
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            automaticTax: true,
            allowedShippingCountries: ["US"]
        )
        var configuration = CheckoutElementsController.Configuration(clientSecret: checkoutSessionResponse.clientSecret, returnURL: "stripe-ios-test://checkout-return")
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)

        XCTAssertNil(checkout.session.shippingAddress)
        XCTAssertEqual(checkout.session.totals.subtotal.minorUnitsAmount, 2000)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 2000)
        XCTAssertNotNil(checkout.session.taxAmounts)
        XCTAssertTrue(checkout.session.taxAmounts?.isEmpty == true)

        try await checkout.updateShippingAddress(
            name: "John Smith",
            address: .init(
                country: "US",
                line1: "456 Oak Ave",
                city: "Los Angeles",
                state: "CA",
                postalCode: "90001"
            )
        )

        // Address should be stored on the session
        let storedShipping = checkout.session.shippingAddress
        XCTAssertNotNil(storedShipping)
        XCTAssertEqual(storedShipping?.name, "John Smith")
        XCTAssertEqual(storedShipping?.address.country, "US")
        XCTAssertEqual(storedShipping?.address.line1, "456 Oak Ave")
        XCTAssertEqual(storedShipping?.address.city, "Los Angeles")
        XCTAssertEqual(storedShipping?.address.state, "CA")
        XCTAssertEqual(storedShipping?.address.postalCode, "90001")

        // Session should be refreshed (tax_region was sent to the server)
        XCTAssertEqual(checkout.session.status, .open)

        XCTAssertEqual(checkout.session.totals.subtotal.minorUnitsAmount, 2000)
        XCTAssertEqual(checkout.session.taxAmounts?.count, 1)
        let taxAmount = try XCTUnwrap(checkout.session.taxAmounts?.first?.minorUnitsAmount)
        XCTAssertGreaterThan(taxAmount, 0)
        XCTAssertEqual(
            checkout.session.totals.total.minorUnitsAmount,
            checkout.session.totals.subtotal.minorUnitsAmount + taxAmount
        )

        // When the shipping address is removed, let CheckoutClient resolve the default tax country.
        try await checkout.updateShippingAddress(name: nil, address: nil)

        // Then local shipping and the previous address's tax calculation are cleared together.
        XCTAssertNil(checkout.session.shippingAddress)
        XCTAssertEqual(checkout.session.status, .open)
        XCTAssertEqual(checkout.session.tax?.status, .requiresShippingAddress)
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 2000)
    }

    func testClearLocalCustomerDataClearsLinkState() {
        // Given a customer who has used Link
        UserDefaults.standard.markLinkAsUsed()
        XCTAssertTrue(UserDefaults.standard.customerHasUsedLink)
        // ...and has a Link account in memory
        LinkAccountContext.shared.account = PaymentSheetLinkAccount(
            email: "user@example.com",
            session: nil,
            publishableKey: nil,
            displayablePaymentDetails: nil,
            apiClient: STPAPIClient(publishableKey: STPTestingDefaultPublishableKey),
            useMobileEndpoints: false,
            canSyncAttestationState: false
        )
        defer {
            LinkAccountContext.shared.account = nil
        }

        // When the customer is reset
        CheckoutElementsController.clearLocalCustomerData()

        // Then the persisted Link state is cleared
        XCTAssertFalse(UserDefaults.standard.customerHasUsedLink)
        // ...and the in-memory Link account is cleared
        XCTAssertNil(LinkAccountContext.shared.account)
    }

    func testClearLocalCustomerDataLogsAnalytic() {
        let analyticsClient = STPAnalyticsClient.sharedClient
        let previousLogHistory = analyticsClient._testLogHistory
        let previousProductUsage = analyticsClient.productUsage
        analyticsClient._testLogHistory = []
        // Start with no registered products, as when a merchant calls this before initializing CheckoutElementsController
        analyticsClient.productUsage = Set()
        defer {
            analyticsClient._testLogHistory = previousLogHistory
            analyticsClient.productUsage = previousProductUsage
        }

        CheckoutElementsController.clearLocalCustomerData()

        let events = analyticsClient._testLogHistory.filter {
            $0["event"] as? String == "checkout_elements.clear_local_customer_data"
        }
        XCTAssertEqual(events.count, 1)
        // The event reports the Checkout SDK as its product
        XCTAssertEqual(events.first?["product_usage"] as? [String], ["checkout_elements"])
    }

    private func promotionCode(in session: CheckoutElementsController.Session?) -> String? {
        session?.discountAmounts.first(where: { $0.promotionCode != nil })?.promotionCode
    }
}
