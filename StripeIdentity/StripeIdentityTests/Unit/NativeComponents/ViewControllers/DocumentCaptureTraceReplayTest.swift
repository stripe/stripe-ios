//
//  DocumentCaptureTraceReplayTest.swift
//  StripeIdentityTests
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

@testable @_spi(InternalOnlyAPI) import StripeCameraCore
@testable import StripeIdentity

/// Replays timed detector values through the real document auto-capture logic on a fake clock.
/// A trace holds only numbers, so it contains no image or personal data.
final class DocumentCaptureTraceReplayTest: XCTestCase {

    // MARK: - Trace

    struct Frame {
        /// Seconds since scanning started.
        let time: TimeInterval
        /// `nil` when the ID detector found no document.
        let detection: Detection?
    }

    struct Detection {
        var classification: IDDetectorOutput.Classification = .idCardFront
        var score: Float = 0.9
        var bounds = CGRect(x: 0.1, y: 0.33, width: 0.8, height: 0.33)
        /// Laplacian variance of the document crop. Higher is sharper.
        var blurVariance: Float = 100
        var hasBarcode = false
    }

    enum Outcome: Equatable {
        /// `frame` is the index of the uploaded frame; `time` is when auto-capture picked it.
        case captured(frame: Int, time: TimeInterval)
        case timedOut(time: TimeInterval)
        case stillScanning
    }

    /// Frames every 0.1s from `start` up to, but not including, `end`.
    func frames(
        from start: TimeInterval,
        to end: TimeInterval,
        _ detection: (TimeInterval) -> Detection?
    ) -> [Frame] {
        return (0..<Int(((end - start) * 10).rounded())).map { index in
            let time = start + Double(index) / 10
            return Frame(time: time, detection: detection(time))
        }
    }

    /// Moves the card on every other frame. The box IOU between frames is 0.88,
    /// below the 0.95 `motion_blur_min_iou` in the mock VerificationPage.
    func shaking(_ detection: Detection = Detection(), at time: TimeInterval) -> Detection {
        var detection = detection
        if !Int((time * 10).rounded()).isMultiple(of: 2) {
            detection.bounds.origin.x += 0.05
        }
        return detection
    }

    // MARK: - Scenarios

    func testSteadyCardUploadsBestFrameWhenWindowEnds() throws {
        // Motion settles at 0.5s, which opens the 1s best-frame window. The score peaks at 1.0s.
        let trace = frames(from: 0, to: 3) { time in
            Detection(score: 0.9 - Float(abs(time - 1)) * 0.1)
        }
        XCTAssertEqual(try replay(trace, side: .front), .captured(frame: 10, time: 1.5))
    }

    func testShakingCardCapturesOnlyAfterHoldingStill() throws {
        let trace =
            frames(from: 0, to: 1) { shaking(at: $0) }
            + frames(from: 1, to: 4) { _ in Detection() }
        XCTAssertEqual(try replay(trace, side: .front), .captured(frame: 15, time: 2.5))
    }

    func testLosingDocumentRestartsTimeout() throws {
        let trace =
            frames(from: 0, to: 5) { shaking(at: $0) }
            + frames(from: 5, to: 20) { _ in nil }
        XCTAssertEqual(try replay(trace, side: .front), .timedOut(time: 15))
    }

    func testBlurryCardTimesOut() throws {
        let trace = frames(from: 0, to: 11) { _ in Detection(blurVariance: 10) }
        XCTAssertEqual(try replay(trace, side: .front, blurThreshold: 50), .timedOut(time: 10))
    }

    func testReadableBarcodeCapturesMovingCardBack() throws {
        // A different score on each frame keeps the uploaded frame index unambiguous.
        let trace = frames(from: 0, to: 2) { time in
            shaking(
                Detection(classification: .idCardBack, score: 0.9 - Float(time) * 0.01, hasBarcode: true),
                at: time
            )
        }
        XCTAssertEqual(try replay(trace, side: .back), .captured(frame: 0, time: 1))
    }

    // MARK: - Replay

    /// Feeds `trace` to `DocumentCaptureViewController` and returns its first decision.
    /// Detector outputs go through the production motion blur and blur threshold logic.
    func replay(
        _ trace: [Frame],
        side: DocumentSide,
        blurThreshold: Float? = nil
    ) throws -> Outcome {
        var currentTime: TimeInterval = 0
        let timeProvider = { Date(timeIntervalSinceReferenceDate: currentTime) }

        let verificationPage = try VerificationPageMock.response200.make()
        let apiConfig = verificationPage.documentCapture
        let configuration = DocumentScanner.Configuration(from: apiConfig)
        let motionBlurDetector = MotionBlurDetector(
            minIOU: configuration.motionBlurMinIOU,
            minTime: configuration.motionBlurMinDuration,
            timeProvider: timeProvider
        )
        let blurDetector = LaplacianBlurDetector(
            blurThreshold: blurThreshold ?? configuration.blurThreshold
        )
        let image = try XCTUnwrap(CapturedImageMock.frontDriversLicense.image.cgImage)
        let sheetController = VerificationSheetControllerMock()
        let documentUploader = DocumentUploaderMock()
        let vc = DocumentCaptureViewController(
            apiConfig: apiConfig,
            initialState: .scanning(side, nil),
            sheetController: sheetController,
            cameraSession: MockTestCameraSession(),
            cameraPermissionsManager: MockCameraPermissionsManager(),
            documentUploader: documentUploader,
            anyDocumentScanner: .init(DocumentScannerMock()),
            concurrencyManager: ImageScanningConcurrencyManagerMock(),
            appSettingsHelper: MockAppSettingsHelper(),
            avaialableIDTypes: verificationPage.documentSelect.idDocumentTypeAllowlistKeys,
            bestFramePicker: BestFramePicker(timeProvider: timeProvider)
        )
        let session = vc.imageScanningSession

        // The session schedules a real timer. It cannot fire while this loop runs on the main
        // thread, so the loop fires it when the fake clock reaches its deadline.
        session.startTimeoutTimer(expectedClassification: side)
        defer { session.stopTimeoutTimer() }
        var timer = session.timeoutTimer
        var deadline = session.autocaptureTimeout
        var outputs: [DocumentScannerOutput?] = []

        for frame in trace {
            currentTime = frame.time
            if let timer, timer.isValid, currentTime >= deadline {
                timer.fire()
                XCTAssertEqual(session.state, .timeout(side))
                return .timedOut(time: deadline)
            }

            // Mirrors `DocumentScanner.scanImage` without the detectors that read pixels.
            // Camera properties are not replayed, and production only looks for a barcode on card backs.
            let output = frame.detection.map { detection in
                DocumentScannerOutput.legacy(
                    IDDetectorOutput(
                        classification: detection.classification,
                        documentBounds: detection.bounds,
                        allClassificationScores: [detection.classification: detection.score]
                    ),
                    detection.hasBarcode
                        ? BarcodeDetectorOutput(
                            hasBarcode: true,
                            isTimedOut: false,
                            symbology: .pdf417,
                            timeTryingToFindBarcode: 0
                        )
                        : nil,
                    motionBlurDetector.determineMotionBlur(documentBounds: detection.bounds),
                    nil,
                    blurDetector.output(variance: detection.blurVariance)
                )
            }
            outputs.append(output)
            vc.imageScanningSessionDidScanImage(
                session,
                image: image,
                scannerOutput: output,
                exifMetadata: nil,
                expectedClassification: side
            )

            if case .scanned = session.state {
                let uploadedFrame = outputs.firstIndex(of: documentUploader.uploadedDocumentScannerOutput)
                return .captured(frame: uploadedFrame ?? -1, time: currentTime)
            }
            // The view controller restarts the timer when a matching document leaves the frame.
            if session.timeoutTimer !== timer {
                timer = session.timeoutTimer
                deadline = currentTime + session.autocaptureTimeout
            }
        }
        return .stillScanning
    }
}
