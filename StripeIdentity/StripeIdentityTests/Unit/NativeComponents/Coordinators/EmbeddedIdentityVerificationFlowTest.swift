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
        let sheetController = VerificationSheetController(
            apiClient: IdentityAPIClientTestMock(),
            flowController: VerificationSheetFlowController(configuration: .init(brandLogo: UIImage())),
            mlModelLoader: IdentityMLModelLoaderMock(),
            analyticsClient: .init(verificationSessionId: "vi_123", analyticsClient: MockAnalyticsClientV2())
        )
        var results: [IdentityVerificationSheet.VerificationFlowResult] = []
        let flow = EmbeddedIdentityVerificationFlow(sheetController: sheetController) { results.append($0) }
        let hostViewController = UIViewController()
        hostViewController.addChild(flow.viewController)
        flow.viewController.didMove(toParent: hostViewController)

        flow.viewController.viewDidDisappear(false)
        XCTAssertTrue(results.isEmpty)

        sheetController.overrideTestModeReturnValue(result: .flowCompleted)
        flow.viewController.finishIdentityFlow()
        flow.cancel()

        XCTAssertEqual(results.count, 1)
        guard case .flowCompleted? = results.first else {
            return XCTFail("Expected the embedded flow to complete")
        }
    }
}
