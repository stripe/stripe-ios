//
//  CheckoutSheetRemovedCardCancelReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
import UIKit
import XCTest

/// When the customer removes their selected saved card in Payment Element's sheet and then closes
/// the sheet without continuing, `session.paymentOption` should stop describing the removed card,
/// and confirming shouldn't try to pay with it.
@MainActor
final class CheckoutSheetRemovedCardCancelReproTests: XCTestCase {

    /// The playground merchant that this test uses.
    private static let merchant = "US"

    func testLiveRemovingSelectedCardInSheetThenCancelingDropsItFromSessionAndConfirm() async throws {
        // Talk to the live test backend instead of recorded or stubbed network traffic.
        HTTPStubs.removeAllStubs()

        // Given a fresh Customer with two saved cards, a Visa 4242 and a Mastercard 4444
        let (customerID, savedCardIDs) = try await createCustomerWithTwoSavedCards()
        // ...with nothing remembered for them on this device, so Payment Element picks its default
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID)
        defer { CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: customerID) }
        // ...and a card-only Checkout Session for that Customer that allows removing saved cards
        let response = try await createCheckoutSessionAllowingRemoval(customerID: customerID)

        // ...and a controller whose Payment Element uses the vertical sheet. There is no Apple Pay
        // merchant identifier, so Apple Pay is off and a saved card is selected by default.
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.paymentMethodLayout = .vertical
        configuration.paymentElement = paymentElementConfiguration
        let checkout = try await CheckoutElementsController(configuration: configuration)
        try await checkout.awaitPendingOperations()
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        let flowController = paymentElement.paymentSheetFlowController

        // Then, as preconditions, the session is for the Customer and allows removing saved cards
        XCTAssertEqual(checkout.session.customer?.id, customerID, "Precondition: session Customer")
        XCTAssertTrue(checkout.session.canDetachPaymentMethod, "Precondition: the session allows removing saved payment methods")
        XCTAssertFalse(checkout.isUpdating, "Precondition: the controller is idle after loading")
        // ...and Apple Pay is off, so it can't be the default selection
        XCTAssertFalse(
            PaymentSheet.isApplePayEnabled(elementsSession: embedded.elementsSession, configuration: embedded.configuration),
            "Precondition: Apple Pay is off for Payment Element"
        )
        // ...and Payment Element lists both saved cards
        XCTAssertEqual(
            Set(embedded.savedPaymentMethods.map(\.stripeId)),
            Set(savedCardIDs),
            "Precondition: Payment Element lists both saved cards"
        )
        // ...and has one of them selected. Call it the removed card, and the other one the remaining card.
        guard case .saved(let removedCard, _)? = embedded._paymentOption else {
            XCTFail("Precondition: expected a saved card to be selected on load, got \(String(describing: embedded._paymentOption))")
            return
        }
        guard let remainingCard = embedded.savedPaymentMethods.first(where: { $0.stripeId != removedCard.stripeId }),
              let removedLast4 = removedCard.card?.last4 else {
            XCTFail("Precondition: expected a second saved card and the selected card's last 4 digits")
            return
        }
        let removedCardID = removedCard.stripeId
        let removedCardDescription = "saved card \(removedCardID) (•••• \(removedLast4))"
        // ...and the session's payment option shows the selected card
        XCTAssertTrue(
            checkout.session.paymentOption?.sublabel?.contains(removedLast4) ?? false,
            "Precondition: the session's payment option is the selected card, got \(describeSheetRemovalOption(checkout.session.paymentOption))"
        )
        // ...and the embedded view, not the sheet, is the source of the session's payment option
        XCTAssertFalse(
            paymentElement.paymentOptionSourceOfTruthIsFlowController,
            "Precondition: the session's payment option comes from the embedded view before the sheet is used"
        )
        // ...and the sheet is the vertical layout, with both cards and the same card selected
        guard let sheet = flowController.viewController as? PaymentSheetVerticalViewController else {
            XCTFail("Precondition: expected the vertical sheet, got \(type(of: flowController.viewController))")
            return
        }
        XCTAssertEqual(
            Set(sheet.savedPaymentMethods.map(\.stripeId)),
            Set(savedCardIDs),
            "Precondition: the sheet lists both saved cards"
        )
        XCTAssertEqual(
            sheet.selectedPaymentOption?.savedPaymentMethod?.stripeId,
            removedCardID,
            "Precondition: the sheet starts with the same card selected"
        )
        XCTAssertNotNil(sheet.checkout, "Precondition: the sheet removes saved cards through the controller")

        // When the merchant presents Payment Element as a sheet
        let presenter = UIViewController()
        let sheetClosed = expectation(description: "Payment Element sheet closed")
        paymentElement.present(from: presenter) {
            sheetClosed.fulfill()
        }
        // ...and the customer opens the sheet's saved card list, the way its "View more" button does
        let manageScreen = VerticalSavedPaymentMethodsViewController(
            configuration: sheet.configuration,
            customerProvider: sheet.loadResult.customerProvider,
            checkoutSavedPaymentMethodUpdater: sheet.checkout,
            selectedPaymentMethod: sheet.selectedPaymentOption?.savedPaymentMethod,
            paymentMethods: sheet.savedPaymentMethods,
            elementsSession: sheet.elementsSession,
            analyticsHelper: sheet.analyticsHelper,
            defaultPaymentMethod: sheet.defaultPaymentMethod
        )
        manageScreen.delegate = sheet
        XCTAssertTrue(manageScreen.canRemovePaymentMethods, "Precondition: the sheet's saved card list offers Remove")
        // ...and taps Edit, opens the selected card's editor, and confirms Remove
        manageScreen.didSelectEditSavedPaymentMethodsButton()
        let editor = UpdatePaymentMethodViewController(
            removeSavedPaymentMethodMessage: nil,
            configuration: .init(
                paymentMethod: removedCard,
                appearance: sheet.configuration.appearance,
                billingDetailsCollectionConfiguration: sheet.configuration.billingDetailsCollectionConfiguration,
                hostedSurface: .paymentSheet,
                checkoutSessionID: checkout.session.id,
                canRemove: manageScreen.canRemovePaymentMethods,
                canUpdate: true,
                isCBCEligible: false
            )
        )
        editor.delegate = manageScreen
        manageScreen.didRemove(viewController: editor, paymentMethod: removedCard)
        // ...and the server finishes detaching the card, which the controller commits to its session
        let didCommitDetach = await waitForSheetRemovalCondition(timeout: 30) {
            guard let paymentMethods = checkout.session.customer?.paymentMethods else { return false }
            return !paymentMethods.contains { $0.stripeId == removedCardID }
        }
        guard didCommitDetach else {
            XCTFail(
                "Precondition: the controller's session should stop listing \(removedCardDescription) after the detach. "
                    + "Listed: \(String(describing: checkout.session.customer?.paymentMethods.map(\.stripeId)))"
            )
            return
        }
        try await checkout.awaitPendingOperations()
        XCTAssertEqual(
            checkout.session.customer?.paymentMethods.map(\.stripeId),
            [remainingCard.stripeId],
            "Precondition: the server's response lists only the remaining card"
        )
        // ...and the customer then swipes the sheet away without tapping Continue
        manageScreen.didTapOrSwipeToDismiss()
        await fulfillment(of: [sheetClosed], timeout: 5)
        // Keep the saved card list alive until its delayed completion has closed the sheet
        withExtendedLifetime(manageScreen) {}

        // Then, as preconditions, the controller is idle and the embedded view is still the source
        // of the session's payment option, since the customer canceled
        XCTAssertFalse(checkout.isUpdating, "Precondition: the controller has no pending updates")
        XCTAssertFalse(
            paymentElement.paymentOptionSourceOfTruthIsFlowController,
            "Precondition: canceling the sheet leaves the embedded view as the source of the session's payment option"
        )
        // ...and the sheet itself dropped the removed card from its list and its selection
        XCTAssertFalse(
            flowController.viewController.savedPaymentMethods.contains { $0.stripeId == removedCardID },
            "Precondition: the sheet no longer lists the removed card"
        )
        XCTAssertNotEqual(
            flowController.internalPaymentOption?.savedPaymentMethod?.stripeId,
            removedCardID,
            "Precondition: the sheet no longer selects the removed card"
        )

        // Then the session's payment option no longer shows the removed card
        let sessionPaymentOption = describeSheetRemovalOption(checkout.session.paymentOption)
        XCTAssertFalse(
            checkout.session.paymentOption?.sublabel?.contains(removedLast4) ?? false,
            "After the customer removed \(removedCardDescription) in Payment Element's sheet and closed the sheet, "
                + "session.paymentOption still shows the removed card (\(sessionPaymentOption)), so the merchant's Pay button stays enabled for it"
        )
        // ...and the embedded view no longer lists the removed card
        XCTAssertFalse(
            embedded.savedPaymentMethods.contains { $0.stripeId == removedCardID },
            "Payment Element's embedded view still lists the removed \(removedCardDescription)"
        )
        // ...and confirming wouldn't send the removed card
        let flow = checkout.makeConfirmationFlow(for: paymentElement, presentingViewController: presenter)
        var confirmedPaymentMethodID: String?
        if case .paymentMethod(let parameters, _)? = flow, case .saved(let paymentMethod, _) = parameters.option {
            confirmedPaymentMethodID = paymentMethod.stripeId
        }
        XCTAssertNotEqual(
            confirmedPaymentMethodID,
            removedCardID,
            "confirm() would send the removed \(removedCardDescription) as the payment method, because the embedded view still has it selected"
        )
        // ...and while the session still offers a payment option, confirming with it succeeds
        if checkout.session.paymentOption != nil {
            let result = await checkout.confirm(from: presenter)
            switch result {
            case .completed:
                break
            case .canceled:
                XCTFail("confirm() was canceled after the customer removed \(removedCardDescription) in the sheet")
            case .failed(let error):
                XCTFail(
                    "confirm() failed after the customer removed \(removedCardDescription) in the sheet and closed it. "
                        + "It sent payment method \(confirmedPaymentMethodID ?? "none"). Error: \(String(describing: error))"
                )
            }
        }
    }

    // MARK: - Helpers

    /// Describes a session payment option briefly, so assertion failures stay readable.
    private func describeSheetRemovalOption(_ paymentOption: CheckoutElementsController.Session.PaymentOptionDisplayData?) -> String {
        guard let paymentOption else {
            return "nil"
        }
        return "\(paymentOption.paymentMethodType) \(paymentOption.label) \(paymentOption.sublabel ?? "")"
    }

    /// Polls `condition` until it's true or `timeout` passes. Returns whether it became true.
    private func waitForSheetRemovalCondition(
        timeout: TimeInterval,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                return false
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }

    /// Creates a Customer with an attached Visa 4242 and Mastercard 4444 that can be redisplayed,
    /// and returns the Customer and card IDs.
    private func createCustomerWithTwoSavedCards() async throws -> (customerID: String, paymentMethodIDs: [String]) {
        // Create the Customer
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "sheet-card-removal@example.com",
            merchantCountry: Self.merchant
        )

        // ...and fetch the merchant's publishable key to create the cards with
        let keyResponse = try await sheetCardRemovalPlaygroundRequest(endpoint: "publishable_key?merchant=\(Self.merchant)")
        let publishableKey = try XCTUnwrap(keyResponse["publishable_key"] as? String)
        let apiClient = STPAPIClient(publishableKey: publishableKey)

        // ...and create and attach each card
        var paymentMethodIDs: [String] = []
        for cardNumber in ["4242424242424242", "5555555555554444"] {
            let cardParams = STPPaymentMethodCardParams()
            cardParams.number = cardNumber
            cardParams.expMonth = 12
            cardParams.expYear = 2040
            cardParams.cvc = "123"
            let paymentMethod = try await apiClient.createPaymentMethod(
                with: .init(card: cardParams, billingDetails: nil, allowRedisplay: .always, metadata: nil)
            )
            _ = try await sheetCardRemovalPlaygroundRequest(
                endpoint: "attach_payment_method",
                parameters: [
                    "merchant": Self.merchant,
                    "payment_method_id": paymentMethod.stripeId,
                    "request_params": ["customer": customerID],
                ]
            )
            paymentMethodIDs.append(paymentMethod.stripeId)
        }
        return (customerID, paymentMethodIDs)
    }

    /// Creates a card-only $20 Checkout Session for an existing Customer that allows removing saved
    /// payment methods. `STPTestingAPIClient.createCheckoutSession` can't enable
    /// `saved_payment_method_options[payment_method_remove]`.
    private func createCheckoutSessionAllowingRemoval(
        customerID: String
    ) async throws -> (clientSecret: String, publishableKey: String) {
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
        let sessionResponse = try await sheetCardRemovalPlaygroundRequest(
            endpoint: "create_checkout_session",
            parameters: [
                "merchant": Self.merchant,
                "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
                "request_params": sessionParameters,
            ]
        )
        // ...and fetch the merchant's publishable key
        let keyResponse = try await sheetCardRemovalPlaygroundRequest(endpoint: "publishable_key?merchant=\(Self.merchant)")
        return (
            clientSecret: try XCTUnwrap(sessionResponse["client_secret"] as? String),
            publishableKey: try XCTUnwrap(keyResponse["publishable_key"] as? String)
        )
    }

    /// Sends a request to the playground backend and returns its JSON response. Sends a GET when
    /// `parameters` is nil and a JSON POST otherwise.
    private func sheetCardRemovalPlaygroundRequest(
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
                domain: "CheckoutSheetRemovedCardCancelReproTests",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Playground \(endpoint) failed: \(String(data: data, encoding: .utf8) ?? "")"]
            )
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
