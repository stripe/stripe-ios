//
//  SelfieCaptureViewController.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 4/27/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import AVKit
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class SelfieCaptureViewController: IdentityFlowViewController {

    typealias SelfieImageScanningSession = ImageScanningSession<
        EmptyClassificationType,
        FaceCaptureScanningState,
        FaceCaptureData,
        FaceScannerOutput
    >
    typealias State = SelfieImageScanningSession.State

    // MARK: View Models
    override var warningAlertViewModel: WarningAlertViewModel? {
        switch imageScanningSession.state {
        case .saving,
            .scanned:
            return .init(
                titleText: .Localized.unsavedChanges,
                messageText: STPLocalizedString(
                    "Your selfie images have not been saved. Do you want to leave?",
                    "Text for message of warning alert"
                ),
                acceptButtonText: String.Localized.continue,
                declineButtonText: String.Localized.cancel
            )

        case .initial,
            .scanning,
            .timeout,
            .noCameraAccess,
            .cameraError:
            return nil
        }
    }

    var flowViewModel: IdentityFlowView.ViewModel {
        return .init(
            headerViewModel: .init(
                backgroundColor: .systemBackground,
                headerType: .plain,
                titleText: STPLocalizedString(
                    "Selfie",
                    "Title of selfie capture screen"
                )
            ),
            contentViewModel: .init(
                view: selfieCaptureView,
                inset: .zero
            ),
            buttons: buttonViewModels
        )
    }

    var buttonViewModels: [IdentityFlowView.ViewModel.Button] {
        switch imageScanningSession.state {
        case .initial,
            .scanning,
            .saving:
            return []

        case .scanned(_, let faceCaptureData):
            return [
                .continueButton { [weak self] in
                    self?.saveDataAndTransitionToNextScreen(faceCaptureData: faceCaptureData)
                },
            ]

        case .noCameraAccess:
            return [
                .init(
                    text: String.Localized.app_settings,
                    didTap: { [weak self] in
                        self?.imageScanningSession.appSettingsHelper.openAppSettings()
                    }
                ),
            ]
        case .cameraError:
            return [
                .init(
                    text: String.Localized.close,
                    didTap: { [weak self] in
                        self?.finishIdentityFlow()
                    }
                ),
            ]
        case .timeout:
            return [
                .init(
                    text: .Localized.try_again_button,
                    didTap: { [weak self] in
                        self?.imageScanningSession.startScanning()
                    }
                ),
            ]
        }
    }

    var selfieCaptureViewModel: SelfieCaptureView.ViewModel {
        switch imageScanningSession.state {
        case .initial:
            return .scan(
                .init(
                    state: .blank,
                    instructionalText: SelfieCaptureViewController.initialInstructionText
                )
            )
        case .scanning(_, let scanningState):
            captureCoordinator.updatePoseInstructionState(for: scanningState)
            // Show a flash animation when capturing the first sample image
            return .scan(
                .init(
                    state: .videoPreview(
                        imageScanningSession.cameraSession,
                        showFlashAnimation: scanningState.frontSamples.count == 1,
                        statusText: captureCoordinator.statusText(for: scanningState),
                        captureGuideHighlight: captureCoordinator.currentCaptureGuideHighlight,
                        uses3DCaptureAnimations: enable3DFaceCapture,
                        captureGuideTarget: captureGuideTarget(for: scanningState.phase),
                        captureGuideProgress: captureCoordinator.currentCaptureGuideProgress
                    ),
                    instructionalText: instructionalText(for: scanningState)
                )
            )
        case .scanned(_, let faceCaptureData):
            return .scan(
                .init(
                    state: .scanned(
                        faceCaptureData.toArray.map { UIImage(cgImage: $0.image) },
                        consentHTMLText: apiConfig.trainingConsentText,
                        consentHandler: { [weak self] consentSelection in
                            self?.consentSelection = consentSelection
                        },
                        openURLHandler: { [weak self] url in
                            self?.openInSafariViewController(url: url)
                        },
                        retakeSelfieHandler: { [weak self] in
                            self?.imageScanningSession.startScanning()
                        }
                    ),
                    instructionalText: SelfieCaptureViewController.scannedInstructionText
                )
            )
        case .saving(_, let faceCaptureData):
            return .saving(
                .init(
                    state: .saving(
                        UIImage(cgImage: faceCaptureData.last.image),
                        statusText: .uploading
                    ),
                    instructionalText: SelfieCaptureViewController.scannedInstructionText
                )
            )
        case .noCameraAccess:
            return .error(
                .init(
                    titleText: .Localized.noCameraAccessErrorTitleText,
                    bodyText: .Localized.noCameraAccessErrorBodyText
                )
            )
        case .cameraError:
            return .error(
                .init(
                    titleText: .Localized.cameraUnavailableErrorTitleText,
                    bodyText: .Localized.cameraUnavailableErrorBodyText
                )
            )
        case .timeout:
            return .error(
                .init(
                    titleText: .Localized.timeoutErrorTitleText,
                    bodyText: .Localized.timeoutErrorBodyText
                )
            )
        }
    }

    // MARK: Views
    let selfieCaptureView = SelfieCaptureView()

    // MARK: Instance Properties
    let apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage
    let enable3DFaceCapture: Bool
    let imageScanningSession: SelfieImageScanningSession
    let selfieUploader: SelfieUploaderProtocol
    /// The user's training consent selection
    private var consentSelection: Bool
    private let captureCoordinator: SelfieCaptureCoordinator

    // MARK: Init

    init(
        apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage,
        enable3DFaceCapture: Bool? = nil,
        trainingConsent: Bool?,
        imageScanningSession: SelfieImageScanningSession,
        selfieUploader: SelfieUploaderProtocol,
        captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorProtocol,
        sheetController: VerificationSheetControllerProtocol
    ) {
        self.apiConfig = apiConfig
        self.enable3DFaceCapture = enable3DFaceCapture ?? false
        self.consentSelection = trainingConsent ?? false
        self.imageScanningSession = imageScanningSession
        self.selfieUploader = selfieUploader
        self.captureCoordinator = SelfieCaptureCoordinator(
            apiConfig: apiConfig,
            enable3DFaceCapture: enable3DFaceCapture ?? false,
            imageScanningSession: imageScanningSession,
            captureAcceptanceFeedbackGenerator: captureAcceptanceFeedbackGenerator
        )
        super.init(sheetController: sheetController, analyticsScreenName: .selfieCapture)
        imageScanningSession.setDelegate(delegate: self)
        captureCoordinator.delegate = self
    }

    convenience init(
        initialState: State = .initial,
        apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage,
        enable3DFaceCapture: Bool? = nil,
        sheetController: VerificationSheetControllerProtocol,
        cameraSession: CameraSessionProtocol,
        selfieUploader: SelfieUploaderProtocol,
        anyFaceScanner: AnyFaceScanner,
        trainingConsent: Bool? = nil,
        captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorProtocol = SelfieCaptureFeedbackGenerator(),
        concurrencyManager: ImageScanningConcurrencyManagerProtocol? = nil,
        cameraPermissionsManager: CameraPermissionsManagerProtocol = CameraPermissionsManager
            .shared,
        appSettingsHelper: AppSettingsHelperProtocol = AppSettingsHelper.shared,
        notificationCenter: NotificationCenter = .default,
        clock: ImageScanningClock = ImageScanningClock()
    ) {
        self.init(
            apiConfig: apiConfig,
            enable3DFaceCapture: enable3DFaceCapture,
            trainingConsent: trainingConsent,
            imageScanningSession: SelfieImageScanningSession(
                initialState: initialState,
                initialCameraPosition: .front,
                autocaptureTimeout: { _ in TimeInterval(milliseconds: apiConfig.autocaptureTimeout) },
                cameraSession: cameraSession,
                scanner: anyFaceScanner,
                concurrencyManager: concurrencyManager
                    ?? ImageScanningConcurrencyManager(
                        sheetController: sheetController,
                        scannerName: .selfie,
                        screenName: .selfieCapture
                    ),
                cameraPermissionsManager: cameraPermissionsManager,
                appSettingsHelper: appSettingsHelper,
                clock: clock
            ),
            selfieUploader: selfieUploader,
            captureAcceptanceFeedbackGenerator: captureAcceptanceFeedbackGenerator,
            sheetController: sheetController
        )
        updateUI()
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UIViewController
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        imageScanningSession.startIfNeeded()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        imageScanningSession.stopScanning()
    }

    override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)

        imageScanningSession.cameraSession.setVideoOrientation(
            orientation: UIDevice.current.orientation.videoOrientation
        )
    }
}

// MARK: - Helpers
private extension SelfieCaptureViewController {
    func updateUI() {
        configure(
            backButtonTitle: STPLocalizedString(
                "Selfie",
                "Back button title for returning to the selfie screen"
            ),
            viewModel: flowViewModel
        )
        selfieCaptureView.configure(
            with: selfieCaptureViewModel,
            sheetController: sheetController
        )
    }

    func saveDataAndTransitionToNextScreen(
        faceCaptureData: FaceCaptureData
    ) {
        if case .scanning = imageScanningSession.state {
            imageScanningSession.stopScanning()
        }
        imageScanningSession.setStateSaving(
            expectedClassification: .empty,
            capturedData: faceCaptureData
        )
        self.sheetController?.saveSelfieFileDataAndTransition(
            from: analyticsScreenName,
            selfieUploader: selfieUploader,
            capturedImages: faceCaptureData,
            trainingConsent: consentSelection
        ) {}
    }

    func uploadAndSave(
        faceCaptureData: FaceCaptureData
    ) {
        selfieUploader.uploadImages(faceCaptureData)
        saveDataAndTransitionToNextScreen(faceCaptureData: faceCaptureData)
    }

    func instructionalText(
        for scanningState: FaceCaptureScanningState
    ) -> String {
        switch scanningState.phase {
        case .front:
            return scanningState.frontSamples.isEmpty
                ? SelfieCaptureViewController.initialInstructionText
                : SelfieCaptureViewController.capturingInstructionText
        case .left:
            return SelfieCaptureViewController.lookLeftInstructionText
        case .right:
            return SelfieCaptureViewController.lookRightInstructionText
        }
    }

    func captureGuideTarget(
        for phase: FaceCaptureScanningState.Phase
    ) -> SelfieScanningView.ViewModel.CaptureGuideTarget {
        guard enable3DFaceCapture else {
            return .none
        }

        switch phase {
        case .front:
            return .none
        case .left:
            return .left
        case .right:
            return .right
        }
    }
}

// MARK: - ImageScanningSessionDelegate
extension SelfieCaptureViewController: ImageScanningSessionDelegate {
    func imageScanningSession(
        _ scanningSession: SelfieImageScanningSession,
        cameraDidError error: Error
    ) {
        guard let sheetController = sheetController else {
            return
        }
        sheetController.analyticsClient.logCameraError(
            sheetController: sheetController,
            error: error,
            screenName: analyticsScreenName,
            cameraSource: .cameraSession
        )
    }

    func imageScanningSession(
        _ scanningSession: SelfieImageScanningSession,
        didRequestCameraAccess isGranted: Bool?
    ) {
        guard let sheetController = sheetController else {
            return
        }
        sheetController.analyticsClient.logCameraPermissionsChecked(
            sheetController: sheetController,
            isGranted: isGranted,
            screenName: analyticsScreenName,
            cameraSource: .cameraSession
        )
    }

    func imageScanningSessionShouldScanCameraOutput(
        _ scanningSession: SelfieImageScanningSession
    ) -> Bool {
        return captureCoordinator.imageScanningSessionShouldScanCameraOutput()
    }

    func imageScanningSessionDidUpdate(_ scanningSession: SelfieImageScanningSession) {
        updateUI()
        // Notify accessibility engine that the layout has changed
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    func imageScanningSessionDidReset(_ scanningSession: SelfieImageScanningSession) {
        captureCoordinator.reset()
        selfieUploader.reset()
    }

    func imageScanningSession(
        _ scanningSession: SelfieImageScanningSession,
        didTimeoutForClassification classification: EmptyClassificationType
    ) {
        if let sheetController = sheetController {
            sheetController.analyticsClient.logSelfieCaptureTimeout(sheetController: sheetController)
        }
    }

    func imageScanningSession(
        _ scanningSession: SelfieImageScanningSession,
        willStartScanningForClassification classification: EmptyClassificationType
    ) {
        captureCoordinator.reset()
        // Focus the accessibility VoiceOver back onto the capture view
        UIAccessibility.post(notification: .layoutChanged, argument: self.selfieCaptureView)

        // Increment analytics counter
        sheetController?.analyticsClient.countDidStartSelfieScan()
    }

    func imageScanningSessionWillStopScanning(_ scanningSession: SelfieImageScanningSession) {
        scanningSession.concurrencyManager.getPerformanceMetrics(completeOn: .main) {
            [weak sheetController] averageFPS, numFramesScanned in
            guard let averageFPS = averageFPS else { return }
            if let sheetController = sheetController {
                sheetController.analyticsClient.logAverageFramesPerSecond(
                    averageFPS: averageFPS,
                    numFrames: numFramesScanned,
                    scannerName: .selfie,
                    sheetController: sheetController
                )
            }
        }
        if let sheetController = sheetController {
            sheetController.analyticsClient.logModelPerformance(
                mlModelMetricsTrackers: scanningSession.scanner.mlModelMetricsTrackers,
                sheetController: sheetController
            )
        }
    }

    func imageScanningSessionDidStopScanning(_ scanningSession: SelfieImageScanningSession) {
        captureCoordinator.imageScanningSessionDidStopScanning()
    }

    func imageScanningSessionDidScanImage(
        _ scanningSession: SelfieImageScanningSession,
        image: CGImage,
        scannerOutput: FaceScannerOutput,
        exifMetadata: CameraExifMetadata?,
        expectedClassification: EmptyClassificationType
    ) {
        captureCoordinator.imageScanningSessionDidScanImage(
            scanningSession,
            image: image,
            scannerOutput: scannerOutput,
            exifMetadata: exifMetadata
        )
    }
}

// MARK: - SelfieCaptureCoordinatorDelegate
extension SelfieCaptureViewController: SelfieCaptureCoordinatorDelegate {
    func selfieCaptureCoordinatorDidUpdate(_ coordinator: SelfieCaptureCoordinator) {
        updateUI()
    }

    func selfieCaptureCoordinator(_ coordinator: SelfieCaptureCoordinator, didCapture faceCaptureData: FaceCaptureData) {
        uploadAndSave(faceCaptureData: faceCaptureData)
    }
}

// MARK: - IdentityDataCollecting

extension SelfieCaptureViewController: IdentityDataCollecting {
    var collectedFields: Set<StripeAPI.VerificationPageFieldType> {
        return [.face]
    }

    func reset() {
        imageScanningSession.reset()
        clearCollectedFields()
    }
}
