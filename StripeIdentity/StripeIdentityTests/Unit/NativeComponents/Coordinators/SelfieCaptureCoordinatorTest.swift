//
//  SelfieCaptureCoordinatorTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCameraCore

@testable import StripeIdentity

/// Runs the rules of the selfie without a screen. `SelfieCaptureViewControllerTest` tests them together with the screen.
final class SelfieCaptureCoordinatorTest: XCTestCase {
    private let mockClock = ImageScanningClockMock()
    private let delegate = DelegateSpy()

    func testFrontIsCompleteAfterLastSample() throws {
        let coordinator = try makeCoordinator(enable3DFaceCapture: false, phase: .front)

        for _ in 0..<7 {
            scan(coordinator, yaw: 0)
        }
        XCTAssertTrue(delegate.captures.isEmpty)
        scan(coordinator, yaw: 0)

        XCTAssertEqual(delegate.captures.map(\.numSamples), [8])
    }

    func testBestFrameOfHoldWindowIsAccepted() throws {
        // Given a scan that asks for the right side
        let coordinator = try makeCoordinator(enable3DFaceCapture: true, phase: .right)

        // When the head is turned far enough for one second
        for score: Float in [0.7, 0.9, 0.8] {
            scan(coordinator, yaw: 20, score: score)
        }
        mockClock.advance(by: 1)

        // Then
        guard case .scanning(_, let scanningState) = coordinator.imageScanningSession.state else {
            return XCTFail("Expected a scan")
        }
        XCTAssertEqual(scanningState.rightSide?.scannerOutput.faceScore, 0.9)
        XCTAssertEqual(coordinator.statusText(for: scanningState), .capturedRight)
    }
}

private extension SelfieCaptureCoordinatorTest {
    func makeCoordinator(
        enable3DFaceCapture: Bool,
        phase: FaceCaptureScanningState.Phase
    ) throws -> SelfieCaptureCoordinator {
        let session = SelfieCaptureCoordinator.SelfieImageScanningSession(
            initialState: .scanning(.empty, .init(phase: phase)),
            initialCameraPosition: .front,
            autocaptureTimeout: { _ in 8 },
            cameraSession: MockTestCameraSession(),
            scanner: .init(FaceScannerMock()),
            concurrencyManager: ImageScanningConcurrencyManagerMock(),
            cameraPermissionsManager: MockCameraPermissionsManager(),
            appSettingsHelper: MockAppSettingsHelper(),
            clock: mockClock
        )
        let coordinator = SelfieCaptureCoordinator(
            apiConfig: try XCTUnwrap(VerificationPageMock.response200.make().selfie),
            enable3DFaceCapture: enable3DFaceCapture,
            imageScanningSession: session,
            captureAcceptanceFeedbackGenerator: SelfieCaptureFeedbackGeneratorMock()
        )
        coordinator.delegate = delegate
        return coordinator
    }

    func scan(
        _ coordinator: SelfieCaptureCoordinator,
        yaw: Float,
        score: Float = 0.9
    ) {
        coordinator.imageScanningSessionDidScanImage(
            coordinator.imageScanningSession,
            image: CapturedImageMock.frontDriversLicense.image.cgImage!,
            scannerOutput: .init(
                faceDetectorOutput: .init(predictions: [.init(rect: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4), score: score)]),
                cameraProperties: nil,
                motionBlurResult: nil,
                facePose: .init(yaw: yaw, pitch: 0, roll: 0),
                isValid: true
            ),
            exifMetadata: nil
        )
    }
}

private final class DelegateSpy: SelfieCaptureCoordinatorDelegate {
    private(set) var captures: [FaceCaptureData] = []

    func selfieCaptureCoordinatorDidUpdate(_ coordinator: SelfieCaptureCoordinator) {}

    func selfieCaptureCoordinator(_ coordinator: SelfieCaptureCoordinator, didCapture faceCaptureData: FaceCaptureData) {
        captures.append(faceCaptureData)
    }
}
