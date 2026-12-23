//
//  EmbeddedIdentityVerificationFlowTest.swift
//  StripeIdentityTests
//
//  Created by Jeremy Kelleher on 12/1/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@_spi(InternalOnlyAPI) @testable import StripeIdentity

final class EmbeddedIdentityVerificationFlowTest: XCTestCase {
    @MainActor
    func testEmbeddedFlowIgnoresDisappearanceAndReportsOneResultOnFinish() {
        // Given an embedded test-mode flow
        let sheetController = makeSheetController()
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }

        // When the controller disappears before the user finishes
        flow.viewController.viewDidDisappear(false)
        XCTAssertTrue(results.isEmpty)

        // Then only the explicit finish reports the test-mode result
        sheetController.overrideTestModeReturnValue(result: .flowCompleted)
        flow.viewController.finishIdentityFlow()
        flow.hostDidRemoveViewController()
        XCTAssertEqual(results, [.flowCompleted])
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
    func testHostRemovalInWebFallbackRefetchesSubmissionAndReportsOneCompletedResult() async throws {
        // Given a web fallback whose native submission state is stale
        let apiClient = IdentityAPIClientTestMock()
        let requests = expectation(description: "Initial load and status check requested")
        requests.expectedFulfillmentCount = 2
        apiClient.verificationPage.callBackOnRequest { requests.fulfill() }
        let flowController = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
        let sheetController = makeSheetController(apiClient: apiClient, flowController: flowController)
        let completion = expectation(description: "Flow completed")
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) {
            results.append($0)
            completion.fulfill()
        }
        let webController = try XCTUnwrap(
            flowController.makeWebViewController(staticContent: try VerificationPageMock.response200.make(), sheetController: sheetController)
                as? VerificationFlowWebViewController
        )
        flowController.navigationController.setViewControllers([webController], animated: false)

        // When the host removes the web flow
        flow.hostDidRemoveViewController()
        XCTAssertTrue(results.isEmpty)
        await fulfillment(of: [requests], timeout: 1)
        XCTAssertEqual(apiClient.verificationPage.requestHistory.count, 2)

        // Then a second dismissal while the status check is pending uses the same result
        webController.finishFlow()
        apiClient.verificationPage.respondToRequests(with: .success(try VerificationPageMock.response200Submitted.make()))
        await fulfillment(of: [completion], timeout: 1)
        flow.hostDidRemoveViewController()
        XCTAssertEqual(results, [.flowCompleted])
        XCTAssertEqual(apiClient.verificationPage.requestHistory.count, 2)
    }

    @MainActor
    func testHostRemovalFromInvalidWebFallbackReportsCancellation() async throws {
        // Given an embedded flow showing a native error for an invalid web fallback URL
        var fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: VerificationPageMock.response200.data()) as? [String: Any])
        fields["unsupported_client"] = true
        fields["fallback_url"] = "https://invalid host/"
        let page = try StripeJSONDecoder().decode(StripeAPI.VerificationPage.self, from: JSONSerialization.data(withJSONObject: fields))
        let flowController = VerificationSheetFlowController(configuration: .init(brandLogo: UIImage()))
        let sheetController = makeSheetController(flowController: flowController)
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }
        let screen = await flowController.nextViewController(
            skipTestMode: false,
            staticContentResult: .success(page),
            updateDataResult: nil,
            sheetController: sheetController
        )
        flowController.navigationController.setViewControllers([try XCTUnwrap(screen)], animated: false)
        XCTAssertTrue(flowController.navigationController.topViewController is ErrorViewController)

        // When the host removes the error screen
        flow.hostDidRemoveViewController()

        // Then the host receives a cancellation
        XCTAssertEqual(results, [.flowCanceled])
    }

    @MainActor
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
