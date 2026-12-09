//
//  PrimaryButtonPadlockExperimentSnapshotTests.swift
//  StripePaymentSheetTests
//
//  Created by Joyce Qin on 12/09/2026.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import StripePaymentsObjcTestUtils
import UIKit
import XCTest

@MainActor
// @iOS26
final class PrimaryButtonPadlockExperimentSnapshotTests: STPSnapshotTestCase {
    private static let assignments = ["control", "control_test", "treatment_no_padlock", "treatment_replace_padlock"]

    func testPayButton() {
        for assignment in Self.assignments {
            verify(.pay(amount: 1000, currency: "usd"), assignment: assignment, identifier: assignment)
        }
    }

    func testSetupButton() {
        for assignment in Self.assignments {
            verify(.setup, assignment: assignment, identifier: assignment)
        }
    }

    func testCustomWithLockButton() {
        for assignment in Self.assignments {
            verify(.customWithLock(title: "Buy"), assignment: assignment, identifier: assignment)
        }
    }

    func testContinueWithLockButtonIsUnaffected() {
        // The experiment doesn't apply to "Continue" buttons, so every group looks the same
        for assignment in Self.assignments {
            verify(.continueWithLock, assignment: assignment, identifier: assignment)
        }
    }

    // MARK: - Helpers

    private func verify(
        _ callToAction: ConfirmButton.CallToActionType,
        assignment: String,
        identifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Given an elements session assigned to the experiment group
        var json = STPTestUtils.jsonNamed("ElementsSession")!
        json["experiments_data"] = [
            "arb_id": "arb_123",
            "experiment_assignments": ["ocs_mobile_remove_primary_button_padlock": assignment],
        ]
        let elementsSession = STPElementsSession.decodedObject(fromAPIResponse: json)!

        // When a primary button is built with the icon style the experiment picks
        let lockIconStyle = PrimaryButtonPadlockExperiment.lockIconStyle(
            elementsSession: elementsSession,
            configuration: PaymentSheet.Configuration(),
            paymentMethodTypes: [.stripe(.card)],
            analyticsHelper: ExperimentAnalyticsHelper(integrationShape: .paymentSheet, analyticsClientV2: MockAnalyticsClientV2())
        )
        let button = ConfirmButton(callToAction: callToAction, lockIconStyle: lockIconStyle, didTap: {})
        button.update(status: .enabled, callToAction: callToAction, animated: false)

        // Then the button matches the group's reference image
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        container.backgroundColor = .systemBackground
        container.addSubview(button)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        container.layoutIfNeeded()
        STPSnapshotVerifyView(container, identifier: identifier, file: file, line: line)
    }
}
