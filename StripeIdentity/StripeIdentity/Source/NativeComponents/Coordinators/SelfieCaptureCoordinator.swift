//
//  SelfieCaptureCoordinator.swift
//  StripeIdentity
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

protocol SelfieCaptureCoordinatorDelegate: AnyObject {
    /// The status text or the marks around the face changed
    func selfieCaptureCoordinatorDidUpdate(_ coordinator: SelfieCaptureCoordinator)

    /// All samples are accepted
    func selfieCaptureCoordinator(_ coordinator: SelfieCaptureCoordinator, didCapture faceCaptureData: FaceCaptureData)
}

/// Decides which camera frames become selfie samples, and what the user reads during the scan.
///
/// A 2D selfie has one step, the front. A 3D selfie continues with the sides, in the order of the API:
///
/// 1. **Front:** each valid frame is a sample, until there are `numSamples`. After a sample, the
///    camera sends no new frame to the scanner for `sampleInterval`.
/// 2. **Acknowledgement:** the screen shows "Captured front", and all frames are ignored.
/// 3. **Side:** the first frame in which the head is turned far enough opens a hold window of one
///    second, and the best frame of this window is the sample. If no window opens in 8 seconds, the
///    fallback takes the latest valid frame at any angle, or the next one if there is none.
/// 4. **Acknowledgement** of this side. Then the next side starts, or the selfie is complete.
///
/// The scanning session owns the samples, the current phase and the timeout of the scan. This class
/// owns the other timers. The view controller passes the events of the session on to it, shows the
/// result of `statusText(for:)` and the marks of the guide, and uploads the finished selfie.
final class SelfieCaptureCoordinator {
    typealias SelfieImageScanningSession = SelfieCaptureViewController.SelfieImageScanningSession

    private enum Constants {
        static let threeDFrontCaptureAcknowledgementDuration: TimeInterval = 1.4
        static let threeDSideCaptureAcknowledgementDuration: TimeInterval = 1.5
        static let poseInstructionDuration: TimeInterval = 1
        static let poseCaptureFallbackDuration: TimeInterval = 8
        static let poseBestFrameCaptureDuration: TimeInterval = 1
        static let moveCloserRequiredFrameCount = 3
    }

    private struct MoveCloserFeedbackState {
        private(set) var shouldShow = false
        private var consecutiveTooFarFrameCount = 0

        mutating func observe(validationIssue: FaceScannerOutput.ValidationIssue?) {
            guard validationIssue == .tooFar else {
                reset()
                return
            }

            guard !shouldShow else {
                return
            }

            consecutiveTooFarFrameCount += 1
            shouldShow =
                consecutiveTooFarFrameCount >= Constants.moveCloserRequiredFrameCount
        }

        mutating func reset() {
            shouldShow = false
            consecutiveTooFarFrameCount = 0
        }
    }

    func updatePoseInstructionState(
        for scanningState: FaceCaptureScanningState
    ) {
        guard enable3DFaceCapture else {
            clearPoseInstructionState()
            return
        }

        guard captureAcknowledgementTimer == nil else {
            clearPoseInstructionState()
            return
        }

        switch scanningState.phase {
        case .front:
            clearPoseInstructionState()
        case .left,
            .right:
            guard !poseBestFramePicker.isCollecting(for: scanningState.phase) else {
                return
            }
            startPoseCaptureFallbackTimerIfNeeded(for: scanningState.phase)
            guard poseInstructionPhase != scanningState.phase else {
                return
            }
            poseInstructionPhase = scanningState.phase
            poseInstructionStartTime = clock.mediaTime
            stopPoseInstructionTimer()
            poseInstructionTimer = clock.scheduleTimer(after: Constants.poseInstructionDuration) { [weak self] in
                self?.poseInstructionTimer = nil
                self?.updateUI()
            }
        }
    }

    func shouldShowPoseInstruction(
        for phase: FaceCaptureScanningState.Phase
    ) -> Bool {
        guard enable3DFaceCapture else {
            return true
        }

        guard poseInstructionPhase == phase,
            let poseInstructionStartTime
        else {
            return false
        }

        return clock.mediaTime - poseInstructionStartTime < Constants.poseInstructionDuration
    }

    func clearPoseInstructionState() {
        stopPoseInstructionTimer()
        poseInstructionPhase = nil
        poseInstructionStartTime = nil
    }

    // MARK: Instance Properties
    weak var delegate: SelfieCaptureCoordinatorDelegate?
    private let apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage
    private let enable3DFaceCapture: Bool
    let imageScanningSession: SelfieImageScanningSession
    private let captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorProtocol

    /// This timer will be nil if it's time to take another sample from the camera feed
    private var sampleTimer: Timer?
    private var captureAcknowledgementTimer: Timer?
    private var poseInstructionTimer: Timer?
    private var poseCaptureFallbackTimer: Timer?
    private let poseBestFramePicker: FaceCapturePoseBestFramePicker
    private var clock: ImageScanningClock { imageScanningSession.clock }

    private(set) var currentCaptureGuideHighlight: SelfieScanningView.ViewModel.CaptureGuideHighlight = .none
    private(set) var currentCaptureGuideProgress: CGFloat = 0
    private var poseInstructionPhase: FaceCaptureScanningState.Phase?
    private var poseInstructionStartTime: CFTimeInterval?
    private var poseCaptureFallbackPhase: FaceCaptureScanningState.Phase?
    private var poseCaptureFallbackDidExpire = false
    private var latestPoseCaptureFallbackSample: FaceScannerInputOutput?
    private var moveCloserFeedbackState = MoveCloserFeedbackState()

    // MARK: Init

    init(
        apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage,
        enable3DFaceCapture: Bool,
        imageScanningSession: SelfieImageScanningSession,
        captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorProtocol
    ) {
        self.apiConfig = apiConfig
        self.enable3DFaceCapture = enable3DFaceCapture
        self.imageScanningSession = imageScanningSession
        self.captureAcceptanceFeedbackGenerator = captureAcceptanceFeedbackGenerator
        self.poseBestFramePicker = FaceCapturePoseBestFramePicker(
            window: Constants.poseBestFrameCaptureDuration,
            clock: imageScanningSession.clock
        )
    }

    func statusText(
        for scanningState: FaceCaptureScanningState
    ) -> SelfieScanningView.ViewModel.StatusText? {
        if scanningState.phase == .front,
            moveCloserFeedbackState.shouldShow
        {
            return .moveCloser
        }
        if enable3DFaceCapture,
            poseBestFramePicker.isCollecting(for: scanningState.phase)
        {
            return .holdStill
        }
        if enable3DFaceCapture {
            switch scanningState.phase {
            case .front:
                break
            case .left where scanningState.leftSide != nil:
                return .capturedLeft
            case .right where scanningState.rightSide != nil:
                return .capturedRight
            case .left,
                .right:
                break
            }
        }

        if enable3DFaceCapture {
            switch currentCaptureGuideHighlight {
            case .none:
                break
            case .front:
                return .capturedFront
            case .left:
                return .capturedLeft
            case .right:
                return .capturedRight
            }
        }
        switch scanningState.phase {
        case .front:
            return scanningState.frontSamples.isEmpty ? .placeFace : .holdStill
        case .left:
            guard enable3DFaceCapture else {
                return .lookLeft
            }
            return shouldShowPoseInstruction(for: .left) ? .lookLeft : .lookLeftBottom
        case .right:
            guard enable3DFaceCapture else {
                return .lookRight
            }
            return shouldShowPoseInstruction(for: .right) ? .lookRight : .lookRightBottom
        }
    }
}

// MARK: - Helpers
private extension SelfieCaptureCoordinator {
    func updateUI() {
        delegate?.selfieCaptureCoordinatorDidUpdate(self)
    }

    func uploadAndSave(
        faceCaptureData: FaceCaptureData
    ) {
        delegate?.selfieCaptureCoordinator(self, didCapture: faceCaptureData)
    }

    func startSampleTimer() {
        // The sample timer will be nil when it's time to take another sample
        // image from the camera feed in
        // `imageScanningSessionShouldScanCameraOutput`
        sampleTimer?.invalidate()
        sampleTimer = clock.scheduleTimer(after: TimeInterval(milliseconds: apiConfig.sampleInterval)) { [weak self] in
            self?.sampleTimer = nil
        }
    }

    func stopSampleTimer() {
        sampleTimer?.invalidate()
        sampleTimer = nil
    }

    func stopCaptureAcknowledgementTimer() {
        captureAcknowledgementTimer?.invalidate()
        captureAcknowledgementTimer = nil
    }

    func stopPoseInstructionTimer() {
        poseInstructionTimer?.invalidate()
        poseInstructionTimer = nil
    }

    func stopPoseCaptureFallbackTimer() {
        poseCaptureFallbackTimer?.invalidate()
        poseCaptureFallbackTimer = nil
    }

    func clearPoseCaptureFallbackState() {
        stopPoseCaptureFallbackTimer()
        poseCaptureFallbackPhase = nil
        poseCaptureFallbackDidExpire = false
        latestPoseCaptureFallbackSample = nil
    }

    func clearPoseBestFrameState() {
        poseBestFramePicker.reset()
    }

    func startPoseCaptureFallbackTimerIfNeeded(
        for phase: FaceCaptureScanningState.Phase
    ) {
        guard enable3DFaceCapture,
            phase != .front,
            poseCaptureFallbackPhase != phase
        else {
            return
        }

        stopPoseCaptureFallbackTimer()
        poseCaptureFallbackPhase = phase
        poseCaptureFallbackDidExpire = false
        latestPoseCaptureFallbackSample = nil
        poseCaptureFallbackTimer = clock.scheduleTimer(after: Constants.poseCaptureFallbackDuration) { [weak self] in
            self?.poseCaptureFallbackTimer = nil
            self?.poseCaptureFallbackDidExpire = true
            self?.capturePoseFallbackIfPossible()
        }
    }

    @discardableResult
    func capturePoseFallbackIfPossible() -> Bool {
        guard enable3DFaceCapture,
            poseCaptureFallbackDidExpire,
            let phase = poseCaptureFallbackPhase,
            let expectedPose = capturePose(for: phase),
            let capturedSample = latestPoseCaptureFallbackSample,
            case .scanning(_, let scanningState) = imageScanningSession.state,
            scanningState.phase == phase
        else {
            return false
        }

        acceptPoseCapture(
            imageScanningSession,
            scanningState: scanningState,
            expectedPose: expectedPose,
            capturedSample: capturedSample
        )
        return true
    }

    func startPoseBestFrameCapture(
        scanningState: FaceCaptureScanningState,
        expectedPose: FaceCapturePose,
        capturedSample: FaceScannerInputOutput
    ) {
        clearPoseCaptureFallbackState()
        clearPoseBestFrameState()
        currentCaptureGuideHighlight = .none
        currentCaptureGuideProgress = 1
        imageScanningSession.stopTimeoutTimer()

        poseBestFramePicker.start(
            expectedPose: expectedPose,
            initialSample: capturedSample
        ) { [weak self] pick in
            guard let self = self else {
                return
            }
            guard case .scanning(_, let scanningState) = self.imageScanningSession.state,
                scanningState.phase == pick.expectedPose.scanningPhase
            else {
                return
            }

            self.acceptPoseCapture(
                self.imageScanningSession,
                scanningState: scanningState,
                expectedPose: pick.expectedPose,
                capturedSample: pick.sample
            )
        }
        updateUI()
    }

    var poseCaptureSequence: [FaceCapturePose] {
        let apiSequence = apiConfig.poseSequence?
            .compactMap { FaceCapturePose(rawValue: $0) }
            .filter { $0 != .front } ?? []
        return apiSequence.isEmpty && enable3DFaceCapture
            ? [.right, .left]
            : apiSequence
    }

    func nextPose(
        after scanningState: FaceCaptureScanningState
    ) -> FaceCapturePose? {
        return poseCaptureSequence.first { pose in
            switch pose {
            case .front:
                return false
            case .left:
                return scanningState.leftSide == nil
            case .right:
                return scanningState.rightSide == nil
            }
        }
    }

    func scanningPhase(
        for pose: FaceCapturePose
    ) -> FaceCaptureScanningState.Phase {
        switch pose {
        case .front:
            return .front
        case .left:
            return .left
        case .right:
            return .right
        }
    }

    func capturePose(
        for phase: FaceCaptureScanningState.Phase
    ) -> FaceCapturePose? {
        switch phase {
        case .front:
            return nil
        case .left:
            return .left
        case .right:
            return .right
        }
    }

    func captureGuideProgress(
        for facePose: FacePose,
        expectedPose: FaceCapturePose
    ) -> CGFloat {
        let progress: Float
        switch expectedPose {
        case .front:
            return 0
        case .left:
            progress = facePose.yaw / FacePose.Thresholds.yawLeftMax
        case .right:
            progress = facePose.yaw / FacePose.Thresholds.yawRightMin
        }
        return CGFloat(min(max(progress, 0), 1))
    }
}

// MARK: - Events of the scanning session
extension SelfieCaptureCoordinator {
    func imageScanningSessionShouldScanCameraOutput() -> Bool {
        return sampleTimer == nil && captureAcknowledgementTimer == nil
    }

    /// Prepares for a new scan. The pause after the last front sample continues.
    func reset() {
        currentCaptureGuideHighlight = .none
        currentCaptureGuideProgress = 0
        stopCaptureAcknowledgementTimer()
        clearPoseInstructionState()
        clearPoseCaptureFallbackState()
        clearPoseBestFrameState()
        moveCloserFeedbackState.reset()
    }

    func imageScanningSessionDidStopScanning() {
        stopSampleTimer()
        stopCaptureAcknowledgementTimer()
        stopPoseInstructionTimer()
        clearPoseCaptureFallbackState()
        clearPoseBestFrameState()
        moveCloserFeedbackState.reset()
    }

    func imageScanningSessionDidScanImage(
        _ scanningSession: SelfieImageScanningSession,
        image: CGImage,
        scannerOutput: FaceScannerOutput,
        exifMetadata: CameraExifMetadata?
    ) {
        guard captureAcknowledgementTimer == nil else {
            return
        }

        var scanningState = FaceCaptureScanningState.initialValue()
        if case .scanning(_, let currentScanningState) = scanningSession.state {
            scanningState = currentScanningState
        }

        if scanningState.phase == .front {
            moveCloserFeedbackState.observe(validationIssue: scannerOutput.validationIssue)
        } else {
            moveCloserFeedbackState.reset()
        }

        guard scannerOutput.isValid else {
            if poseBestFramePicker.isCollecting(for: scanningState.phase) {
                currentCaptureGuideHighlight = .none
                currentCaptureGuideProgress = 1
                updateUI()
                return
            }

            currentCaptureGuideHighlight = .none
            currentCaptureGuideProgress = 0
            scanningSession.updateScanningState(scanningState)
            updateUI()
            return
        }

        switch scanningState.phase {
        case .front:
            handleFrontCapture(
                scanningSession,
                scanningState: scanningState,
                image: image,
                scannerOutput: scannerOutput,
                exifMetadata: exifMetadata
            )
        case .left:
            let capturedSample = FaceScannerInputOutput(
                image: image,
                scannerOutput: scannerOutput,
                cameraExifMetadata: exifMetadata,
                capturePose: .left
            )
            latestPoseCaptureFallbackSample = capturedSample
            if poseBestFramePicker.isCollecting(for: .left) {
                poseBestFramePicker.consider(capturedSample)
                currentCaptureGuideHighlight = .none
                currentCaptureGuideProgress = 1
                updateUI()
                return
            }
            if capturePoseFallbackIfPossible() {
                return
            }
            handlePoseCapture(
                scanningSession,
                scanningState: scanningState,
                expectedPose: .left,
                image: image,
                scannerOutput: scannerOutput,
                exifMetadata: exifMetadata
            )
        case .right:
            let capturedSample = FaceScannerInputOutput(
                image: image,
                scannerOutput: scannerOutput,
                cameraExifMetadata: exifMetadata,
                capturePose: .right
            )
            latestPoseCaptureFallbackSample = capturedSample
            if poseBestFramePicker.isCollecting(for: .right) {
                poseBestFramePicker.consider(capturedSample)
                currentCaptureGuideHighlight = .none
                currentCaptureGuideProgress = 1
                updateUI()
                return
            }
            if capturePoseFallbackIfPossible() {
                return
            }
            handlePoseCapture(
                scanningSession,
                scanningState: scanningState,
                expectedPose: .right,
                image: image,
                scannerOutput: scannerOutput,
                exifMetadata: exifMetadata
            )
        }
    }
}

// MARK: - Selfie Capture Flow

private extension SelfieCaptureCoordinator {
    func handleFrontCapture(
        _ scanningSession: SelfieImageScanningSession,
        scanningState: FaceCaptureScanningState,
        image: CGImage,
        scannerOutput: FaceScannerOutput,
        exifMetadata: CameraExifMetadata?
    ) {
        clearPoseCaptureFallbackState()
        if !enable3DFaceCapture {
            currentCaptureGuideHighlight = .front
        }
        currentCaptureGuideProgress = 0
        var nextState = scanningState
        nextState.frontSamples.append(
            .init(
                image: image,
                scannerOutput: scannerOutput,
                cameraExifMetadata: exifMetadata,
                capturePose: .front
            )
        )

        scanningSession.stopTimeoutTimer()

        guard nextState.frontSamples.count >= apiConfig.numSamples,
            let faceCaptureData = FaceCaptureData(samples: nextState.frontSamples)
        else {
            scanningSession.startTimeoutTimer()
            startSampleTimer()
            scanningSession.updateScanningState(nextState)
            return
        }

        guard enable3DFaceCapture else {
            notifyCaptureAccepted()
            uploadAndSave(faceCaptureData: faceCaptureData)
            return
        }

        guard let firstPose = nextPose(after: nextState) else {
            currentCaptureGuideHighlight = .front
            notifyCaptureAccepted()
            uploadAndSave(faceCaptureData: faceCaptureData)
            return
        }

        currentCaptureGuideHighlight = .front
        notifyCaptureAccepted()
        scanningSession.updateScanningState(nextState)
        scheduleCaptureAcknowledgement(
            duration: Constants.threeDFrontCaptureAcknowledgementDuration
        ) { [weak self, weak scanningSession] in
            guard let self = self, let scanningSession = scanningSession else {
                return
            }
            var nextPoseState = nextState
            nextPoseState.phase = self.scanningPhase(for: firstPose)
            self.currentCaptureGuideHighlight = .none
            self.currentCaptureGuideProgress = 0
            scanningSession.startTimeoutTimer()
            scanningSession.updateScanningState(nextPoseState)
        }
    }

    func handlePoseCapture(
        _ scanningSession: SelfieImageScanningSession,
        scanningState: FaceCaptureScanningState,
        expectedPose: FaceCapturePose,
        image: CGImage,
        scannerOutput: FaceScannerOutput,
        exifMetadata: CameraExifMetadata?
    ) {
        guard let facePose = scannerOutput.facePose else {
            currentCaptureGuideHighlight = .none
            currentCaptureGuideProgress = 0
            scanningSession.updateScanningState(scanningState)
            updateUI()
            return
        }

        currentCaptureGuideProgress = captureGuideProgress(
            for: facePose,
            expectedPose: expectedPose
        )

        guard facePose.direction == expectedPose else {
            currentCaptureGuideHighlight = .none
            scanningSession.updateScanningState(scanningState)
            updateUI()
            return
        }

        let capturedSample = FaceScannerInputOutput(
            image: image,
            scannerOutput: scannerOutput,
            cameraExifMetadata: exifMetadata,
            capturePose: expectedPose
        )

        startPoseBestFrameCapture(
            scanningState: scanningState,
            expectedPose: expectedPose,
            capturedSample: capturedSample
        )
    }

    func acceptPoseCapture(
        _ scanningSession: SelfieImageScanningSession,
        scanningState: FaceCaptureScanningState,
        expectedPose: FaceCapturePose,
        capturedSample: FaceScannerInputOutput
    ) {
        clearPoseCaptureFallbackState()
        clearPoseBestFrameState()
        clearPoseInstructionState()
        currentCaptureGuideHighlight = captureGuideHighlight(for: expectedPose)
        currentCaptureGuideProgress = 1

        var nextState = scanningState
        switch expectedPose {
        case .front:
            assertionFailure("Front captures should be handled by `handleFrontCapture`")
        case .left:
            nextState.leftSide = capturedSample
        case .right:
            nextState.rightSide = capturedSample
        }

        let acknowledgementBlock: () -> Void
        if let nextPose = nextPose(after: nextState) {
            acknowledgementBlock = { [weak self, weak scanningSession] in
                guard let self = self, let scanningSession = scanningSession else {
                    return
                }
                var nextPoseState = nextState
                nextPoseState.phase = self.scanningPhase(for: nextPose)
                self.currentCaptureGuideHighlight = .none
                self.currentCaptureGuideProgress = 0
                scanningSession.startTimeoutTimer()
                scanningSession.updateScanningState(nextPoseState)
            }
        } else {
            guard let faceCaptureData = FaceCaptureData(
                samples: nextState.frontSamples,
                leftSide: nextState.leftSide,
                rightSide: nextState.rightSide
            ) else {
                return
            }

            acknowledgementBlock = { [weak self] in
                guard let self = self else {
                    return
                }
                self.uploadAndSave(faceCaptureData: faceCaptureData)
            }
        }

        scanningSession.stopTimeoutTimer()
        notifyCaptureAccepted()
        scheduleCaptureAcknowledgement(
            duration: Constants.threeDSideCaptureAcknowledgementDuration,
            acknowledgementBlock
        )
        scanningSession.updateScanningState(nextState)
    }

    func scheduleCaptureAcknowledgement(
        duration: TimeInterval,
        _ block: @escaping () -> Void
    ) {
        stopCaptureAcknowledgementTimer()
        captureAcknowledgementTimer = clock.scheduleTimer(after: duration) { [weak self] in
            self?.captureAcknowledgementTimer = nil
            block()
        }
    }

    func captureGuideHighlight(
        for pose: FaceCapturePose
    ) -> SelfieScanningView.ViewModel.CaptureGuideHighlight {
        switch pose {
        case .front:
            return .front
        case .left:
            return .left
        case .right:
            return .right
        }
    }

    func notifyCaptureAccepted() {
        captureAcceptanceFeedbackGenerator.notifyCaptureAccepted()
    }
}

private final class FaceCapturePoseBestFramePicker {
    struct Pick {
        let expectedPose: FaceCapturePose
        let sample: FaceScannerInputOutput
    }

    private let window: TimeInterval
    private let clock: ImageScanningClock
    private var timer: Timer?
    private var expectedPose: FaceCapturePose?
    private var bestSample: FaceScannerInputOutput?
    private var didPick: ((Pick) -> Void)?

    init(window: TimeInterval, clock: ImageScanningClock) {
        self.window = window
        self.clock = clock
    }

    func start(
        expectedPose: FaceCapturePose,
        initialSample: FaceScannerInputOutput,
        didPick: @escaping (Pick) -> Void
    ) {
        reset()
        self.expectedPose = expectedPose
        bestSample = initialSample
        self.didPick = didPick
        timer = clock.scheduleTimer(after: window) { [weak self] in
            self?.pickBestSample()
        }
    }

    func reset() {
        timer?.invalidate()
        timer = nil
        expectedPose = nil
        bestSample = nil
        didPick = nil
    }

    func isCollecting(
        for phase: FaceCaptureScanningState.Phase
    ) -> Bool {
        return expectedPose?.scanningPhase == phase
    }

    func consider(_ sample: FaceScannerInputOutput) {
        guard sample.scannerOutput.facePose?.direction == expectedPose else {
            return
        }

        guard let currentBestSample = bestSample else {
            bestSample = sample
            return
        }

        if sample.scannerOutput.bestFrameScore > currentBestSample.scannerOutput.bestFrameScore {
            bestSample = sample
        }
    }

    private func pickBestSample() {
        guard let expectedPose, let bestSample else {
            reset()
            return
        }

        let didPick = didPick
        reset()
        didPick?(.init(expectedPose: expectedPose, sample: bestSample))
    }
}

private extension FaceCapturePose {
    var scanningPhase: FaceCaptureScanningState.Phase {
        switch self {
        case .front:
            return .front
        case .left:
            return .left
        case .right:
            return .right
        }
    }
}
