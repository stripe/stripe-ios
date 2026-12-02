//
//  CheckoutApplePayDismissAfterFailureTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import Contacts
import OHHTTPStubs
import OHHTTPStubsSwift
import PassKit
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import StripePaymentsObjcTestUtils
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// When the customer closes Express Checkout Element's Apple Pay sheet without completing a payment, the billing
    /// address they picked in the sheet shouldn't keep driving tax. Canceling the sheet before paying restores the tax
    /// region from before the sheet opened. Closing it after a declined payment should restore it the same way, so the
    /// session's totals, and the expected amount a later Payment Element confirmation sends, match the customer's
    /// billing address again.
    func testLiveDismissingApplePayAfterDeclinedPaymentRestoresPreSheetTaxRegion() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a card Checkout Session on the tax-registered playground merchant, with automatic tax from the billing
        // address. This mirrors `STPTestingAPIClient.createCheckoutSession(amount: 5050, merchantCountry: "us_tax",
        // collectBillingAddress: true, automaticTax: true)`, plus `invoice_creation`, which the backend now requires
        // for one-time sessions with automatic tax.
        let merchant = "us_tax"
        let sessionParameters: [String: Any] = [
            "ui_mode": "mobile_elements",
            "currency": "usd",
            "allowed_payment_method_types": ["card"],
            "items": [
                [
                    "type": "one_time_price",
                    "one_time_price": [
                        "items": [
                            [
                                "price_data": [
                                    "currency": "usd",
                                    "unit_amount": 5050,
                                    "product_data": [
                                        "name": "Test",
                                        "tax_code": "txcd_99999999",
                                    ],
                                    "tax_behavior": "exclusive",
                                ],
                                "quantity": 1,
                            ],
                        ],
                    ],
                ],
            ],
            "billing_address_collection": "required",
            "automatic_tax": ["enabled": true],
            "invoice_creation": ["enabled": true],
        ]
        let urlSession = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let createURL = try XCTUnwrap(
            URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "create_checkout_session")
        )
        var createRequest = URLRequest(url: createURL)
        createRequest.httpMethod = "POST"
        createRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "merchant": merchant,
            "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
            "request_params": sessionParameters,
        ] as [String: Any])
        let (createData, createResponse) = try await urlSession.data(for: createRequest)
        XCTAssertEqual(
            (createResponse as? HTTPURLResponse)?.statusCode,
            200,
            "Precondition: create_checkout_session failed: \(String(data: createData, encoding: .utf8) ?? "")"
        )
        let sessionJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: createData) as? [String: Any])
        let clientSecret = try XCTUnwrap(
            sessionJSON["client_secret"] as? String,
            "Precondition: the new session has a client secret"
        )
        // ...and the merchant's publishable key
        let keyURL = try XCTUnwrap(
            URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + "publishable_key?merchant=\(merchant)")
        )
        let (keyData, _) = try await urlSession.data(from: keyURL)
        let keyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: keyData) as? [String: Any])
        let publishableKey = try XCTUnwrap(
            keyJSON["publishable_key"] as? String,
            "Precondition: the playground returned the merchant's publishable key"
        )
        // ...and a controller with Express Checkout Element and an Apple Pay merchant ID
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: publishableKey)
        configuration.applePayMerchantId = "merchant.com.test"
        configuration.expressCheckoutElement = .init { _ in }
        let checkout = try await CheckoutElementsController(configuration: configuration)
        XCTAssertTrue(
            checkout.session.collectsTaxFromBillingAddress,
            "Precondition: automatic tax uses the billing address"
        )
        XCTAssertTrue(
            checkout.session.availableExpressCheckoutPaymentMethodsOrdered.contains(.applePay),
            "Precondition: Express Checkout Element offers Apple Pay for this session"
        )

        // ...and the customer's San Francisco billing address, which Payment Element has already sent for tax
        let preSheetRegion = CheckoutElementsController.Address(
            country: "US",
            line1: "123 Main St",
            city: "San Francisco",
            state: "CA",
            postalCode: "94105"
        )
        try await checkout.updateBillingTaxRegionIfNecessary(address: preSheetRegion)
        let preSheetTotal = checkout.session.totals.total.minorUnitsAmount
        XCTAssertEqual(
            checkout.currentTaxRegion,
            preSheetRegion,
            "Precondition: the San Francisco billing address is the tax region before Apple Pay opens"
        )
        XCTAssertGreaterThan(
            preSheetTotal,
            checkout.session.totals.subtotal.minorUnitsAmount,
            "Precondition: California sales tax is applied before Apple Pay opens"
        )

        // When the customer taps Express Checkout Element's Apple Pay button. This builds ECE's real Apple Pay
        // confirmation parameters and the same context `confirmApplePay` creates. Only the PassKit sheet is replaced,
        // so the test can drive its delegate callbacks.
        let flow = try checkout.makeExpressCheckoutConfirmationFlow(.applePay, presentationWindow: nil)
        guard case .applePay(let applePayParameters) = flow else {
            return XCTFail("Precondition: expected an Apple Pay confirmation flow, got \(flow)")
        }
        let authorizationController = MockPKPaymentAuthorizationController()
        let context = CheckoutApplePayContext(
            checkoutSession: checkout.session,
            applePayConfirmationParameters: applePayParameters,
            authorizationController: authorizationController,
            checkoutWalletUpdater: checkout
        )
        let resultTask = Task { await context.presentApplePay() }
        await Task.yield()

        // ...and picks a card in the sheet with a Portland, Oregon billing address. Oregon has no sales tax. Before
        // authorization, Apple Pay shares only part of the address.
        let walletRegion = CheckoutElementsController.Address(
            country: "US",
            city: "Portland",
            state: "OR",
            postalCode: "97204"
        )
        let walletPostalAddress = CNMutablePostalAddress()
        walletPostalAddress.isoCountryCode = "US"
        walletPostalAddress.city = "Portland"
        walletPostalAddress.state = "OR"
        walletPostalAddress.postalCode = "97204"
        let walletContact = CNMutableContact()
        walletContact.postalAddresses = [CNLabeledValue(label: CNLabelHome, value: walletPostalAddress)]
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            context.paymentAuthorizationController(
                authorizationController,
                didSelectPaymentMethod: ApplePayFailedAttemptPaymentMethod(billingAddress: walletContact)
            ) { _ in
                continuation.resume()
            }
        }
        XCTAssertEqual(
            checkout.currentTaxRegion,
            walletRegion,
            "Precondition: picking the Oregon card in Apple Pay made its billing address the tax region"
        )
        XCTAssertNotEqual(
            checkout.session.totals.total.minorUnitsAmount,
            preSheetTotal,
            "Precondition: picking the Oregon card in Apple Pay changed the session total"
        )

        // ...and taps Pay, and the card is declined. Only /confirm is stubbed. Tokenization and every other request
        // go to the live backend.
        let sessionID = checkout.session.id
        stub { request in
            request.httpMethod == "POST" && request.url?.path == "/v1/checkout_client/\(sessionID)/confirm"
        } response: { _ in
            HTTPStubsResponse(
                jsonObject: [
                    "error": [
                        "type": "card_error",
                        "code": "card_declined",
                        "decline_code": "generic_decline",
                        "message": "Your card was declined.",
                    ],
                ],
                statusCode: 402,
                headers: ["Content-Type": "application/json"]
            )
        }
        // At authorization, Apple Pay shares the card's full billing address
        let payment = STPFixtures.testPKPaymentWithContactDetails()
        let paymentBillingAddress = CNMutablePostalAddress()
        paymentBillingAddress.street = "1221 SW 4th Ave"
        paymentBillingAddress.isoCountryCode = "US"
        paymentBillingAddress.city = "Portland"
        paymentBillingAddress.state = "OR"
        paymentBillingAddress.postalCode = "97204"
        payment.billingContact?.postalAddress = paymentBillingAddress
        let authorizationResult = await withCheckedContinuation { (continuation: CheckedContinuation<PKPaymentAuthorizationResult, Never>) in
            context.paymentAuthorizationController(authorizationController, didAuthorizePayment: payment) { result in
                continuation.resume(returning: result)
            }
        }
        XCTAssertEqual(
            authorizationResult.status,
            .failure,
            "Precondition: the declined card failed the Apple Pay authorization"
        )
        XCTAssertEqual(
            authorizationResult.errors?.isEmpty,
            false,
            "Precondition: Apple Pay received the decline error, so its sheet stays open for the customer to retry or close"
        )
        XCTAssertEqual(context.paymentState, .error, "Precondition: the Apple Pay context recorded the failed attempt")

        // ...and then closes the Apple Pay sheet instead of trying again
        context.paymentAuthorizationControllerDidFinish(authorizationController)
        let result = await resultTask.value
        guard case .failed = result else {
            return XCTFail("Precondition: expected Checkout to report the declined payment, got \(result.paymentSheetResult)")
        }

        // Then the tax region from before Apple Pay opened is restored, as it is when the sheet is canceled before paying
        XCTAssertEqual(
            checkout.currentTaxRegion,
            preSheetRegion,
            "After the customer closed Apple Pay following a declined payment, the tax region stayed on the abandoned "
                + "Apple Pay card's billing address (\(applePayFailedAttemptRegionLabel(checkout.currentTaxRegion))) "
                + "instead of returning to the billing address from before the sheet opened "
                + "(\(applePayFailedAttemptRegionLabel(preSheetRegion)))"
        )
        // ...and the session total, which a later Payment Element confirmation sends as its expected amount, is the
        // California total again
        XCTAssertEqual(
            checkout.session.totals.total.minorUnitsAmount,
            preSheetTotal,
            "After the customer closed Apple Pay following a declined payment, the session total stayed at "
                + "\(checkout.session.totals.total.minorUnitsAmount), the total for the abandoned Oregon address, "
                + "instead of returning to \(preSheetTotal) for the customer's California address. A later Payment "
                + "Element confirmation would send the Oregon total as its expected amount."
        )
    }

    // MARK: - Helpers

    /// Describes a tax region briefly for failure messages.
    private func applePayFailedAttemptRegionLabel(_ address: CheckoutElementsController.Address?) -> String {
        guard let address else {
            return "no region"
        }
        return [address.city, address.state, address.postalCode, address.country]
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

/// An Apple Pay card the customer picks in the sheet, with the billing address Apple Pay shares before authorization.
private final class ApplePayFailedAttemptPaymentMethod: PKPaymentMethod {

    private let stubbedBillingAddress: CNContact?

    init(billingAddress: CNContact?) {
        self.stubbedBillingAddress = billingAddress
        super.init()
    }

    override var billingAddress: CNContact? { stubbedBillingAddress }
}
