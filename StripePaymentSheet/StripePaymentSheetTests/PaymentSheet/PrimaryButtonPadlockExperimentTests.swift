//
//  PrimaryButtonPadlockExperimentTests.swift
//  StripePaymentSheetTests
//
//  Created by Joyce Qin on 12/09/2026.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) import StripePaymentSheet
import StripePaymentsObjcTestUtils
import XCTest

@MainActor
final class PrimaryButtonPadlockExperimentTests: XCTestCase {
    private var analyticsClient: MockAnalyticsClientV2!

    override func setUp() {
        super.setUp()
        analyticsClient = MockAnalyticsClientV2()
    }

    // MARK: - Variants

    func testControlKeepsPadlockAndLogsExposure() {
        XCTAssertEqual(style(assignment: "control"), .lock)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.first?["assignment_group"] as? String, "control")
    }

    func testControlTestKeepsPadlockAndLogsExposure() {
        XCTAssertEqual(style(assignment: "control_test"), .lock)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.first?["assignment_group"] as? String, "control_test")
    }

    func testTreatmentNoPadlockRemovesPadlockAndLogsExposure() throws {
        XCTAssertEqual(style(assignment: "treatment_no_padlock"), .none)
        let payload = try XCTUnwrap(analyticsClient.loggedAnalyticsPayloads.first)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.count, 1)
        XCTAssertEqual(payload["event_name"] as? String, "elements.experiment_exposure")
        XCTAssertEqual(payload["experiment_retrieved"] as? String, "ocs_mobile_remove_primary_button_padlock")
        XCTAssertEqual(payload["arb_id"] as? String, "arb_123")
        XCTAssertEqual(payload["assignment_group"] as? String, "treatment_no_padlock")
        XCTAssertEqual(payload["dimensions-in_app_elements_integration_type"] as? String, "paymentsheet")
        XCTAssertEqual(payload["dimensions-displayed_payment_method_types"] as? String, "card")
        XCTAssertEqual(payload["dimensions-displayed_payment_method_types_including_wallets"] as? String, "card")
    }

    func testTreatmentReplacePadlockShowsSecureIconAndLogsExposure() {
        XCTAssertEqual(style(assignment: "treatment_replace_padlock"), .secure)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.first?["assignment_group"] as? String, "treatment_replace_padlock")
    }

    // MARK: - No exposure

    func testMissingExperimentsDataKeepsPadlockWithoutExposure() {
        XCTAssertEqual(style(experimentsData: nil), .lock)
        XCTAssertTrue(analyticsClient.loggedAnalyticsPayloads.isEmpty)
    }

    func testMissingAssignmentKeepsPadlockWithoutExposure() {
        XCTAssertEqual(style(assignment: nil), .lock)
        XCTAssertTrue(analyticsClient.loggedAnalyticsPayloads.isEmpty)
    }

    func testUnknownAssignmentKeepsPadlockWithoutExposure() {
        XCTAssertEqual(style(assignment: "future_variant"), .lock)
        XCTAssertTrue(analyticsClient.loggedAnalyticsPayloads.isEmpty)
    }

    func testVariantOfAnotherExperimentKeepsPadlockWithoutExposure() {
        // "treatment" is a valid group for other experiments, but not one this experiment defines
        XCTAssertEqual(style(assignment: "treatment"), .lock)
        XCTAssertTrue(analyticsClient.loggedAnalyticsPayloads.isEmpty)
    }

    // MARK: - Dimensions

    func testDimensionsIncludeLinkWhenDisplayed() {
        // Given a session where Link is offered
        // When the experiment is evaluated
        _ = style(assignment: "treatment_no_padlock", orderedPaymentMethodTypes: ["card", "link"])

        // Then Link is listed among the wallets but not among the payment method types
        let payload = analyticsClient.loggedAnalyticsPayloads.first
        XCTAssertEqual(payload?["dimensions-displayed_payment_method_types"] as? String, "card")
        XCTAssertEqual(payload?["dimensions-displayed_payment_method_types_including_wallets"] as? String, "card,link")
    }

    func testDimensionsUseIntegrationShape() {
        _ = style(assignment: "treatment_no_padlock", integrationShape: .embedded)
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.first?["dimensions-in_app_elements_integration_type"] as? String, "embedded")
    }

    // MARK: - ConfirmButton

    func testConfirmButtonHidesLockForNoneStyle() {
        // Given a button that normally shows a lock, with the lock removed
        let button = ConfirmButton(callToAction: .pay(amount: 1000, currency: "usd"), lockIconStyle: .none, didTap: {})

        // Then the icon is hidden
        XCTAssertTrue(button.lockIcon.isHidden)
    }

    func testConfirmButtonKeepsLockForDefaultStyle() {
        let button = ConfirmButton(callToAction: .pay(amount: 1000, currency: "usd"), didTap: {})
        XCTAssertFalse(button.lockIcon.isHidden)
    }

    func testConfirmButtonShowsSecureIcon() {
        // Given a button using the secure icon
        let secure = ConfirmButton(callToAction: .pay(amount: 1000, currency: "usd"), lockIconStyle: .secure, didTap: {})
        let lock = ConfirmButton(callToAction: .pay(amount: 1000, currency: "usd"), lockIconStyle: .lock, didTap: {})

        // Then it is shown, with a different image than the padlock
        XCTAssertFalse(secure.lockIcon.isHidden)
        XCTAssertNotNil(secure.lockIcon.image)
        XCTAssertNotEqual(secure.lockIcon.image?.pngData(), lock.lockIcon.image?.pngData())
    }

    func testConfirmButtonRemovesLockForSetupAndCustomWithLockButNotContinueWithLock() {
        // Given buttons that show a lock, with the lock removed
        let setup = ConfirmButton(callToAction: .setup, lockIconStyle: .none, didTap: {})
        let custom = ConfirmButton(callToAction: .customWithLock(title: "Buy"), lockIconStyle: .none, didTap: {})
        let continueWithLock = ConfirmButton(callToAction: .continueWithLock, lockIconStyle: .none, didTap: {})

        // Then the experiment only applies to the pay, setup, and custom buttons
        XCTAssertTrue(setup.lockIcon.isHidden)
        XCTAssertTrue(custom.lockIcon.isHidden)
        XCTAssertFalse(continueWithLock.lockIcon.isHidden)
    }

    // MARK: - Helpers

    private func style(
        assignment: String? = "control",
        experimentsData: [String: Any]? = ["arb_id": "arb_123"],
        orderedPaymentMethodTypes: [String] = ["card"],
        integrationShape: ExperimentIntegrationShape = .paymentSheet
    ) -> ConfirmButton.LockIconStyle {
        // Given an elements session with the given assignment
        var json = STPTestUtils.jsonNamed("ElementsSession")!
        json[jsonDict: "payment_method_preference"]?["ordered_payment_method_types"] = orderedPaymentMethodTypes
        if var experimentsData {
            experimentsData["experiment_assignments"] = assignment.map { ["ocs_mobile_remove_primary_button_padlock": $0] } ?? [:]
            json["experiments_data"] = experimentsData
        }
        let elementsSession = STPElementsSession.decodedObject(fromAPIResponse: json)!

        // When the primary button asks which icon to show
        return PrimaryButtonPadlockExperiment.lockIconStyle(
            elementsSession: elementsSession,
            configuration: PaymentSheet.Configuration(),
            paymentMethodTypes: [.stripe(.card)],
            analyticsHelper: ExperimentAnalyticsHelper(integrationShape: integrationShape, analyticsClientV2: analyticsClient)
        )
    }
}
