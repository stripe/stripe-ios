//
//  CheckoutSavedCardRemovalFailureTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import XCTest

extension CheckoutTests {

    /// When removing a saved card fails, for example because the device is offline, Payment Element
    /// should keep listing the card, since it is still attached to the Customer. It shouldn't hide
    /// the card as if the removal had worked.
    func testLiveFailedSavedCardRemovalKeepsCardListed() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a fresh Customer with one saved Visa 4242
        let (customerID, savedCardID) = try await createCustomerWithSavedCardForRemoval()
        // ...and a card-only $20 Checkout Session for that Customer that allows removing saved
        // payment methods, without automatic tax
        let response = try await createCheckoutSessionAllowingRemoval(customerID: customerID)

        // ...and a controller with Payment Element loaded for that session
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.paymentElement = PaymentElement.Configuration()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement

        // Then, as preconditions, the session is for the Customer and allows removal
        XCTAssertEqual(checkout.session.customer?.id, customerID, "Precondition: session Customer")
        XCTAssertTrue(checkout.session.canDetachPaymentMethod, "Precondition: the session allows removing saved payment methods")
        // ...and Payment Element lists exactly the saved card and offers to remove it, as its
        // editor would
        XCTAssertEqual(
            embedded.savedPaymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: Payment Element lists exactly the saved card"
        )
        let card = try XCTUnwrap(embedded.savedPaymentMethods.first)
        let canRemove = embedded.elementsSession.paymentMethodRemoveLast(configuration: embedded.configuration)
            && embedded.loadResult.customerProvider.allowsPaymentMethodRemoval(elementsSession: embedded.elementsSession)
        XCTAssertTrue(canRemove, "Precondition: Payment Element's editor offers Remove for the saved card")

        // ...and the request that detaches the card fails as if the device were offline. Every
        // other request still goes to the live backend.
        let sessionID = checkout.session.id
        let detachFailed = expectation(description: "The detach request was sent and failed")
        stub { request in
            // Read the body that OHHTTPStubs keeps a copy of, so that the stream of requests that
            // aren't stubbed isn't consumed
            let body = request.ohhttpStubs_httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return request.httpMethod == "POST"
                && request.url?.path == "/v1/checkout_client/\(sessionID)/update"
                && body.contains("payment_method_to_detach=\(savedCardID)")
        } response: { _ in
            detachFailed.fulfill()
            return HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
        }

        // When the customer confirms Remove in Payment Element's editor for the card
        let editor = UpdatePaymentMethodViewController(
            removeSavedPaymentMethodMessage: nil,
            configuration: .init(
                paymentMethod: card,
                appearance: embedded.configuration.appearance,
                billingDetailsCollectionConfiguration: embedded.configuration.billingDetailsCollectionConfiguration,
                hostedSurface: .paymentSheet,
                checkoutSessionID: sessionID,
                canRemove: canRemove,
                canUpdate: true,
                isCBCEligible: false
            )
        )
        editor.delegate = embedded
        embedded.didRemove(viewController: editor, paymentMethod: card)
        // ...and the detach request fails
        await fulfillment(of: [detachFailed], timeout: 10)
        // ...and the controller finishes handling the failure. Any error is ignored here, since the
        // operation may already have finished and left the queue.
        try? await checkout.awaitPendingOperations()

        // Then, as preconditions, the controller is idle and its session still lists the card,
        // because the failed detach wasn't committed
        XCTAssertFalse(checkout.isUpdating, "Precondition: the controller has no pending updates")
        XCTAssertEqual(
            checkout.session.customer?.paymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: the controller's session still lists the card after the failed detach"
        )
        // ...and the server still has the card attached to the Customer
        let serverSession = try await checkout.apiClient.retrieveCheckoutSession(
            checkoutSessionId: sessionID,
            clientSecret: checkout.clientSecret
        )
        XCTAssertEqual(
            serverSession.customer?.paymentMethods.map(\.stripeId),
            [savedCardID],
            "Precondition: the failed detach must leave the card attached"
        )

        // Then Payment Element still lists the card
        XCTAssertTrue(
            embedded.savedPaymentMethods.contains { $0.stripeId == savedCardID },
            "Payment Element hid saved card \(savedCardID) after its removal failed, without telling the customer. "
                + "Listed saved payment methods: \(embedded.savedPaymentMethods.map(\.stripeId))"
        )
    }

    // MARK: - Helpers

    /// The playground merchant that this test uses.
    private static let savedCardRemovalMerchant = "US"

    /// Creates a Customer with one attached Visa 4242 that can be redisplayed, the same way the
    /// Checkout Playground's Returning customer does, and returns the Customer and card IDs.
    private func createCustomerWithSavedCardForRemoval() async throws -> (customerID: String, paymentMethodID: String) {
        let merchant = Self.savedCardRemovalMerchant

        // Create the Customer
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "returning-customer@example.com",
            merchantCountry: merchant
        )

        // ...and create a card with the merchant's publishable key
        let keyResponse = try await savedCardRemovalPlaygroundRequest(endpoint: "publishable_key?merchant=\(merchant)")
        let publishableKey = try XCTUnwrap(keyResponse["publishable_key"] as? String)
        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = "4242424242424242"
        cardParams.expMonth = 12
        cardParams.expYear = 2040
        cardParams.cvc = "123"
        let paymentMethod = try await STPAPIClient(publishableKey: publishableKey).createPaymentMethod(
            with: .init(card: cardParams, billingDetails: nil, allowRedisplay: .always, metadata: nil)
        )

        // ...and attach it to the Customer
        _ = try await savedCardRemovalPlaygroundRequest(
            endpoint: "attach_payment_method",
            parameters: [
                "merchant": merchant,
                "payment_method_id": paymentMethod.stripeId,
                "request_params": ["customer": customerID],
            ]
        )
        return (customerID, paymentMethod.stripeId)
    }

    /// Creates a card-only $20 Checkout Session for an existing Customer that allows removing saved
    /// payment methods. `STPTestingAPIClient.createCheckoutSession` can't enable
    /// `saved_payment_method_options[payment_method_remove]`.
    private func createCheckoutSessionAllowingRemoval(
        customerID: String
    ) async throws -> STPTestingAPIClient.CreateCheckoutSessionResponse {
        let merchant = Self.savedCardRemovalMerchant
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
                                    "product_data": ["name": "Test"],
                                ],
                                "quantity": 1,
                            ],
                        ],
                    ],
                ],
            ],
            "customer": customerID,
            "saved_payment_method_options": [
                "payment_method_remove": "enabled",
                "allow_redisplay_filters": ["always", "limited", "unspecified"],
            ],
        ]

        // Create the session
        let sessionResponse = try await savedCardRemovalPlaygroundRequest(
            endpoint: "create_checkout_session",
            parameters: [
                "merchant": merchant,
                "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
                "request_params": sessionParameters,
            ]
        )
        // ...and fetch the merchant's publishable key
        let keyResponse = try await savedCardRemovalPlaygroundRequest(endpoint: "publishable_key?merchant=\(merchant)")
        return .init(
            id: try XCTUnwrap(sessionResponse["id"] as? String),
            clientSecret: try XCTUnwrap(sessionResponse["client_secret"] as? String),
            publishableKey: try XCTUnwrap(keyResponse["publishable_key"] as? String)
        )
    }

    /// Sends a request to the playground backend and returns its JSON response. Sends a GET when
    /// `parameters` is nil and a JSON POST otherwise.
    private func savedCardRemovalPlaygroundRequest(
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
                domain: "CheckoutSavedCardRemovalFailureTests",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Playground \(endpoint) failed: \(String(data: data, encoding: .utf8) ?? "")"]
            )
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
