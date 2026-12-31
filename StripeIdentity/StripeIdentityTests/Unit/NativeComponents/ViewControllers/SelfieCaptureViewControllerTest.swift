//
//  SelfieCaptureViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 8/4/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCameraCore

@testable import StripeIdentity

final class SelfieCaptureViewControllerTest: XCTestCase {
    private static let mockVerificationPage = try! VerificationPageMock.response200.make()

    private let mockCameraSession = MockTestCameraSession()
    private let mockConcurrencyManager = ImageScanningConcurrencyManagerMock()
    private let mockCameraPermissionsManager = MockCameraPermissionsManager()
    private let mockAppSettingsHelper = MockAppSettingsHelper()
    private let mockClock = ImageScanningClockMock()
    private let mockError = NSError(domain: "mock_error", code: 100)

    private var mockAnalyticsClient: MockAnalyticsClientV2!
    private var mockSheetController: VerificationSheetControllerMock!
    private var mockFaceScanner: FaceScannerMock!
    private var mockSelfieUploader: SelfieUploaderMock!
    private var mockFeedbackGenerator: SelfieCaptureFeedbackGeneratorMock!

    override func setUp() {
        super.setUp()

        mockAnalyticsClient = .init()
        mockSheetController = .init(
            analyticsClient: IdentityAnalyticsClient(
                verificationSessionId: "",
                analyticsClient: mockAnalyticsClient
            )
        )
        mockFaceScanner = .init()
        mockSelfieUploader = .init()
        mockFeedbackGenerator = .init()
    }

    func testRequestCameraAccessDeniedLogsAnalytics() {
        let vc = makeViewController()

        vc.viewWillAppear(false)
        mockCameraPermissionsManager.respondToRequest(granted: false)
        wait(for: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)

        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_permission_denied"
        ).first
        XCTAssert(analytic: analytic, hasMetadata: "screen_name", withValue: "selfie")
        XCTAssert(
            analytic: analytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: analytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: analytic, hasMetadata: "camera_access_state", withValue: "denied")

        let errorAnalytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_error"
        ).first
        XCTAssert(analytic: errorAnalytic, hasMetadata: "screen_name", withValue: "selfie")
        XCTAssert(
            analytic: errorAnalytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_access_state", withValue: "denied")
        let error = (errorAnalytic?["event_metadata"] as? [String: Any])?["error"] as? [String: Any]
        XCTAssertEqual(error?["type"] as? String, "cameraPermissionDenied")
        XCTAssertEqual(error?["file"] as? String, "SelfieCaptureViewController.swift")
    }

    func testRequestCameraAccessGrantedLogsExistingAnalytic() {
        let vc = makeViewController()

        vc.viewWillAppear(false)
        mockCameraPermissionsManager.respondToRequest(granted: true)
        wait(for: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)

        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_permission_granted")
                .count,
            1
        )
        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_permission_denied")
                .count,
            0
        )
        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_error").count,
            0
        )
    }

    func testCameraSessionFailedConfigureLogsAnalytics() {
        let vc = makeViewController()

        vc.viewWillAppear(false)
        mockCameraPermissionsManager.respondToRequest(granted: true)
        wait(for: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)

        mockCameraSession.respondToConfigureSession(setupResult: .failed(error: mockError))
        wait(for: [mockCameraSession.configureSessionCompletionExp], timeout: 1)

        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_error"
        ).first
        XCTAssert(
            analytic: analytic,
            hasMetadataError: "error",
            withDomain: "mock_error",
            code: 100,
            fileName: "SelfieCaptureViewController.swift"
        )
        XCTAssert(analytic: analytic, hasMetadata: "screen_name", withValue: "selfie")
        XCTAssert(
            analytic: analytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: analytic, hasMetadata: "camera_event_kind", withValue: "runtime_error")
    }

    func testScanningTimeout() {
        let vc = makeViewController()
        startScanning(vc)

        // `autocapture_timeout` in mock API response is 8000ms
        mockClock.advance(by: 7.999)
        XCTAssertEqual(vc.imageScanningSession.state, .scanning(.empty, .initialValue()))
        mockClock.advance(by: 0.001)
        XCTAssertEqual(vc.imageScanningSession.state, .timeout(.empty))
    }

    func testFrontSamplesWaitForSampleInterval() {
        let vc = makeViewController()
        startScanning(vc)

        scan(vc, yaw: 0)

        // `sample_interval` in mock API response is 250ms
        mockClock.advance(by: 0.249)
        XCTAssertFalse(vc.imageScanningSessionShouldScanCameraOutput(vc.imageScanningSession))
        mockClock.advance(by: 0.001)
        XCTAssertTrue(vc.imageScanningSessionShouldScanCameraOutput(vc.imageScanningSession))
    }

    func testSidePoses() {
        // Given accepted front samples
        let vc = makeViewController(enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        mockClock.advance(by: 1.399)
        XCTAssertEqual(statusText(vc), .capturedFront)

        // When the acknowledgement ends after 1.4 seconds
        mockClock.advance(by: 0.001)

        // Then the instruction for the right side is in the center for one second
        XCTAssertEqual(statusText(vc), .lookRight)
        mockClock.advance(by: 0.999)
        XCTAssertTrue(showsTurnArrow(in: vc.selfieCaptureView))
        mockClock.advance(by: 0.001)
        XCTAssertFalse(showsTurnArrow(in: vc.selfieCaptureView))
        XCTAssertEqual(statusText(vc), .lookRightBottom)

        // When the user turns and the hold window of one second is open
        scan(vc, yaw: 20, score: 0.7)
        scan(vc, yaw: 20, score: 0.9)
        scan(vc, yaw: 20, score: 0.8)
        mockClock.advance(by: 0.999)
        XCTAssertEqual(statusText(vc), .holdStill)
        XCTAssertNil(scanningState(vc)?.rightSide)

        // Then the best frame is accepted when the window ends
        mockClock.advance(by: 0.001)
        XCTAssertEqual(statusText(vc), .capturedRight)
        XCTAssertEqual(scanningState(vc)?.rightSide?.scannerOutput.faceScore, 0.9)

        // ...and the left side starts after an acknowledgement of 1.5 seconds
        mockClock.advance(by: 1.499)
        XCTAssertEqual(statusText(vc), .capturedRight)
        mockClock.advance(by: 0.001)
        XCTAssertEqual(statusText(vc), .lookLeft)
    }

    func testSidePoseFallbackAcceptsLatestFrame() {
        // Given a scan that asks for the right side
        let vc = makeViewController(enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)
        // `autocapture_timeout` in mock API response is not longer than the fallback, so stop it
        vc.imageScanningSession.stopTimeoutTimer()

        // When the user does not turn enough for 8 seconds
        scan(vc, yaw: 5, score: 0.9)
        scan(vc, yaw: 5, score: 0.8)
        mockClock.advance(by: 7.999)
        XCTAssertNil(scanningState(vc)?.rightSide)
        mockClock.advance(by: 0.001)

        // Then the latest frame is accepted
        XCTAssertEqual(scanningState(vc)?.rightSide?.scannerOutput.faceScore, 0.8)
    }

    func testResetCancelsPendingSidePose() {
        // Given accepted front samples, just before the scan asks for the right side
        let vc = makeViewController(enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)

        // When
        vc.reset()
        mockClock.advance(by: 1.4)

        // Then the new scan stays at the front
        XCTAssertEqual(vc.imageScanningSession.state, .scanning(.empty, .initialValue()))
    }

    func test2DSelfie() throws {
        let vc = makeViewController()
        startScanning(vc)

        for score: Float in [0.1, 0.5, 0.9, 0.4, 0.3, 0.2, 0.6] {
            scan(vc, yaw: 0, score: score)
            XCTAssertEqual(videoPreview(vc)?.highlight, .front)
        }
        XCTAssertTrue(mockSelfieUploader.uploads.isEmpty)
        scan(vc, yaw: 0, score: 0.7)

        let upload = try XCTUnwrap(mockSelfieUploader.uploads.first)
        XCTAssertEqual(mockSelfieUploader.uploads.count, 1)
        XCTAssertEqual(upload.toArray.map(\.scannerOutput.faceScore), [0.1, 0.9, 0.7])
        XCTAssertEqual(vc.imageScanningSession.state, .saving(.empty, upload))
        XCTAssertEqual(mockFeedbackGenerator.acceptedCaptureCount, 1)
    }

    func test3DSelfie() throws {
        // Given front samples and the right side
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        XCTAssertEqual(videoPreview(vc)?.highlight, .front)
        mockClock.advance(by: 1.4)
        scan(vc, yaw: 20, score: 0.7)
        mockClock.advance(by: 2.5)
        XCTAssertEqual(scanningState(vc)?.phase, .left)

        // When the left side is accepted
        scan(vc, yaw: -20, score: 0.8)
        mockClock.advance(by: 1)

        // Then the upload starts when its acknowledgement ends
        mockClock.advance(by: 1.499)
        XCTAssertTrue(mockSelfieUploader.uploads.isEmpty)
        XCTAssertEqual(statusText(vc), .capturedLeft)
        mockClock.advance(by: 0.001)
        let upload = try XCTUnwrap(mockSelfieUploader.uploads.first)
        XCTAssertEqual(upload.toArray.map(\.capturePose), [.front, .front, .front, .left, .right])
        XCTAssertEqual(upload.leftSide?.scannerOutput.faceScore, 0.8)
        XCTAssertEqual(upload.rightSide?.scannerOutput.faceScore, 0.7)
        XCTAssertEqual(vc.imageScanningSession.state, .saving(.empty, upload))
        XCTAssertEqual(mockFeedbackGenerator.acceptedCaptureCount, 3)
    }

    func testSidesFollowOrderOfAPI() throws {
        let apiConfig = try makeAPIConfig(poseSequence: ["left", "front", "unknown", "right"])
        let vc = makeViewController(apiConfig: apiConfig, enable3DFaceCapture: true)
        startScanning(vc)

        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)
        XCTAssertEqual(scanningState(vc)?.phase, .left)
        scan(vc, yaw: -20)
        mockClock.advance(by: 2.5)
        XCTAssertEqual(scanningState(vc)?.phase, .right)
    }

    func testAPICanAskForOneSide() throws {
        let vc = makeViewController(apiConfig: try makeAPIConfig(poseSequence: ["left"]), enable3DFaceCapture: true)
        startScanning(vc)

        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)
        scan(vc, yaw: -20)
        mockClock.advance(by: 2.5)

        XCTAssertEqual(mockSelfieUploader.uploads.map { $0.toArray.map(\.capturePose) }, [[.front, .front, .front, .left]])
    }

    func testFramesDuringAcknowledgementAreIgnored() throws {
        // Given
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        XCTAssertFalse(vc.imageScanningSessionShouldScanCameraOutput(vc.imageScanningSession))
        let state = vc.imageScanningSession.state

        // When a frame arrives that was already in the scanner
        scan(vc, yaw: 0)

        // Then
        XCTAssertEqual(vc.imageScanningSession.state, state)
        XCTAssertEqual(mockFeedbackGenerator.acceptedCaptureCount, 1)
    }

    func testMarksFollowHeadToSide() throws {
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)

        // The right side needs more than 15 degrees
        for (yaw, progress) in [(7.5, 0.5), (-20, 0), (15, 1)] as [(Float, CGFloat)] {
            scan(vc, yaw: yaw)
            XCTAssertEqual(videoPreview(vc)?.progress, progress)
            XCTAssertEqual(statusText(vc), .lookRight)
        }
        scan(vc, yaw: 16)
        XCTAssertEqual(statusText(vc), .holdStill)
    }

    func testHoldWindowOnlyCountsValidFramesOfSide() throws {
        // Given an open hold window, which stops the timeout
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, true)
        scan(vc, yaw: 20, score: 0.5)
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)

        // When the better frames are not usable
        scan(vc, yaw: 0, score: 0.8)
        scan(vc, yaw: 20, score: 0.9, isValid: false)
        XCTAssertEqual(videoPreview(vc)?.progress, 1)
        mockClock.advance(by: 1)

        // Then
        XCTAssertEqual(scanningState(vc)?.rightSide?.scannerOutput.faceScore, 0.5)

        // ...and the next side gets its own timeout
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        mockClock.advance(by: 1.5)
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, true)
    }

    func testFallbackAcceptsNextFrameIfThereWasNone() throws {
        // Given no valid frame for 8 seconds
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)
        mockClock.advance(by: 1.4)
        scan(vc, yaw: 0, isValid: false)
        mockClock.advance(by: 8)
        XCTAssertNil(scanningState(vc)?.rightSide)

        // When
        scan(vc, yaw: 0, score: 0.6)

        // Then
        XCTAssertEqual(scanningState(vc)?.rightSide?.scannerOutput.faceScore, 0.6)
        XCTAssertEqual(statusText(vc), .capturedRight)
    }

    func testMoveCloserNeedsThreeFramesInARow() {
        let vc = makeViewController()
        startScanning(vc)

        for issue: FaceScannerOutput.ValidationIssue in [.tooFar, .tooFar, .motionBlur, .tooFar, .tooFar] {
            scan(vc, yaw: 0, isValid: false, validationIssue: issue)
            XCTAssertEqual(statusText(vc), .placeFace)
        }
        scan(vc, yaw: 0, isValid: false, validationIssue: .tooFar)
        XCTAssertEqual(statusText(vc), .moveCloser)

        vc.reset()
        XCTAssertEqual(statusText(vc), .placeFace)
    }

    func testBackgroundDuringAcknowledgementStartsNewScan() throws {
        // Given accepted front samples
        let vc = makeViewController(apiConfig: try makeAPIConfig(), enable3DFaceCapture: true)
        startScanning(vc)
        scanFrontSamples(vc)

        // When the app goes to the background
        vc.imageScanningSession.appDidEnterBackground()
        mockCameraSession.respondToStopSession()
        wait(for: [mockCameraSession.stopSessionCompletionExp], timeout: 1)

        // Then nothing waits any more
        XCTAssertTrue(vc.imageScanningSessionShouldScanCameraOutput(vc.imageScanningSession))
        mockClock.advance(by: 1.4)
        XCTAssertEqual(scanningState(vc)?.phase, .front)

        // ...and the user starts from the beginning after the return to the app
        vc.imageScanningSession.appDidEnterForeground()
        XCTAssertEqual(vc.imageScanningSession.state, .scanning(.empty, .initialValue()))
        XCTAssertEqual(statusText(vc), .placeFace)
    }

    func testAutoCaptureStatesDoNotShowBottomButton() {
        XCTAssertTrue(
            makeViewController(initialState: .initial).buttonViewModels.isEmpty
        )
        XCTAssertTrue(
            makeViewController(initialState: .scanning(.empty, .initialValue())).buttonViewModels.isEmpty
        )
        XCTAssertTrue(
            makeViewController(
                initialState: .saving(.empty, makeFaceCaptureData())
            ).buttonViewModels.isEmpty
        )
    }
}

private extension SelfieCaptureViewControllerTest {
    func startScanning(_ vc: SelfieCaptureViewController) {
        vc.imageScanningSession.startScanning()
        mockCameraSession.respondToStartSession()
        wait(for: [mockCameraSession.startSessionCompletionExp], timeout: 1)
    }

    func scanFrontSamples(_ vc: SelfieCaptureViewController) {
        for _ in 0..<vc.apiConfig.numSamples {
            mockClock.advance(by: 0.25)
            scan(vc, yaw: 0)
        }
    }

    func scan(
        _ vc: SelfieCaptureViewController,
        yaw: Float,
        score: Float = 0.9,
        isValid: Bool = true,
        validationIssue: FaceScannerOutput.ValidationIssue? = nil
    ) {
        vc.imageScanningSessionDidScanImage(
            vc.imageScanningSession,
            image: CapturedImageMock.frontDriversLicense.image.cgImage!,
            scannerOutput: makeScannerOutput(
                score: score,
                facePose: .init(yaw: yaw, pitch: 0, roll: 0),
                isValid: isValid,
                validationIssue: validationIssue
            ),
            exifMetadata: nil,
            expectedClassification: .empty
        )
    }

    func scanningState(_ vc: SelfieCaptureViewController) -> FaceCaptureScanningState? {
        guard case .scanning(_, let scanningState) = vc.imageScanningSession.state else {
            return nil
        }
        return scanningState
    }

    func statusText(_ vc: SelfieCaptureViewController) -> SelfieScanningView.ViewModel.StatusText? {
        return videoPreview(vc)?.statusText
    }

    func videoPreview(_ vc: SelfieCaptureViewController) -> (
        statusText: SelfieScanningView.ViewModel.StatusText?,
        highlight: SelfieScanningView.ViewModel.CaptureGuideHighlight,
        progress: CGFloat
    )? {
        guard case .scan(let viewModel) = vc.selfieCaptureViewModel,
            case .videoPreview(_, _, let statusText, let highlight, _, _, let progress) = viewModel.state
        else {
            return nil
        }
        return (statusText, highlight, progress)
    }

    /// Reads the view, because `statusText` calculates the text again instead of what is on screen.
    func showsTurnArrow(in view: UIView) -> Bool {
        let arrow = SelfieScanningView.ViewModel.StatusText.lookRight.turnPromptArrowText
        return !view.isHidden
            && ((view as? UILabel)?.text == arrow || view.subviews.contains(where: showsTurnArrow))
    }

    func makeViewController(
        initialState: SelfieCaptureViewController.State = .initial,
        apiConfig: StripeAPI.VerificationPageStaticContentSelfiePage = SelfieCaptureViewControllerTest.mockVerificationPage.selfie!,
        enable3DFaceCapture: Bool = false
    ) -> SelfieCaptureViewController {
        return SelfieCaptureViewController(
            initialState: initialState,
            apiConfig: apiConfig,
            enable3DFaceCapture: enable3DFaceCapture,
            sheetController: mockSheetController,
            cameraSession: mockCameraSession,
            selfieUploader: mockSelfieUploader,
            anyFaceScanner: .init(mockFaceScanner),
            captureAcceptanceFeedbackGenerator: mockFeedbackGenerator,
            concurrencyManager: mockConcurrencyManager,
            cameraPermissionsManager: mockCameraPermissionsManager,
            appSettingsHelper: mockAppSettingsHelper,
            clock: mockClock
        )
    }

    /// Needs only 3 front samples, and has a timeout that is longer than the fallback of a side.
    func makeAPIConfig(
        poseSequence: [String]? = nil
    ) throws -> StripeAPI.VerificationPageStaticContentSelfiePage {
        let page = try XCTUnwrap(JSONSerialization.jsonObject(with: VerificationPageMock.response200.data()) as? [String: Any])
        var selfie = try XCTUnwrap(page["selfie"] as? [String: Any])
        selfie["num_samples"] = 3
        selfie["autocapture_timeout"] = 20000
        selfie["pose_sequence"] = poseSequence
        return try StripeJSONDecoder().decode(
            StripeAPI.VerificationPageStaticContentSelfiePage.self,
            from: JSONSerialization.data(withJSONObject: selfie)
        )
    }

    func makeScannerOutput(
        score: Float,
        facePose: FacePose? = nil,
        isValid: Bool = true,
        validationIssue: FaceScannerOutput.ValidationIssue? = nil
    ) -> FaceScannerOutput {
        return .init(
            faceDetectorOutput: .init(
                predictions: [
                    .init(
                        rect: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4),
                        score: score
                    ),
                ]
            ),
            cameraProperties: nil,
            motionBlurResult: nil,
            facePose: facePose,
            validationIssue: validationIssue,
            isValid: isValid
        )
    }

    func makeFaceCaptureData() -> FaceCaptureData {
        let image = CapturedImageMock.frontDriversLicense.image.cgImage!
        let samples: [FaceScannerInputOutput] = [0.7, 0.8, 0.9].map { score in
            FaceScannerInputOutput(
                image: image,
                scannerOutput: makeScannerOutput(score: score),
                cameraExifMetadata: nil
            )
        }
        return FaceCaptureData(samples: samples)!
    }
}

final class SelfieCaptureFeedbackGeneratorMock: SelfieCaptureFeedbackGeneratorProtocol {
    private(set) var acceptedCaptureCount = 0

    func notifyCaptureAccepted() {
        acceptedCaptureCount += 1
    }
}

private final class SelfieUploaderMock: SelfieUploaderProtocol {
    var uploadFuture: Future<SelfieUploader.FileData>?
    private(set) var uploads: [FaceCaptureData] = []

    func uploadImages(_ capturedImages: FaceCaptureData) {
        uploads.append(capturedImages)
    }

    func reset() {
        uploadFuture = nil
    }
}
