//
//  VerificationFlowWebViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 3/8/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import XCTest

@testable import StripeIdentity

@MainActor
final class VerificationFlowWebViewControllerTest: XCTestCase {
    let mockSecret = VerificationClientSecret(verificationSessionId: "", urlToken: "123")

    private var viewController: VerificationFlowWebViewController!
    private var result: IdentityVerificationSheet.VerificationFlowResult?
    private var resultCount = 0

    override func setUp() async throws {
        // Reset result
        result = nil

        // Make view controller
        let navigationController = VerificationFlowWebViewController.makeInNavigationController(
            clientSecret: mockSecret,
            delegate: self
        )
        guard
            let viewController = navigationController.viewControllers.first
                as? VerificationFlowWebViewController
        else {
            return XCTFail("Expected `VerificationFlowWebViewController `")
        }
        self.viewController = viewController

        // Mock lifecycle
        viewController.viewDidLoad()
        viewController.viewWillAppear(false)
        await viewController.webViewSetupTask?.value
        viewController.viewDidAppear(false)
    }

    func testCanceledResult() {
        // Mock that user closes view without finishing
        viewController.viewDidDisappear(false)
        guard case .flowCanceled = result else {
            return XCTFail("Expected `flowCanceled`")
        }
    }

    func testCompletedResult() {
        // Mock that user closes view after reaching success URL
        viewController.verificationWebView?.webView.load(
            URLRequest(url: VerifyWebURLHelper.successURL)
        )
        viewController.viewDidDisappear(false)
        guard case .flowCompleted = result else {
            return XCTFail("Expected `flowCompleted`")
        }
    }

    func testEmbeddedWebFlowReportsCancellationOnlyOnceWhenClosed() {
        // Given a web flow inside the host's navigation hierarchy
        let embeddedController = VerificationFlowWebViewController(
            startUrl: VerifyWebURLHelper.startURL(fromToken: mockSecret.urlToken),
            delegate: self
        )
        let navigationController = IdentityFlowNavigationController(rootViewController: UIViewController())
        navigationController.configureForEmbedding()
        navigationController.setViewControllers([embeddedController], animated: false)
        let webView = VerificationFlowWebView(initialURL: VerifyWebURLHelper.successURL)

        // When the controller disappears without closing
        embeddedController.viewDidDisappear(false)
        XCTAssertNil(result)

        // Then repeated Close events report one cancellation
        embeddedController.verificationFlowWebViewDidClose(webView)
        embeddedController.verificationFlowWebViewDidClose(webView)

        XCTAssertEqual(resultCount, 1)
        guard case .flowCanceled? = result else {
            return XCTFail("Expected the embedded web flow to cancel")
        }
    }
}

extension VerificationFlowWebViewControllerTest: VerificationFlowWebViewControllerDelegate {
    func verificationFlowWebViewController(
        _ viewController: VerificationFlowWebViewController,
        didFinish result: IdentityVerificationSheet.VerificationFlowResult
    ) {
        resultCount += 1
        self.result = result
    }
}
