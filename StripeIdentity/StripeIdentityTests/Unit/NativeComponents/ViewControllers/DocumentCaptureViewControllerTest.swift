//
//  DocumentCaptureViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 11/11/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import AVKit
import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

@testable@_spi(InternalOnlyAPI) import StripeCameraCore
@testable import StripeIdentity

final class DocumentCaptureViewControllerTest: XCTestCase {

    let mockCameraSession = MockTestCameraSession()

    static var mockVerificationPage: StripeAPI.VerificationPage!
    var mockFlowController: VerificationSheetFlowControllerMock!
    var mockSheetController: VerificationSheetControllerMock!
    var mockDocumentUploader: DocumentUploaderMock!
    var mockDocumentScanner: ImageScannerMock<DocumentScannerOutput?>!
    var mockAnalyticsClient: MockAnalyticsClientV2!
    let mockConcurrencyManager = ImageScanningConcurrencyManagerMock()
    let mockCameraPermissionsManager = MockCameraPermissionsManager()
    let mockAppSettingsHelper = MockAppSettingsHelper()
    var imageScanningSessionDelegateSpy: DocumentCaptureViewControllerImageScanningSessionDelegateSpy?

    let mockVideoOutput = AVCaptureVideoDataOutput()
    lazy var mockCaptureConnection = AVCaptureConnection(inputPorts: [], output: mockVideoOutput)

    static var mockSampleBuffer: CMSampleBuffer!

    let mockError = NSError(domain: "mock_error", code: 100, userInfo: nil)

    override static func setUp() {
        super.setUp()
        mockSampleBuffer = CapturedImageMock.frontDriversLicense.image.convertToSampleBuffer()
        guard let mockVerificationPage = try? VerificationPageMock.response200.make() else {
            return XCTFail("Could not load VerificationPageMock")
        }
        self.mockVerificationPage = mockVerificationPage
    }

    override func setUp() {
        super.setUp()
        mockFlowController = .init()
        mockDocumentUploader = .init()
        mockAnalyticsClient = .init()
        mockSheetController = .init(
            flowController: mockFlowController,
            analyticsClient: IdentityAnalyticsClient(
                verificationSessionId: "",
                analyticsClient: mockAnalyticsClient
            )
        )
        mockDocumentScanner = .init()
    }

    func testInitialState() {
        let vc = makeViewController(documentType: .idCard)
        verify(
            vc,
            expectedState: .initial,
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testTransitionFromInitialCardFront() async {
        let vc = makeViewController(state: .initial)
        // Mock that view appeared
        vc.viewWillAppear(false)
        // Verify camera access requested
        await grantCameraAccess()
        // Verify camera configured
        await waitForCameraSessionToConfigure(setupResult: .success)
        // Verify camera session started
        await waitForCameraSessionToStart()
        // Verify state is scanning
        verify(
            vc,
            expectedState: .scanning(.front, nil),
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testTransitionFromScanningCardFrontLegacy() async {
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        let mockDocumentScannerOutput = makeDocumentScannerOutputLegacy(with: .idCardFront)
        // Mock timer so we can verify it was invalidated
        mockTimeoutTimer(vc)
        mockCameraFrameCaptured(vc)
        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: mockDocumentScannerOutput)
        verify(
            vc,
            expectedState: .scanned(.front, UIImage()),
            expectedButtonState: .enabled
        )
        // Verify timeout timer was invalidated
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)
        // Verify image started uploading
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .autoCapture)
        XCTAssertEqual(
            mockDocumentUploader.uploadedDocumentScannerOutput,
            mockDocumentScannerOutput
        )
    }

    @MainActor
    func testTransitionFromScanningCardFrontLegacyPicksBestFrameWithinBestFrameWindow() async {
        let vc = DocumentCaptureViewController(
            apiConfig: DocumentCaptureViewControllerTest.mockVerificationPage.documentCapture,
            initialState: .scanning(.front, nil),
            sheetController: mockSheetController,
            cameraSession: mockCameraSession,
            cameraPermissionsManager: mockCameraPermissionsManager,
            documentUploader: mockDocumentUploader,
            anyDocumentScanner: .init(mockDocumentScanner),
            concurrencyManager: mockConcurrencyManager,
            appSettingsHelper: mockAppSettingsHelper,
            avaialableIDTypes: DocumentCaptureViewControllerTest.mockVerificationPage.documentSelect.idDocumentTypeAllowlistKeys,
            bestFramePicker: .init(window: 1.0)
        )

        func makeOutput(frontScore: Float) -> DocumentScannerOutput {
            return makeDocumentScannerOutputLegacyWithIddetectorOutput(
                .init(
                    classification: .idCardFront,
                    documentBounds: CGRect(x: 0.1, y: 0.33, width: 0.8, height: 0.33),
                    allClassificationScores: [
                        .idCardFront: frontScore
                    ]
                )
            )
        }

        let outputs = [
            makeOutput(frontScore: 0.3),
            makeOutput(frontScore: 0.6),
            makeOutput(frontScore: 0.4),
            makeOutput(frontScore: 0.9),
            makeOutput(frontScore: 0.5),
        ]
        let expectedBestOutput = outputs[3]

        for output in outputs {
            mockCameraFrameCaptured(vc)
            mockConcurrencyManager.respondToScan(output: output)
        }

        let windowExp = expectation(description: "Best frame window expired")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            windowExp.fulfill()
        }
        await fulfillment(of: [windowExp], timeout: 2)

        // Next frame triggers the pick + upload. Use a lower score so it doesn't replace the best.
        mockCameraFrameCaptured(vc)
        mockConcurrencyManager.respondToScan(output: makeOutput(frontScore: 0.1))

        verify(
            vc,
            expectedState: .scanned(.front, UIImage()),
            expectedButtonState: .enabled
        )
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .autoCapture)
        XCTAssertEqual(mockDocumentUploader.uploadedDocumentScannerOutput, expectedBestOutput)
    }

    @MainActor
    func testTransitionFromScannedCardFront() async {
        let vc = makeViewController(
            state: .scanned(.front, UIImage())
        )
        let saveExp = expectation(description: "Saved document front")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            saveExp.fulfill()
        }
        vc.buttonViewModels.first!.didTap()
        // Verify state is scanning
        verify(
            vc,
            expectedState: .saving(.back, UIImage()),
            expectedButtonState: .loading
        )
        await fulfillment(of: [saveExp], timeout: 1)
        // Verify decide back
        XCTAssertTrue(mockSheetController.didSaveDocumentFrontAndDecideBack)
    }

    @MainActor
    func testTransitionFromTimeoutCardFront() async {
        let vc = makeViewController(state: .timeout(.front))
        vc.buttonViewModels.last!.didTap()
        // Verify camera session started
        await waitForCameraSessionToStart()
        verify(
            vc,
            expectedState: .scanning(.front, nil),
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testTransitionFromScanningCardBack() async {
        let vc = makeViewController(
            state: .scanning(.back, nil)
        )
        let mockDocumentScannerOutput = makeDocumentScannerOutputLegacy(with: .idCardBack)
        // Mock timer so we can verify it was invalidated
        mockTimeoutTimer(vc)
        mockCameraFrameCaptured(vc)
        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: mockDocumentScannerOutput)
        verify(
            vc,
            expectedState: .scanned(.back, UIImage()),
            expectedButtonState: .enabled
        )
        // Verify timeout timer was invalidated
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)
        // Verify image started uploading
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .back)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .autoCapture)
        XCTAssertEqual(
            mockDocumentUploader.uploadedDocumentScannerOutput,
            mockDocumentScannerOutput
        )
    }

    @MainActor
    func testTransitionFromScannedCardBack() async {
        let vc = makeViewController(
            state: .scanned(.back, UIImage())
        )
        let saveExp = expectation(description: "Saved document back")
        mockSheetController.saveDocumentBackAndTransitionCallback = {
            saveExp.fulfill()
        }
        vc.buttonViewModels.first!.didTap()
        verify(
            vc,
            expectedState: .saving(.back, UIImage()),
            expectedButtonState: .loading
        )
        await fulfillment(of: [saveExp], timeout: 1)
        // Verify save back and transition
        XCTAssertTrue(mockSheetController.didSaveDocumentBackAndTransition)
    }

    @MainActor
    func testTransitionFromTimeoutCardBack() async {
        let vc = makeViewController(state: .timeout(.back))
        vc.buttonViewModels.last!.didTap()
        await waitForCameraSessionToStart()
        verify(
            vc,
            expectedState: .scanning(.back, nil),
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testTransitionFromInitialPassport() async {
        let vc = makeViewController(state: .initial)
        vc.buttonViewModels.first!.didTap()
        // Mock that view appeared
        vc.viewWillAppear(false)
        // Verify camera access requested
        await grantCameraAccess()
        // Verify camera configured
        await waitForCameraSessionToConfigure(setupResult: .success)
        // Verify camera session started
        await waitForCameraSessionToStart()
        // Verify state is scanning
        verify(
            vc,
            expectedState: .scanning(.front, nil),
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testTransitionFromScanningPassport() async {
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        let mockDocumentScannerOutput = makeDocumentScannerOutputLegacy(with: .passport)
        // Mock timer so we can verify it was invalidated
        mockTimeoutTimer(vc)
        mockCameraFrameCaptured(vc)
        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: mockDocumentScannerOutput)
        verify(
            vc,
            expectedState: .scanned(.front, UIImage()),
            expectedButtonState: .enabled
        )
        // Verify timeout timer was invalidated
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)
        // Verify image started uploading
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .autoCapture)
        XCTAssertEqual(
            mockDocumentUploader.uploadedDocumentScannerOutput,
            mockDocumentScannerOutput
        )
    }

    @MainActor
    func testTransitionFromScannedPassport() async {
        let vc = makeViewController(
            state: .scanned(.front, UIImage())
        )
        let saveExp = expectation(description: "Saved document front")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            saveExp.fulfill()
        }
        vc.buttonViewModels.first!.didTap()
        verify(
            vc,
            expectedState: .saving(.front, UIImage()),
            expectedButtonState: .loading
        )
        await fulfillment(of: [saveExp], timeout: 1)
        // Verify decide back
        XCTAssertTrue(mockSheetController.didSaveDocumentFrontAndDecideBack)
    }

    @MainActor
    func testTransitionFromTimeoutPassport() async {
        let vc = makeViewController(state: .timeout(.front))
        vc.buttonViewModels.last!.didTap()
        await waitForCameraSessionToStart()
        verify(
            vc,
            expectedState: .scanning(.front, nil),
            expectedButtonState: .disabled
        )
    }

    func testResetTimeoutDuringScanning() {
        // Mock that existing sacnningState already found a desired classification
        let vc = makeViewController(
            state: .scanning(
                .front,
                makeDocumentScannerOutputLegacyWithIddetectorOutput(
                    .init(classification: .passport, documentBounds: CGRect(), allClassificationScores: [.invalid: 0])
                )
            )
        )

        // Mock that scanner found non-desired classification
        mockCameraFrameCaptured(vc)
        mockConcurrencyManager.respondToScan(output: nil)

        // verify imageScanningSession.startTimeoutTimer is reset and a new valid timer is set
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, true)
    }

    @MainActor
    func testSaveDataFrontAndTransition() async throws {
        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!

        let mockFrontImage = UIImage()

        // Mock that file has been captured and upload has begun
        let vc = makeViewController(documentType: .drivingLicense)

        let updatedStateExp = expect(
            vc,
            toUpdateTo: .scanning(.back, nil),
            description: "Updated document front state"
        )
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)
        let saveExp = expectation(description: "Saved document front")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            saveExp.fulfill()
        }

        // Request to save data
        vc.saveOrFlipDocument(scannedImage: mockFrontImage, documentSide: .front)
        await fulfillment(of: [saveExp, updatedStateExp], timeout: 1)
        guard case .success = self.mockSheetController.frontUploadedDocumentsResult else {
            return XCTFail("Expected success result")
        }

        // Verify state
        verify(
            vc,
            expectedState: .scanning(.back, nil),
            expectedButtonState: .disabled
        )
    }

    @MainActor
    func testSaveDataFrontInputErrorPreservesDecisionState() async {
        // Given the front save fails with an input error, which already shows the error screen
        let mockFrontImage = UIImage()
        let vc = makeViewController(state: .scanned(.front, mockFrontImage))
        mockSheetController.saveDocumentFrontAndDecideBackError =
            VerificationSheetControllerSaveError.transitionedToInputError
        let saveExp = expectation(description: "Document front save completed")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            saveExp.fulfill()
        }
        let restoredStateExp = expect(
            vc,
            toUpdateTo: .scanned(.front, mockFrontImage),
            description: "Restored document front state"
        )
        restoredStateExp.isInverted = true

        // When the front is saved
        vc.saveOrFlipDocument(scannedImage: mockFrontImage, documentSide: .front)

        // Then the screen keeps deciding the back, so a force-confirm can continue with it
        await fulfillment(of: [saveExp, restoredStateExp], timeout: 0.5)
        XCTAssertTrue(vc.isDecidingBack)
        verify(
            vc,
            expectedState: .saving(.front, mockFrontImage),
            expectedButtonState: .loading
        )
        // ...and when the screen appears after the force-confirm, it scans the back
        vc.viewWillAppear(false)
        guard case .scanning(.back, _) = vc.imageScanningSession.state else {
            return XCTFail("Expected to scan the back, got \(vc.imageScanningSession.state)")
        }
        // ...and a later appearance, such as after Try again, keeps the scanned back
        vc.imageScanningSession.setStateScanned(expectedClassification: .back, capturedData: UIImage())
        vc.viewWillAppear(false)
        guard case .scanned(.back, _) = vc.imageScanningSession.state else {
            return XCTFail("Expected to keep the scanned back, got \(vc.imageScanningSession.state)")
        }
    }

    @MainActor
    func testRetrySaveAfterErrorUploadsFrontAgainThenSaves() async {
        // Given a scanned front
        let vc = makeViewController(state: .scanned(.front, UIImage()))
        let saveExp = expectation(description: "Saved document front again")
        var retriedSidesAtSave: [DocumentSide]?
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            retriedSidesAtSave = self.mockDocumentUploader.retriedSides
            saveExp.fulfill()
        }

        // When the user taps Try again on the error screen
        vc.retrySaveAfterError()

        // Then the screen uploads the failed front images again before it saves the same front
        await fulfillment(of: [saveExp], timeout: 1)
        XCTAssertEqual(retriedSidesAtSave, [.front])
    }

    @MainActor
    func testCanRetryFailedUploadsOnlyWhenAnUploadFailed() {
        // Given a capture screen whose front uploaded
        let vc = makeViewController(state: .scanned(.back, UIImage()))
        mockDocumentUploader.frontUploadStatus = .complete
        XCTAssertFalse(vc.canRetryFailedUploads)

        // When the back upload fails
        mockDocumentUploader.backUploadStatus = .error(mockError)

        // Then the screen can upload the failed images again
        XCTAssertTrue(vc.canRetryFailedUploads)
    }

    @MainActor
    func testCannotRetryFailedUploadsWhenPreparingTheImageFailed() {
        // Given a capture screen
        let vc = makeViewController(state: .scanned(.front, UIImage()))

        // When cropping the front image fails, which fails the same way when uploaded again
        mockDocumentUploader.frontUploadStatus = .error(STPCGImageError.unableToCrop)

        // Then the screen cannot upload the failed images again
        XCTAssertFalse(vc.canRetryFailedUploads)
    }

    @MainActor
    func testSaveDataFrontFailureRestoresScannedState() async {
        // Given a scanned front whose save fails
        let mockFrontImage = UIImage()
        let vc = makeViewController(state: .scanned(.front, mockFrontImage))
        mockSheetController.saveDocumentFrontAndDecideBackError = mockError
        let restoredStateExp = expect(
            vc,
            toUpdateTo: .scanned(.front, mockFrontImage),
            description: "Restored document front state"
        )

        // When the front is saved
        vc.saveOrFlipDocument(scannedImage: mockFrontImage, documentSide: .front)

        // Then the screen returns to the scanned state with the button enabled
        await fulfillment(of: [restoredStateExp], timeout: 1)
        verify(
            vc,
            expectedState: .scanned(.front, mockFrontImage),
            expectedButtonState: .enabled
        )
        // ...and saving the front again starts a new save
        let secondSaveExp = expectation(description: "Saved document front again")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            secondSaveExp.fulfill()
        }
        vc.saveOrFlipDocument(scannedImage: mockFrontImage, documentSide: .front)
        await fulfillment(of: [secondSaveExp], timeout: 1)
    }

    @MainActor
    func testSaveDataBackAndTransition() async throws {
        let backFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentBack)!

        let mockBackImage = UIImage()

        // Mock that file has been captured and upload has begun
        let vc = makeViewController(documentType: .drivingLicense)

        let updatedStateExp = expect(
            vc,
            toUpdateTo: .scanned(.back, mockBackImage),
            description: "Updated document back state"
        )
        mockDocumentUploader.backUploadResultValue = .success(backFileData)
        let saveExp = expectation(description: "Saved document back")
        mockSheetController.saveDocumentBackAndTransitionCallback = {
            saveExp.fulfill()
        }

        // Request to save data
        vc.saveOrFlipDocument(scannedImage: mockBackImage, documentSide: .back)

        await fulfillment(of: [saveExp, updatedStateExp], timeout: 1)
        guard case .success = self.mockSheetController.backUploadedDocumentsResult else {
            return XCTFail("Expected success result")
        }

        // Verify state
        verify(
            vc,
            expectedState: .scanned(.back, mockBackImage),
            expectedButtonState: .enabled
        )
    }

    @MainActor
    func testSaveDataBackFailureRestoresScannedState() async {
        // Given a scanned back whose save fails
        let mockBackImage = UIImage()
        let vc = makeViewController(state: .scanned(.back, mockBackImage))
        mockSheetController.saveDocumentBackAndTransitionError = mockError
        let restoredStateExp = expect(
            vc,
            toUpdateTo: .scanned(.back, mockBackImage),
            description: "Restored document back state"
        )

        // When the back is saved
        vc.saveOrFlipDocument(scannedImage: mockBackImage, documentSide: .back)

        // Then the screen returns to the scanned state with the button enabled
        await fulfillment(of: [restoredStateExp], timeout: 1)
        verify(
            vc,
            expectedState: .scanned(.back, mockBackImage),
            expectedButtonState: .enabled
        )
    }

    @MainActor
    func testRequestCameraAccessDenied() async {
        // Mock collected data for analytics
        mockSheetController.collectedData = VerificationPageDataUpdateMock.default.collectedData!

        let vc = makeViewController(state: .initial)
        // Mock that view appeared
        vc.viewWillAppear(false)
        // Deny access
        await grantCameraAccess(granted: false)
        // Verify no camera access state
        verify(
            vc,
            expectedState: .noCameraAccess,
            expectedButtonState: .enabled
        )
        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_permission_denied"
        ).first
        XCTAssert(analytic: analytic, hasMetadata: "screen_name", withValue: "live_capture")
        XCTAssert(
            analytic: analytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: analytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: analytic, hasMetadata: "camera_access_state", withValue: "denied")
        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_permission_granted")
                .count,
            0
        )

        let errorAnalytic = mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_error")
            .first
        XCTAssert(analytic: errorAnalytic, hasMetadata: "screen_name", withValue: "live_capture")
        XCTAssert(
            analytic: errorAnalytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_access_state", withValue: "denied")
        let error = (errorAnalytic?["event_metadata"] as? [String: Any])?["error"] as? [String: Any]
        XCTAssertEqual(error?["type"] as? String, "cameraPermissionDenied")
        XCTAssertEqual(error?["file"] as? String, "DocumentCaptureViewController.swift")
    }

    @MainActor
    func testCameraSessionFailedConfigure() async {
        // Mock collected data for analytics
        mockSheetController.collectedData = VerificationPageDataUpdateMock.default.collectedData!

        let vc = makeViewController(state: .initial)
        // Mock that view appeared
        vc.viewWillAppear(false)

        await grantCameraAccess()

        // Mock that the camera session failed to get configured
        await waitForCameraSessionToConfigure(setupResult: .failed(error: mockError))

        verify(
            vc,
            expectedState: .cameraError,
            expectedButtonState: .enabled
        )

        // Verify analytics
        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_error")
            .first
        XCTAssert(
            analytic: analytic,
            hasMetadataError: "error",
            withDomain: "mock_error",
            code: 100,
            fileName: "DocumentCaptureViewController.swift"
        )
        XCTAssert(analytic: analytic, hasMetadata: "screen_name", withValue: "live_capture")
        XCTAssert(
            analytic: analytic,
            hasMetadata: "camera_source",
            withValue: "camera_session"
        )
        XCTAssert(analytic: analytic, hasMetadata: "camera_event_kind", withValue: "runtime_error")
    }

    @MainActor
    func testCameraAccessGrantedLogsExistingAnalytic() async {
        // Mock collected data for analytics
        mockSheetController.collectedData = VerificationPageDataUpdateMock.default.collectedData!

        let vc = makeViewController(state: .initial)
        // Mock that view appeared
        vc.viewWillAppear(false)
        // Grant access
        await grantCameraAccess(granted: true)

        // Verify analytics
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

    func testSettingsButton() {
        let vc = makeViewController(state: .noCameraAccess)
        vc.buttonViewModels.last!.didTap()
        // Should open settings
        XCTAssertTrue(mockAppSettingsHelper.didOpenAppSettings)
        // No state change is expected
        verify(
            vc,
            expectedState: .noCameraAccess,
            expectedButtonState: .enabled
        )
    }

    func testCaptureModeControlShownWhenManualCaptureIsAllowed() throws {
        let vc = makeViewController(state: .initial)
        XCTAssertNil(vc.navigationItem.titleView)
        let control = try XCTUnwrap(findCaptureModeControl(in: vc.documentCaptureView))
        XCTAssertEqual(control.selectedSegmentIndex, 0)
        XCTAssertTrue(control.isEnabled)
    }

    func testCaptureModeControlShownWhenLiveCaptureIsRequired() throws {
        let mockResponse = try VerificationPageMock.requireLiveCapture.make()
        let vc = makeViewController(
            state: .initial,
            apiConfig: mockResponse.documentCapture
        )
        let control = try XCTUnwrap(findCaptureModeControl(in: vc.documentCaptureView))
        XCTAssertEqual(control.selectedSegmentIndex, 0)
        XCTAssertTrue(control.isEnabled)

        XCTAssertNil(vc.navigationItem.titleView)
    }

    func testCaptureModeControlDisabledWhenScanned() throws {
        let vc = makeViewController(state: .scanned(.front, UIImage()))
        let control = try XCTUnwrap(findCaptureModeControl(in: vc.documentCaptureView))
        XCTAssertFalse(control.isEnabled)
    }

    func testCaptureModeControlHiddenWhenTimedOut() throws {
        let vc = makeViewController(state: .timeout(.front))

        XCTAssertNil(findCaptureModeControl(in: vc.documentCaptureView))
    }

    func testHavingTroubleShownOnlyWhileLookingForDocument() {
        let states: [(state: DocumentCaptureViewController.State, isShown: Bool)] = [
            (.initial, true),
            (.scanning(.front, nil), true),
            (.scanned(.front, UIImage()), false),
            (.timeout(.front), false),
            (.noCameraAccess, false),
            (.cameraError, false),
        ]
        for (state, isShown) in states {
            let vc = makeViewController(state: state)

            // Then the link shows only until the screen has its own next step
            XCTAssertEqual(vc.flowViewModel.buttonBottomContentView != nil, isShown, "\(state)")
        }
    }

    func testHavingTroubleHidesUploadWhenLiveCaptureIsRequired() throws {
        // Given the merchant does not allow file upload
        let mockResponse = try VerificationPageMock.requireLiveCapture.make()
        let vc = makeViewController(
            state: .scanning(.front, nil),
            apiConfig: mockResponse.documentCapture
        )

        // Then the link still shows
        XCTAssertNotNil(vc.flowViewModel.buttonBottomContentView)

        // ...and only manual capture is offered
        XCTAssertEqual(vc.havingTroubleOptions.map(\.line.title), ["Capture ID manually"])
    }

    func testHavingTroubleManualCaptureSwitchesMode() throws {
        let vc = makeViewController(state: .scanning(.front, nil))

        // When the manual capture option is chosen
        vc.havingTroubleOptions[0].action()

        // Then the screen switches to manual capture without leaving
        let control = try XCTUnwrap(findCaptureModeControl(in: vc.documentCaptureView))
        XCTAssertEqual(control.selectedSegmentIndex, 1)
        XCTAssertEqual(vc.buttonViewModels.first?.text, "Take Photo")
        XCTAssertNil(mockFlowController.replacedWithViewController)

        // ...and the first option now switches back to automatic capture
        XCTAssertEqual(vc.havingTroubleOptions.first?.line.title, "Capture ID automatically")
    }

    func testHavingTroubleUploadOpensFileUpload() {
        let vc = makeViewController(state: .scanning(.front, nil))

        // When the upload option is chosen
        vc.havingTroubleOptions[1].action()

        // Then the file upload screen opens
        XCTAssertIs(
            mockFlowController.replacedWithViewController as Any,
            DocumentFileUploadViewController.self
        )
    }

    func testManualCaptureSwitchUpdatesModeWithoutTransitioning() throws {
        let vc = makeViewController(state: .scanning(.front, nil))
        let control = try switchToManualCapture(vc)

        XCTAssertEqual(control.selectedSegmentIndex, 1)
        XCTAssertNil(mockFlowController.replacedWithViewController)
        XCTAssertEqual(vc.buttonViewModels.count, 1)
        XCTAssertEqual(vc.buttonViewModels.first?.text, "Take Photo")
        XCTAssertEqual(vc.buttonViewModels.first?.state, .disabled)
    }

    func testManualCaptureRequiresExplicitTakePhoto() throws {
        let vc = makeViewController(state: .scanning(.front, nil))
        let mockDocumentScannerOutput = makeDocumentScannerOutputLegacy(with: .idCardFront)

        _ = try switchToManualCapture(vc)

        mockCameraFrameCaptured(vc)
        mockConcurrencyManager.respondToScan(output: mockDocumentScannerOutput)

        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            .scanning(.front, nil)
        )
        XCTAssertNil(mockDocumentUploader.uploadedSide)
        XCTAssertEqual(vc.buttonViewModels.first?.state, .enabled)
        guard case .scan(let viewModel) = vc.viewModel else {
            return XCTFail("Expected scan view model")
        }
        guard case .videoPreview(_, let animateBorder) = viewModel.scanningViewModel else {
            return XCTFail("Expected video preview while scanning")
        }
        XCTAssertFalse(animateBorder)
        XCTAssertEqual(
            viewModel.instructionalText,
            vc.scanningTextWithNoInput(
                availableIDTypes: DocumentCaptureViewControllerTest.mockVerificationPage
                    .documentSelect.idDocumentTypeAllowlistKeys,
                for: .front
            )
        )

        vc.buttonViewModels.first?.didTap()

        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            .scanned(.front, UIImage())
        )
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .manualCapture)
        XCTAssertEqual(
            mockDocumentUploader.uploadedDocumentScannerOutput,
            mockDocumentScannerOutput
        )
        guard case .scan(let scannedViewModel) = vc.viewModel else {
            return XCTFail("Expected scan view model after manual capture")
        }
        XCTAssertEqual(
            scannedViewModel.instructionalText,
            DocumentCaptureViewController.imageTakenInstructionalText
        )
        XCTAssertEqual(vc.buttonViewModels.count, 1)
        XCTAssertEqual(vc.buttonViewModels.first?.text, "Continue")
    }

    func testManualCaptureCanBeActivatedWhenLiveCaptureIsRequired() throws {
        let mockResponse = try VerificationPageMock.requireLiveCapture.make()
        let vc = makeViewController(
            state: .scanning(.front, nil),
            apiConfig: mockResponse.documentCapture
        )
        let mockDocumentScannerOutput = makeDocumentScannerOutputLegacy(with: .idCardFront)

        let control = try switchToManualCapture(vc)

        XCTAssertEqual(control.selectedSegmentIndex, 1)
        XCTAssertEqual(vc.buttonViewModels.count, 1)
        XCTAssertEqual(vc.buttonViewModels.first?.text, "Take Photo")
        XCTAssertEqual(vc.buttonViewModels.first?.state, .disabled)

        mockCameraFrameCaptured(vc)
        mockConcurrencyManager.respondToScan(output: mockDocumentScannerOutput)

        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            .scanning(.front, nil)
        )
        XCTAssertNil(mockDocumentUploader.uploadedSide)
        XCTAssertEqual(vc.buttonViewModels.first?.state, .enabled)

        vc.buttonViewModels.first?.didTap()

        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            .scanned(.front, UIImage())
        )
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .manualCapture)
        XCTAssertEqual(
            mockDocumentUploader.uploadedDocumentScannerOutput,
            mockDocumentScannerOutput
        )
        guard case .scan(let scannedViewModel) = vc.viewModel else {
            return XCTFail("Expected scan view model after manual capture")
        }
        XCTAssertEqual(
            scannedViewModel.instructionalText,
            DocumentCaptureViewController.imageTakenInstructionalText
        )
    }

    func testFileUploadButtonCameraAccess() {
        let vc = makeViewController(state: .noCameraAccess)
        vc.buttonViewModels.first!.didTap()
        // Should open File Upload screen
        XCTAssertIs(
            mockFlowController.replacedWithViewController as Any,
            DocumentFileUploadViewController.self
        )
    }

    func testFileUploadButtonTimeout() {
        let vc = makeViewController(state: .timeout(.front))
        vc.buttonViewModels.first!.didTap()
        // Should open File Upload screen
        XCTAssertIs(
            mockFlowController.replacedWithViewController as Any,
            DocumentFileUploadViewController.self
        )
    }

    @MainActor
    func testTimeoutButtonsWhenLiveCaptureIsRequired() async throws {
        let mockResponse = try VerificationPageMock.requireLiveCapture.make()
        let vc = makeViewController(
            state: .timeout(.front),
            apiConfig: mockResponse.documentCapture
        )

        XCTAssertEqual(vc.buttonViewModels.count, 1)
        XCTAssertEqual(vc.buttonViewModels.first?.text, "Try Again")
        XCTAssertEqual(vc.buttonViewModels.first?.state, .enabled)

        vc.buttonViewModels.first?.didTap()

        await waitForCameraSessionToStart()
        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            .scanning(.front, nil)
        )
        XCTAssertEqual(vc.buttonViewModels.first?.state, .disabled)
    }

    func testNoCameraAccessButtonsReqLiveCapture() throws {
        // If requireLiveCapture is enabled, upload action should not display
        // without camera access
        let mockResponse = try VerificationPageMock.requireLiveCapture.make()
        let vc = makeViewController(
            state: .noCameraAccess,
            apiConfig: mockResponse.documentCapture
        )
        XCTAssertEqual(vc.buttonViewModels.count, 1)
    }

    func testNoCameraAccessButtonsNoReqLiveCapture() throws {
        // If requireLiveCapture is disabled, upload action **should** display
        // without camera access
        let mockResponse = try VerificationPageMock.response200.make()
        let vc = makeViewController(
            state: .noCameraAccess,
            apiConfig: mockResponse.documentCapture
        )
        XCTAssertEqual(vc.buttonViewModels.count, 2)
    }

    @MainActor
    func testScanningTimeout() async {
        // Mock collected data for analytics
        mockSheetController.collectedData = VerificationPageDataUpdateMock.default.collectedData!

        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        let startedScanningDate = Date()
        // Mock that scanner is scanning
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()

        guard let timer = vc.imageScanningSession.timeoutTimer else {
            return XCTFail("Expected timeout timer to be set")
        }

        // `autocapture_timeout` in mock API response is 1000ms.
        // We want to test that the timer will fire 10s after `startScanning()` is
        // called. Since `Timer.timeInterval` is always 0 for non-repeating timers,
        // we'll check the delta between the timer's firing date and when
        // `startScanning` was called. Using an accuracy of 0.2s to account for
        // processing time of calling `startScanning`.
        XCTAssertEqual(timer.fireDate.timeIntervalSince(startedScanningDate), 10, accuracy: 0.2)

        // Simulate time out
        timer.fire()

        verify(
            vc,
            expectedState: .timeout(.front),
            expectedButtonState: .enabled
        )
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)

        // Verify analytic logged
        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "document_timeout")
            .first
        XCTAssert(analytic: analytic, hasMetadata: "side", withValue: "front")
    }

    @MainActor
    func testScanningTimeoutBackUsesBackTimeout() async throws {
        // Given a config with `autocapture_timeout_back` of 5000ms
        let vc = makeViewController(state: .scanning(.back, nil))
        let startedScanningDate = Date()

        vc.imageScanningSession.startScanning(expectedClassification: .back)
        await waitForCameraSessionToStart()

        let timer = try XCTUnwrap(vc.imageScanningSession.timeoutTimer)
        XCTAssertEqual(timer.fireDate.timeIntervalSince(startedScanningDate), 5, accuracy: 0.2)
    }

    @MainActor
    func testScanningTimeoutBackDefaultsToAutocaptureTimeout() async throws {
        // Given a config with no `autocapture_timeout_back` and `autocapture_timeout` of 10000ms
        let apiConfig = try VerificationPageMock.requireLiveCapture.make().documentCapture
        let vc = makeViewController(state: .scanning(.back, nil), apiConfig: apiConfig)
        let startedScanningDate = Date()

        vc.imageScanningSession.startScanning(expectedClassification: .back)
        await waitForCameraSessionToStart()

        let timer = try XCTUnwrap(vc.imageScanningSession.timeoutTimer)
        XCTAssertEqual(timer.fireDate.timeIntervalSince(startedScanningDate), 10, accuracy: 0.2)
    }

    func testScanAttemptsFront() {
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        // Mock that scanner is scanning
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentFrontScanAttempts, 1)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentBackScanAttempts, 0)

        // Mock that scanner starts again
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentFrontScanAttempts, 2)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentBackScanAttempts, 0)

        // Mock that scanner scans back
        vc.imageScanningSession.startScanning(expectedClassification: .back)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentFrontScanAttempts, 2)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentBackScanAttempts, 1)

        // Mock that scanner scans back again
        vc.imageScanningSession.startScanning(expectedClassification: .back)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentFrontScanAttempts, 2)
        XCTAssertEqual(mockSheetController.analyticsClient.numDocumentBackScanAttempts, 2)
    }

    @MainActor
    func testScanningUpdatesStateLegacy() async {
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        // Mock that scanner is scanning
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()
        mockCameraFrameCaptured(vc)

        // Mock that scanner found a classification that was not desired and
        // verify the state is updated accordingly
        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .invalid))

        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, makeDocumentScannerOutputLegacyWithIddetectorOutput(.init(classification: .invalid, documentBounds: CGRect(), allClassificationScores: [.invalid: 0]))))

        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .idCardBack))
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, makeDocumentScannerOutputLegacyWithIddetectorOutput(.init(classification: .idCardBack, documentBounds: CGRect(), allClassificationScores: [.invalid: 0]))))

        mockConcurrencyManager.respondToScan(output: nil)
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, nil))

        // Mock that scanner found desired classification, but is blurry
        mockConcurrencyManager.respondToScan(
            output: makeDocumentScannerOutputLegacy(with: .idCardFront, isBlurry: false)
        )
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, makeDocumentScannerOutputLegacyWithIddetectorOutput(.init(classification: .idCardFront, documentBounds: CGRect(), allClassificationScores: [.invalid: 0]))))

        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .idCardFront))
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanned(.front, UIImage()))
    }

    @MainActor
    func testScanningWithBarcode() async {
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        // Mock that scanner is scanning
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()
        mockCameraFrameCaptured(vc)

        // Mock that scanner found a classification that was not desired and
        // verify the state is updated accordingly
        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .invalid))

        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, makeDocumentScannerOutputLegacyWithIddetectorOutput(.init(classification: .invalid, documentBounds: CGRect(), allClassificationScores: [.invalid: 0]))))

        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .idCardBack))
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, makeDocumentScannerOutputLegacyWithIddetectorOutput(.init(classification: .idCardBack, documentBounds: CGRect(), allClassificationScores: [.invalid: 0]))))

        mockConcurrencyManager.respondToScan(output: nil)
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, nil))

        // Mock that scanner found desired classification, and has barcode
        mockConcurrencyManager.respondToScan(
            output: makeDocumentScannerOutputLegacy(with: .idCardFront, hasBarcode: true)
        )
        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .idCardFront))
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanned(.front, UIImage()))
    }

    @MainActor
    func testAppBackgrounded() async {
        // Mock that vc is scanning
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()

        // Mock that app is backgrounded
        vc.imageScanningSession.appDidEnterBackground()

        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, false)
        await waitForCameraSessionToStop()
        XCTAssertTrue(mockDocumentScanner.didReset)
        XCTAssertTrue(mockConcurrencyManager.didReset)
    }

    @MainActor
    func testAppForegrounded() async {
        // Mock that vc is in background
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        vc.imageScanningSession.appDidEnterBackground()

        // Mock that app is foregrounded
        vc.imageScanningSession.appDidEnterForeground()

        await waitForCameraSessionToStart()
        XCTAssertEqual(vc.imageScanningSession.timeoutTimer?.isValid, true)
    }

    func testResetFromScanned() {
        // Mock that vc is done scanning
        let vc = makeViewController(
            state: .scanned(.back, UIImage())
        )

        // Reset
        vc.reset()

        // Verify VC starts scanning
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, nil))
        XCTAssertTrue(mockDocumentUploader.didReset)
    }

    @MainActor
    func testResetFromScanning() async {
        // Mock that vc is scanning
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()

        // Reset
        vc.reset()

        // Verify VC starts scanning
        XCTAssertStateEqual(vc.imageScanningSession.state, .scanning(.front, nil))
        XCTAssertTrue(mockDocumentUploader.didReset)
    }

    @MainActor
    func testModelPerformanceLogged() async {
        // Mock metrics
        mockConcurrencyManager.mockAverageFPSMetric = 30
        mockConcurrencyManager.mockNumFramesScannedMetric = 50
        let metricsTracker = MLDetectorMetricsTrackerMock(
            modelName: "mock_model",
            mockAverageMetrics: .init(
                inference: 0.005,
                postProcess: 0.01
            ),
            mockNumFrames: 50
        )
        mockDocumentScanner.mlModelMetricsTrackers = [metricsTracker]

        // Mock that vc is scanning
        let vc = makeViewController(
            state: .scanning(.front, nil)
        )
        vc.imageScanningSession.startScanning(expectedClassification: .front)
        await waitForCameraSessionToStart()
        mockCameraFrameCaptured(vc)

        let performanceMetricsRequested = expectation(description: "Performance metrics requested")
        mockConcurrencyManager.getPerformanceMetricsCallback = {
            performanceMetricsRequested.fulfill()
        }
        let modelPerformanceMetricsRequested = expectation(
            description: "Model performance metrics requested"
        )
        metricsTracker.getPerformanceMetricsCallback = {
            modelPerformanceMetricsRequested.fulfill()
        }

        // Mock that scanner found desired classification
        mockConcurrencyManager.respondToScan(output: makeDocumentScannerOutputLegacy(with: .idCardFront))
        await fulfillment(
            of: [performanceMetricsRequested, modelPerformanceMetricsRequested],
            timeout: 1
        )

        // Verify average_fps analytic sent
        let averageFPSAnalytics = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "average_fps"
        )
        let averageFPSAnalytic = averageFPSAnalytics.first
        XCTAssertEqual(averageFPSAnalytics.count, 1)
        XCTAssert(analytic: averageFPSAnalytic, hasMetadata: "type", withValue: "document")
        XCTAssert(analytic: averageFPSAnalytic, hasMetadata: "value", withValue: Double(30))
        XCTAssert(analytic: averageFPSAnalytic, hasMetadata: "frames", withValue: 50)

        // Verify model_performance analytic sent
        let modelPerfAnalytics = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "model_performance"
        )
        let modelPerfAnalytic = modelPerfAnalytics.first
        XCTAssertEqual(modelPerfAnalytics.count, 1)
        XCTAssert(analytic: modelPerfAnalytic, hasMetadata: "inference", withValue: Double(5))
        XCTAssert(analytic: modelPerfAnalytic, hasMetadata: "postprocess", withValue: Double(10))
        XCTAssert(analytic: modelPerfAnalytic, hasMetadata: "ml_model", withValue: "mock_model")
        XCTAssert(analytic: modelPerfAnalytic, hasMetadata: "frames", withValue: 50)
    }

    @MainActor
    func testStopScanningLogsMetricsRecordedBeforeTrackersReset() async {
        // Given a scan whose trackers recorded metrics
        mockConcurrencyManager.mockAverageFPSMetric = 30
        mockConcurrencyManager.mockNumFramesScannedMetric = 50
        let metricsTracker = MLDetectorMetricsTrackerMock(
            modelName: "mock_model",
            mockAverageMetrics: .init(inference: 0.005, postProcess: 0.01),
            mockNumFrames: 50
        )
        mockDocumentScanner.mlModelMetricsTrackers = [metricsTracker]
        let vc = makeViewController(state: .scanning(.front, nil))

        // When scanning stops and the trackers reset right after, as `stopScanning` does
        vc.imageScanningSessionWillStopScanning(vc.imageScanningSession)
        mockConcurrencyManager.reset()
        metricsTracker.reset()

        // Then the FPS and model performance of the finished scan are logged
        let analyticsClient: MockAnalyticsClientV2 = mockAnalyticsClient
        let metricsLogged = expectation(
            for: NSPredicate(block: { _, _ in
                !analyticsClient.loggedAnalyticPayloads(withEventName: "average_fps").isEmpty
                    && !analyticsClient.loggedAnalyticPayloads(withEventName: "model_performance").isEmpty
            }),
            evaluatedWith: nil
        )
        await fulfillment(of: [metricsLogged], timeout: 4)
        XCTAssert(
            analytic: analyticsClient.loggedAnalyticPayloads(withEventName: "average_fps").first,
            hasMetadata: "frames",
            withValue: 50
        )
        XCTAssert(
            analytic: analyticsClient.loggedAnalyticPayloads(withEventName: "model_performance").first,
            hasMetadata: "frames",
            withValue: 50
        )
    }
}

extension DocumentCaptureViewControllerTest {
    fileprivate func verify(
        _ vc: DocumentCaptureViewController,
        expectedState: DocumentCaptureViewController.State,
        expectedButtonState: IdentityFlowView.ViewModel.Button.State?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertStateEqual(
            vc.imageScanningSession.state,
            expectedState,
            "state",
            file: file,
            line: line
        )
        XCTAssertEqual(
            vc.buttonViewModels.first?.state,
            expectedButtonState,
            "buttonState",
            file: file,
            line: line
        )
    }

    fileprivate func grantCameraAccess(granted: Bool = true) async {
        mockCameraPermissionsManager.respondToRequest(granted: granted)
        await fulfillment(of: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)
    }

    fileprivate func waitForCameraSessionToConfigure(setupResult: CameraSession.SetupResult) async {
        mockCameraSession.respondToConfigureSession(setupResult: setupResult)
        await fulfillment(of: [mockCameraSession.configureSessionCompletionExp], timeout: 1)
    }

    fileprivate func waitForCameraSessionToStart() async {
        mockCameraSession.respondToStartSession()
        await fulfillment(of: [mockCameraSession.startSessionCompletionExp], timeout: 1)
    }

    fileprivate func waitForCameraSessionToStop() async {
        mockCameraSession.respondToStopSession()
        await fulfillment(of: [mockCameraSession.stopSessionCompletionExp], timeout: 1)
    }

    fileprivate func expect(
        _ vc: DocumentCaptureViewController,
        toUpdateTo expectedState: DocumentCaptureViewController.State,
        description: String
    ) -> XCTestExpectation {
        let exp = expectation(description: description)
        let delegateSpy = DocumentCaptureViewControllerImageScanningSessionDelegateSpy(
            wrappedDelegate: vc,
            expectedState: expectedState
        ) {
            exp.fulfill()
        }
        imageScanningSessionDelegateSpy = delegateSpy
        vc.imageScanningSession.setDelegate(delegate: delegateSpy)
        return exp
    }

    fileprivate func mockTimeoutTimer(_ vc: DocumentCaptureViewController) {
        vc.imageScanningSession.startTimeoutTimer(expectedClassification: .front)
    }

    fileprivate func mockCameraFrameCaptured(_ vc: DocumentCaptureViewController) {
        vc.imageScanningSession.captureOutput(
            mockVideoOutput,
            didOutput: DocumentCaptureViewControllerTest.mockSampleBuffer,
            from: mockCaptureConnection
        )
    }

    @discardableResult
    fileprivate func switchToManualCapture(_ vc: DocumentCaptureViewController) throws -> UISegmentedControl {
        let control = try XCTUnwrap(findCaptureModeControl(in: vc.documentCaptureView))
        control.selectedSegmentIndex = 1
        vc.didChangeCaptureMode(control)
        return control
    }

    fileprivate func findCaptureModeControl(in view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl {
            return control
        }

        for subview in view.subviews {
            if let control = findCaptureModeControl(in: subview) {
                return control
            }
        }

        return nil
    }

    fileprivate func makeViewController(
        documentType: DocumentType
    ) -> DocumentCaptureViewController {
        return .init(
            apiConfig: DocumentCaptureViewControllerTest.mockVerificationPage.documentCapture,
            sheetController: mockSheetController,
            cameraSession: mockCameraSession,
            cameraPermissionsManager: mockCameraPermissionsManager,
            documentUploader: mockDocumentUploader,
            anyDocumentScanner: .init(mockDocumentScanner),
            concurrencyManager: mockConcurrencyManager,
            appSettingsHelper: mockAppSettingsHelper,
            avaialableIDTypes: DocumentCaptureViewControllerTest.mockVerificationPage.documentSelect.idDocumentTypeAllowlistKeys
        )
    }

    fileprivate func makeViewController(
        state: DocumentCaptureViewController.State,
        apiConfig: StripeAPI.VerificationPageStaticContentDocumentCapturePage =
            DocumentCaptureViewControllerTest.mockVerificationPage.documentCapture
    ) -> DocumentCaptureViewController {
        return .init(
            apiConfig: apiConfig,
            initialState: state,
            sheetController: mockSheetController,
            cameraSession: mockCameraSession,
            cameraPermissionsManager: mockCameraPermissionsManager,
            documentUploader: mockDocumentUploader,
            anyDocumentScanner: .init(mockDocumentScanner),
            concurrencyManager: mockConcurrencyManager,
            appSettingsHelper: mockAppSettingsHelper,
            avaialableIDTypes: DocumentCaptureViewControllerTest.mockVerificationPage.documentSelect.idDocumentTypeAllowlistKeys,
            bestFramePicker: .init(window: 0)
        )
    }

    fileprivate func makeDocumentScannerOutputLegacyWithIddetectorOutput(
        _ output: IDDetectorOutput
    ) -> DocumentScannerOutput {
        return .legacy(
            output,
            .init(
                hasBarcode: true,
                isTimedOut: false,
                symbology: .pdf417,
                timeTryingToFindBarcode: 1
            ),
            .init(
                hasMotionBlur: false,
                iou: nil,
                frameCount: 0,
                duration: 0
            ),
            .init(
                .init(
                    exposureDuration: CMTime(),
                    cameraDeviceType: .builtInDualCamera,
                    isVirtualDevice: nil,
                    lensPosition: 0,
                    exposureISO: 0,
                    isAdjustingFocus: false
                )
            ),
            .init(isBlurry: false, variance: 0.1)
        )
    }

    fileprivate func makeDocumentScannerOutputLegacy(
        with classification: IDDetectorOutput.Classification,
        isBlurry: Bool = true,
        hasBarcode: Bool = false
    ) -> DocumentScannerOutput {
        return .legacy(
            .init(
                classification: classification,
                documentBounds: CGRect(x: 0.1, y: 0.33, width: 0.8, height: 0.33),
                allClassificationScores: [
                    classification: 0.9
                ]
            ),
            .init(
                hasBarcode: hasBarcode,
                isTimedOut: false,
                symbology: .pdf417,
                timeTryingToFindBarcode: 1
            ),
            .init(
                hasMotionBlur: !isBlurry,
                iou: nil,
                frameCount: 0,
                duration: 0
            ),
            .init(
                .init(
                    exposureDuration: CMTime(),
                    cameraDeviceType: .builtInDualCamera,
                    isVirtualDevice: nil,
                    lensPosition: 0,
                    exposureISO: 0,
                    isAdjustingFocus: !isBlurry
                )
            ),
            .init(isBlurry: false, variance: 0.1)
        )
    }

    /// Same as XCTAssertEqual but ignores image pointer discrepencies
    fileprivate func XCTAssertStateEqual(
        _ lhs: DocumentCaptureViewController.State,
        _ rhs: DocumentCaptureViewController.State,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let isEqual: Bool
        switch (lhs, rhs) {
        case (.scanning(let lSide, let lOutput), .scanning(let rSide, let rOutput)):
            isEqual = (lSide == rSide) && (lOutput?.idDetectorOutput.classification == rOutput?.idDetectorOutput.classification)
        case (.scanned(let left, _), .scanned(let right, _)),
            (.timeout(let left), .timeout(let right)):
            isEqual = (left == right)
        case (.initial, .initial),
            (.saving, .saving),
            (.noCameraAccess, .noCameraAccess),
            (.cameraError, .cameraError):
            isEqual = true
        default:
            isEqual = false
        }

        guard !isEqual else { return }
        XCTAssertEqual(lhs, rhs, message, file: file, line: line)
    }
}

final class DocumentCaptureViewControllerImageScanningSessionDelegateSpy: ImageScanningSessionDelegate {
    typealias ExpectedClassificationType = DocumentSide
    typealias ScanningStateType = DocumentScannerOutput?
    typealias CapturedDataType = UIImage
    typealias ScannerOutput = DocumentScannerOutput?

    private weak var wrappedDelegate: DocumentCaptureViewController?
    private let expectedState: DocumentCaptureViewController.State
    private var didObserveExpectedState: (() -> Void)?

    init(
        wrappedDelegate: DocumentCaptureViewController,
        expectedState: DocumentCaptureViewController.State,
        didObserveExpectedState: @escaping () -> Void
    ) {
        self.wrappedDelegate = wrappedDelegate
        self.expectedState = expectedState
        self.didObserveExpectedState = didObserveExpectedState
    }

    func imageScanningSession(
        _ scanningSession: ScanningSession,
        cameraDidError error: Error
    ) {
        wrappedDelegate?.imageScanningSession(scanningSession, cameraDidError: error)
    }

    func imageScanningSession(
        _ scanningSession: ScanningSession,
        didRequestCameraAccess isGranted: Bool?
    ) {
        wrappedDelegate?.imageScanningSession(scanningSession, didRequestCameraAccess: isGranted)
    }

    func imageScanningSessionShouldScanCameraOutput(_ scanningSession: ScanningSession) -> Bool {
        return wrappedDelegate?.imageScanningSessionShouldScanCameraOutput(scanningSession) ?? true
    }

    func imageScanningSessionDidUpdate(_ scanningSession: ScanningSession) {
        wrappedDelegate?.imageScanningSessionDidUpdate(scanningSession)
        guard scanningSession.state == expectedState else {
            return
        }
        didObserveExpectedState?()
        didObserveExpectedState = nil
    }

    func imageScanningSessionDidReset(_ scanningSession: ScanningSession) {
        wrappedDelegate?.imageScanningSessionDidReset(scanningSession)
    }

    func imageScanningSession(
        _ scanningSession: ScanningSession,
        didTimeoutForClassification classification: ExpectedClassificationType
    ) {
        wrappedDelegate?.imageScanningSession(scanningSession, didTimeoutForClassification: classification)
    }

    func imageScanningSession(
        _ scanningSession: ScanningSession,
        willStartScanningForClassification classification: ExpectedClassificationType
    ) {
        wrappedDelegate?.imageScanningSession(scanningSession, willStartScanningForClassification: classification)
    }

    func imageScanningSessionWillStopScanning(_ scanningSession: ScanningSession) {
        wrappedDelegate?.imageScanningSessionWillStopScanning(scanningSession)
    }

    func imageScanningSessionDidStopScanning(_ scanningSession: ScanningSession) {
        wrappedDelegate?.imageScanningSessionDidStopScanning(scanningSession)
    }

    func imageScanningSessionDidScanImage(
        _ scanningSession: ScanningSession,
        image: CGImage,
        scannerOutput: ScannerOutput,
        exifMetadata: CameraExifMetadata?,
        expectedClassification: ExpectedClassificationType
    ) {
        wrappedDelegate?.imageScanningSessionDidScanImage(
            scanningSession,
            image: image,
            scannerOutput: scannerOutput,
            exifMetadata: exifMetadata,
            expectedClassification: expectedClassification
        )
    }
}
