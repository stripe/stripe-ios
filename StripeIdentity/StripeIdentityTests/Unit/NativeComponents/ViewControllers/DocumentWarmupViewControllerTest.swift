//
//  DocumentWarmupViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Chen Cen on 11/7/23.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

@testable import StripeIdentity

final class DocumentWarmupViewControllerTest: XCTestCase {

    private let mockAnalyticsClient = MockAnalyticsClientV2()
    private lazy var mockSheetController = VerificationSheetControllerMock(
        analyticsClient: IdentityAnalyticsClient(
            verificationSessionId: "",
            analyticsClient: mockAnalyticsClient
        )
    )

    func testTapContinue() throws {
        let vc = try makeViewController(offersDigitalIdUpload: false)
        XCTAssertEqual(vc.analyticsScreenName, .documentWarmup)
        vc.flowViewModel.buttons.first?.didTap()

        // Verify transitioned to document capture
        XCTAssertTrue(mockSheetController.transitionedToDocumentCapture)
    }

    func testDigitalIdChoiceOpensDigitalIdUpload() throws {
        // Given the warmup offers a digital ID upload
        let vc = try makeViewController(offersDigitalIdUpload: true)
        XCTAssertEqual(vc.flowViewModel.buttons.map(\.text), ["Upload digital ID", "Scan physical ID"])
        XCTAssertEqual(vc.analyticsScreenName, .documentChooseId)

        // When the user taps "Upload digital ID"
        vc.flowViewModel.buttons[0].didTap()

        // Then the flow opens the digital ID upload screen and logs the choice
        XCTAssertTrue(mockSheetController.transitionedToDigitalIdUpload)
        XCTAssertFalse(mockSheetController.transitionedToDocumentCapture)
        XCTAssertEqual(mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "have_digital_id_clicked").count, 1)
    }

    func testDigitalIdChoiceScansPhysicalId() throws {
        // Given the warmup offers a digital ID upload
        let vc = try makeViewController(offersDigitalIdUpload: true)

        // When the user taps "Scan physical ID"
        vc.flowViewModel.buttons[1].didTap()

        // Then the flow opens document capture and logs the choice
        XCTAssertTrue(mockSheetController.transitionedToDocumentCapture)
        XCTAssertFalse(mockSheetController.transitionedToDigitalIdUpload)
        XCTAssertEqual(mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "have_physical_id_clicked").count, 1)
    }

    func testChoiceBlocksMoreTapsUntilWarmupShowsAgain() throws {
        // Given the user tapped "Scan physical ID" and document capture is still loading
        let vc = try makeViewController(offersDigitalIdUpload: true)
        vc.flowViewModel.buttons[1].didTap()

        // Then the tapped choice shows a spinner, and neither choice can be tapped again
        XCTAssertEqual(vc.flowViewModel.buttons.map(\.state), [.disabled, .loading])

        // When the warmup shows again
        vc.viewWillAppear(false)

        // Then both choices can be tapped
        XCTAssertEqual(vc.flowViewModel.buttons.map(\.state), [.enabled, .enabled])
    }

    private func makeViewController(offersDigitalIdUpload: Bool) throws -> DocumentWarmupViewController {
        return try DocumentWarmupViewController(
            sheetController: mockSheetController,
            staticContent:
                .init(
                    body: "unused body",
                    buttonText: "continue",
                    idDocumentTypeAllowlist: [
                        "passport": "Passport",
                        "driving_license": "Driver's license",
                        "id_card": "Identity card",
                    ],
                    title: "unused title"
                ),
            offersDigitalIdUpload: offersDigitalIdUpload
        )
    }
}
