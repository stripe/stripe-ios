//
//  VerificationSheetFlowController.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 10/29/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import SafariServices
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

protocol VerificationSheetFlowControllerDelegate: AnyObject {
    /// Invoked when the user has dismissed the navigation controller
    func verificationSheetFlowControllerDidDismissNativeView(
        _ flowController: VerificationSheetFlowControllerProtocol
    )

    func verificationSheetFlowControllerDidDismissWebView(
        _ flowController: VerificationSheetFlowControllerProtocol
    )
}

protocol VerificationSheetFlowControllerProtocol: AnyObject {
    var delegate: VerificationSheetFlowControllerDelegate? { get set }

    var navigationController: UINavigationController { get }

    var documentUploader: DocumentUploaderProtocol? { get }
    var visitedIndividualWelcomePage: Bool { get }
    var primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle { get }
    var secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle { get }

    func resetNetworkedIdentityForNewPresentation()

    func transitionToNextScreen(
        skipTestMode: Bool,
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        updateDataResult: Result<StripeAPI.VerificationPageData, Error>?,
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping () -> Void
    )

    func transitionToIndividualScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol
    )

    func transitionToCountryNotListedScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol,
        missingType: IndividualFormElement.MissingType
    )

    func transitionToSelfieCaptureScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol,
        trainingConsent: Bool?
    )

    func transitionToDocumentCaptureScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol
    )

    func transitionToErrorScreen(
        sheetController: VerificationSheetControllerProtocol,
        error: Error,
        completion: @escaping () -> Void
    )

    /// Shows Networked Identity's offer to save the ID in place of submitting. Returns false, showing nothing,
    /// when saving isn't offered.
    func transitionToNetworkedIdentitySave(
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping () -> Void
    ) -> Bool

    func replaceCurrentScreen(
        with viewController: UIViewController
    )

    func canPopToScreen(withField field: StripeAPI.VerificationPageFieldType) -> Bool

    func popToScreen(
        withField field: StripeAPI.VerificationPageFieldType,
        shouldResetViewController: Bool
    )

    var analyticsLastScreen: IdentityFlowViewController? { get }
}

@objc(STP_Internal_VerificationSheetFlowController)
final class VerificationSheetFlowController: NSObject {

    let brandLogo: UIImage
    let primaryButtonStyle: IdentityVerificationSheet.Configuration.PrimaryButtonStyle
    let secondaryButtonStyle: IdentityVerificationSheet.Configuration.SecondaryButtonStyle
    let biometricConsentConfiguration: IdentityVerificationSheet.Configuration.BiometricConsentConfiguration?
    let networkedIdentityOptions: IdentityVerificationSheet.Configuration.NetworkedIdentityOptions?

    private var networkedIdentity: NetworkedIdentityPresenter?

    weak var delegate: VerificationSheetFlowControllerDelegate?

    var visitedIndividualWelcomePage: Bool = false

    private(set) var isUsingWebView = false

    private(set) var documentUploader: DocumentUploaderProtocol?

    init(
        configuration: IdentityVerificationSheet.Configuration
    ) {
        self.brandLogo = configuration.brandLogo
        self.primaryButtonStyle = configuration.resolvedPrimaryButtonStyle
        self.secondaryButtonStyle = configuration.secondaryButtonStyle
        self.biometricConsentConfiguration = configuration.biometricConsent
        self.networkedIdentityOptions = configuration.networkedIdentity
    }

    private(set) lazy var navigationController: UINavigationController = {
        let navigationController = IdentityFlowNavigationController(
            rootViewController: LoadingViewController()
        )
        navigationController.identityDelegate = self
        return navigationController
    }()
}

extension VerificationSheetFlowController: VerificationSheetFlowControllerProtocol {
    func resetNetworkedIdentityForNewPresentation() {
        MainActor.assumeIsolated {
            networkedIdentity?.end()
            networkedIdentity = nil
        }
    }

    /// Transitions to the next view controller in the flow with a 'push' animation.
    /// - Note: This may replace the navigation stack or push an additional view
    ///   controller onto the stack, depending on whether on where the user is in the flow.
    func transitionToNextScreen(
        skipTestMode: Bool,
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        updateDataResult: Result<StripeAPI.VerificationPageData, Error>?,
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping () -> Void
    ) {
        nextViewController(
            skipTestMode: skipTestMode,
            staticContentResult: staticContentResult,
            updateDataResult: updateDataResult,
            sheetController: sheetController
        ) { [weak self] viewController in
            self?.transition(
                to: viewController,
                shouldAnimate: true,
                completion: completion
            )
        }
    }

    func makeDocumentUploader(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> DocumentUploader {
        let documentUploader = DocumentUploader(
            imageUploader: IdentityImageUploader(
                configuration: .init(from: staticContent.documentCapture),
                sheetController: sheetController
            ),
            isTestMode: !staticContent.livemode
        )
        self.documentUploader = documentUploader
        return documentUploader
    }

    func makeDocumentFileUploadViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol,
        documentUploader: DocumentUploaderProtocol? = nil
    ) -> DocumentFileUploadViewController {
        let documentUploader = documentUploader
            ?? makeDocumentUploader(
                staticContent: staticContent,
                sheetController: sheetController
            )

        return DocumentFileUploadViewController(
            requireLiveCapture: staticContent.documentCapture.requireLiveCapture,
            sheetController: sheetController,
            documentUploader: documentUploader,
            availableIDTypes: staticContent.documentSelect.idDocumentTypeAllowlistKeys
        )
    }

    /// Transitions to the IndividualViewController in the flow with a 'push' animation.
    func transitionToIndividualScreen(
        staticContentResult: Result<StripeCore.StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol
    ) {
        let staticContent: StripeAPI.VerificationPage
        do {
            staticContent = try staticContentResult.get()
            self.transition(
                to: makeIndividualViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                ),
                shouldAnimate: true,
                completion: {}
            )
        } catch {
            self.transition(
                to: ErrorViewController(
                    sheetController: sheetController,
                    error: .error(error)
                ),
                shouldAnimate: true,
                completion: {}
            )
        }
    }

    /// Transitions to the CountryNotListedViewController in the flow with a 'push' animation.
    func transitionToCountryNotListedScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol,
        missingType: IndividualFormElement.MissingType
    ) {
        let staticContent: StripeAPI.VerificationPage
        do {
            staticContent = try staticContentResult.get()
            self.transition(
                to: CountryNotListedViewController(
                    missingType: missingType,
                    countryNotListedContent:
                        staticContent.countryNotListed,
                    sheetController: sheetController
                ),
                shouldAnimate: true,
                completion: {}
            )
        } catch {
            self.transition(
                to: ErrorViewController(
                    sheetController: sheetController,
                    error: .error(error)
                ),
                shouldAnimate: true,
                completion: {}
            )
        }
    }

    func transitionToSelfieCaptureScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol,
        trainingConsent: Bool?
    ) {
        return sheetController.mlModelLoader.faceModelsFuture.observe(on: .main) {
            [weak self] result in
            guard let self = self else { return }

            let staticContent: StripeAPI.VerificationPage
            do {
                staticContent = try staticContentResult.get()
                self.transition(
                    to: self.makeSelfieCaptureViewController(
                        faceScannerResult: result,
                        staticContent: staticContent,
                        sheetController: sheetController,
                        trainingConsent: trainingConsent
                    ),
                    shouldAnimate: true,
                    completion: {}
                )
            } catch {
                self.transition(
                    to: ErrorViewController(
                        sheetController: sheetController,
                        error: .error(error)
                    ),
                    shouldAnimate: true,
                    completion: {}
                )
            }
        }
    }

    func transitionToDocumentCaptureScreen(
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        sheetController: VerificationSheetControllerProtocol
    ) {
        return sheetController.mlModelLoader.documentModelsFuture.observe(on: .main) {
            [weak self] result in
            guard let self = self else { return }

            let staticContent: StripeAPI.VerificationPage
            do {
                staticContent = try staticContentResult.get()
                self.transition(
                    to: self.makeDocumentCaptureViewController(
                        documentScannerResult: result,
                        staticContent: staticContent,
                        sheetController: sheetController
                    ),
                    shouldAnimate: true,
                    completion: {}
                )
            } catch {
                self.transition(
                    to: ErrorViewController(
                        sheetController: sheetController,
                        error: .error(error)
                    ),
                    shouldAnimate: true,
                    completion: {}
                )
            }
        }
    }

    func transitionToErrorScreen(
        sheetController: VerificationSheetControllerProtocol,
        error: Error,
        completion: @escaping () -> Void
    ) {
        self.transition(
            to: ErrorViewController(
                sheetController: sheetController,
                error: .error(error)
            ),
            shouldAnimate: true,
            completion: completion
        )
    }

    func transitionToNetworkedIdentitySave(
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping () -> Void
    ) -> Bool {
        guard case .success(let staticContent) = sheetController.verificationPageResponse,
              let networkedIdentity = networkedIdentityPresenter(
                staticContent: staticContent,
                sheetController: sheetController
              ),
              MainActor.assumeIsolated({ networkedIdentity.entry.offersSave })
        else {
            return false
        }
        transition(
            to: NetworkedIdentitySaveViewController(networkedIdentity: networkedIdentity, sheetController: sheetController),
            shouldAnimate: true,
            completion: completion
        )
        return true
    }

    /// Transitions to the given viewController by replacing the currently displayed view controller
    func replaceCurrentScreen(
        with newViewController: UIViewController
    ) {
        var viewControllers = navigationController.viewControllers
        viewControllers.removeLast()
        viewControllers.append(newViewController)
        navigationController.setViewControllers(viewControllers, animated: true)
    }

    func canPopToScreen(withField field: StripeAPI.VerificationPageFieldType) -> Bool {
        return collectedFields.contains(field)
    }

    func popToScreen(
        withField field: StripeAPI.VerificationPageFieldType,
        shouldResetViewController: Bool
    ) {
        popToScreen(
            withField: field,
            shouldResetViewController: shouldResetViewController,
            animated: true
        )
    }

    func popToScreen(
        withField field: StripeAPI.VerificationPageFieldType,
        shouldResetViewController: Bool,
        animated: Bool
    ) {
        guard
            let index = navigationController.viewControllers.lastIndex(where: {
                ($0 as? IdentityDataCollecting)?.collectedFields.contains(field) == true
            })
        else {
            return
        }

        let viewControllers = Array(
            navigationController.viewControllers.dropLast(
                navigationController.viewControllers.count - index - 1
            )
        )

        // Reset all ViewControllers to be popped
        if shouldResetViewController {
            for i in index..<navigationController.viewControllers.count {
                (navigationController.viewControllers[i] as? IdentityDataCollecting)?.reset()
            }
        }

        navigationController.setViewControllers(viewControllers, animated: animated)
    }

    // MARK: - Helpers

    /// - Note: This method should not be called directly from outside of this class except for tests
    func transition(
        to nextViewController: UIViewController,
        shouldAnimate: Bool,
        completion: @escaping () -> Void
    ) {
        // If the only view in the stack is a loading screen, they should not be
        // able to hit the back button to get back into a loading state.
        let isTransitioningFromLoading =
            navigationController.viewControllers.count == 1
            && navigationController.viewControllers.first is LoadingViewController

        // If the only view in the stack is a debug screen, they just clicked
        // "Preview" and should not be able to hit the back button to get back
        // into a debug state.
        let isTransitioningFromDebug =
            navigationController.viewControllers.count == 1
            && navigationController.viewControllers.first is DebugViewController

        // If the user is seeing the success screen, it means their session has
        // been submitted and they can't go back to edit their input.
        let isSuccessState = nextViewController is SuccessViewController

        // If it's biometric consent, it's either the first screen of a doc type verification, or the first doc-fallback screen of phone type verification, don't show go back.
        let isBiometricConsent = nextViewController is BiometricConsentViewController

        // Don't display a back button, so replace the navigation stack
        if isTransitioningFromLoading || isTransitioningFromDebug || isSuccessState || isBiometricConsent {
            navigationController.setViewControllers([nextViewController], animated: shouldAnimate)
        } else {
            navigationController.pushViewController(nextViewController, animated: shouldAnimate)
        }

        // Call completion block after navigation controller animation, if possible
        guard shouldAnimate,
            let coordinator = navigationController.transitionCoordinator
        else {
            DispatchQueue.main.async {
                completion()
            }
            return
        }

        coordinator.animate(alongsideTransition: nil, completion: { _ in completion() })
    }

    /// Instantiates and returns the next view controller to display in the flow.
    /// - Note: This method should not be called directly from outside of this class except for tests
    func nextViewController(
        skipTestMode: Bool,
        staticContentResult: Result<StripeAPI.VerificationPage, Error>,
        updateDataResult: Result<StripeAPI.VerificationPageData, Error>?,
        sheetController: VerificationSheetControllerProtocol,
        completion: @escaping (UIViewController) -> Void
    ) {
        // Check for API Errors
        let staticContent: StripeAPI.VerificationPage
        let updateDataResponse: StripeAPI.VerificationPageData?
        do {
            staticContent = try staticContentResult.get()
            updateDataResponse = try updateDataResult?.get()
        } catch {
            return completion(
                ErrorViewController(
                    sheetController: sheetController,
                    error: .error(error)
                )
            )
        }

        // Check for validation errors
        if let inputError = updateDataResponse?.requirements.errors.first {
            return completion(
                ErrorViewController(
                    sheetController: sheetController,
                    error: .inputError(inputError)
                )
            )
        }

        // If client is unsupported, fallback to web
        if staticContent.unsupportedClient {
            let fallbackViewController = makeWebViewController(
                staticContent: staticContent,
                sheetController: sheetController
            )
            isUsingWebView = fallbackViewController is VerificationFlowWebViewController
            return completion(fallbackViewController)
        }

        if !skipTestMode && !staticContent.livemode {
            return completion(
                makeDebugViewModeController(sheetController: sheetController)
            )
        }

        // If updateDataResponse is not nil, then this transition is triggered by a
        // VerificationPageDataUpdate request, get missing requirements from the response.
        // Otherwise, this is the transition to initial page, nothing is collected yet,
        // return missing requirement from staticContent.
        let missingRequirements =
            updateDataResponse?.requirements.missing ?? staticContent.requirements.missing

        // Show success screen if submitted and closed
        if updateDataResponse?.submittedAndClosed() == true {
            if staticContent.skipSuccessPage {
                navigationController.finishIdentityFlow()
                return
            }
            return completion(
                SuccessViewController(
                    successContent: staticContent.success,
                    sheetController: sheetController
                )
            )
        }

        // A saved ID attached, or a save prepared, in an earlier presentation leaves nothing missing, but the
        // verification still needs the ordinary submit.
        let route = staticContent.networkedIdentityRoute
        if updateDataResponse == nil,
           staticContent.status == .requiresInput, !staticContent.submitted,
           missingRequirements.isEmpty, route == .resumeReuse || route == .resumeSave {
            completion(LoadingViewController())
            sheetController.submitAndTransition(completion: {})
            return
        }

        switch missingRequirements.nextDestination(collectedData: sheetController.collectedData) {
        case .consentDestination:
            return completion(
                makeBiometricConsentViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                )
            )
        case .documentWarmupDestination:
            return completion(
                makeDocumentWarmupViewController(
                    sheetController: sheetController,
                    staticContent: staticContent
                )
            )
        case .documentCaptureDestination:
            return sheetController.mlModelLoader.documentModelsFuture.observe(on: .main) {
                [weak self] result in
                guard let self = self else { return }
                completion(
                    self.makeDocumentCaptureViewController(
                        documentScannerResult: result,
                        staticContent: staticContent,
                        sheetController: sheetController
                    )
                )
            }
        case .selfieCaptureDestination:
            completion(
                makeSelfieWarmupViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                )
            )
        case .individualWelcomeDestination:
            visitedIndividualWelcomePage = true
            // if missing .name or .dob, then verification type is not document.
            // Transition to IndividualWelcomeViewController.
            return completion(
                makeIndividualWelcomeViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                )
            )
        case .individualDestination:
            // if missing .address or .idNumber but not missing .name or .dob, then verification type is document.
            // IndividualViewController is the screen after document collection.
            return completion(
                makeIndividualViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                )
            )
        case .phoneOtpDestination:
            return completion(
                makePhoneOtpViewController(
                    staticContent: staticContent,
                    sheetController: sheetController
                )
            )
        case .confirmationDestination:
            if staticContent.skipSuccessPage {
                navigationController.finishIdentityFlow()
                return
            }
            return completion(
                SuccessViewController(
                    successContent: staticContent.success,
                    sheetController: sheetController
                )
            )
        case .errorDestination:
            return completion(
                ErrorViewController(
                    sheetController: sheetController,
                    error: .error(
                        VerificationSheetFlowControllerError.noScreenForRequirements(
                            missingRequirements
                        )
                    )
                )
            )
        }
    }

    func makeIndividualWelcomeViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        do {
            return try IndividualWelcomeViewController(
                brandLogo: brandLogo,
                welcomeContent: staticContent.individualWelcome,
                sheetController: sheetController
            )
        } catch {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.unknown(error)
                )
            )
        }
    }

    func makeSelfieWarmupViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        let declineAndContinueButtonText = staticContent.enable3DFaceCapture
            ? staticContent.selfie?.declineAndContinueButtonText
                ?? staticContent.biometricConsent.declineButtonText
            : nil

        do {
            return try SelfieWarmupViewController(
                sheetController: sheetController,
                usesBiometricConsentLayout: staticContent.enable3DFaceCapture,
                trainingConsentText: staticContent.selfie?.trainingConsentText,
                declineAndContinueButtonText: declineAndContinueButtonText
            )
        } catch {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.unknown(error)
                )
            )
        }
    }

    func makeIndividualViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        return IndividualViewController(
            individualContent: staticContent.individual,
            missing: staticContent.requirements.missing,
            sheetController: sheetController
        )
    }

    func makePhoneOtpViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        guard let phoneOtpContent = staticContent.phoneOtp
        else {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.missingPhoneOtpContent
                )
            )
        }
        return PhoneOtpViewController(
            phoneOtpContent: phoneOtpContent,
            sheetController: sheetController
        )
    }

    func makeBiometricConsentViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        do {
            return try BiometricConsentViewController(
                brandLogo: brandLogo,
                showsStripeLogo: !staticContent.isStripe,
                consentContent: staticContent.biometricConsent,
                configuration: biometricConsentConfiguration,
                networkedIdentity: networkedIdentityPresenter(
                    staticContent: staticContent,
                    sheetController: sheetController
                ),
                sheetController: sheetController
            )
        } catch {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.unknown(error)
                )
            )
        }
    }

    func networkedIdentityPresenter(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> NetworkedIdentityPresenter? {
        // UIKit transitions and API completions enter this legacy controller on the main thread.
        MainActor.assumeIsolated {
            guard let networkedIdentityOptions else { return nil }
            if networkedIdentity == nil {
                networkedIdentity = NetworkedIdentityPresenter(
                    options: networkedIdentityOptions,
                    verificationPage: staticContent,
                    identityAPIClient: sheetController.apiClient
                )
                networkedIdentity?.coordinator.onVerificationUpdate = { [weak sheetController] updated in
                    sheetController?.recordNetworkedIdentityUpdate(updated) == true
                }
                networkedIdentity?.coordinator.onError = { [weak sheetController] error in
                    guard let sheetController else { return }
                    sheetController.analyticsClient.logGenericError(
                        error: error,
                        additionalMetadata: ["error_context": "networked_identity"],
                        sheetController: sheetController
                    )
                }
            }
            return networkedIdentity
        }
    }

    func makeDocumentWarmupViewController(
        sheetController: VerificationSheetControllerProtocol,
        staticContent: StripeAPI.VerificationPage
    ) -> UIViewController {
        do {
            return try DocumentWarmupViewController(
                sheetController: sheetController,
                staticContent: staticContent.documentSelect
            )
        } catch let error {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.unknown(error)
                )
            )
        }
    }

    func makeDocumentCaptureViewController(
        documentScannerResult: Result<AnyDocumentScanner, Error>,
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        // reinitalize documentUploader with new idDocumentType each time
        let documentUploader = makeDocumentUploader(
            staticContent: staticContent,
            sheetController: sheetController
        )

        let availableTypes = staticContent.documentSelect.idDocumentTypeAllowlistKeys

        switch documentScannerResult {
        case .failure(let error):
            sheetController.analyticsClient.logGenericError(
                error: error,
                additionalMetadata: [
                    "error_context": "document_scanner_load",
                    "fallback_screen": IdentityAnalyticsClient.ScreenName.documentFileUpload.rawValue,
                    "require_live_capture": staticContent.documentCapture.requireLiveCapture,
                    "screen_name": IdentityAnalyticsClient.ScreenName.documentCapture.rawValue,
                ],
                sheetController: sheetController
            )

            // Return document upload screen if we can't load models for auto-capture
            return makeDocumentFileUploadViewController(
                staticContent: staticContent,
                sheetController: sheetController,
                documentUploader: documentUploader,
            )

        case .success(let anyDocumentScanner):

            return DocumentCaptureViewController(
                apiConfig: staticContent.documentCapture,
                sheetController: sheetController,
                cameraSession: makeDocumentCaptureCameraSession(),
                documentUploader: documentUploader,
                anyDocumentScanner: anyDocumentScanner,
                avaialableIDTypes: availableTypes
            )
        }
    }

    func makeSelfieCaptureViewController(
        faceScannerResult: Result<AnyFaceScanner, Error>,
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol,
        trainingConsent: Bool? = nil
    ) -> UIViewController {
        guard let selfiePageConfig = staticContent.selfie else {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.missingSelfieConfig
                )
            )
        }

        switch faceScannerResult {

        case .success(let anyFaceScanner):
            return SelfieCaptureViewController(
                apiConfig: selfiePageConfig,
                enable3DFaceCapture: staticContent.enable3DFaceCapture,
                sheetController: sheetController,
                cameraSession: makeSelfieCaptureCameraSession(),
                selfieUploader: SelfieUploader(
                    imageUploader: IdentityImageUploader(
                        configuration: .init(from: selfiePageConfig),
                        sheetController: sheetController
                    ),
                    isTestMode: !staticContent.livemode
                ),
                anyFaceScanner: anyFaceScanner,
                trainingConsent: trainingConsent
            )

        case .failure(let error):
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.unknown(error)
                )
            )
        }
    }

    func makeWebViewController(
        staticContent: StripeAPI.VerificationPage,
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        guard let url = URL(string: staticContent.fallbackUrl) else {
            return ErrorViewController(
                sheetController: sheetController,
                error: .error(
                    VerificationSheetFlowControllerError.malformedURL(staticContent.fallbackUrl)
                )
            )
        }
        return VerificationFlowWebViewController(
            startUrl: url,
            delegate: self
        )
    }

    func makeDebugViewModeController(
        sheetController: VerificationSheetControllerProtocol
    ) -> UIViewController {
        return DebugViewController(
            sheetController: sheetController)
    }

    private func makeDocumentCaptureCameraSession() -> CameraSessionProtocol {
        #if targetEnvironment(simulator)
        return MockSimulatorCameraSession(
            images: IdentityVerificationSheet.simulatorDocumentCameraImages
        )
        #else
        return CameraSession()
        #endif
    }

    private func makeSelfieCaptureCameraSession() -> CameraSessionProtocol {
        #if targetEnvironment(simulator)
        return MockSimulatorCameraSession(
            images: IdentityVerificationSheet.simulatorSelfieCameraImages
        )
        #else
        return CameraSession()
        #endif
    }

    // MARK: - Collected Fields

    /// Set of fields the view controllers in the navigation stack are collecting from the user
    var collectedFields: Set<StripeAPI.VerificationPageFieldType> {
        return navigationController.viewControllers.reduce(
            Set<StripeAPI.VerificationPageFieldType>()
        ) { partialResult, vc in
            guard let dataCollectingVC = vc as? IdentityDataCollecting else {
                return partialResult
            }
            return partialResult.union(dataCollectingVC.collectedFields)
        }
    }

    var analyticsLastScreen: IdentityFlowViewController? {
        return navigationController.viewControllers.compactMap {
            $0 as? IdentityFlowViewController
        }.last
    }
}

// MARK: - IdentityFlowNavigationControllerDelegate

extension VerificationSheetFlowController: IdentityFlowNavigationControllerDelegate {
    func identityFlowNavigationControllerDidDismiss(
        _ navigationController: IdentityFlowNavigationController
    ) {
        // Only call DidDismissNativeView if the user did not dismiss a web view
        guard !isUsingWebView else {
            return
        }

        resetNetworkedIdentityForNewPresentation()
        delegate?.verificationSheetFlowControllerDidDismissNativeView(self)
    }
}

// MARK: - VerificationFlowWebViewControllerDelegate

extension VerificationSheetFlowController: VerificationFlowWebViewControllerDelegate {
    func verificationFlowWebViewController(
        _ viewController: VerificationFlowWebViewController,
        didFinish result: IdentityVerificationSheet.VerificationFlowResult
    ) {
        // NOTE: We're intentionally ignoring the result value since it will no
        // longer be returned when native component experience is ready for release.
        resetNetworkedIdentityForNewPresentation()
        delegate?.verificationSheetFlowControllerDidDismissWebView(self)
    }
}

// MARK: - SFSafariViewControllerDelegate

extension VerificationSheetFlowController: SFSafariViewControllerDelegate {
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        resetNetworkedIdentityForNewPresentation()
        delegate?.verificationSheetFlowControllerDidDismissWebView(self)
    }
}

extension Set<StripeAPI.VerificationPageFieldType> {
    func nextDestination(collectedData: StripeAPI.VerificationPageCollectedData) -> IdentityTopLevelDestination {
        if self.contains(.biometricConsent) {
            return .consentDestination
        } else if !self.isDisjoint(with: [.idDocumentFront, .idDocumentBack]) {
            return .documentWarmupDestination
        } else if self.contains(.face) {
            return .selfieCaptureDestination
        } else if !self.isDisjoint(with: [.name, .dob]) {
            return .individualWelcomeDestination
        } else if !self.isDisjoint(with: [.idNumber, .address, .phoneNumber]) {
            return .individualDestination
        } else if self.contains(.phoneOtp) {
            return .phoneOtpDestination
        } else if self.isEmpty {
            return .confirmationDestination
        } else {
            return .errorDestination
        }
    }
}
