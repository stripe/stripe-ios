//
//  Checkout+AdaptivePricingTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

@MainActor
final class Checkout_AdaptivePricingTests: STPNetworkStubbingTestCase {
    override func tearDown() {
        // Loading the Checkout Session populates Link with the test customer's email, which can leak into other tests.
        LinkAccountContext.shared.account = nil
        super.tearDown()
    }

    func testAdaptivePricingUsesIntegrationAndPresentmentCurrencies() async throws {
        try skipIfReachingTestBackends("Disabled: US_TAX test key was deleted after the playground key leak (MOBILESDK-5217)")
        // Given a Checkout Session created in USD and localized to EUR
        let checkoutSessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            customerEmailLocation: "DE"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: checkoutSessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.currencySelectorElement = .init()
        configuration.apiClient = STPAPIClient(publishableKey: checkoutSessionResponse.publishableKey)

        // When Checkout loads the session
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let eurSession = checkout.session

        // Then Checkout keeps the USD integration currency and reflects the EUR presentment details and totals
        XCTAssertEqual(eurSession.currency, "usd")
        XCTAssertEqual(eurSession.presentmentDetails?.presentmentCurrency, "eur")
        XCTAssertTrue(eurSession.adaptivePricingActive)
        XCTAssertNotNil(eurSession.exchangeRateMeta)
        let eurTotal = eurSession.totals.total.minorUnitsAmount
        let eurFormattedTotal = eurSession.totals.total.amount

        // When the customer selects the integration currency
        try await checkout.selectCurrency("usd")
        let usdSession = checkout.session

        // Then Checkout keeps the USD integration currency and reflects the updated USD presentment details and totals
        XCTAssertEqual(usdSession.currency, "usd")
        XCTAssertEqual(usdSession.presentmentDetails?.presentmentCurrency, "usd")
        XCTAssertEqual(usdSession.totals.total.minorUnitsAmount, 2000)
        XCTAssertNotEqual(usdSession.totals.total.minorUnitsAmount, eurTotal)
        XCTAssertNotEqual(usdSession.totals.total.amount, eurFormattedTotal)
    }
}
