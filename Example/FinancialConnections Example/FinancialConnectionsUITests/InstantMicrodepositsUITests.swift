//
//  InstantMicrodepositsUITests.swift
//  FinancialConnectionsUITests
//
//  Created by Mat Schmid on 2026-12-07.
//

import XCTest

/// Tests the instant microdeposit verification panes with stubbed backend responses.
/// See `InstantMicrodepositsStub` in the example app.
final class InstantMicrodepositsUITests: XCTestCase {

    private static let playgroundConfigurationString = """
{"integration_type":"standalone","use_case":"data","experience":"financial_connections","sdk_type":"native","test_mode":true,"merchant":"default","payment_method_permission":true}
"""

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    func testVerifyingAmountsAfterAnIncorrectAttempt() {
        // Given
        let app = XCUIApplication.fc_launch(
            playgroundConfigurationString: Self.playgroundConfigurationString,
            instantMicrodepositsStubMode: "deposits_arrive"
        )
        submitManualEntry(in: app)

        // When the customer continues past the sending pane
        app.buttons["generic_info_primary_button"].waitForExistenceAndTap()

        // ...and enters the wrong amounts
        enterAmounts("11", "22", in: app)
        app.buttons["manual_entry_amounts_verify_button"].waitForExistenceAndTap()

        // Then the remaining attempts are shown inline
        let errorLabel = app.otherElements["manual_entry_amounts_error_label"]
        XCTAssertTrue(errorLabel.waitForExistence(timeout: 10))
        XCTAssertTrue((errorLabel.textViews.firstMatch.value as? String)?.contains("2 verification attempts remaining") == true)

        // When the customer enters the correct amounts
        enterAmounts("32", "45", in: app)
        app.buttons["manual_entry_amounts_verify_button"].waitForExistenceAndTap()

        // Then the account is verified and the session completes
        app.fc_nativeSuccessDoneButton.tap()
        XCTAssertTrue(app.fc_playgroundSuccessAlertView.exists)
    }

    func testDeliveryFailureShowsFailedPane() {
        // Given
        let app = XCUIApplication.fc_launch(
            playgroundConfigurationString: Self.playgroundConfigurationString,
            instantMicrodepositsStubMode: "deposits_fail_to_arrive"
        )
        submitManualEntry(in: app)

        // When the customer waits on the amounts pane
        app.buttons["generic_info_primary_button"].waitForExistenceAndTap()
        XCTAssertTrue(app.textFields["manual_entry_amounts_first_amount_text_field"].waitForExistence(timeout: 10))

        // Then the failed pane appears after the background check reports the failure
        let backToBusinessButton = app.buttons
            .matching(identifier: "generic_info_primary_button")
            .matching(NSPredicate(format: "label BEGINSWITH 'Back to'"))
            .firstMatch
        XCTAssertTrue(backToBusinessButton.waitForExistence(timeout: 30))

        // ...and finishing completes the session
        backToBusinessButton.tap()
        XCTAssertTrue(app.fc_playgroundSuccessAlertView.exists)
    }

    func testExhaustingAttemptsAllowsConnectingAnotherAccount() {
        // Given
        let app = XCUIApplication.fc_launch(
            playgroundConfigurationString: Self.playgroundConfigurationString,
            instantMicrodepositsStubMode: "deposits_arrive"
        )
        submitManualEntry(in: app)
        app.buttons["generic_info_primary_button"].waitForExistenceAndTap()

        // When the customer enters the wrong amounts 3 times
        for attempt in 1...3 {
            enterAmounts("11", "2\(attempt)", in: app)
            app.buttons["manual_entry_amounts_verify_button"].waitForExistenceAndTap()
            if attempt < 3 {
                XCTAssertTrue(app.otherElements["manual_entry_amounts_error_label"].waitForExistence(timeout: 10))
            }
        }

        // Then the failed pane lets the customer connect another account
        let connectAnotherAccountButton = app.buttons["Connect another account"]
        XCTAssertTrue(connectAnotherAccountButton.waitForExistence(timeout: 10))
        connectAnotherAccountButton.tap()
        XCTAssertTrue(app.textFields["manual_entry_routing_number_text_field"].waitForExistence(timeout: 10))
    }

    // MARK: - Helpers

    private func submitManualEntry(in app: XCUIApplication) {
        app.fc_playgroundCell.tap()
        app.fc_playgroundShowAuthFlowButton.tap()
        app.fc_nativeConsentAgreeButton.waitForExistenceAndTap()

        // A search without results offers manual entry, which the stub allows.
        let searchBarTextField = app.fc_searchBarTextField
        searchBarTextField.waitForExistenceAndTap()
        searchBarTextField.typeText("show_no_results")
        app.otherElements["institution_search_no_results_subtitle"].links.firstMatch.waitForExistenceAndTap()

        // Autofilling test mode values also submits the form.
        app.fc_nativeTestModeAutofillButton.waitForExistenceAndTap()
    }

    private func enterAmounts(_ firstAmount: String, _ secondAmount: String, in app: XCUIApplication) {
        let deleteDigits = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2)
        let firstAmountTextField = app.textFields["manual_entry_amounts_first_amount_text_field"]
        XCTAssertTrue(firstAmountTextField.waitForExistence(timeout: 10))
        firstAmountTextField.tap()
        firstAmountTextField.typeText(deleteDigits + firstAmount)

        let secondAmountTextField = app.textFields["manual_entry_amounts_second_amount_text_field"]
        secondAmountTextField.tap()
        secondAmountTextField.typeText(deleteDigits + secondAmount)
    }
}
