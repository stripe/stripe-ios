//
//  EmbeddedIdentityVerificationFlow.swift
//  StripeIdentity
//
//  Created by Jeremy Kelleher on 12/1/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
import UIKit

/// A native verification flow that the caller hosts in its own view controller hierarchy.
/// Creating the flow starts loading it. Retain the flow until `completion` is called.
@_spi(InternalOnlyAPI) public final class EmbeddedIdentityVerificationFlow {
    /// The Identity navigation controller to add to the caller's hierarchy.
    /// The caller removes it after `completion`, and calls `hostDidRemoveViewController()` if it removes it earlier.
    /// Host removal reports completion if the user submitted verification, or cancellation otherwise.
    public let viewController: UIViewController

    private let sheetController: VerificationSheetControllerProtocol
    private var completion: ((IdentityVerificationSheet.VerificationFlowResult) -> Void)?

    @MainActor public convenience init(
        verificationSessionId: String,
        ephemeralKeySecret: String,
        configuration: IdentityVerificationSheet.Configuration,
        completion: @escaping (IdentityVerificationSheet.VerificationFlowResult) -> Void
    ) {
        self.init(
            sheetController: VerificationSheetController(
                apiClient: IdentityAPIClientImpl(
                    verificationSessionId: verificationSessionId,
                    ephemeralKeySecret: ephemeralKeySecret
                ),
                flowController: VerificationSheetFlowController(configuration: configuration),
                mlModelLoader: IdentityMLModelLoader(),
                analyticsClient: IdentityAnalyticsClient(verificationSessionId: verificationSessionId)
            ),
            completion: completion
        )
    }

    @MainActor init(
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping (IdentityVerificationSheet.VerificationFlowResult) -> Void
    ) {
        STPAnalyticsClient.sharedClient.addClass(toProductUsageIfNecessary: IdentityVerificationSheet.self)

        self.sheetController = sheetController
        self.completion = completion
        viewController = sheetController.flowController.navigationController
        sheetController.delegate = self

        (viewController as? IdentityFlowNavigationController)?.configureForEmbedding()
        sheetController.analyticsClient.startTrackingTimeToScreen(from: nil, sheetController: sheetController)
        sheetController.analyticsClient.logSheetPresented(sheetController: sheetController)
        sheetController.loadAndUpdateUI(skipTestMode: false)
    }

    /// Reports the result when the caller removes `viewController` before `completion` is called.
    /// Reports completion if the user submitted verification, or cancellation otherwise.
    /// Web fallback checks submission asynchronously. Retain the flow until `completion` is called.
    @MainActor public func hostDidRemoveViewController() {
        guard completion != nil else { return }
        sheetController.finishAfterHostRemoval()
    }

    private func finish(_ result: IdentityVerificationSheet.VerificationFlowResult) {
        guard let completion else { return }
        self.completion = nil
        sheetController.analyticsClient.logSheetClosedFailedOrCanceled(
            result: result,
            sheetController: sheetController
        )
        completion(result)
    }
}

extension EmbeddedIdentityVerificationFlow: VerificationSheetControllerDelegate {
    func verificationSheetController(
        _ controller: VerificationSheetControllerProtocol,
        didFinish result: IdentityVerificationSheet.VerificationFlowResult
    ) {
        finish(result)
    }
}
