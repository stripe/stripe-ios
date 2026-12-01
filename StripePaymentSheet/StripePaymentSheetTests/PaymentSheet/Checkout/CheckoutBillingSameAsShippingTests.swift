//
//  CheckoutBillingSameAsShippingTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 11/30/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

extension CheckoutTests {

    func testLiveCardFormPrefillsBillingFromShippingBeforeAndAfterEmailIsSet() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live guest Checkout Session that collects a US shipping address and has no customer_email
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowedShippingCountries: ["US"]
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)
        // ...and a Payment Element with no billing, email, or phone defaults
        configuration.paymentElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        XCTAssertNil(checkout.session.email, "Precondition: the session has no email")
        XCTAssertEqual(checkout.session.allowedShippingCountries, ["US"], "Precondition: the session collects a US shipping address")

        // When the merchant sets the shipping address
        try await checkout.updateShippingAddress(
            name: "Jenny Rosen",
            address: .init(
                country: "US",
                line1: "510 Townsend St",
                city: "San Francisco",
                state: "CA",
                postalCode: "94103"
            )
        )
        let embeddedPaymentElement = checkout.getPaymentElement().embeddedPaymentElement
        XCTAssertEqual(
            embeddedPaymentElement.configuration.shippingDetails()?.address.postalCode,
            "94103",
            "Precondition: Payment Element received the shipping address"
        )
        XCTAssertEqual(
            embeddedPaymentElement.configuration.defaultBillingDetails,
            .init(),
            "Precondition: Payment Element has no billing defaults"
        )

        // ...and the customer opens the card form from the Payment Element view in a window
        let window = try await makeBillingSameAsShippingWindow()
        let host = try XCTUnwrap(window.rootViewController)
        host.view.addSubview(checkout.getPaymentElement().uiView)
        let formViewControllerBeforeEmail = try await openCardForm(in: embeddedPaymentElement, presentedFrom: host)
        let sectionBeforeEmail = try XCTUnwrap(
            billingAddressSection(in: formViewControllerBeforeEmail),
            "Precondition: the card form has a billing address section"
        )

        // Then the billing section offers a checked same-as-shipping checkbox, prefilled from shipping
        XCTAssertFalse(sectionBeforeEmail.sameAsCheckbox.view.isHidden, "Before email: the same-as-shipping checkbox should be shown")
        XCTAssertTrue(sectionBeforeEmail.sameAsCheckbox.isSelected, "Before email: the same-as-shipping checkbox should be checked")
        XCTAssertEqual(sectionBeforeEmail.selectedCountryCode, "US", "Before email: the billing country should come from shipping")
        XCTAssertEqual(sectionBeforeEmail.postalCode?.text, "94103", "Before email: the billing ZIP should come from shipping")

        // When the customer closes the card form
        embeddedPaymentElement.embeddedFormViewControllerDidCancel(formViewControllerBeforeEmail)
        try await waitUntilBillingSameAsShippingCondition { host.presentedViewController == nil }

        // ...and the merchant sets the email
        try await checkout.updateEmail("jenny@example.com")
        XCTAssertEqual(checkout.session.email, "jenny@example.com", "Precondition: the session has the email")
        XCTAssertEqual(
            embeddedPaymentElement.configuration.defaultBillingDetails.email,
            "jenny@example.com",
            "Precondition: Payment Element's configuration was rebuilt with the email"
        )
        XCTAssertEqual(
            embeddedPaymentElement.configuration.shippingDetails()?.address.postalCode,
            "94103",
            "Precondition: Payment Element still has the shipping address"
        )

        // ...and the customer opens the card form again
        let formViewControllerAfterEmail = try await openCardForm(in: embeddedPaymentElement, presentedFrom: host)
        XCTAssertFalse(
            formViewControllerAfterEmail === formViewControllerBeforeEmail,
            "Precondition: the card form was rebuilt after the email update"
        )
        let sectionAfterEmail = try XCTUnwrap(
            billingAddressSection(in: formViewControllerAfterEmail),
            "Precondition: the card form has a billing address section"
        )

        // Then the billing section still offers the checked same-as-shipping checkbox, prefilled from shipping
        XCTAssertFalse(
            sectionAfterEmail.sameAsCheckbox.view.isHidden,
            "After email: the same-as-shipping checkbox should still be shown, but it's hidden"
        )
        XCTAssertTrue(sectionAfterEmail.sameAsCheckbox.isSelected, "After email: the same-as-shipping checkbox should be checked")
        XCTAssertEqual(
            sectionAfterEmail.postalCode?.text,
            "94103",
            "After email: the billing ZIP should still come from shipping"
        )

        // Close the second form so the sheet doesn't outlive the test
        embeddedPaymentElement.embeddedFormViewControllerDidCancel(formViewControllerAfterEmail)
        try await waitUntilBillingSameAsShippingCondition { host.presentedViewController == nil }
    }

    /// Taps the embedded card row, waits for its form sheet to finish presenting, and returns the form.
    private func openCardForm(
        in embeddedPaymentElement: EmbeddedPaymentElement,
        presentedFrom host: UIViewController
    ) async throws -> EmbeddedFormViewController {
        // The rows are rebuilt on every session update, so look the card row up each time
        let embeddedView = embeddedPaymentElement.embeddedPaymentMethodsView
        let cardRow = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) },
            "Precondition: the Payment Element offers card"
        )
        embeddedView.didTap(rowButton: cardRow)
        let formViewController = try XCTUnwrap(
            embeddedPaymentElement.selectedFormViewController,
            "Precondition: tapping card shows its form"
        )
        try await waitUntilBillingSameAsShippingCondition {
            guard let presented = host.presentedViewController else { return false }
            return !presented.isBeingPresented
        }
        return formViewController
    }

    /// Returns the card form's billing address section.
    private func billingAddressSection(in formViewController: EmbeddedFormViewController) -> AddressSectionElement? {
        return formViewController.form.getAllUnwrappedSubElements()
            .compactMap { $0 as? AddressSectionElement }
            .first
    }

    /// Makes a key window so the Payment Element view can present its form sheet.
    private func makeBillingSameAsShippingWindow() async throws -> UIWindow {
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        return window
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitUntilBillingSameAsShippingCondition(
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Condition not met within \(timeout) seconds", file: file, line: line)
                throw CheckoutError.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
