//
//  CheckoutZeroAmountSaveCheckboxReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

@MainActor
final class CheckoutZeroAmountSaveCheckboxReproTests: XCTestCase {

    /// On a $0 Checkout Session that offers to save payment methods, Payment Element's card form
    /// shows the save checkbox. When the customer checks it, /confirm should send
    /// `collected_information[save_payment_method]=true`, and the card should be shown to the
    /// customer the next time they check out.
    func testLiveZeroAmountCheckedSaveBoxIsSentAndCardIsRedisplayed() async throws {
        // Talk to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()
        // Remove the /confirm recorder installed below once the test ends
        addTeardownBlock {
            HTTPStubs.removeAllStubs()
        }

        // Given a fresh Customer with an email and no saved payment methods
        let customerID = try await STPTestingAPIClient.shared.createCheckoutCustomer(
            email: "zero-amount-save@example.com"
        )
        // ...and a card-only $0 Checkout Session for that Customer that offers to save new payment methods
        let response = try await createZeroAmountSaveEnabledSession(customerID: customerID)
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        // No Apple Pay merchant identifier is set, so Apple Pay can't be selected
        configuration.paymentElement = .init()
        // Passive hCaptcha needs a key window so confirmation can send a token
        let window = makeZeroAmountSaveKeyWindow()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 0, "Precondition: the session totals $0")
        XCTAssertEqual(checkout.session.paymentStatus, .noPaymentRequired, "Precondition: the session needs no payment")
        XCTAssertEqual(checkout.session.customer?.id, customerID, "Precondition: the session is for the Customer")
        XCTAssertEqual(
            checkout.session.customer?.paymentMethods.map(\.stripeId),
            [],
            "Precondition: the Customer has no saved payment methods yet"
        )
        XCTAssertEqual(
            checkout.session.savedPaymentMethodsOfferSave?.enabled,
            true,
            "Precondition: the session offers to save payment methods"
        )

        // When the customer opens the card form in Payment Element. The sheet is presented from a view
        // controller outside the window, so it isn't shown on screen, but its form is built as usual.
        embedded.presentingViewController = UIViewController()
        let cardRow = try XCTUnwrap(
            embedded.embeddedPaymentMethodsView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) },
            "Precondition: Payment Element offers card"
        )
        embedded.embeddedPaymentMethodsView.didTap(rowButton: cardRow)
        let formViewController = try XCTUnwrap(
            embedded.selectedFormViewController,
            "Precondition: tapping card opens its form"
        )
        let form = formViewController.form

        // ...and the form shows the save checkbox
        let saveCheckbox = try XCTUnwrap(
            form.getCheckboxElement(startingWith: "Save payment details to"),
            "Precondition: the card form has a save checkbox"
        )
        XCTAssertFalse(saveCheckbox.checkboxButton.isHidden, "Precondition: the save checkbox is shown to the customer")

        // ...and the customer enters a card
        for (label, text) in [("Card number", "4242424242424242"), ("MM / YY", "1240"), ("CVC", "123")] {
            let field: TextFieldElement? = form.getTextFieldElement(label)
            try XCTUnwrap(field, "Precondition: the card form has a \(label) field").setText(text)
        }
        // The ZIP field is only there when the form collects a postal code
        let zipField: TextFieldElement? = form.getTextFieldElement("ZIP")
        zipField?.setText("94103")
        // ...and sees the form, including the mandate text that a $0 session shows for saving the card
        sendEventToSubviews(.viewDidAppear, from: form.view)

        // ...and checks the save box, notifying the form the way a tap does
        saveCheckbox.isSelected = true
        saveCheckbox.didToggleCheckbox()
        // Check the form's output before tapping its primary button, which asserts if the form has no payment option
        guard case .new(let formConfirmParams) = formViewController.selectedPaymentOption else {
            return XCTFail(
                "Precondition: the completed card form should produce a new card, got "
                    + String(describing: formViewController.selectedPaymentOption)
            )
        }
        XCTAssertEqual(
            formConfirmParams.saveForFutureUseCheckboxState,
            .selected,
            "Precondition: the card form reports the save box as checked"
        )

        // ...and taps the form's primary button, which makes the card Payment Element's selection. The
        // form syncs billing details before it continues, so wait until it has continued and the
        // session has the card.
        formViewController.didTapPrimaryButton()
        try await waitUntilZeroAmountSaveCondition {
            formViewController.paymentOptionToRestoreOnCancellation != nil
                && checkout.session.paymentOption?.paymentMethodType == "card"
        }
        guard case .new(let selectedConfirmParams) = embedded._paymentOption else {
            return XCTFail(
                "Precondition: Payment Element should have the new card selected, got "
                    + String(describing: embedded._paymentOption)
            )
        }
        XCTAssertEqual(
            selectedConfirmParams.saveForFutureUseCheckboxState,
            .selected,
            "Precondition: Payment Element's selected card has the save box checked"
        )

        // ...and the /confirm requests are recorded as they're sent. Returning false lets every request
        // go to the live backend.
        let sessionID = checkout.session.id
        let confirmRequests = ZeroAmountSaveConfirmRequests()
        stub { request in
            if request.httpMethod == "POST",
               request.url?.path == "/v1/checkout_client/\(sessionID)/confirm",
               // Read the copy of the body that OHHTTPStubs keeps, so the request's stream isn't consumed
               let body = request.ohhttpStubs_httpBody {
                var bodyRequest = request
                bodyRequest.httpBody = body
                confirmRequests.append(bodyRequest)
            }
            return false
        } response: { _ in
            HTTPStubsResponse(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorUnknown))
        }

        // When the merchant confirms
        let presentingViewController = try XCTUnwrap(window.rootViewController)
        let result = await checkout.confirm(from: presentingViewController)

        // Then, as preconditions, confirmation completed the $0 session
        guard case .completed(let paymentStatus) = result else {
            return XCTFail("Precondition: confirming the new card should complete the $0 session, got \(result)")
        }
        XCTAssertEqual(paymentStatus, .noPaymentRequired, "Precondition: the session completed with no payment required")
        // ...and one /confirm request carried the new card, with the checked box sent as allow_redisplay=always
        let requests = confirmRequests.all
        XCTAssertEqual(requests.count, 1, "Precondition: expected one /confirm request, got \(requests.count)")
        let confirmRequest = try XCTUnwrap(requests.first, "Precondition: a /confirm request was sent")
        let confirmParameters = RequestBodyTestHelpers.formEncodedBodyParams(from: confirmRequest)
        XCTAssertEqual(
            confirmParameters["payment_method_data[type]"],
            "card",
            "Precondition: /confirm sent the new card's payment method data"
        )
        XCTAssertEqual(
            confirmParameters["payment_method_data[allow_redisplay]"],
            "always",
            "Precondition: /confirm sent the checked save box as payment_method_data[allow_redisplay]"
        )

        // Then /confirm tells the server that the customer checked the save box
        let sentSavePaymentMethod = confirmParameters["collected_information[save_payment_method]"]
        XCTAssertEqual(
            sentSavePaymentMethod,
            "true",
            "The customer checked the save box shown on a $0 session, but /confirm "
                + (sentSavePaymentMethod.map { "sent collected_information[save_payment_method]=\($0)" }
                    ?? "omitted collected_information[save_payment_method]")
        )

        // When the customer comes back in a new Checkout Session that lists every saved payment method
        let attachedCards = try await loadZeroAmountSaveCustomerPaymentMethods(
            customerID: customerID,
            allowRedisplayFilters: ["always", "limited", "unspecified"]
        )

        // Then, as a precondition, the $0 confirmation attached exactly one card to the Customer
        XCTAssertEqual(
            attachedCards.count,
            1,
            "Precondition: the $0 confirmation should attach the new card to the Customer, got \(attachedCards.map(\.stripeId))"
        )
        let savedCard = try XCTUnwrap(attachedCards.first, "Precondition: the Customer has the new card")
        let savedCardAllowRedisplay = savedCard.allResponseFields["allow_redisplay"] as? String ?? "not returned"

        // When the customer comes back in a new Checkout Session with the default redisplay filters
        let redisplayedCards = try await loadZeroAmountSaveCustomerPaymentMethods(
            customerID: customerID,
            allowRedisplayFilters: nil
        )

        // Then the card they chose to save is shown to them
        XCTAssertTrue(
            redisplayedCards.contains { $0.stripeId == savedCard.stripeId },
            "The card the customer chose to save on the $0 session isn't shown in their next Checkout Session, "
                + "so the checked save box was ignored (the card's allow_redisplay is \(savedCardAllowRedisplay))"
        )
    }

    // MARK: - Helpers

    /// The playground merchant that this test uses.
    private static let zeroAmountSaveMerchant = "US"

    /// Creates a card-only $0 Checkout Session for an existing Customer that offers to save new payment
    /// methods. `STPTestingAPIClient.createCheckoutSession` can't enable
    /// `saved_payment_method_options[payment_method_save]`.
    private func createZeroAmountSaveEnabledSession(
        customerID: String
    ) async throws -> STPTestingAPIClient.CreateCheckoutSessionResponse {
        let merchant = Self.zeroAmountSaveMerchant
        // Matches the line item that `STPTestingAPIClient.createCheckoutSession` sends, at $0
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
                                    "unit_amount": 0,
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
            "customer": customerID,
            "saved_payment_method_options": [
                "payment_method_save": "enabled",
            ],
        ]

        // Create the session
        let sessionResponse = try await zeroAmountSavePlaygroundRequest(
            endpoint: "create_checkout_session",
            parameters: [
                "merchant": merchant,
                "stripe_version": STPTestingAPIClient.checkoutMobileElementsAPISettings,
                "request_params": sessionParameters,
            ]
        )
        // ...and fetch the merchant's publishable key
        let keyResponse = try await zeroAmountSavePlaygroundRequest(endpoint: "publishable_key?merchant=\(merchant)")
        return .init(
            id: try XCTUnwrap(sessionResponse["id"] as? String),
            clientSecret: try XCTUnwrap(sessionResponse["client_secret"] as? String),
            publishableKey: try XCTUnwrap(keyResponse["publishable_key"] as? String)
        )
    }

    /// Creates a new $20 Checkout Session for the Customer, loads it the way a returning customer would,
    /// and returns the saved payment methods the server lists for them. A nil filter list uses the
    /// server's default `allow_redisplay_filters`.
    private func loadZeroAmountSaveCustomerPaymentMethods(
        customerID: String,
        allowRedisplayFilters: [String]?
    ) async throws -> [STPPaymentMethod] {
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            customerID: customerID,
            savedPaymentMethodAllowRedisplayFilters: allowRedisplayFilters
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        let checkout = try await CheckoutElementsController(configuration: configuration)
        XCTAssertEqual(checkout.session.customer?.id, customerID, "Precondition: the new session is for the Customer")
        return checkout.session.customer?.paymentMethods ?? []
    }

    /// Makes a key window in the app's scene, which passive hCaptcha needs for its web view during confirmation.
    private func makeZeroAmountSaveKeyWindow() -> UIWindow {
        let window: UIWindow
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        return window
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitUntilZeroAmountSaveCondition(
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Condition not met within \(timeout) seconds", file: file, line: line)
                throw ZeroAmountSaveTimeoutError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Sends a request to the playground backend and returns its JSON response. Sends a GET when
    /// `parameters` is nil and a JSON POST otherwise.
    private func zeroAmountSavePlaygroundRequest(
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
                domain: "CheckoutZeroAmountSaveCheckboxReproTests",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Playground \(endpoint) failed: \(String(data: data, encoding: .utf8) ?? "")"]
            )
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

/// Thrown when a polled condition isn't met in time.
private struct ZeroAmountSaveTimeoutError: Error {}

/// The /confirm requests a test has seen, with their bodies attached. OHHTTPStubs checks requests off
/// the main thread, so access is locked.
private final class ZeroAmountSaveConfirmRequests: @unchecked Sendable {

    private let lock = NSLock()
    private var requests: [URLRequest] = []

    var all: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func append(_ request: URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
    }
}
