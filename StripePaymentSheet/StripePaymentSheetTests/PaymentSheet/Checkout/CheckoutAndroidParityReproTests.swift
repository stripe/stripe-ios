//
//  CheckoutAndroidParityReproTests.swift
//  StripePaymentSheetTests
//

@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

/// Live-backend repros for Android Checkout bugs checked against iOS. These run against the test backend without network stubs.
@MainActor
final class CheckoutAndroidParityReproTests: XCTestCase {
    private let returnURL = "stripe-ios-test://checkout-return"

    // MARK: - updateEmail validation (Android bug bash: "no validation on email address")

    func testUpdateEmailRejectsInvalidEmail() async throws {
        // Given a Checkout Session without a server email
        let checkout = try await makeCheckout(sessionResponse: try await STPTestingAPIClient.shared.createCheckoutSession(returnURL: returnURL))

        // When the merchant updates the email to a value that isn't an email address
        var updateError: Error?
        do {
            try await checkout.updateEmail("not-an-email")
        } catch {
            updateError = error
        }

        // Then the update is rejected and the session keeps no email
        XCTAssertNotNil(updateError, "updateEmail accepted an invalid email")
        XCTAssertNil(checkout.session.email)
    }

    // MARK: - Wallet tax region left in place (Android #37, Apple Pay failure-then-dismiss path)

    func testCardPaymentAfterWalletChangedTaxRegionCompletes() async throws {
        // Given a shipping-taxed session with shipping address A, whose tax is reflected in the totals
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            merchantCountry: "us_tax",
            automaticTax: true,
            returnURL: returnURL,
            allowedShippingCountries: ["US"],
            customerEmail: "wallet-tax@example.com"
        )
        let checkout = try await makeCheckout(sessionResponse: sessionResponse)
        let addressA = CheckoutElementsController.Address(country: "US", line1: "456 Oak Ave", city: "Los Angeles", state: "CA", postalCode: "90001")
        try await checkout.updateShippingAddress(name: "Jane Doe", address: addressA)
        let totalForA = checkout.session.totals.total.minorUnitsAmount

        // ...and Apple Pay set the tax region to its own address B while the sheet was open, then its payment failed and
        // the sheet was dismissed, which leaves B in place (CheckoutApplePayContext's `.error` dismissal doesn't restore it)
        let addressB = CheckoutElementsController.Address(country: "US", city: "Portland", state: "OR", postalCode: "97204")
        _ = try await checkout.updateTaxRegionWithoutEnqueueing(
            address: addressB,
            canUpdateWhileSheetPresented: true,
            confirmationSource: .expressCheckoutElement
        )
        XCTAssertEqual(checkout.session.shippingAddress?.address.postalCode, "90001")
        XCTAssertNotEqual(checkout.session.totals.total.minorUnitsAmount, totalForA, "Precondition: B must change the total")

        // When the customer then pays with a card in Payment Element
        selectCard(on: checkout, savesPaymentMethod: false)
        let result = await checkout.confirm(from: UIViewController())

        // Then the payment completes, taxed for shipping address A
        guard case .completed = result else {
            return XCTFail("Card payment after the wallet tax-region change failed: \(result)")
        }
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, totalForA)
    }

    // MARK: - Klarna form email vs checkout email (Android bug bash)

    func testKlarnaConfirmAcceptsFormEmailDifferentFromCheckoutEmail() async throws {
        // Given a Klarna-enabled session with a server email
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["card", "klarna"],
            returnURL: returnURL,
            customerEmail: "checkout-email@example.com"
        )
        let checkout = try await makeCheckout(sessionResponse: sessionResponse)
        let session = checkout.session

        // When confirming Klarna with a different email in Klarna's form, as Checkout's confirm does
        let billingDetails = STPPaymentMethodBillingDetails()
        billingDetails.email = "klarna-form-email@example.com"
        billingDetails.address = STPPaymentMethodAddress()
        billingDetails.address?.country = "US"
        let paymentMethodData = STPPaymentMethodParams(klarna: STPPaymentMethodKlarnaParams(), billingDetails: billingDetails, metadata: nil)
        let requestParameters = CheckoutSessionConfirmationRequestParameters.createWithPaymentMethodData(
            sessionId: session.id,
            clientSecret: session.clientSecret,
            paymentMethodData: paymentMethodData,
            confirmationSource: .paymentElement,
            expectedAmount: session.amount,
            savePaymentMethod: nil,
            returnURL: returnURL,
            shipping: nil,
            paymentMethodOptions: nil,
            clientAttributionMetadata: STPClientAttributionMetadata.makeClientAttributionMetadata(
                checkoutSession: session,
                attribution: .init(confirmingElement: .paymentElement, configuredElements: [.paymentElement])
            ),
            collectedInformation: .init(email: session.localState.email),
            passiveCaptchaToken: nil
        )

        // Then the server accepts the confirmation and hands back Klarna's redirect
        do {
            let response = try await checkout.configuration.apiClient.confirmCheckoutSession(with: requestParameters)
            XCTAssertEqual(response.paymentResponse?.paymentIntent?.status, .requiresAction)
        } catch {
            XCTFail("Klarna confirmation with a different form email was rejected: \(error.nonGenericDescription)")
        }
    }

    // MARK: - Helpers

    private func makeCheckout(
        sessionResponse: STPTestingAPIClient.CreateCheckoutSessionResponse
    ) async throws -> CheckoutElementsController {
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: returnURL
        )
        configuration.apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)
        configuration.paymentElement = .init()
        makeKeyWindow()
        return try await CheckoutElementsController(configuration: configuration)
    }

    /// Passive hCaptcha needs a key window in the app's scene for its web view, or confirmation sends no token.
    private func makeKeyWindow() {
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
    }

    private func selectCard(on checkout: CheckoutElementsController, savesPaymentMethod: Bool) {
        let paymentElement = checkout.getPaymentElement()
        let confirmParams = IntentConfirmParams(type: .stripe(.card))
        confirmParams.paymentMethodParams.card = STPPaymentMethodCardParams()
        confirmParams.paymentMethodParams.card?.number = "4242424242424242"
        confirmParams.paymentMethodParams.card?.expMonth = 12
        confirmParams.paymentMethodParams.card?.expYear = 2040
        confirmParams.paymentMethodParams.card?.cvc = "123"
        confirmParams.saveForFutureUseCheckboxState = savesPaymentMethod ? .selected : .hidden
        confirmParams.setDefaultBillingDetailsIfNecessary(
            for: paymentElement.embeddedPaymentElement.configuration
        )
        paymentElement.embeddedPaymentElement._test_paymentOption = .new(confirmParams: confirmParams)
        paymentElement.embeddedPaymentElementDidUpdatePaymentOption(
            embeddedPaymentElement: paymentElement.embeddedPaymentElement
        )
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "card")
    }
}
