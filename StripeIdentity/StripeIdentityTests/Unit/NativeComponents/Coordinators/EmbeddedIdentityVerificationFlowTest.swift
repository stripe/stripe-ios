//
//  EmbeddedIdentityVerificationFlowTest.swift
//  StripeIdentityTests
//
//  Created by Jeremy Kelleher on 12/1/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@_spi(InternalOnlyAPI) @testable import StripeIdentity

final class EmbeddedIdentityVerificationFlowTest: XCTestCase {
    @MainActor
    func testEmbeddedFlowIgnoresDisappearanceAndReportsOneResultOnFinish() {
        let sheetController = makeSheetController()
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }
        let hostViewController = UIViewController()
        hostViewController.addChild(flow.viewController)
        flow.viewController.didMove(toParent: hostViewController)

        flow.viewController.viewDidDisappear(false)
        XCTAssertTrue(results.isEmpty)

        sheetController.overrideTestModeReturnValue(result: .flowCompleted)
        flow.viewController.finishIdentityFlow()
        flow.hostDidRemoveViewController()

        XCTAssertEqual(results.count, 1)
        guard case .flowCompleted? = results.first else {
            return XCTFail("Expected the embedded flow to complete")
        }
    }

    @MainActor
    func testHostRemovalAfterSubmissionReportsOneCompletedResult() {
        // Given a submitted native verification
        let sheetController = makeSheetController()
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }
        sheetController.isVerificationPageSubmitted = true

        // When the host removes the controller and reports removal twice
        flow.hostDidRemoveViewController()
        flow.hostDidRemoveViewController()

        // Then completion is reported once
        XCTAssertEqual(results, [.flowCompleted])
    }

    @MainActor
    func testHostRemovalBeforeSubmissionReportsOneCanceledResult() {
        // Given a native verification that has not been submitted
        let sheetController = makeSheetController()
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }

        // When the host removes the controller and reports removal twice
        flow.hostDidRemoveViewController()
        flow.hostDidRemoveViewController()

        // Then cancellation is reported once
        XCTAssertEqual(results, [.flowCanceled])
    }

    @MainActor
    func testHostRemovalInWebFallbackRefetchesSubmissionAndReportsOneCompletedResult() throws {
        // Given a web fallback whose native submission state is stale
        let apiClient = IdentityAPIClientTestMock()
        let flowController = VerificationSheetFlowControllerMock()
        flowController.isUsingWebView = true
        let sheetController = makeSheetController(apiClient: apiClient, flowController: flowController)
        let completion = expectation(description: "Flow completed")
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) {
            results.append($0)
            completion.fulfill()
        }

        // When the host removes the controller
        flow.hostDidRemoveViewController()

        // Then it waits for a fresh submission status
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(apiClient.verificationPage.requestHistory.count, 2)
        apiClient.verificationPage.respondToRequests(with: .success(try VerificationPageMock.response200Submitted.make()))
        wait(for: [completion], timeout: 1)
        flow.hostDidRemoveViewController()
        XCTAssertEqual(results, [.flowCompleted])
        XCTAssertEqual(apiClient.verificationPage.requestHistory.count, 2)
    }

    private func makeSheetController(
        apiClient: IdentityAPIClientTestMock = IdentityAPIClientTestMock(),
        flowController: VerificationSheetFlowControllerProtocol = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
    ) -> VerificationSheetController {
        return VerificationSheetController(
            apiClient: apiClient,
            flowController: flowController,
            mlModelLoader: IdentityMLModelLoaderMock(),
            analyticsClient: .init(verificationSessionId: "vi_123", analyticsClient: MockAnalyticsClientV2())
        )
    }
}
