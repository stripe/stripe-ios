//
//  CheckoutTests+SEPAMandateText.swift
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

    func testLiveSEPASelectedInPaymentElementSheetReportsMandateText() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live EUR Checkout Session offering card and SEPA Debit, with Payment Element not displaying mandates
        let checkout = try await makeLiveSEPAMandateCheckout()
        let paymentElement = checkout.getPaymentElement()
        XCTAssertNil(checkout.session.paymentOption, "Precondition: nothing is selected yet")

        // ...and the SEPA Debit row in the Payment Element sheet's vertical list
        let viewController = try XCTUnwrap(
            paymentElement.paymentSheetFlowController.viewController as? PaymentSheetVerticalViewController
        )
        let paymentMethodList = try XCTUnwrap(viewController.paymentMethodListViewController)
        let sepaDebitRow = try XCTUnwrap(
            paymentMethodList.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.SEPADebit)) },
            "Precondition: the sheet offers SEPA Debit"
        )

        // When the customer opens the sheet, chooses SEPA Debit, completes its form, and taps Continue
        var formMandateText: NSAttributedString?
        var formSetupError: Error?
        presentAndContinue(paymentElement) {
            paymentMethodList.didTap(
                rowButton: sepaDebitRow,
                selection: .new(paymentMethodType: .stripe(.SEPADebit))
            )
            do {
                let form = try XCTUnwrap(
                    viewController.paymentMethodFormViewController?.form,
                    "Precondition: tapping SEPA Debit shows its form"
                )
                try fillSEPADebitForm(form)
                formMandateText = form.getMandateText()
            } catch {
                formSetupError = error
            }
            // ...precondition: the sheet's selection is the completed new SEPA Debit payment method
            guard case .new(let confirmParams) = viewController.selectedPaymentOption else {
                return XCTFail("Precondition: expected a new SEPA Debit selection, got \(String(describing: viewController.selectedPaymentOption))")
            }
            XCTAssertEqual(confirmParams.paymentMethodType, .stripe(.SEPADebit), "Precondition: SEPA Debit is selected in the sheet")
        }
        if let formSetupError {
            throw formSetupError
        }

        // ...precondition: the sheet's form showed the SEPA mandate for this merchant
        XCTAssertTrue(
            formMandateText?.string.contains("Checkout E2E") ?? false,
            "Precondition: the SEPA form shows the mandate, got \(String(describing: formMandateText?.string))"
        )
        // ...precondition: Continue made the sheet's selection the session's payment option
        XCTAssertTrue(paymentElement.paymentOptionSourceOfTruthIsFlowController, "Precondition: the sheet is the source of the payment option")
        try await waitUntilSEPAMandateCondition {
            checkout.session.paymentOption?.paymentMethodType == "sepa_debit"
        }
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "sepa_debit", "Precondition: SEPA Debit is the session's payment option")

        // Then the session's payment option reports the SEPA mandate for the merchant to show near its Buy button
        let mandateText = try XCTUnwrap(
            checkout.session.paymentOption?.mandateText,
            "session.paymentOption.mandateText should be the SEPA mandate after choosing SEPA Debit in the sheet, "
                + "got nil for paymentMethodType \(String(describing: checkout.session.paymentOption?.paymentMethodType))"
        )
        XCTAssertTrue(
            mandateText.string.contains("Checkout E2E"),
            "The mandate should name the merchant, got \(mandateText.string)"
        )
    }

    func testLiveNewSEPAFormCompletedInEmbeddedViewReportsMandateText() async throws {
        // Go to the live test backend instead of recorded network traffic
        HTTPStubs.removeAllStubs()

        // Given a live EUR Checkout Session offering card and SEPA Debit, with Payment Element not displaying mandates
        let checkout = try await makeLiveSEPAMandateCheckout()
        let paymentElement = checkout.getPaymentElement()
        XCTAssertNil(checkout.session.paymentOption, "Precondition: nothing is selected yet")

        // ...and the SEPA Debit row in the embedded Payment Element view
        let embeddedPaymentElement = paymentElement.embeddedPaymentElement
        embeddedPaymentElement.presentingViewController = UIViewController()
        let sepaDebitRow = try XCTUnwrap(
            embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first {
                $0.type == .new(paymentMethodType: .stripe(.SEPADebit))
            },
            "Precondition: the embedded view offers SEPA Debit"
        )

        // When the customer taps SEPA Debit, completes its form, and taps Continue
        embeddedPaymentElement.embeddedPaymentMethodsView.didTap(rowButton: sepaDebitRow)
        let form = try XCTUnwrap(
            embeddedPaymentElement.formCache[.stripe(.SEPADebit)],
            "Precondition: tapping SEPA Debit shows its form"
        )
        try fillSEPADebitForm(form)
        // ...precondition: the form showed the SEPA mandate for this merchant
        let formMandateText = form.getMandateText()
        XCTAssertTrue(
            formMandateText?.string.contains("Checkout E2E") ?? false,
            "Precondition: the SEPA form shows the mandate, got \(String(describing: formMandateText?.string))"
        )
        try XCTUnwrap(embeddedPaymentElement.selectedFormViewController).didTapPrimaryButton()

        // ...precondition: the embedded view's SEPA Debit selection is the session's payment option
        try await waitUntilSEPAMandateCondition {
            checkout.session.paymentOption?.paymentMethodType == "sepa_debit"
        }
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "sepa_debit", "Precondition: SEPA Debit is the session's payment option")
        XCTAssertFalse(paymentElement.paymentOptionSourceOfTruthIsFlowController, "Precondition: the embedded view is the source of the payment option")

        // Then the session's payment option reports the SEPA mandate for the merchant to show near its Buy button
        let mandateText = try XCTUnwrap(
            checkout.session.paymentOption?.mandateText,
            "session.paymentOption.mandateText should be the SEPA mandate after completing the SEPA form in the embedded view, "
                + "got nil for paymentMethodType \(String(describing: checkout.session.paymentOption?.paymentMethodType))"
        )
        XCTAssertTrue(
            mandateText.string.contains("Checkout E2E"),
            "The mandate should name the merchant, got \(mandateText.string)"
        )
    }

    /// Loads a live EUR Checkout Session for the DE merchant offering card and SEPA Debit.
    /// Payment Element uses the vertical layout and doesn't display mandates in its embedded view,
    /// so the merchant is expected to show `session.paymentOption.mandateText` itself.
    private func makeLiveSEPAMandateCheckout() async throws -> CheckoutElementsController {
        let sessionResponse = try await STPTestingAPIClient.shared.createCheckoutSession(
            types: ["card", "sepa_debit"],
            currency: "eur",
            amount: 1_000,
            merchantCountry: "de",
            customerEmail: "checkout@example.com"
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: sessionResponse.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: sessionResponse.publishableKey)
        configuration.merchantDisplayName = "Checkout E2E"
        // Default the billing name and German address so the SEPA form only needs an IBAN
        var billingDetails = CheckoutElementsController.Configuration.Defaults.BillingDetails()
        billingDetails.name = "Jenny Rosen"
        billingDetails.address = .init(
            country: "DE",
            line1: "Invalidenstraße 117",
            city: "Berlin",
            postalCode: "10115"
        )
        configuration.defaults.billingDetails = billingDetails
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.paymentMethodLayout = .vertical
        paymentElementConfiguration.displaysMandateText = false
        configuration.paymentElement = paymentElementConfiguration

        let checkout = try await CheckoutElementsController(configuration: configuration)
        // ...precondition: the live session is the EUR card + SEPA Debit session
        XCTAssertEqual(checkout.session.currency, "eur", "Precondition: the session is in EUR")
        XCTAssertEqual(checkout.session.status, .open, "Precondition: the session is open")
        return checkout
    }

    /// Completes a SEPA Debit form with a valid test IBAN, filling the name and email only if they're empty.
    private func fillSEPADebitForm(_ form: PaymentMethodElement) throws {
        let nameField: TextFieldElement? = form.getTextFieldElement("Full name")
        if let nameField, nameField.text.isEmpty {
            nameField.setText("Jenny Rosen")
        }
        let emailField: TextFieldElement? = form.getTextFieldElement("Email")
        if let emailField, emailField.text.isEmpty {
            emailField.setText("checkout@example.com")
        }
        let ibanField: TextFieldElement? = form.getTextFieldElement("IBAN")
        try XCTUnwrap(ibanField, "Precondition: the SEPA form has an IBAN field").setText("DE89370400440532013000")
        sendEventToSubviews(.viewDidAppear, from: form.view)
        XCTAssertTrue(form.validationState.isValid, "Precondition: the completed SEPA form is valid")
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitUntilSEPAMandateCondition(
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
