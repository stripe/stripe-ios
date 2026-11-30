//
//  CheckoutReturningCustomerInitialSelectionTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// A returning customer with a saved card and nothing remembered on the device should start
    /// with that saved card selected in Payment Element, even when Apple Pay is also available.
    /// Apple Pay is still listed, but the saved card is the default, as in a standalone
    /// EmbeddedPaymentElement.
    func testLiveReturningCustomerWithApplePayAvailablePreselectsSavedCard() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a fresh Customer with one saved Visa 4242
        let (customerID, savedCardID) = try await createReturningCustomerWithSavedVisa()
        // ...with no payment method remembered for them on this device, like a fresh install
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)
        defer { CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID) }
        // ...and a card-only $20 Checkout Session for that Customer, without automatic tax
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: Self.returningCustomerMerchant,
            customerID: customerID
        )

        // When the controller loads with Apple Pay available to Payment Element
        let checkout = try await loadReturningCustomerCheckout(response)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement

        // Then, as preconditions, Apple Pay is available to Payment Element
        XCTAssertTrue(
            PaymentSheet.isApplePayEnabled(elementsSession: embedded.elementsSession, configuration: embedded.configuration),
            "Precondition: Apple Pay is enabled for Payment Element"
        )
        // ...and the session is for the Customer, whose saved card Payment Element lists
        XCTAssertEqual(checkout.session.customer?.id, customerID, "Precondition: session Customer")
        XCTAssertEqual(
            embedded.savedPaymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: Payment Element lists exactly the saved card"
        )
        // ...and nothing is remembered for the Customer on this device
        XCTAssertNil(
            CustomerPaymentOption.localDefaultPaymentMethod(for: customerID),
            "Precondition: no locally stored payment method for the Customer"
        )

        // Then the saved card is the session's payment option
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "card",
            "The session's payment option is \(describe(checkout.session.paymentOption)) instead of the saved card"
        )
        XCTAssertTrue(
            checkout.session.paymentOption?.sublabel?.contains("4242") ?? false,
            "The session's payment option sublabel is \(String(describing: checkout.session.paymentOption?.sublabel)), not the saved Visa 4242"
        )
        // ...and Payment Element has the saved card selected
        if case .saved(let paymentMethod, _)? = embedded._paymentOption {
            XCTAssertEqual(paymentMethod.stripeId, savedCardID, "Payment Element selected a different saved card")
        } else {
            XCTFail("Payment Element's selection is \(String(describing: embedded._paymentOption)) instead of saved card \(savedCardID)")
        }
    }

    /// With billing-address automatic tax and no default billing details, loading the controller
    /// for a returning customer should calculate tax from the preselected saved card's billing
    /// address, even when Apple Pay is also available.
    func testLiveReturningCustomerWithApplePayAvailableSyncsSavedCardBillingAddressForTaxOnLoad() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a fresh Customer with one saved Visa 4242 billed to South San Francisco, CA
        let (customerID, savedCardID) = try await createReturningCustomerWithSavedVisa()
        // ...with no payment method remembered for them on this device, like a fresh install
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)
        defer { CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID) }
        // ...and a card-only $20 Checkout Session for that Customer with automatic tax from the
        // billing address and no shipping address collection
        let response = try await createReturningCustomerTaxCheckoutSession(customerID: customerID)

        // When the controller loads with Apple Pay available to Payment Element and no default
        // billing details
        let checkout = try await loadReturningCustomerCheckout(response)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        let session = checkout.session

        // Then, as preconditions, the session calculates automatic tax from the billing address
        XCTAssertTrue(session.automaticTaxEnabled, "Precondition: automatic tax is enabled")
        XCTAssertEqual(session.automaticTaxAddressSource, "billing", "Precondition: tax address source")
        XCTAssertEqual(session.totals.subtotal.minorUnitsAmount, 2000, "Precondition: subtotal")
        // ...and Apple Pay is available to Payment Element
        XCTAssertTrue(
            PaymentSheet.isApplePayEnabled(elementsSession: embedded.elementsSession, configuration: embedded.configuration),
            "Precondition: Apple Pay is enabled for Payment Element"
        )
        // ...and Payment Element lists the saved card, which has a US billing address
        XCTAssertEqual(
            embedded.savedPaymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: Payment Element lists exactly the saved card"
        )
        XCTAssertEqual(
            embedded.savedPaymentMethods.first?.billingDetails?.address?.postalCode,
            "94080",
            "Precondition: the saved card has a billing address"
        )
        // ...and nothing is remembered for the Customer on this device
        XCTAssertNil(
            CustomerPaymentOption.localDefaultPaymentMethod(for: customerID),
            "Precondition: no locally stored payment method for the Customer"
        )

        // Then tax is already calculated from the saved card's billing address
        let selection = describe(session.paymentOption)
        XCTAssertNotEqual(
            session.tax?.status,
            .requiresBillingAddress,
            "Tax still requires a billing address after load. Selected payment option: \(selection)"
        )
        // ...and the total includes it
        XCTAssertGreaterThan(
            session.totals.total.minorUnitsAmount,
            session.totals.subtotal.minorUnitsAmount,
            "The total leaves out tax after load. Selected payment option: \(selection)"
        )
    }

    // MARK: - Helpers

    /// The playground merchant that these tests use. It supports automatic tax.
    private static let returningCustomerMerchant = "us_tax"

    /// Loads a CheckoutElementsController with a Payment Element and Apple Pay configured. Apple
    /// Pay display and layout use their defaults (`.automatic`), and there are no default billing
    /// details.
    private func loadReturningCustomerCheckout(
        _ response: STPTestingAPIClient.CreateCheckoutSessionResponse
    ) async throws -> CheckoutElementsController {
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.applePayMerchantId = "merchant.com.example"
        configuration.paymentElement = PaymentElement.Configuration()
        return try await CheckoutElementsController(configuration: configuration)
    }

    /// Describes a session payment option briefly, to keep failure messages readable.
    private func describe(_ paymentOption: CheckoutElementsController.Session.PaymentOptionDisplayData?) -> String {
        guard let paymentOption else {
            return "nil"
        }
        return "\(paymentOption.paymentMethodType) (\(paymentOption.label) \(paymentOption.sublabel ?? ""))"
    }

    /// Creates a Customer with one attached Visa 4242 that can be redisplayed, the same way the
    /// Checkout Playground's Returning customer does, and returns the Customer and card IDs.
    private func createReturningCustomerWithSavedVisa() async throws -> (customerID: String, paymentMethodID: String) {
        let merchant = Self.returningCustomerMerchant

        // Create the Customer
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "returning-customer@example.com",
            merchantCountry: merchant
        )

        // ...and create a card billed to South San Francisco, CA with the merchant's publishable key
        let keyResponse = try await returningCustomerPlaygroundRequest(endpoint: "publishable_key?merchant=\(merchant)")
        let publishableKey = try XCTUnwrap(keyResponse["publishable_key"] as? String)
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2030
        cardParams.cvc = "123"
        let address = STPPaymentMethodAddress()
        address.line1 = "354 Oyster Point Blvd"
        address.city = "South San Francisco"
        address.state = "CA"
        address.postalCode = "94080"
        address.country = "US"
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.name = "Jenny Rosen"
        billingDetails.address = address
        let paymentMethod = try await STPAPIClient(publishableKey: publishableKey).createPaymentMethod(
            with: .init(card: cardParams, billingDetails: billingDetails, allowRedisplay: .always, metadata: nil)
        )

        // ...and attach it to the Customer
        _ = try await returningCustomerPlaygroundRequest(
            endpoint: "attach_payment_method",
            parameters: [
                "merchant": merchant,
                "payment_method_id": paymentMethod.stripeId,
                "request_params": ["customer": customerID],
            ]
        )
        return (customerID, paymentMethod.stripeId)
    }

    /// Creates a card-only $20 Checkout Session for an existing Customer with automatic tax. Unlike
    /// `STPTestingAPIClient.createCheckoutSession`, it sends `customer_update[address]=auto`, which
    /// Checkout requires for automatic tax with an existing Customer that has no address, and
    /// `invoice_creation`.
    private func createReturningCustomerTaxCheckoutSession(
        customerID: String
    ) async throws -> STPTestingAPIClient.CreateCheckoutSessionResponse {
        let merchant = Self.returningCustomerMerchant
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
                                    "unit_amount": 2000,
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
            "automatic_tax": ["enabled": true],
            // Checkout rejects this session's automatic tax unless it also creates an invoice,
            // so send this as the Checkout Playground does.
            "invoice_creation": ["enabled": true],
            "customer": customerID,
            "customer_update": ["address": "auto"],
        ]

        // Create the session
        let sessionResponse = try await returningCustomerPlaygroundRequest(
            endpoint: "create_checkout_session",
            parameters: [
                "merchant": merchant,
                "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
                "request_params": sessionParameters,
            ]
        )
        // ...and fetch the merchant's publishable key
        let keyResponse = try await returningCustomerPlaygroundRequest(endpoint: "publishable_key?merchant=\(merchant)")
        return .init(
            id: try XCTUnwrap(sessionResponse["id"] as? String),
            clientSecret: try XCTUnwrap(sessionResponse["client_secret"] as? String),
            publishableKey: try XCTUnwrap(keyResponse["publishable_key"] as? String)
        )
    }

    /// Sends a request to the playground backend and returns its JSON response. Sends a GET when
    /// `parameters` is nil and a JSON POST otherwise.
    private func returningCustomerPlaygroundRequest(
        endpoint: String,
        parameters: [String: Any]? = nil
    ) async throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: STPTestingAPIClient.STPTestingPlaygroundBackendURL + endpoint))
        var request = URLRequest(url: url)
        request.httpMethod = parameters == nil ? "GET" : "POST"
        if let parameters {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        }
        let session = URLSession(configuration: STPTestingAPIClient.shared.sessionConfig)
        let (data, response) = try await session.data(for: request)
        let statusCode = try XCTUnwrap(response as? HTTPURLResponse).statusCode
        guard (200..<300).contains(statusCode) else {
            throw NSError(
                domain: "CheckoutReturningCustomerInitialSelectionTests",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Playground \(endpoint) failed: \(String(data: data, encoding: .utf8) ?? "")"]
            )
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
