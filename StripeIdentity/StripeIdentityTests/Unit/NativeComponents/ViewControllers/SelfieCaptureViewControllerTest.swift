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
    private var mockSelfieUploader: SelfieUploaderProtocol!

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
        mockSelfieUploader = SelfieUploaderMock()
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

    func scan(_ vc: SelfieCaptureViewController, yaw: Float, score: Float = 0.9) {
        vc.imageScanningSessionDidScanImage(
            vc.imageScanningSession,
            image: CapturedImageMock.frontDriversLicense.image.cgImage!,
            scannerOutput: makeScannerOutput(score: score, facePose: .init(yaw: yaw, pitch: 0, roll: 0)),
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
        guard case .scan(let viewModel) = vc.selfieCaptureViewModel,
            case .videoPreview(_, _, let statusText, _, _, _, _) = viewModel.state
        else {
            return nil
        }
        return statusText
    }

    /// Reads the view, because `statusText` calculates the text again instead of what is on screen.
    func showsTurnArrow(in view: UIView) -> Bool {
        let arrow = SelfieScanningView.ViewModel.StatusText.lookRight.turnPromptArrowText
        return !view.isHidden
            && ((view as? UILabel)?.text == arrow || view.subviews.contains(where: showsTurnArrow))
    }

    func makeViewController(
        initialState: SelfieCaptureViewController.State = .initial,
        enable3DFaceCapture: Bool = false
    ) -> SelfieCaptureViewController {
        return SelfieCaptureViewController(
            initialState: initialState,
            apiConfig: Self.mockVerificationPage.selfie!,
            enable3DFaceCapture: enable3DFaceCapture,
            sheetController: mockSheetController,
            cameraSession: mockCameraSession,
            selfieUploader: mockSelfieUploader,
            anyFaceScanner: .init(mockFaceScanner),
            captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorMock(),
            concurrencyManager: mockConcurrencyManager,
            cameraPermissionsManager: mockCameraPermissionsManager,
            appSettingsHelper: mockAppSettingsHelper,
            clock: mockClock
        )
    }

    func makeScannerOutput(score: Float, facePose: FacePose? = nil) -> FaceScannerOutput {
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
            isValid: true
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

private final class SelfieCaptureFeedbackGeneratorMock: SelfieCaptureFeedbackGeneratorProtocol {
    func notifyCaptureAccepted() {
        // no-op
    }
}

private final class SelfieUploaderMock: SelfieUploaderProtocol {
    var uploadFuture: Future<SelfieUploader.FileData>?

    func uploadImages(_ capturedImages: FaceCaptureData) {
        // no-op
    }

    func reset() {
        uploadFuture = nil
    }
}
