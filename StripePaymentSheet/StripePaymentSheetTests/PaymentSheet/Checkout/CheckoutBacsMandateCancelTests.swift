//
//  CheckoutBacsMandateCancelTests.swift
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
import SwiftUI
import UIKit
import XCTest

extension CheckoutTests {

    /// When the customer taps "Modify Details" on the Bacs Direct Debit mandate that `confirm()`
    /// presents, `confirm()` returns `.canceled`, and the session stays open for another attempt.
    func testLiveBacsMandateModifyDetailsReturnsCanceled() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a live £10 GBP Checkout Session on the GB merchant that only allows Bacs Direct Debit
        let email = "jenny@example.com"
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["bacs_debit"],
            currency: "gbp",
            amount: 1000,
            merchantCountry: "gb",
            returnURL: "stripe-ios-test://checkout-return",
            customerEmail: email
        )
        // ...and a controller with Payment Element and a default UK billing name and address
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        var defaultBillingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        defaultBillingDetails.name = "Jenny Rosen"
        defaultBillingDetails.address = .init(
            country: "GB",
            line1: "10 Downing Street",
            city: "London",
            postalCode: "SW1A 2AA"
        )
        configuration.defaults.billingDetails = defaultBillingDetails
        configuration.paymentElement = .init()
        // ...and a key window to present the mandate from, which is hidden when the test ends
        let window = makeBacsMandateKeyWindow()
        let presentingViewController = try XCTUnwrap(window.rootViewController)
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let embedded = checkout.getPaymentElement().embeddedPaymentElement
        embedded.presentingViewController = presentingViewController

        // ...and, as preconditions, the session is open, in GBP and totals £10
        XCTAssertEqual(checkout.session.status, .open, "Precondition: session status")
        XCTAssertEqual(checkout.session.currency, "gbp", "Precondition: session currency")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 1000, "Precondition: session total")

        // ...and the customer selects Bacs Direct Debit in Payment Element
        let bacsRow = try XCTUnwrap(
            embedded.embeddedPaymentMethodsView.rowButtons.first {
                $0.type == .new(paymentMethodType: .stripe(.bacsDebit))
            },
            "Precondition: Payment Element offers Bacs Direct Debit. "
                + "Rows: \(embedded.embeddedPaymentMethodsView.rowButtons.map(\.type))"
        )
        embedded.embeddedPaymentMethodsView.didTap(rowButton: bacsRow)

        // ...and fills in the form. Name and email are only typed if they weren't prefilled.
        let form = try XCTUnwrap(embedded.formCache[.stripe(.bacsDebit)], "Precondition: the Bacs Direct Debit form exists")
        let nameField = try XCTUnwrap(form.getTextFieldElement("Full name") as TextFieldElement?, "Precondition: name field")
        if nameField.text.isEmpty {
            nameField.setText("Jenny Rosen")
        }
        let emailField = try XCTUnwrap(form.getTextFieldElement("Email") as TextFieldElement?, "Precondition: email field")
        if emailField.text.isEmpty {
            emailField.setText(email)
        }
        let sortCodeField = try XCTUnwrap(form.getTextFieldElement("Sort code") as TextFieldElement?, "Precondition: sort code field")
        sortCodeField.setText("108800")
        let accountNumberField = try XCTUnwrap(
            form.getTextFieldElement("Account number") as TextFieldElement?,
            "Precondition: account number field"
        )
        accountNumberField.setText("00012345")
        let mandateCheckbox = try XCTUnwrap(
            form.getCheckboxElement(startingWith: "I understand that Stripe will be collecting Direct Debits"),
            "Precondition: Bacs mandate checkbox"
        )
        mandateCheckbox.isSelected = true
        sendEventToSubviews(.viewDidAppear, from: form.view)
        XCTAssertTrue(form.validationState.isValid, "Precondition: the completed Bacs form is valid. State: \(form.validationState)")

        // ...and taps Continue, which makes Bacs Direct Debit the session's payment option
        try XCTUnwrap(embedded.selectedFormViewController, "Precondition: the Bacs form sheet is showing").didTapPrimaryButton()
        try await waitForBacsMandateTest(timeout: 10, "Bacs Direct Debit to become the session's payment option") {
            checkout.session.paymentOption?.paymentMethodType == "bacs_debit"
        }
        // ...and the form sheet finishes closing, so the mandate can be presented
        try await waitForBacsMandateTest(
            timeout: 10,
            "the Bacs form sheet to close. Presented: \(String(describing: presentingViewController.presentedViewController))"
        ) {
            presentingViewController.presentedViewController == nil
        }

        // ...and the mandate the next confirm presents is captured
        var mandate: UIHostingController<BacsDDMandateView>?
        var presentedViewControllers: [UIViewController] = []
        PaymentSheet._preconfirmShim = { viewController in
            presentedViewControllers.append(viewController)
            mandate = viewController as? UIHostingController<BacsDDMandateView>
        }
        addTeardownBlock { @MainActor in
            PaymentSheet._preconfirmShim = nil
        }

        // When the merchant confirms
        let confirmTask = Task { @MainActor in
            await checkout.confirm(from: presentingViewController)
        }
        // ...and the mandate finishes appearing
        try await waitForBacsMandateTest(
            timeout: 15,
            "the Bacs mandate to finish appearing. Shim saw \(presentedViewControllers); "
                + "presented: \(String(describing: presentingViewController.presentedViewController)); "
                + "isUpdating: \(checkout.isUpdating)"
        ) {
            guard let mandate else {
                return false
            }
            return mandate.presentingViewController != nil && !mandate.isBeingPresented
        }
        let presentedMandate = try XCTUnwrap(mandate, "Expected a Bacs mandate, got \(presentedViewControllers)")
        // ...showing the bank details the customer entered
        XCTAssertEqual(presentedMandate.rootView.sortCode.filter(\.isNumber), "108800", "Precondition: mandate sort code")
        XCTAssertEqual(presentedMandate.rootView.accountNumber, "00012345", "Precondition: mandate account number")
        // ...while the controller is still confirming
        XCTAssertTrue(checkout.isUpdating, "Precondition: isUpdating while the mandate is showing")
        // ...and the customer taps "Modify Details"
        presentedMandate.rootView.cancelAction()
        let result = await confirmTask.value

        // Then confirm returns canceled
        guard case .canceled = result else {
            return XCTFail("Expected .canceled after tapping Modify Details on the Bacs mandate, got \(result)")
        }
        // ...and the mandate is dismissed
        try await waitForBacsMandateTest(timeout: 5, "the Bacs mandate to be dismissed") {
            presentingViewController.presentedViewController == nil
        }
        // ...and the session stays open, without an update in progress
        XCTAssertEqual(checkout.session.status, .open)
        XCTAssertFalse(checkout.isUpdating)
    }

    // MARK: - Helpers

    /// Makes a key window in the app's scene to present the Bacs mandate from.
    private func makeBacsMandateKeyWindow() -> UIWindow {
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

    /// Polls `condition` on the main actor until it's true, failing and throwing after `timeout` seconds.
    /// `description` is evaluated when the wait times out, so it can describe the state at that point.
    private func waitForBacsMandateTest(
        timeout: TimeInterval,
        _ description: @autoclosure () -> String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Timed out after \(timeout)s waiting for \(description())", file: file, line: line)
                throw BacsMandateTestTimeoutError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Thrown when a condition in the Bacs mandate test isn't met in time.
private struct BacsMandateTestTimeoutError: Error {}
