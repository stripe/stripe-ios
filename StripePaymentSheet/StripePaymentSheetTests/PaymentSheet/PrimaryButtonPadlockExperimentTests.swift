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
        XCTAssertEqual(analyticsClient.loggedAnalyticsPayloads.first?["assignment_group"] as? String, "treatment_no_padlock")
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

    func testVariantOfAnotherExperimentKeepsPadlockWithoutExposure() {
        // "treatment" is a valid group for other experiments, but not one this experiment defines
        XCTAssertEqual(style(assignment: "treatment"), .lock)
        XCTAssertTrue(analyticsClient.loggedAnalyticsPayloads.isEmpty)
    }

    // MARK: - Dimensions

    func testExposureDimensionsIncludeDisplayedWallets() {
        _ = style(assignment: "treatment_no_padlock", displayedWallets: ["apple_pay", "link"])

        let payload = analyticsClient.loggedAnalyticsPayloads.first
        XCTAssertEqual(payload?["dimensions-displayed_payment_method_types"] as? String, "card")
        XCTAssertEqual(payload?["dimensions-displayed_payment_method_types_including_wallets"] as? String, "card,apple_pay,link")
    }

    func testAnalyticsHelperDisplaysLinkWhenSessionOffersIt() {
        // Given an analytics helper whose elements session offers Link, with no Apple Pay configured
        var json = STPTestUtils.jsonNamed("ElementsSession")!
        json[jsonDict: "payment_method_preference"]?["ordered_payment_method_types"] = ["card", "link"]
        let analyticsHelper = PaymentSheetAnalyticsHelper(integrationShape: .complete, configuration: PaymentSheet.Configuration())
        XCTAssertEqual(analyticsHelper.displayedWallets, [])
        analyticsHelper.elementsSession = STPElementsSession.decodedObject(fromAPIResponse: json)!

        // Then only Link is displayed
        XCTAssertEqual(analyticsHelper.displayedWallets, ["link"])
    }

    // MARK: - Helpers

    private func style(
        assignment: String? = "control",
        experimentsData: [String: Any]? = ["arb_id": "arb_123"],
        orderedPaymentMethodTypes: [String] = ["card"],
        displayedWallets: [String] = [],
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
            paymentMethodTypes: [.stripe(.card)],
            displayedWallets: displayedWallets,
            analyticsHelper: ExperimentAnalyticsHelper(integrationShape: integrationShape, analyticsClientV2: analyticsClient)
        )
    }
}
