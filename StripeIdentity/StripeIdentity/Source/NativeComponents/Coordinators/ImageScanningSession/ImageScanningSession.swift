//
//  ImageScanningSession.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 5/4/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import AVKit
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

// MARK: - ScanningState

protocol ScanningState {
    static func initialValue() -> Self
}

extension Array: ScanningState {
    static func initialValue() -> [Element] {
        return []
    }
}

extension Optional: ScanningState {
    static func initialValue() -> Wrapped? {
        return nil
    }
}

// MARK: - ImageScanningSession

final class ImageScanningSession<
    ExpectedClassificationType: Equatable,
    ScanningStateType: Equatable & ScanningState,
    CapturedDataType: Equatable,
    ScannerOutput
>: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    typealias ScannerType = AnyImageScanner<ScannerOutput>

    enum State: Equatable {
        /// The user has not yet granted or denied camera access yet
        case initial
        /// Actively scanning the camera feed for a high quality image of the expected classification
        case scanning(ExpectedClassificationType, ScanningStateType)
        /// Successfully scanned the camera feed for the expected classification
        case scanned(ExpectedClassificationType, CapturedDataType)
        /// Saving the captured data
        case saving(ExpectedClassificationType, CapturedDataType)
        /// The app does not have camera access
        case noCameraAccess
        /// There was an error accessing the camera
        case cameraError
        /// Scanning timed out
        case timeout(ExpectedClassificationType)
    }

    private(set) var state: State {
        didSet {
            guard state != oldValue else {
                return
            }

            delegate?.imageScanningSessionDidUpdate(self)
        }
    }

    // MARK: Configuration Properties

    let initialCameraPosition: CameraSession.CameraPosition
    let autocaptureTimeout: (ExpectedClassificationType) -> TimeInterval

    // MARK: Instance Properties

    private(set) var timeoutTimer: Timer?
    /// Whether the timeout restarts, with its full duration, when the camera interruption ends.
    private var restartsTimeoutAfterInterruption = false
    private var delegate: AnyDelegate?

    // MARK: Coordinators
    let concurrencyManager: ImageScanningConcurrencyManagerProtocol
    let scanner: ScannerType
    let permissionsManager: CameraPermissionsManagerProtocol
    let cameraSession: CameraSessionProtocol
    let appSettingsHelper: AppSettingsHelperProtocol

    // MARK: Init

    init(
        initialState: State,
        initialCameraPosition: CameraSession.CameraPosition,
        autocaptureTimeout: @escaping (ExpectedClassificationType) -> TimeInterval,
        cameraSession: CameraSessionProtocol,
        scanner: ScannerType,
        concurrencyManager: ImageScanningConcurrencyManagerProtocol,
        cameraPermissionsManager: CameraPermissionsManagerProtocol,
        appSettingsHelper: AppSettingsHelperProtocol
    ) {
        self.state = initialState
        self.initialCameraPosition = initialCameraPosition
        self.autocaptureTimeout = autocaptureTimeout
        self.cameraSession = cameraSession
        self.scanner = scanner
        self.concurrencyManager = concurrencyManager
        self.permissionsManager = cameraPermissionsManager
        self.appSettingsHelper = appSettingsHelper

        super.init()

        addObservers()
        cameraSession.interruptionHandler = { [weak self] isInterrupted in
            self?.cameraInterruptionChanged(isInterrupted: isInterrupted)
        }
    }

    required init?(
        coder: NSCoder
    ) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        // Reset coordinators that may be reused
        self.concurrencyManager.reset()
        self.scanner.reset()
    }

    // MARK: - Internal

    func setDelegate<Delegate: ImageScanningSessionDelegate>(
        delegate: Delegate?
    )
    where
        Delegate.ExpectedClassificationType == ExpectedClassificationType,
        Delegate.ScanningStateType == ScanningStateType,
        Delegate.CapturedDataType == CapturedDataType,
        Delegate.ScannerOutput == ScannerOutput
    {
        self.delegate = delegate.map { .init($0) }
    }

    func updateScanningState(_ scanningState: ScanningStateType) {
        guard case .scanning(let expectedClassification, _) = state else {
            assertionFailure(
                "`updateScanningState` can only be called if current state is `scanning`"
            )
            return
        }

        state = .scanning(expectedClassification, scanningState)
    }

    func setStateScanned(
        expectedClassification: ExpectedClassificationType,
        capturedData: CapturedDataType
    ) {
        state = .scanned(expectedClassification, capturedData)
        stopScanning()
    }

    func setStateSaving(
        expectedClassification: ExpectedClassificationType,
        capturedData: CapturedDataType
    ) {
        state = .saving(expectedClassification, capturedData)
    }

    func reset(to classification: ExpectedClassificationType) {
        stopScanning()
        startScanning(expectedClassification: classification)

        delegate?.imageScanningSessionDidReset(self)
    }

    func stopTimeoutTimer() {
        timeoutTimer?.invalidate()
        restartsTimeoutAfterInterruption = false
    }

    func startIfNeeded(expectedClassification: ExpectedClassificationType) {
        if state == .initial {
            setupCameraAndStartScanning(expectedClassification: expectedClassification)
        }
    }

    func startScanning(expectedClassification: ExpectedClassificationType) {
        // Update the state of the PreviewView before starting the camera session,
        // otherwise the PreviewView may not update due to the DocumentScanner
        // hogging the CameraSession's sessionQueue.
        self.state = .scanning(expectedClassification, .initialValue())

        delegate?.imageScanningSession(
            self,
            willStartScanningForClassification: expectedClassification
        )

        cameraSession.startSession(completeOn: .main) { [weak self] in
            guard let self = self else { return }
            self.startTimeoutTimer(expectedClassification: expectedClassification)
        }
    }

    func stopScanning() {
        delegate?.imageScanningSessionWillStopScanning(self)
        stopTimeoutTimer()
        cameraSession.stopSession(completeOn: .main) { [weak self] in
            guard let self = self else { return }
            self.scanner.reset()
            self.concurrencyManager.reset()
            self.delegate?.imageScanningSessionDidStopScanning(self)
        }
    }

    func startTimeoutTimer(expectedClassification: ExpectedClassificationType) {
        timeoutTimer?.invalidate()

        // An interrupted camera delivers no frames, so the user cannot finish the scan in that time.
        restartsTimeoutAfterInterruption = cameraSession.isInterrupted
        guard !restartsTimeoutAfterInterruption else {
            return
        }

        timeoutTimer = Timer.scheduledTimer(
            withTimeInterval: autocaptureTimeout(expectedClassification),
            repeats: false
        ) { [weak self] _ in
            self?.handleTimeout(expectedClassification: expectedClassification)
        }
    }

    // MARK: - Notifications

    private func addObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    // MARK: - Camera Interruptions

    private func cameraInterruptionChanged(isInterrupted: Bool) {
        if isInterrupted {
            // Only a running timeout restarts, because callers also stop it on purpose
            // during scanning, for example in manual capture.
            guard timeoutTimer?.isValid == true else {
                return
            }
            timeoutTimer?.invalidate()
            restartsTimeoutAfterInterruption = true
        } else if restartsTimeoutAfterInterruption,
            case .scanning(let expectedClassification, _) = state
        {
            startTimeoutTimer(expectedClassification: expectedClassification)
        }
    }

    // MARK: - App Backgrounding

    @objc func appDidEnterBackground() {
        stopScanning()
    }

    @objc func appDidEnterForeground() {
        if case .scanning(let expectedClassification, _) = state {
            startScanning(expectedClassification: expectedClassification)
        }
    }

    // MARK: - State Transitions

    private func setupCameraAndStartScanning(
        expectedClassification: ExpectedClassificationType
    ) {
        permissionsManager.requestCameraAccess(completeOnQueue: .main) { [weak self] granted in
            guard let self = self else {
                return
            }

            self.delegate?.imageScanningSession(self, didRequestCameraAccess: granted)

            guard granted == true else {
                self.state = .noCameraAccess
                return
            }

            // Configure camera session
            // Tell the camera to automatically adjust focus to the center of
            // the image and restrict autofocus range to .near.
            self.cameraSession.configureSession(
                configuration: .init(
                    initialCameraPosition: self.initialCameraPosition,
                    initialOrientation: UIDevice.current.orientation.videoOrientation,
                    focusMode: .continuousAutoFocus,
                    focusPointOfInterest: CGPoint(x: 0.5, y: 0.5),
                    sessionPreset: .hd4K3840x2160,
                    outputSettings: [
                        (kCVPixelBufferPixelFormatTypeKey as String): Int(
                            IDDetectorConstants.mbRequiredPixelFormat
                        ),
                    ],
                    autoFocusRangeRestriction: .near
                ),
                delegate: self,
                completeOn: .main
            ) { [weak self] result in
                guard let self = self else {
                    return
                }

                switch result {
                case .success:
                    self.startScanning(expectedClassification: expectedClassification)
                case .failed(let error):
                    self.delegate?.imageScanningSession(self, cameraDidError: error)
                    self.state = .cameraError
                }
            }
        }
    }

    private func handleTimeout(expectedClassification: ExpectedClassificationType) {
        stopScanning()
        state = .timeout(expectedClassification)
        delegate?.imageScanningSession(self, didTimeoutForClassification: expectedClassification)
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard delegate?.imageScanningSessionShouldScanCameraOutput(self) != false,
            case .scanning(let expectedClassification, _) = state,
            let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
            let cgImage = pixelBuffer.cgImage()
        else {
            return
        }

        let exifMetadata = CameraExifMetadata(sampleBuffer: sampleBuffer)

        concurrencyManager.scanImage(
            with: scanner,
            pixelBuffer: pixelBuffer,
            sampleBuffer: sampleBuffer,
            cameraSession: cameraSession,
            completeOn: .main
        ) { [weak self] scannerOutput in
            // The completion block could get called after we've already found
            // a high quality image for this document side or timed out, so
            // verify that we're still scanning for the same document side
            // before handling the image.
            guard let self = self,
                case .scanning(expectedClassification, _) = self.state
            else {
                return
            }
            self.delegate?.imageScanningSessionDidScanImage(
                self,
                image: cgImage,
                scannerOutput: scannerOutput,
                exifMetadata: exifMetadata,
                expectedClassification: expectedClassification
            )
        }
    }
}

// MARK: - EmptyClassificationType

/// Used as ExpectedClassificationType where expected classification doesn't apply
enum EmptyClassificationType: Equatable {
    case empty
}

extension ImageScanningSession where ExpectedClassificationType == EmptyClassificationType {

    func startIfNeeded() {
        startIfNeeded(expectedClassification: .empty)
    }

    func startScanning() {
        startScanning(expectedClassification: .empty)
    }

    func startTimeoutTimer() {
        startTimeoutTimer(expectedClassification: .empty)
    }

    func reset() {
        reset(to: .empty)
    }
}
