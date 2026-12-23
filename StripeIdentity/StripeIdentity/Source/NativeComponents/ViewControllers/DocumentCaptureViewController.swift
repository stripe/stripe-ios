//
//  DocumentCaptureViewController.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 11/8/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import AVKit
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

final class DocumentCaptureViewController: IdentityFlowViewController {

    typealias DocumentImageScanningSession = ImageScanningSession<
        DocumentSide,
        DocumentScannerOutput?,
        UIImage,
        DocumentScannerOutput?
    >
    typealias State = DocumentImageScanningSession.State
    typealias HavingTroubleOption = (line: StripeAPI.VerificationPageStaticContentBottomSheetLineContent, action: () -> Void)

    private enum CaptureMode: Int {
        case live = 0
        case manual = 1
    }

    private struct CapturedCameraFrame {
        let image: CGImage
        let scannerOutput: DocumentScannerOutput?
        let exifMetadata: CameraExifMetadata?
    }

    override var warningAlertViewModel: WarningAlertViewModel? {
        switch imageScanningSession.state {
        case .saving,
            .scanned,
            .scanning(.back, _),
            .timeout(.back):
            return .init(
                titleText: .Localized.unsavedChanges,
                messageText: STPLocalizedString(
                    "The images of your identity document have not been saved. Do you want to leave?",
                    "Text for message of warning alert"
                ),
                acceptButtonText: String.Localized.continue,
                declineButtonText: String.Localized.cancel
            )

        case .initial,
            .scanning(.front, _),
            .timeout(.front),
            .noCameraAccess,
            .cameraError:
            return nil
        }
    }

    // MARK: Views

    let documentCaptureView = DocumentCaptureView()
    private lazy var captureModeControl: UISegmentedControl = {
        let control = UISegmentedControl(items: [
            String.Localized.liveCaptureMode,
            String.Localized.manualCaptureMode,
        ])
        control.selectedSegmentIndex = 0
        control.addTarget(
            self,
            action: #selector(didChangeCaptureMode(_:)),
            for: .valueChanged
        )
        return control
    }()
    private lazy var havingTroubleButton: Button = {
        var configuration = Button.Configuration.plain()
        configuration.font = IdentityUI.preferredFont(forTextStyle: .body)
        let button = Button(configuration: configuration, title: .Localized.havingTrouble)
        button.addTarget(self, action: #selector(didTapHavingTrouble), for: .touchUpInside)
        return button
    }()

    // MARK: Computed Properties

    private var isManualCaptureMode: Bool {
        captureMode == .manual
    }

    private var shouldShowCaptureModeControl: Bool {
        switch imageScanningSession.state {
        case .initial, .scanning, .scanned, .saving:
            return true
        case .noCameraAccess, .cameraError, .timeout:
            return false
        }
    }

    private var shouldShowHavingTroubleButton: Bool {
        switch imageScanningSession.state {
        case .initial, .scanning:
            return true
        case .scanned, .saving, .noCameraAccess, .cameraError, .timeout:
            return false
        }
    }

    var havingTroubleOptions: [HavingTroubleOption] {
        let otherCaptureMode: CaptureMode = isManualCaptureMode ? .live : .manual
        var options: [HavingTroubleOption] = [
            (
                line: .init(
                    icon: .camera,
                    title: isManualCaptureMode ? .Localized.captureIDAutomatically : .Localized.captureIDManually,
                    content: ""
                ),
                action: { [weak self] in self?.setCaptureMode(otherCaptureMode) }
            ),
        ]
        if !apiConfig.requireLiveCapture {
            options.append(
                (
                    line: .init(icon: .document, title: .Localized.upload_a_photo, content: ""),
                    action: { [weak self] in self?.transitionToFileUpload() }
                )
            )
        }
        return options
    }

    private var captureModeControlIsEnabled: Bool {
        switch imageScanningSession.state {
        case .scanned, .saving, .noCameraAccess, .cameraError:
            return false
        case .initial, .scanning, .timeout:
            return true
        }
    }

    private var takePhotoButtonText: String {
        STPLocalizedString(
            "Take Photo",
            "Button text for taking or retaking a manual identity document capture"
        )
    }

    private var lastScanningInstructionText: String?
    private var lastScanningInstructionTextUpdate = Date.distantPast

    private func resetLastScanningInstructionText() {
        resetScanningInstructionTextTimer?.invalidate()
        lastScanningInstructionText = nil
        lastScanningInstructionTextUpdate = Date.distantPast
    }
    private var resetScanningInstructionTextTimer: Timer?

    var viewModel: DocumentCaptureView.ViewModel {
        switch imageScanningSession.state {
        case .initial:
            resetLastScanningInstructionText()
            return .scan(
                .init(
                    scanningViewModel: .blank,
                    instructionalText: scanningInstructionText(
                        for: .front,
                        documentScannerOutput: nil,
                        availableIDTypes: availableIDTypes
                    )
                )
            )
        case .scanning(let documentSide, let documentScannerOutput):
            if isManualCaptureMode {
                resetLastScanningInstructionText()
                return .scan(
                    .init(
                        scanningViewModel: .videoPreview(
                            imageScanningSession.cameraSession,
                            animateBorder: false
                        ),
                        instructionalText: scanningTextWithNoInput(
                            availableIDTypes: availableIDTypes,
                            for: documentSide
                        )
                    )
                )
            }
            let newScanningInstructionText: String
            let now = Date()
            // update instruction text, at most once a second
            if now.timeIntervalSince(lastScanningInstructionTextUpdate) > 1 {
                newScanningInstructionText = scanningInstructionText(for: documentSide, documentScannerOutput: documentScannerOutput, availableIDTypes: availableIDTypes)
                lastScanningInstructionText = newScanningInstructionText
                lastScanningInstructionTextUpdate = now

                resetScanningInstructionTextTimer?.invalidate()
                resetScanningInstructionTextTimer  = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                    self?.updateUI()
                }
            } else {
                if let lastScanningInstructionText {
                    newScanningInstructionText = lastScanningInstructionText
                } else {
                    newScanningInstructionText = scanningTextWithNoInput(availableIDTypes: availableIDTypes, for: documentSide)
                }
            }
            return .scan(
                .init(
                    scanningViewModel:
                        .videoPreview(
                            imageScanningSession.cameraSession, animateBorder: documentScannerOutput?.matchesDocument(side: documentSide) ?? false
                        ),
                    instructionalText: newScanningInstructionText
                )
            )
        case .scanned(_, let image),
            .saving(_, let image):
            resetLastScanningInstructionText()
            return .scan(
                .init(
                    scanningViewModel: .scanned(image),
                    instructionalText: isManualCaptureMode
                        ? DocumentCaptureViewController.imageTakenInstructionalText
                        : DocumentCaptureViewController.scannedInstructionalText
                )
            )
        case .noCameraAccess:
            resetLastScanningInstructionText()
            return .error(
                .init(
                    titleText: .Localized.noCameraAccessErrorTitleText,
                    bodyText: noCameraAccessErrorBodyText
                )
            )
        case .cameraError:
            resetLastScanningInstructionText()
            return .error(
                .init(
                    titleText: .Localized.cameraUnavailableErrorTitleText,
                    bodyText: .Localized.cameraUnavailableErrorBodyText
                )
            )
        case .timeout:
            resetLastScanningInstructionText()
            return .error(
                .init(
                    titleText: .Localized.timeoutErrorTitleText,
                    bodyText: timeoutErrorBodyText
                )
            )
        }
    }

    var flowViewModel: IdentityFlowView.ViewModel {
        var viewModel = IdentityFlowView.ViewModel(
            headerViewModel: titleText.map {
                .init(
                    backgroundColor: .systemBackground,
                    headerType: .plain,
                    titleText: $0
                )
            },
            contentView: documentCaptureView,
            buttons: buttonViewModels
        )
        viewModel.buttonBottomContentView = shouldShowHavingTroubleButton ? havingTroubleButton : nil
        return viewModel
    }

    var buttonViewModels: [IdentityFlowView.ViewModel.Button] {
        switch imageScanningSession.state {
        case .initial,
            .scanning:
            guard isManualCaptureMode else {
                return [.continueButton(state: .disabled, didTap: {})]
            }
            return [
                .init(
                    text: takePhotoButtonText,
                    state: latestCapturedCameraFrame == nil ? .disabled : .enabled,
                    didTap: { [weak self] in
                        self?.captureManualPhoto()
                    }
                ),
            ]

        case .saving:
            return [.continueButton(state: .loading, didTap: {})]

        case .scanned(let documentSide, let image):
            let continueButton: IdentityFlowView.ViewModel.Button = .continueButton {
                [weak self] in
                self?.saveOrFlipDocument(scannedImage: image, documentSide: documentSide)
            }
            return [continueButton]

        case .noCameraAccess:
            var models = [IdentityFlowView.ViewModel.Button]()
            if !apiConfig.requireLiveCapture {
                models.append(
                    .init(
                        text: .Localized.upload_a_photo,
                        isPrimary: false,
                        didTap: { [weak self] in
                            self?.transitionToFileUpload()
                        }
                    )
                )
            }

            models.append(
                .init(
                    text: String.Localized.app_settings,
                    didTap: { [weak self] in
                        self?.imageScanningSession.appSettingsHelper.openAppSettings()
                    }
                )
            )
            return models
        case .cameraError:
            if apiConfig.requireLiveCapture {
                // Hide the upload button when live capture is required
                return []
            } else {
                return [
                    .init(
                        text: .Localized.upload_a_photo,
                        didTap: { [weak self] in
                            self?.transitionToFileUpload()
                        }
                    ),
                ]
            }
        case .timeout(let documentSide):
            if apiConfig.requireLiveCapture {
                // Only show "Try Again" when live capture is required
                return [
                    .init(
                        text: .Localized.try_again_button,
                        isPrimary: true,
                        didTap: { [weak self] in
                            self?.imageScanningSession.startScanning(
                                expectedClassification: documentSide
                            )
                        }
                    ),
                ]
            } else {
                return [
                    .init(
                        text: .Localized.upload_a_photo,
                        isPrimary: false,
                        didTap: { [weak self] in
                            self?.transitionToFileUpload()
                        }
                    ),
                    .init(
                        text: .Localized.try_again_button,
                        isPrimary: true,
                        didTap: { [weak self] in
                            self?.imageScanningSession.startScanning(
                                expectedClassification: documentSide
                            )
                        }
                    ),
                ]
            }
        }
    }

    var titleText: String? {
        switch imageScanningSession.state {
        case .initial:
            return titleText(for: .front, availableIDTypes: availableIDTypes)
        case .scanning(let side, _),
            .scanned(let side, _):
            return titleText(for: side, availableIDTypes: availableIDTypes)
        case .saving(let side, _):
            return titleText(for: side, availableIDTypes: availableIDTypes)
        case .noCameraAccess,
            .cameraError,
            .timeout:
            return nil
        }
    }

    // If the VC has uploaded front and waiting to decide if should upload back
    var isDecidingBack: Bool = false

    // MARK: Instance Properties

    let apiConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage
    private var feedbackGenerator: UINotificationFeedbackGenerator?
    private var captureMode: CaptureMode = .live
    private var latestCapturedCameraFrame: CapturedCameraFrame?

    private let availableIDTypes: [String]

    private let bestFramePicker: BestFramePicker

    // MARK: Coordinators
    let documentUploader: DocumentUploaderProtocol
    let imageScanningSession: DocumentImageScanningSession

    // MARK: Init

    init(
        apiConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage,
        documentUploader: DocumentUploaderProtocol,
        imageScanningSession: DocumentImageScanningSession,
        sheetController: VerificationSheetControllerProtocol,
        avaialableIDTypes: [String],
        bestFramePicker: BestFramePicker = .init(window: 1.0)
    ) {
        self.apiConfig = apiConfig
        self.documentUploader = documentUploader
        self.imageScanningSession = imageScanningSession
        self.availableIDTypes = avaialableIDTypes
        self.bestFramePicker = bestFramePicker
        super.init(sheetController: sheetController, analyticsScreenName: .documentCapture)
        imageScanningSession.setDelegate(delegate: self)
        configureCaptureModeControl()
    }

    convenience init(
        apiConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage,
        initialState: State = .initial,
        sheetController: VerificationSheetControllerProtocol,
        cameraSession: CameraSessionProtocol,
        cameraPermissionsManager: CameraPermissionsManagerProtocol = CameraPermissionsManager
            .shared,
        documentUploader: DocumentUploaderProtocol,
        anyDocumentScanner: AnyDocumentScanner,
        concurrencyManager: ImageScanningConcurrencyManagerProtocol? = nil,
        appSettingsHelper: AppSettingsHelperProtocol = AppSettingsHelper.shared,
        avaialableIDTypes: [String],
        bestFramePicker: BestFramePicker = .init(window: 1.0)
    ) {
        self.init(
            apiConfig: apiConfig,
            documentUploader: documentUploader,
            imageScanningSession: DocumentImageScanningSession(
                initialState: initialState,
                initialCameraPosition: .back,
                autocaptureTimeout: { side in
                    let backTimeout = side == .back ? apiConfig.autocaptureTimeoutBack : nil
                    return TimeInterval(milliseconds: backTimeout ?? apiConfig.autocaptureTimeout)
                },
                cameraSession: cameraSession,
                scanner: anyDocumentScanner,
                concurrencyManager: concurrencyManager
                    ?? ImageScanningConcurrencyManager(
                        sheetController: sheetController,
                        scannerName: .document,
                        screenName: .documentCapture
                    ),
                cameraPermissionsManager: cameraPermissionsManager,
                appSettingsHelper: appSettingsHelper
            ),
            sheetController: sheetController,
            avaialableIDTypes: avaialableIDTypes,
            bestFramePicker: bestFramePicker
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

        if isDecidingBack {
            // if True, the VC has just been popped due to user force confirmed front, continue scanning back
            // Clear it, so a later appearance, such as after Try again, keeps the scanned back.
            isDecidingBack = false
            imageScanningSession.startScanning(expectedClassification: .back)
        } else {
            imageScanningSession.startIfNeeded(expectedClassification: .front)
        }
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

    // MARK: - Configure

    func updateUI() {
        updateCaptureModeControl()
        // Close the "Having trouble?" sheet if a capture finishes behind it
        if !shouldShowHavingTroubleButton,
            let sheet = presentedViewController as? BottomSheetViewController,
            !sheet.isBeingDismissed
        {
            sheet.dismiss(animated: true)
        }
        configure(
            backButtonTitle: STPLocalizedString(
                "Scan",
                "Back button title for returning to the document scan screen"
            ),
            viewModel: flowViewModel
        )
        documentCaptureView.configure(
            with: viewModel,
            topAccessoryView: shouldShowCaptureModeControl ? captureModeControl : nil
        )
        generateFeedbackIfNeededForStateChange()
    }

    func generateFeedbackIfNeededForStateChange() {
        guard case .scanned = imageScanningSession.state else {
            return
        }

        feedbackGenerator?.notificationOccurred(.success)
    }

    // MARK: - State Transitions

    func saveOrFlipDocument(scannedImage image: UIImage, documentSide: DocumentSide) {
        imageScanningSession.setStateSaving(
            expectedClassification: documentSide,
            capturedData: image
        )
        if documentSide == .front {
            saveFrontAndDecideBack(
                frontImage: image
            )
        } else {
            saveBackAndTransitionToNextScreen(
                backImage: image
            )
        }

    }

    private func configureCaptureModeControl() {
        updateCaptureModeControl()
    }

    private func updateCaptureModeControl() {
        guard shouldShowCaptureModeControl else {
            return
        }
        captureModeControl.selectedSegmentIndex =
            isManualCaptureMode ? CaptureMode.manual.rawValue : CaptureMode.live.rawValue
        captureModeControl.isEnabled = captureModeControlIsEnabled
    }

    @objc
    func didChangeCaptureMode(_ sender: UISegmentedControl) {
        guard let captureMode = CaptureMode(rawValue: sender.selectedSegmentIndex) else {
            return
        }
        setCaptureMode(captureMode)
    }

    @objc
    private func didTapHavingTrouble() {
        let options = havingTroubleOptions
        do {
            try presentBottomsheet(
                withContent: .init(
                    bottomsheetId: "having_trouble",
                    title: .Localized.havingTrouble,
                    lines: options.map(\.line)
                ),
                didTapRow: { [weak self] index in
                    if self?.shouldShowHavingTroubleButton == true { options[index].action() }
                }
            )
        } catch {
            logBottomsheetError("error presenting bottomsheet, fail to present bottomsheet with having_trouble")
        }
    }

    func transitionToFileUpload() {
        guard let sheetController = sheetController else { return }

        let uploadVC = DocumentFileUploadViewController(
            requireLiveCapture: apiConfig.requireLiveCapture,
            sheetController: sheetController,
            documentUploader: documentUploader,
            cameraPermissionsManager: imageScanningSession.permissionsManager,
            appSettingsHelper: imageScanningSession.appSettingsHelper,
            availableIDTypes: availableIDTypes
        )
        sheetController.flowController.replaceCurrentScreen(
            with: uploadVC
        )
    }

    private func setCaptureMode(_ captureMode: CaptureMode) {
        guard self.captureMode != captureMode else {
            updateUI()
            return
        }

        self.captureMode = captureMode
        bestFramePicker.reset()

        switch imageScanningSession.state {
        case .scanning(let documentSide, _):
            if captureMode == .manual {
                imageScanningSession.stopTimeoutTimer()
                imageScanningSession.updateScanningState(nil)
            } else {
                imageScanningSession.startTimeoutTimer(
                    expectedClassification: documentSide
                )
            }
        case .timeout(let documentSide):
            imageScanningSession.startScanning(expectedClassification: documentSide)
        case .initial,
            .scanned,
            .saving,
            .noCameraAccess,
            .cameraError:
            break
        }

        updateUI()
    }

    private func captureManualPhoto() {
        guard isManualCaptureMode,
            case .scanning(let documentSide, _) = imageScanningSession.state,
            let latestCapturedCameraFrame
        else {
            return
        }

        documentUploader.uploadImages(
            for: documentSide,
            originalImage: latestCapturedCameraFrame.image,
            documentScannerOutput: latestCapturedCameraFrame.scannerOutput,
            exifMetadata: latestCapturedCameraFrame.exifMetadata,
            method: .manualCapture
        )

        if case let .legacy(_, _, _, _, blurResult)? = latestCapturedCameraFrame
            .scannerOutput
        {
            sheetController?.analyticsClient.updateBlurScore(
                blurResult.variance,
                for: documentSide
            )
        }

        imageScanningSession.setStateScanned(
            expectedClassification: documentSide,
            capturedData: UIImage(cgImage: latestCapturedCameraFrame.image)
        )
    }

    private func saveFrontAndDecideBack(
        frontImage: UIImage
    ) {
        guard let sheetController else { return }
        guard !isDecidingBack else { return }
        isDecidingBack = true
        let screenName = analyticsScreenName
        let documentUploader = documentUploader

        Task { @MainActor [weak self] in
            let isBackRequired: Bool
            do {
                isBackRequired = try await sheetController.saveDocumentFrontAndDecideBack(
                    from: screenName,
                    documentUploader: documentUploader
                )
            } catch VerificationSheetControllerSaveError.transitionedToInputError {
                return
            } catch {
                self?.isDecidingBack = false
                self?.imageScanningSession.setStateScanned(
                    expectedClassification: .front,
                    capturedData: frontImage
                )
                return
            }
            guard let self else { return }
            self.isDecidingBack = false
            if isBackRequired {
                self.imageScanningSession.startScanning(
                    expectedClassification: DocumentSide.back
                )
                self.updateUI()
            } else {
                self.imageScanningSession.setStateScanned(
                    expectedClassification: .front,
                    capturedData: frontImage
                )
            }
        }
    }

    private func saveBackAndTransitionToNextScreen(
        backImage: UIImage
    ) {
        let screenName = analyticsScreenName
        let sheetController = sheetController
        let documentUploader = documentUploader
        Task { @MainActor [weak self] in
            guard let sheetController else { return }
            // Leave the saving state whether the save succeeded or failed.
            try? await sheetController.saveDocumentBackAndTransition(
                from: screenName,
                documentUploader: documentUploader
            )
            self?.imageScanningSession.setStateScanned(
                expectedClassification: .back,
                capturedData: backImage
            )
        }
    }
}

// MARK: - ImageScanningSessionDelegate

extension DocumentCaptureViewController: ImageScanningSessionDelegate {
    typealias ExpectedClassificationType = DocumentSide

    typealias ScanningStateType = DocumentScannerOutput?

    typealias CapturedDataType = UIImage

    func imageScanningSession(
        _ scanningSession: DocumentImageScanningSession,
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
        _ scanningSession: DocumentImageScanningSession,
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

    func imageScanningSessionDidUpdate(_ scanningSession: DocumentImageScanningSession) {
        updateUI()
        // Notify accessibility engine that the layout has changed
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    func imageScanningSessionDidReset(_ scanningSession: DocumentImageScanningSession) {
        latestCapturedCameraFrame = nil
        documentUploader.reset()
    }

    func imageScanningSession(
        _ scanningSession: DocumentImageScanningSession,
        didTimeoutForClassification documentSide: DocumentSide
    ) {
        if let sheetController {
            sheetController.analyticsClient.logDocumentCaptureTimeout(
                documentSide: documentSide,
                sheetController: sheetController
            )
        }
    }

    func imageScanningSession(
        _ scanningSession: DocumentImageScanningSession,
        willStartScanningForClassification documentSide: DocumentSide
    ) {
        // Reset best-frame window when a new side starts
        bestFramePicker.reset()
        latestCapturedCameraFrame = nil
        // Focus the accessibility VoiceOver back onto the capture view
        UIAccessibility.post(notification: .layoutChanged, argument: self.documentCaptureView)

        // Prepare feedback generators
        self.feedbackGenerator = UINotificationFeedbackGenerator()
        self.feedbackGenerator?.prepare()

        // Increment analytics counter
        sheetController?.analyticsClient.countDidStartDocumentScan(for: documentSide)
    }

    func imageScanningSessionWillStopScanning(_ scanningSession: DocumentImageScanningSession) {
        // Read the metrics before returning: `stopScanning` resets the trackers next.
        guard let sheetController else {
            return
        }
        let metrics = scanningSession.concurrencyManager.getPerformanceMetrics()
        if let averageFPS = metrics.averageFPS {
            sheetController.analyticsClient.logAverageFramesPerSecond(
                averageFPS: averageFPS,
                numFrames: metrics.numFramesScanned,
                scannerName: .document,
                sheetController: sheetController
            )
        }
        sheetController.analyticsClient.logModelPerformance(
            mlModelMetricsTrackers: scanningSession.scanner.mlModelMetricsTrackers,
            sheetController: sheetController
        )
    }

    func imageScanningSessionDidStopScanning(_ scanningSession: DocumentImageScanningSession) {
        feedbackGenerator = nil
    }

    func imageScanningSessionDidScanImage(
        _ scanningSession: DocumentImageScanningSession,
        image: CGImage,
        scannerOutput scannerOutputOptional: DocumentScannerOutput?,
        exifMetadata: CameraExifMetadata?,
        expectedClassification documentSide: DocumentSide
    ) {
        let hadCapturedCameraFrame = latestCapturedCameraFrame != nil
        latestCapturedCameraFrame = .init(
            image: image,
            scannerOutput: scannerOutputOptional,
            exifMetadata: exifMetadata
        )
        guard !isManualCaptureMode else {
            imageScanningSession.stopTimeoutTimer()
            imageScanningSession.updateScanningState(nil)
            if !hadCapturedCameraFrame {
                updateUI()
            }
            return
        }
        // If scanningState matches, but scannerOutputOptional is nil, it means the previous frame
        // is a match, but the current frame is not match, reset the timer.
        if case let .scanning(_, documentScannerOutput) = imageScanningSession.state, documentScannerOutput?.matchesDocument(side: documentSide) == true && scannerOutputOptional == nil {
            imageScanningSession.startTimeoutTimer(expectedClassification: documentSide)
        }

        // If this isn't the classification we're looking for, update the state
        // to display a different message to the user
        guard let scannerOutput = scannerOutputOptional,
            scannerOutput.isHighQuality(side: documentSide)
        else {
            imageScanningSession.updateScanningState(
                scannerOutputOptional
            )
            return
        }

        // Combine all detector outputs into a single quality score for ranking
        let frameScore = scannerOutput.qualityScore(side: documentSide)

        switch bestFramePicker.consider(cgImage: image,
                                        output: scannerOutput,
                                        exif: exifMetadata,
                                        score: frameScore) {
        case .idle, .holding:
            imageScanningSession.updateScanningState(scannerOutputOptional)
            return
        case .picked(let best):
            switch best.output {
            case .legacy(_, _, _, _, let blurResult):
                documentUploader.uploadImages(
                    for: documentSide,
                    originalImage: best.cgImage,
                    documentScannerOutput: best.output,
                    exifMetadata: best.exif,
                    method: .autoCapture
                )
                sheetController?.analyticsClient.updateBlurScore(blurResult.variance, for: documentSide)

                imageScanningSession.setStateScanned(
                    expectedClassification: documentSide,
                    capturedData: UIImage(cgImage: best.cgImage)
                )
            }
        }
    }
}

// MARK: - RetriesSaveAfterError

extension DocumentCaptureViewController: RetriesSaveAfterError {
    var canRetryFailedUploads: Bool {
        // Only the side being captured can have a failed upload: the back is scanned only after
        // the front uploaded, and going back resets both.
        switch (documentUploader.frontUploadStatus, documentUploader.backUploadStatus) {
        case (.error(let error), _), (_, .error(let error)):
            return !(error is STPCGImageError)
        default:
            return false
        }
    }

    func retrySaveAfterError() {
        guard case .scanned(let side, let image) = imageScanningSession.state else { return }
        // Show the saving state, which also disables Continue, while the retry waits for the other uploads.
        imageScanningSession.setStateSaving(expectedClassification: side, capturedData: image)
        let documentUploader = documentUploader
        Task { @MainActor [weak self] in
            await documentUploader.retryFailedUploads(for: side)
            // Going back during the wait resets the screen, so the old capture must not save.
            guard let self, case .saving = imageScanningSession.state else { return }
            saveOrFlipDocument(scannedImage: image, documentSide: side)
        }
    }
}

// MARK: - IdentityDataCollecting

extension DocumentCaptureViewController: IdentityDataCollecting {
    var collectedFields: Set<StripeAPI.VerificationPageFieldType> {
        // Note: Always include the document back, even if the document type
        // doesn't have a back. The initial VerificationPage request is made
        // before the user selects which document type they've selected, so it
        // will always include the back. Including `idDocumentBack` here ensures
        // that the user isn't erroneously prompted to scan their document twice.
        return [.idDocumentFront, .idDocumentBack]
    }

    func reset() {
        captureMode = .live
        latestCapturedCameraFrame = nil
        imageScanningSession.reset(to: .front)
        clearCollectedFields()
        isDecidingBack = false
    }
}

// MARK: - DocumentSide

extension DocumentSide {
    fileprivate func nextSide(for documentType: DocumentType) -> DocumentSide? {
        switch (documentType, self) {
        case (.drivingLicense, .front),
            (.idCard, .front):
            return .back
        case (.passport, _),
            (.drivingLicense, .back),
            (.idCard, .back):
            return nil
        }
    }
}
