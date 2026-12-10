//
//  EmbeddedUITest.swift
//  PaymentSheet Example
//
//  Created by Yuki Tokuhiro on 10/23/24.
//

import XCTest

class EmbeddedUITests: PaymentSheetUITestCase {
    func testUpdate() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        let cardButton = app.buttons["Card"]
        XCTAssertTrue(cardButton.waitForExistence(timeout: 10))
        // filter out async passive captcha and attestation logs
        let startupLog = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ !$0.starts(with: "elements.captcha.passive") && !($0.contains("attest")) })
        XCTAssertEqual(
            startupLog,
            ["mc_load_started", "payment_method_messaging_fetch_begin", "mc_load_succeeded", "mc_embedded_init", "mc_initial_displayed_payment_methods"]
        )

        // Entering a card w/ deferred PaymentIntent...
        cardButton.tap()
        XCTAssertTrue(app.staticTexts["Add a card"].waitForExistence(timeout: 10))
        try! fillCardData(app, postalEnabled: true)
        app.stp_dismissKeyboard()
        XCTAssertTrue(app.buttons["Continue"].isEnabled)
        app.buttons["Continue"].waitForExistenceAndTap()
        sleep(1) // wait for 1 second for the sheet to dismiss
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")

        let fillCardAnalytics = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ !$0.starts(with: "elements.captcha.passive") })
            .suffix(6)
        XCTAssertEqual(
            fillCardAnalytics,
            ["mc_form_shown", "link.inline_signup.shown", "mc_form_interacted", "mc_card_number_completed", "mc_form_completed", "mc_confirm_button_tapped"]
        )

        // ...and *updating* to a SetupIntent...
        app.buttons.matching(identifier: "Setup").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...should cause Card to no longer be the selected payment method.
        XCTAssertFalse(app.staticTexts["Payment method"].exists)
        XCTAssertFalse(app.buttons["Card"].isSelected)

        // ....Tapping card should show the card form with details preserved
        app.buttons["Card"].waitForExistenceAndTap()
        // ...thus the Continue button should be enabled
        app.buttons["Continue"].waitForExistenceAndTap()
        // ...should cause the card ending in 4242 that was previously entered to be the selected payment method
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        // ...switching from setup to payment should preserve this card as the selected payment method
        app.buttons.matching(identifier: "Payment").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...card entered for setup should be preserved after update
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["Card"].isSelected)
        // ...selecting card should present a form with the fields filled out
        app.buttons["Card"].waitForExistenceAndTap()
        // ...sanity check that the form is created
        XCTAssertTrue(app.staticTexts["Card information"].waitForExistence(timeout: 10))
        // ...thus the Continue button should be enabled
        app.buttons["Continue"].waitForExistenceAndTap()

        // ...selecting Alipay w/ deferred PaymentIntent...
        app.buttons["Alipay"].waitForExistenceAndTap()
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Alipay")

        let aliPayAnalytics = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ !$0.starts(with: "elements.captcha.passive") && !($0.contains("attest")) })
            .suffix(1)
        XCTAssertEqual(
            aliPayAnalytics,
            ["mc_carousel_payment_method_tapped"]
        )

        // ...and *updating* to a SetupIntent...
        app.buttons.matching(identifier: "Setup").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...should preserve Alipay as the selected payment method, since it is valid for setup.
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Alipay")
        XCTAssertTrue(app.buttons["Alipay"].isSelected)

        // ...go back into deferred PaymentIntent mode
        app.buttons.matching(identifier: "Payment").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...selecting Cash App Pay w/ deferred PaymentIntent...
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        // ...and *updating* to a SetupIntent...
        app.buttons.matching(identifier: "Setup").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...should cause Cash App Pay to be the selected payment method, since it is valid for setup.
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        XCTAssertTrue(app.buttons["Cash App Pay"].isSelected)

        // ...go back into deferred PaymentIntent mode
        app.buttons.matching(identifier: "Payment").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...selecting Klarna w/ deferred PaymentIntent...
        app.buttons["Klarna"].waitForExistenceAndTap()
        // ...fill out the form for Klarna
        let emailField = app.textFields["Email"]
        emailField.waitForExistenceAndTap()
        emailField.typeText("mobile-payments-sdk-ci+\(UUID())@stripe.com")
        app.buttons["Continue"].waitForExistenceAndTap()
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Klarna")
        // ...and *updating* to a SetupIntent...
        app.buttons.matching(identifier: "Setup").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ...should cause Klarna to no longer be the selected payment method.
        XCTAssertFalse(app.staticTexts["Payment method"].exists)
        XCTAssertFalse(app.buttons["Klarna"].isSelected)
        // ...selecting Klarna should present a Klarna form with the previously entered email
        app.buttons["Klarna"].waitForExistenceAndTap()
        app.buttons["Continue"].waitForExistenceAndTap()
        XCTAssertTrue(app.buttons["Klarna"].isSelected)

        let klarnaAnalytics = analyticsLog.compactMap({ $0[string: "event"] }).filter({ !$0.starts(with: "elements.captcha.passive") && !($0.contains("attest")) })
        XCTAssertEqual(
            klarnaAnalytics,
            ["mc_embedded_update_started", "mc_load_started", "mc_load_succeeded", "mc_initial_displayed_payment_methods", "mc_embedded_update_finished", "mc_carousel_payment_method_tapped", "mc_form_shown", "mc_form_completed", "mc_confirm_button_tapped"]
        )

        // ...switching back to payment should keep Klarna selected
        app.buttons.matching(identifier: "Payment").element(boundBy: 1).waitForExistenceAndTap()
        // ...(wait for it to finish updating)...
        XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 10))
        // ... Klarna should still be selected
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Klarna")
        XCTAssertTrue(app.buttons["Klarna"].isSelected)

        // Confirm the Klarna payment
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.buttons["Continue"].waitForExistenceAndTap()
        // Stop here; Klarna's test playground is out of scope
    }

    func testSingleCardCBC_update_and_remove_selectStateApplePay() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .paymentSheet
        settings.customerKeyType = .customerSession
        settings.confirmationMode = .confirmationToken
        settings.customerMode = .new
        settings.merchantCountryCode = .FR
        settings.currency = .eur
        settings.applePayEnabled = .on
        settings.apmsEnabled = .off

        loadPlayground(app, settings)

        app.buttons["Present PaymentSheet"].waitForExistenceAndTap()

        try! fillCardData(
            app,
            cardNumber: "4000002500001001",
            postalEnabled: true,
            tapCheckboxWithText: "Save payment details to Example, Inc. for future purchases"
        )

        // Complete payment
        app.buttons["Pay €50.99"].tap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))

        // Swipe up just a little bit to expose embedded
        app.swipeUp(velocity: 100)

        // Switch to embedded mode kicks off a reload
        app.buttons["embedded"].waitForExistenceAndTap(timeout: 5)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        let card1001Button = app.buttons["•••• 1001"]

        // Ensure card preference is cartes bancaires
        XCTAssertTrue(card1001Button.waitForExistence(timeout: 3))
        XCTAssertTrue(card1001Button.isSelected)
        XCTAssertTrue(app.images["stp_card_cartes_bancaires"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.images["stp_card_visa"].waitForExistence(timeout: 3))

        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["Visa"].waitForExistenceAndTap()
        app.buttons["Done"].waitForExistenceAndTap()
        app.buttons["Save"].waitForExistenceAndTap()
        XCTAssertFalse(app.staticTexts["Manage card"].waitForExistence(timeout: 3))

        // Ensure card preference is switched to visa
        XCTAssertTrue(card1001Button.waitForExistence(timeout: 3))
        XCTAssertTrue(card1001Button.isSelected)
        XCTAssertTrue(app.images["stp_card_visa"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.images["stp_card_cartes_bancaires"].waitForExistence(timeout: 3))

        // Ensure select state preserved on cancel (w/ saved card)
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["UIButton.Close"].waitForExistenceAndTap()
        XCTAssertTrue(card1001Button.waitForExistence(timeout: 3))
        XCTAssertTrue(card1001Button.isSelected)
        let applePayButton = app.buttons["Apple Pay"]
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3))
        XCTAssertFalse(applePayButton.isSelected)

        // Ensure select state preserved on cancel (w/ Apple pay)
        applePayButton.tap()
        XCTAssertTrue(applePayButton.isSelected)
        XCTAssertFalse(card1001Button.isSelected)
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["UIButton.Close"].waitForExistenceAndTap()
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3))
        XCTAssertTrue(applePayButton.isSelected)
        XCTAssertFalse(card1001Button.isSelected)

        // Remove last card while selected state is NOT on the card
        app.buttons["Edit"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Manage card"].waitForExistence(timeout: 3.0))
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Visa •••• 1001", alertTitle: "Remove card?", buttonToTap: "Remove")

        // Apple pay should be continued to be selected
        XCTAssertFalse(app.staticTexts["Manage card"].waitForExistence(timeout: 3.0))
        XCTAssertFalse(app.images["stp_card_visa"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.images["stp_card_cartes_bancaires"].waitForExistence(timeout: 3))
        XCTAssertTrue(applePayButton.isSelected)

        app.buttons["Checkout"].waitForExistenceAndTap()
        payWithApplePay()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testSingleCardCBC_onRemove_selectStateNone() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.integrationType = .deferred_csc
        settings.formSheetAction = .confirm
        settings.customerKeyType = .legacy
        settings.customerMode = .new
        settings.merchantCountryCode = .FR
        settings.currency = .eur
        settings.applePayEnabled = .on
        settings.apmsEnabled = .off

        loadPlayground(app, settings)

        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        app.buttons["Card"].waitForExistenceAndTap()

        try! fillCardData(
            app,
            cardNumber: "4000002500001001",
            postalEnabled: true,
            disableDefaultOptInIfNeeded: true
        )

        let presentEmbeddedLog = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ $0.starts(with: "mc_") })
            .prefix(6)
        XCTAssertEqual(
            presentEmbeddedLog,
            ["mc_load_started", "mc_load_succeeded", "mc_embedded_init", "mc_initial_displayed_payment_methods", "mc_carousel_payment_method_tapped", "mc_form_shown"]
        )
        // Complete payment
        app.buttons["Pay €50.99"].tap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))

        let completedPayment = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ $0.starts(with: "mc_") }).suffix(3)
        XCTAssertEqual(
            completedPayment,
            ["mc_form_completed", "mc_confirm_button_tapped", "mc_embedded_payment_success"]
        )

        // Switch to embedded mode kicks off a reload
        app.buttons["Reload"].tap()
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        let card1001Button = app.buttons["•••• 1001"]

        // Ensure card preference is cartes bancaires
        XCTAssertTrue(card1001Button.waitForExistence(timeout: 3))
        XCTAssertTrue(card1001Button.isSelected)
        XCTAssertTrue(app.images["stp_card_cartes_bancaires"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.images["stp_card_visa"].waitForExistence(timeout: 3))

        // Remove last card while selected state is on the card
        app.buttons["Edit"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Manage card"].waitForExistence(timeout: 3.0))
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Cartes Bancaires •••• 1001", alertTitle: "Remove card?", buttonToTap: "Remove")

        // Nothing should be selected
        let newCardButton = app.buttons["Card"]
        let applePayButton = app.buttons["Apple Pay"]
        XCTAssertTrue(newCardButton.waitForExistence(timeout: 3.0))
        XCTAssertFalse(newCardButton.isSelected)
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3.0))
        XCTAssertFalse(applePayButton.isSelected)
    }

    func testMultipleCardWith_updateCBCWithinViewMore() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.integrationType = .deferred_csc
        settings.customerKeyType = .customerSession
        settings.customerMode = .returning
        settings.merchantCountryCode = .FR
        settings.currency = .eur
        settings.applePayEnabled = .on
        settings.apmsEnabled = .off

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        ensureSPMSelection("•••• 1001", insteadOf: "•••• 4242")

        // Switch from 1001 to 4242
        app.buttons["View more"].waitForExistenceAndTap()
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["chevron"].firstMatch.waitForExistenceAndTap()
        app.buttons["Visa"].waitForExistenceAndTap()
        XCTAssertTrue(app.buttons["Visa"].isSelected)
        XCTAssertFalse(app.buttons["Cartes Bancaires"].isSelected)
        app.buttons["Done"].waitForExistenceAndTap()
        app.buttons["Save"].waitForExistenceAndTap()

        // Tap done on manage payment methods screen, then select 4242 card
        app.buttons["Done"].waitForExistenceAndTap()
        app.buttons["•••• 4242"].waitForExistenceAndTap()

        XCTAssertTrue(app.buttons["•••• 4242"].waitForExistence(timeout: 3.0))
        XCTAssertFalse(app.buttons["•••• 1001"].waitForExistence(timeout: 3.0))

        // Finish confirming the payment
        app.buttons["Checkout"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testMultipleCard_remove_selectSavedCard() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.customerKeyType = .legacy
        settings.customerMode = .returning
        settings.merchantCountryCode = .US
        settings.currency = .usd
        settings.applePayEnabled = .on
        settings.apmsEnabled = .off

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        ensureSPMSelection("••••6789", insteadOf: "•••• 4242")

        let card4242Button = app.buttons["•••• 4242"]
        let bank6789Button = app.buttons["••••6789"]

        // Switch from 6789 (Bank account) to 4242
        app.buttons["View more"].waitForExistenceAndTap()
        card4242Button.waitForExistenceAndTap()

        XCTAssertFalse(bank6789Button.waitForExistence(timeout: 3.0))
        XCTAssertTrue(card4242Button.waitForExistence(timeout: 3.0))

        // Remove selected 4242 card
        app.buttons["View more"].waitForExistenceAndTap()
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["chevron"].firstMatch.waitForExistenceAndTap()
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Visa •••• 4242", alertTitle: "Remove card?", buttonToTap: "Remove")
        app.buttons["Done"].waitForExistenceAndTap()

        // Since there is only one PM left, sheet dismisses automatically on tapping Done.
        XCTAssertTrue(bank6789Button.waitForExistence(timeout: 3.0))
        XCTAssertTrue(bank6789Button.isSelected)
        XCTAssertTrue(app.textViews["By continuing, you agree to authorize payments pursuant to these terms."].waitForExistence(timeout: 3.0))
        XCTAssertFalse(card4242Button.waitForExistence(timeout: 3.0))

        // Remove 6789 & verify
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Bank account •••• 6789", alertTitle: "Remove bank account?", buttonToTap: "Remove")

        XCTAssertFalse(card4242Button.waitForExistence(timeout: 3.0))
        XCTAssertFalse(bank6789Button.waitForExistence(timeout: 3.0))
        XCTAssertFalse(app.textViews["By continuing, you agree to authorize payments pursuant to these terms."].waitForExistence(timeout: 3.0))
        let events = analyticsLog.compactMap({ $0[string: "event"] })
            .suffix(6)

        // The analytics events can vary depending on the initial payment method order.
        // When ensureSPMSelection needs to switch payment methods, it can generate additional events.
        // We check for the presence of key events rather than exact order to avoid flakiness.
        let expectedEvents = [
            "mc_embedded_paymentoption_savedpm_select",
            "mc_open_edit_screen", "mc_embedded_paymentoption_removed",
            "mc_open_edit_screen", "mc_embedded_paymentoption_removed",
        ]

        // Verify that all expected events are present in the analytics log
        for expectedEvent in expectedEvents {
            XCTAssertTrue(events.contains(expectedEvent),
                         "Missing expected analytics event: \(expectedEvent)")
        }

        // Verify specific event counts for critical events
        let removedEventCount = events.filter { $0 == "mc_embedded_paymentoption_removed" }.count
        XCTAssertEqual(removedEventCount, 2, "Expected 2 payment option removal events")

        let editScreenEventCount = events.filter { $0 == "mc_open_edit_screen" }.count
        XCTAssertEqual(editScreenEventCount, 2, "Expected 2 edit screen open events")
    }

    func testMultipleCard_remove_selectNonSavedCard() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.integrationType = .deferred_csc
        settings.customerKeyType = .legacy
        settings.customerMode = .returning
        settings.merchantCountryCode = .US
        settings.currency = .usd
        settings.applePayEnabled = .on
        settings.apmsEnabled = .off

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        ensureSPMSelection("••••6789", insteadOf: "•••• 4242")

        let bank6789Button = app.buttons["••••6789"]
        let applePayButton = app.buttons["Apple Pay"]

        // Ensure card bank acct. is selected, and apple pay is not.
        XCTAssertTrue(bank6789Button.waitForExistence(timeout: 3.0))
        XCTAssertTrue(bank6789Button.isSelected)
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3.0))
        XCTAssertFalse(applePayButton.isSelected)

        // Ensure apple pay is still selected after tapping view more and dismissing
        app.buttons["Apple Pay"].tap()
        XCTAssertTrue(applePayButton.isSelected)
        XCTAssertFalse(bank6789Button.isSelected)
        app.buttons["View more"].waitForExistenceAndTap()
        app.buttons["UIButton.Close"].waitForExistenceAndTap()

        // Ensure no state is changed
        XCTAssertTrue(applePayButton.isSelected)
        XCTAssertFalse(bank6789Button.isSelected)

        // Remove bank acct. while it isn't selected
        app.buttons["View more"].waitForExistenceAndTap()
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["chevron"].firstMatch.waitForExistenceAndTap()
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Bank account •••• 6789", alertTitle: "Remove bank account?", buttonToTap: "Remove")
        app.buttons["Done"].waitForExistenceAndTap()

        let card4242Button = app.buttons["•••• 4242"]
        XCTAssertFalse(bank6789Button.waitForExistence(timeout: 3.0))
        XCTAssertTrue(card4242Button.waitForExistence(timeout: 3.0))
        XCTAssertFalse(card4242Button.isSelected)
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3.0))
        XCTAssertTrue(applePayButton.isSelected)

        // Remove 4242
        app.buttons["Edit"].waitForExistenceAndTap()
        app.buttons["Remove"].waitForExistenceAndTap()
        dismissAlertView(alertBody: "Visa •••• 4242", alertTitle: "Remove card?", buttonToTap: "Remove")

        XCTAssertFalse(card4242Button.waitForExistence(timeout: 3.0))
        XCTAssertTrue(applePayButton.waitForExistence(timeout: 3.0))
        XCTAssertTrue(applePayButton.isSelected)

        app.buttons["Checkout"].waitForExistenceAndTap()
        payWithApplePay()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testSelection_savedPaymentMethod() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.uiStyle = .embedded
        settings.customerMode = .returning
        settings.applePayEnabled = .on

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // Select Cash App Pay
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Cash App Pay"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Select a saved card
        XCTAssertTrue(app.buttons["View more"].waitForExistenceAndTap())
        XCTAssertTrue(app.staticTexts["Select payment method"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["•••• 4242"].firstMatch.waitForExistenceAndTap())

        // Verify we have dismissed the saved payment method view and have the correct card selected
        XCTAssertFalse(app.staticTexts["Select payment method"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["•••• 4242"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Select Cash App Pay again
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Cash App Pay"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Delete one payment method so we only have one left, we should not auto select the last remaining saved PM
        XCTAssertTrue(app.buttons["View more"].waitForExistenceAndTap())
        XCTAssertTrue(app.buttons["Edit"].waitForExistenceAndTap())
        XCTAssertTrue(app.buttons["chevron"].firstMatch.waitForExistenceAndTap())
        XCTAssertTrue(app.buttons["Remove"].waitForExistenceAndTap())
        dismissAlertView(alertBody: "Visa •••• 4242", alertTitle: "Remove card?", buttonToTap: "Remove")
        XCTAssertTrue(app.buttons["Done"].waitForExistenceAndTap())

        // Verify we show the bank account in the saved PM row
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["••••6789"].isSelected)
        XCTAssertTrue(app.buttons["Cash App Pay"].isSelected)
        XCTAssertTrue(app.staticTexts["Cash App Pay"].waitForExistence(timeout: 10))
    }

    func testPaymentMethodRemoveLast() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.customerMode = .new
        settings.customerKeyType = .customerSession
        settings.paymentMethodRemoveLast = .disabled
        settings.applePayEnabled = .on
        settings.integrationType = .deferred_csc

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Card"].waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Add a card"].waitForExistence(timeout: 10))
        try! fillCardData(app, postalEnabled: true, tapCheckboxWithText: "Save payment details to Example, Inc. for future purchases")

        // Checkout
        XCTAssertTrue(app.buttons["Continue"].isEnabled)
        app.buttons["Continue"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["Checkout"].waitForExistenceAndTap(timeout: 10))
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))

        // Reload after confirmation and re-present and ensure 'edit' does not exist
        XCTAssertTrue(app.buttons["Reload"].waitForExistenceAndTap(timeout: 10))
        XCTAssertTrue(app.buttons["Present embedded payment element"].waitForExistenceAndTap(timeout: 10))
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["Edit"].waitForExistenceAndTap(timeout: 3))
        XCTAssertFalse(app.buttons["Remove"].waitForExistence(timeout: 3))
    }

    func testConfirmationWithUserButton_savedPaymentMethod() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.uiStyle = .embedded
        settings.integrationType = .deferred_csc
        settings.customerMode = .returning
        settings.mode = .setup
        settings.applePayEnabled = .on
        settings.merchantCountryCode = .US
        settings.currency = .usd
        loadPlayground(app, settings)

        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        ensureSPMSelection("••••6789", insteadOf: "•••• 4242")

        XCTAssertTrue(app.staticTexts["••••6789"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["••••6789"].isSelected)
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistenceAndTap())
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))

        let loadEventsWithoutSPMSelection = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ $0.starts(with: "mc_") }).prefix(3)
        XCTAssertEqual(loadEventsWithoutSPMSelection, ["mc_load_started", "mc_load_succeeded", "mc_embedded_init"])

        let confirmationEvents = analyticsLog.compactMap({ $0[string: "event"] })
            .filter({ $0.starts(with: "mc_") }).suffix(1)
        XCTAssertEqual(confirmationEvents, ["mc_embedded_payment_success"])
    }

    func testSelection() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .paymentWithSetup
        settings.uiStyle = .embedded
        settings.customerKeyType = .legacy
        settings.formSheetAction = .continue
        settings.customerMode = .returning
        settings.allowsDelayedPMs = .off
        loadPlayground(app, settings)

        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // Should auto select a saved payment method
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["•••• 4242"].isSelected)

        // Open card and cancel, should reset selection to saved card
        app.buttons["New card"].waitForExistenceAndTap()
        _ = app.buttons["Close"].waitForExistence(timeout: 10)
        XCTAssertTrue(app.buttons["New card"].isSelected)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["•••• 4242"].isSelected)

        // Open card fill out card, and cancel, should reset selection to saved card
        app.buttons["New card"].waitForExistenceAndTap()
        try! fillCardData(app, cardNumber: "5555555555554444", postalEnabled: true)
        app.buttons["Close"].waitForExistenceAndTap()
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["•••• 4242"].isSelected)

        // Select Cash App Pay
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Cash App Pay"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Cash App Pay"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Open card and cancel, should reset back to Cash App Pay
        app.buttons["New card"].waitForExistenceAndTap()
        app.buttons["Close"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Cash App Pay"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Cash App Pay"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Filling out card should set selection to card
        app.buttons["New card"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Add new card"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["New card"].isSelected) // Should show selected, the form should be filled with a valid card from above
        XCTAssertFalse(app.buttons["Cash App Pay"].isSelected)
        app.buttons["Continue"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4444")
        XCTAssertTrue(app.buttons["New card"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Tapping on card again should present the form filled out
        app.buttons["New card"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Add new card"].waitForExistence(timeout: 10))
        let cardNumberField = app.textFields["Card number"]
        XCTAssertEqual(cardNumberField.value as? String, "5555555555554444", "Card number field should contain the entered card number.")
        app.buttons["Close"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4444")
        XCTAssertTrue(app.buttons["New card"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Select and cancel out a form PM to ensure that the 4444 card is still selected
        app.buttons["Klarna"].waitForExistenceAndTap()
        app.buttons["Close"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4444")
        XCTAssertTrue(app.buttons["New card"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Making the card form invalid and canceling...
        app.buttons["New card"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Add new card"].waitForExistence(timeout: 10))
        cardNumberField.tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.buttons["Close"].waitForExistenceAndTap()
        // ...should restore the last accepted card
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 1))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4444")
        XCTAssertTrue(app.buttons["New card"].isSelected)
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)

        // Tapping back into card form should restore the last accepted form details
        app.buttons["New card"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Add new card"].waitForExistence(timeout: 2))
        XCTAssertEqual(cardNumberField.value as? String, "5555555555554444")
    }

    func testApplePay() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Apple Pay"].waitForExistenceAndTap()
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        app.buttons["Checkout"].waitForExistenceAndTap()
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        payWithApplePay()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))

        // Apple Pay should be selected by default upon reloading with the same customer
        app.buttons["Reload"].tap()
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Apple Pay")
    }

    func testLink() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Link"].waitForExistenceAndTap()
        app.buttons["Checkout"].waitForExistenceAndTap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.buttons["Continue"].waitForExistenceAndTap()
        // Stop here; Links's test playground is out of scope
    }

    func testCVCRecollection() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        settings.requireCVCRecollection = .on
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // Select the saved card
        app.buttons["View more"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Select payment method"].waitForExistence(timeout: 10))
        app.buttons["•••• 4242"].firstMatch.waitForExistenceAndTap()

        // Ensure the card is selected and start checking out
        XCTAssertEqual(app.staticTexts["Payment method"].label, "•••• 4242")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()

        // CVC field should already be selected
        app.typeText("123")
        app.buttons["Confirm"].waitForExistenceAndTap()

        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testCashAppPay() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Cash App Pay"].waitForExistenceAndTap()

        // Ensure Cash App Pay is selected and start checking out
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()

        webviewAuthorizePaymentButton.waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testCashAppPayAndSetup() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .paymentWithSetup
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Cash App Pay"].waitForExistenceAndTap()

        // Ensure Cash App Pay is selected and start checking out
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()

        webviewAuthorizePaymentButton.waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testCashAppPaySetup() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .setup
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Cash App Pay"].waitForExistenceAndTap()

        // Ensure Cash App Pay is selected and start checking out
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()

        webviewAuthorizeSetupButton.waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testCashAppPayBillingAddressCollection() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        settings.collectName = .always
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["Cash App Pay"].waitForExistenceAndTap()

        let fullNameField = app.textFields["Full name"]
        XCTAssertTrue(fullNameField.waitForExistence(timeout: 10))
        fullNameField.forceTapElement()
        fullNameField.typeText("Jane Doe")

        app.buttons["Continue"].tap()

        // Ensure Cash App Pay is selected and start checking out
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Cash App Pay")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].tap()

        webviewAuthorizePaymentButton.waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }
    func testExternalPayPal() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        settings.externalPaymentMethods = .paypal
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["PayPal"].waitForExistenceAndTap()

        // Ensure PayPal is selected and start checking out
        XCTAssertEqual(app.staticTexts["Payment method"].label, "PayPal")
        app.swipeUp() // scroll to see the checkout button
        XCTAssertTrue(app.buttons["Checkout"].isEnabled)
        app.buttons["Checkout"].waitForExistenceAndTap()

        XCTAssertNotNil(app.staticTexts["Confirm external_paypal?"])
        app.buttons["Cancel"].waitForExistenceAndTap()

        app.buttons["Checkout"].waitForExistenceAndTap()
        app.buttons["Confirm"].waitForExistenceAndTap()

        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testSEPA() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.currency = .eur
        settings.allowsDelayedPMs = .on
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .confirm
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        app.buttons["SEPA Debit"].waitForExistenceAndTap()

        app.textFields["Full name"].waitForExistenceAndTap()
        app.typeText("John Doe" + XCUIKeyboardKey.return.rawValue)
        app.typeText("test@example.com" + XCUIKeyboardKey.return.rawValue)
        app.typeText("AT611904300234573201" + XCUIKeyboardKey.return.rawValue)

        app.fillAddressWithAutocomplete()
        app.buttons["Pay €50.99"].tap()

        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10.0))
    }

    func testUSBankAccount() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .confirm
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        XCTAssertTrue(app.buttons["US bank account"].waitForExistenceAndTap())

        // Fill out name and email fields
        let continueButton = app.buttons["Continue"]
        XCTAssertFalse(continueButton.isEnabled)
        app.textFields["Full name"].tap()
        app.typeText("John Doe" + XCUIKeyboardKey.return.rawValue)
        app.typeText("test-\(UUID().uuidString)@example.com" + XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(continueButton.isEnabled)
        continueButton.tap()

        // Go through connections flow
        app.buttons["Agree and continue"].tap()
        app.staticTexts["Test (Non-OAuth)"].forceTapElement()
        // "Success" institution is automatically selected because its the first
        app.buttons["connect_accounts_button"].waitForExistenceAndTap(timeout: 10)

        skipLinkSignup(app)
        app.buttons["Not now"].waitForExistenceAndTap()

        XCTAssertTrue(app.staticTexts["Success"].waitForExistence(timeout: 10))
        app.buttons.matching(identifier: "Done").allElementsBoundByIndex.last?.tap()

        // Make sure bottom notice mandate is visible
        XCTAssertTrue(app.textViews["By continuing, you agree to authorize payments pursuant to these terms."].waitForExistence(timeout: 5))

        let saveThisAccountToggle = app.switches["Save this account for future Example, Inc. payments"]
        XCTAssertFalse(saveThisAccountToggle.isSelected)
        saveThisAccountToggle.tap()

        // Confirm
        app.buttons["Pay $50.99"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10.0))
    }

    func test3DS2CardAlwaysAuthenticate() throws {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        settings.currency = .eur
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        XCTAssertTrue(app.buttons["Card"].waitForExistenceAndTap())
        XCTAssertTrue(app.staticTexts["Add a card"].waitForExistence(timeout: 10))

        // Card number from https://docs.stripe.com/testing#regulatory-cards
        try! fillCardData(app, cardNumber: "4000002760003184")
        app.stp_dismissKeyboard()
        app.buttons["Continue"].waitForExistenceAndTap()
        app.swipeUp() // scroll to see the checkout button
        app.buttons["Checkout"].waitForExistenceAndTap()

        // Finish the 3DS2 payment
        let challengeCodeTextField = app.textFields["STDSTextField"]
        XCTAssertTrue(challengeCodeTextField.waitForExistenceAndTap(timeout: 10))
        challengeCodeTextField.typeText("424242" + XCUIKeyboardKey.return.rawValue)
        app.buttons["Submit"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10.0))
    }

    func testClearPaymentOption() {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .returning
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // As a returning customer, a saved payment method should be automatically selected.
        // Verify that a payment method (e.g. "•••• 4242") is displayed right away.
        let paymentMethodLabel = app.staticTexts["Payment method"]
        XCTAssertTrue(paymentMethodLabel.waitForExistence(timeout: 10))
        let initiallySelectedPM = paymentMethodLabel.label
        XCTAssertTrue(initiallySelectedPM.contains("••••"), "Expected a saved card to be selected, but got: \(initiallySelectedPM)")

        // Clear the selection
        let clearButton = app.buttons["Clear payment option"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 10))
        clearButton.tap()

        // After clearing, there should be no "Payment method" label.
        XCTAssertFalse(paymentMethodLabel.exists)

        // Now select a different payment method, "Cash App Pay"
        let cashAppPayButton = app.buttons["Cash App Pay"]
        XCTAssertTrue(cashAppPayButton.waitForExistence(timeout: 10))
        cashAppPayButton.tap()

        // Verify that "Cash App Pay" is now selected and displayed
        XCTAssertTrue(paymentMethodLabel.waitForExistence(timeout: 10))
        XCTAssertEqual(paymentMethodLabel.label, "Cash App Pay")
        XCTAssertTrue(cashAppPayButton.isSelected)

        // Clear selection again
        clearButton.tap()

        // Verify that no payment method is selected after the second reset
        XCTAssertFalse(paymentMethodLabel.exists)
        XCTAssertFalse(cashAppPayButton.isSelected)
    }

    func testSwiftUI() throws {
        app.launch()

        app.swipeUp() // scroll to make list item available on screen
        XCTAssertTrue(app.staticTexts["EmbeddedPaymentElement (SwiftUI)"].waitForExistenceAndTap())

        app.buttons["Card"].waitForExistenceAndTap(timeout: 10)
        try fillCardData(app)
        let continueButton = app.buttons["Continue"]
        XCTAssertTrue(continueButton.isEnabled)
        continueButton.tap()

        // Ensure we can present the card form via the "Change" button
        let changeButton = app.buttons["Change"].firstMatch
        let allButtons = app.buttons.allElementsBoundByIndex

        XCTAssertTrue(changeButton.waitForExistenceAndTap())
        XCTAssertTrue(app.staticTexts["Add a card"].waitForExistence(timeout: 10))
        continueButton.tap()

        app.swipeUp() // scroll to see the confirm button
        let confirmButton = app.buttons["Confirm Payment"]
        XCTAssertTrue(confirmButton.waitForExistenceAndTap())

        let alertTitle = "Success"
        let alertBody = "Payment completed!"
        let alertButton = "Ok"
        dismissAlertView(alertBody: alertBody, alertTitle: alertTitle, buttonToTap: alertButton)
    }

    func dismissAlertView(alertBody: String, alertTitle: String, buttonToTap: String) {
        let alertText = app.staticTexts[alertBody]
        XCTAssertTrue(alertText.waitForExistence(timeout: 5))

        let alert = app.alerts[alertTitle]
        alert.buttons[buttonToTap].tap()
    }

    func testPayNow() throws {
        try XCTSkipIf(true, "Disabled: SG test key was deleted after the playground key leak (MOBILESDK-5226)")
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue
        settings.currency = .sgd
        settings.merchantCountryCode = .SG
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        XCTAssertTrue(app.buttons["PayNow"].waitForExistenceAndTap())
        XCTAssertTrue(app.buttons["Checkout"].waitForExistenceAndTap())

        app.webViews.webViews.webViews.buttons["Simulate scan"].waitForExistenceAndTap(timeout: 15)
        webviewAuthorizePaymentButton.waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 25.0))
    }

    func testMandateWithRowSelectionBehavior() {
        // When rowSelectionBehavior = .immediateAction...
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.mode = .setup
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .confirm
        settings.applePayEnabled = .off
        settings.rowSelectionBehavior = .immediateAction

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        app.buttons["Select payment method"].waitForExistenceAndTap()
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        // ...Embedded should show the mandate...
        XCTAssertTrue(app.textViews.containing(NSPredicate(format: "label BEGINSWITH 'By continuing, you authorize Example, Inc. to debit your Cash App account for this payment'")).element.waitForExistence(timeout: 1))
        // ...*in the form*...
        XCTAssertTrue(app.buttons["Set up"].waitForExistenceAndTap())
        // ...and confirming should show a webview (sanity check confirm works).
        let webviewCloseButton = app.otherElements["TopBrowserBar"].buttons["Close"]
        XCTAssertTrue(webviewCloseButton.waitForExistence(timeout: 10.0))

        // When row selection behavior is default...
        settings.rowSelectionBehavior = .default
        loadPlayground(app, settings)
        // ...Cash App Pay should not show the form and instead show the mandate in the embedded view
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        app.buttons["Select payment method"].waitForExistenceAndTap()
        app.buttons["Cash App Pay"].waitForExistenceAndTap()
        XCTAssertTrue(app.textViews.containing(NSPredicate(format: "label BEGINSWITH 'By continuing, you authorize Example, Inc. to debit your Cash App account for this payment'")).element.waitForExistence(timeout: 1))
        XCTAssertFalse(app.buttons["Set up"].exists)
    }

    // Returning customers have two payment methods in a non-deterministic order.
    // Ensure state of payment method of label1 is selected prior to starting tests.
    func ensureSPMSelection(_ label1: String, insteadOf label2: String) {
        let timeout: TimeInterval = 10.0
        if app.buttons[label1].waitForExistence(timeout: timeout) {
            XCTAssertFalse(app.buttons[label2].waitForExistence(timeout: timeout))
            return
        }
        guard app.buttons[label2].waitForExistence(timeout: timeout) else {
            XCTFail("Unable to find either \(label1) or \(label2)")
            return
        }
        app.buttons["View more"].waitForExistenceAndTap(timeout: timeout)
        app.buttons[label1].waitForExistenceAndTap(timeout: timeout)
        XCTAssertTrue(app.buttons[label1].waitForExistence(timeout: timeout))
    }

    func testEmbeddedCardScannerOpensAutomatically() throws {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.opensCardScannerAutomatically = .on
        settings.customerMode = .new
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.uiStyle = .embedded
        settings.formSheetAction = .continue

        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // Verify STPCardScanner is NOT in analytics product_usage when element is open but card form hasn't been opened
        let initialProductUsage = analyticsLog.last!["product_usage"] as! [String]
        XCTAssertFalse(initialProductUsage.contains("STPCardScanner"), "STPCardScanner should not be in product_usage before opening card form")

        // Open the card form
        let cardButton = app.buttons["Card"]
        XCTAssertTrue(cardButton.waitForExistence(timeout: 10))
        cardButton.tap()

        // Wait for the close card scanner button to appear, which indicates the scanner is open and analytics updated
        let closeScannerButton = app.buttons["Close card scanner"]
        XCTAssertTrue(closeScannerButton.waitForExistence(timeout: 10.0), "Close card scanner button should appear when scanner opens")

        // Verify STPCardScanner IS in analytics product_usage after opening card form
        let updatedProductUsage = analyticsLog.last!["product_usage"] as! [String]
        XCTAssertTrue(updatedProductUsage.contains("STPCardScanner"), "STPCardScanner should be in product_usage after opening card form")

        // Close the card scanner
        closeScannerButton.tap()

        // Verify card scanner is closed
        XCTAssertFalse(closeScannerButton.waitForExistence(timeout: 2.0), "Card scanner should be closed after tapping close button")

        // Verify we can open the scanner again using the scan button
        let scanCardButton = app.buttons["Scan card"]
        XCTAssertTrue(scanCardButton.waitForExistence(timeout: 5.0), "Scan card button should exist")
        scanCardButton.tap()
        XCTAssertTrue(closeScannerButton.waitForExistence(timeout: 10.0), "Card scanner should open when tapping scan button")

        // Verify that editing a form field closes the scanner
        let cardNumberField = app.textFields["Card number"]
        XCTAssertTrue(cardNumberField.waitForExistence(timeout: 10.0), "Card number field should exist")
        cardNumberField.tap()

        // Verify scanner is closed after editing form field
        XCTAssertFalse(closeScannerButton.exists, "Card scanner should be closed when editing form fields")
    }
}

extension EmbeddedUITests {
    var webviewAuthorizePaymentButton: XCUIElement { app.firstDescendant(withLabel: "AUTHORIZE TEST PAYMENT") }
    var webviewAuthorizeSetupButton: XCUIElement { app.firstDescendant(withLabel: "AUTHORIZE TEST SETUP") }
}

// MARK: - Inline Link verification

extension EmbeddedUITests {
    func testLinkInlineVerification_typesTheCodeInTheCard_thenPaysWithTheDefaultPaymentMethod() {
        // Given a returning Link customer
        loadPlayground(app, linkInlineVerificationSettings(.on))
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // When they tap the code once it's sent and type it in the card
        let codeButton = linkInlineVerificationCodeButton()
        codeButton.tap()
        app.typeText("000000")

        // Then Link is selected with their default payment method, without opening the Link wallet
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Link")
        XCTAssertTrue(app.buttons["Change"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["Stripe.Link.PayWithLinkViewController"].exists)
        XCTAssertFalse(app.otherElements["embedded_link_inline_verification"].exists)

        // ...and it's the only row
        XCTAssertFalse(app.buttons["Card"].exists)

        // ...and the merchant's button pays without more UI
        app.swipeUp()
        app.buttons["Checkout"].waitForExistenceAndTap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testLinkInlineVerification_payingAnotherWayShowsEveryPaymentMethod() {
        // Given a returning Link customer who verified in the card, so Link is the only row
        loadPlayground(app, linkInlineVerificationSettings(.on))
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        linkInlineVerificationCodeButton().tap()
        app.typeText("000000")
        XCTAssertTrue(app.buttons["Change"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Card"].exists)

        // When they open the Link wallet from the row and tap "Continue another way"
        app.buttons["Change"].tap()
        // The wallet expands its payment method list to change the selection, which can push the button below the fold.
        let continueAnotherWay = app.otherElements["Stripe.Link.PayWithLinkViewController"].buttons["Continue another way"]
        XCTAssertTrue(continueAnotherWay.waitForExistence(timeout: 10))
        continueAnotherWay.scrollToAndTap(in: app)

        // Then every payment method shows again, with none selected
        XCTAssertTrue(app.buttons["Card"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Link"].exists)
        XCTAssertFalse(app.buttons["Link"].isSelected)
        XCTAssertFalse(app.staticTexts["Payment method"].exists)

        // When they pick Link again, and something to pay with in the wallet
        app.buttons["Link"].tap()
        app.otherElements["Stripe.Link.PayWithLinkViewController"].buttons["Continue"].waitForExistenceAndTap(timeout: 10)

        // Then Link is the only row again
        XCTAssertTrue(app.buttons["Change"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Link")
        XCTAssertFalse(app.buttons["Card"].exists)
    }

    func testLinkInlineVerification_forcedDialog() {
        // Given the server sends every code entry to the dialog
        loadPlayground(app, linkInlineVerificationSettings(.forceDialog))
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // When the customer taps the code in the card
        linkInlineVerificationCodeButton().tap()

        // Then they enter it in the Link dialog, which reuses the code already sent. The card's field stays behind it.
        let dialogCodeField = app.textViews.matching(NSPredicate(format: "label == %@ AND hasKeyboardFocus == true", "Code field")).firstMatch
        XCTAssertTrue(dialogCodeField.waitForExistence(timeout: 10))
        dialogCodeField.typeText("000000")

        // ...and Link is selected with their default payment method, without opening the Link wallet
        XCTAssertTrue(app.staticTexts["Payment method"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Link")
        XCTAssertFalse(app.otherElements["Stripe.Link.PayWithLinkViewController"].exists)
    }

    func testLinkInlineVerification_closingTheCard_thenPayingWithLinkVerifiesInTheDialog() {
        // Given a returning Link customer who closes the card
        loadPlayground(app, linkInlineVerificationSettings(.on))
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()
        _ = linkInlineVerificationCodeButton()
        app.otherElements["embedded_link_inline_verification"].buttons["Close"].waitForExistenceAndTap()

        // When they select the Link row, which stays on top, and check out
        app.buttons["Link"].waitForExistenceAndTap()
        XCTAssertEqual(app.staticTexts["Payment method"].label, "Link")
        app.swipeUp()
        app.buttons["Checkout"].waitForExistenceAndTap()

        // Then they verify in the Link dialog with the code already sent, and pay in the Link wallet
        let codeField = app.textViews["Code field"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 10))
        codeField.typeText("000000")
        app.otherElements["Stripe.Link.PayWithLinkViewController"].buttons["Pay $50.99"].waitForExistenceAndTap(timeout: 10)
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 10))
    }

    func testLinkBankRow_whenFormSheetsConfirm_paysInTheLinkWallet() {
        // Given a returning Link customer, and a merchant whose form sheets confirm
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.uiStyle = .embedded
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.customerMode = .new
        settings.apmsEnabled = .off
        settings.applePayEnabled = .off
        settings.supportedPaymentMethods = "card,link"
        settings.defaultBillingAddress = .on // the email on the default billing details is signed up for Link
        settings.formSheetAction = .confirm
        settings.embeddedLinkInlineVerification = .off
        loadPlayground(app, settings)
        app.buttons["Present embedded payment element"].waitForExistenceAndTap()

        // When they tap the Bank row and verify in Link
        app.buttons["Bank"].waitForExistenceAndTap(timeout: 10)
        let codeField = app.textViews["Code field"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 10))
        codeField.typeText("000000")

        // Then they pay in the Link wallet, and the merchant hears about it
        let wallet = app.otherElements["Stripe.Link.PayWithLinkViewController"]
        XCTAssertTrue(wallet.waitForExistence(timeout: 10))
        let payButton = wallet.buttons["Pay $50.99"]
        XCTAssertTrue(payButton.waitForExistence(timeout: 15))
        payButton.tap()
        XCTAssertTrue(app.staticTexts["Success!"].waitForExistence(timeout: 20))
    }

    private func linkInlineVerificationSettings(_ inlineVerification: PaymentSheetTestPlaygroundSettings.EmbeddedLinkInlineVerification) -> PaymentSheetTestPlaygroundSettings {
        var settings = PaymentSheetTestPlaygroundSettings.defaultValues()
        settings.uiStyle = .embedded
        settings.mode = .payment
        settings.integrationType = .deferred_csc
        settings.customerMode = .new
        settings.linkPassthroughMode = .pm
        settings.defaultBillingAddress = .on // the email on the default billing details is signed up for Link
        settings.formSheetAction = .continue
        settings.embeddedLinkInlineVerification = inlineVerification
        return settings
    }

    /// The card's code area, once the code is sent and it can be tapped.
    private func linkInlineVerificationCodeButton() -> XCUIElement {
        let card = app.otherElements["embedded_link_inline_verification"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.staticTexts["Use your saved information"].exists)
        let codeButton = card.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Enter the code sent to")).firstMatch
        let isEnabled = expectation(for: NSPredicate(format: "exists == true AND isEnabled == true"), evaluatedWith: codeButton)
        wait(for: [isEnabled], timeout: 15)
        return codeButton
    }
}
