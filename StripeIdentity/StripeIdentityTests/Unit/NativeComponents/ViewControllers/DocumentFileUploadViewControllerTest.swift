//
//  DocumentFileUploadViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 1/18/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCoreTestUtils
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import UIKit
import XCTest

@testable import StripeIdentity

@MainActor
final class DocumentFileUploadViewControllerTest: XCTestCase {

    var mockDocumentUploader: DocumentUploaderMock!
    var mockCameraPermissionsManager: MockCameraPermissionsManager!
    var mockAppSettingsHelper: MockAppSettingsHelper!
    var mockSheetController: VerificationSheetControllerMock!
    var mockAnalyticsClient: MockAnalyticsClientV2!

    let mockImage = CapturedImageMock.frontDriversLicense.image
    let mockImageURL = CapturedImageMock.frontDriversLicense.url

    override func setUp() {
        super.setUp()

        mockDocumentUploader = .init()
        mockCameraPermissionsManager = .init()
        mockAppSettingsHelper = .init()
        mockAppSettingsHelper.canOpenAppSettings = true
        mockAnalyticsClient = .init()
        mockSheetController = .init(
            analyticsClient: IdentityAnalyticsClient(
                verificationSessionId: "",
                analyticsClient: mockAnalyticsClient
            )
        )
    }

    func testIdCardFront() {
        let vc = makeViewController()
        // Allows front
        XCTAssertEqual(vc.viewModel.listViewModel?.items.count, 1)
        XCTAssertEqual(vc.viewModel.listViewModel?.items[0].text, "Front of driver's license or passport")
    }

    func testInstructionText() {
        XCTAssertEqual(
            makeViewController().viewModel.instructionText,
            "Please upload images of the front and back of your identity document"
        )
        XCTAssertEqual(
            makeViewController(isDigitalId: true).viewModel.instructionText,
            "Download your digital ID from your government’s official app, then upload it below."
        )
    }

    func testIdCardBack() {
        // Mock front collected
        mockSheetController.collectedData.merge(
            VerificationPageDataUpdateMock.frontOnly.collectedData!
        )

        let vc = makeViewController()
        // Allows front and back
        XCTAssertEqual(vc.viewModel.listViewModel?.items.count, 2)
        XCTAssertEqual(vc.viewModel.listViewModel?.items[0].text, "Front of driver's license or passport")
        XCTAssertEqual(vc.viewModel.listViewModel?.items[1].text, "Back of driver's license")

        // Verify button is only enabled after both front and back images are uploaded
        XCTAssertEqual(vc.buttonState, .disabled)
        mockDocumentUploader.backUploadStatus = .complete
        XCTAssertEqual(vc.buttonState, .disabled)
        mockDocumentUploader.frontUploadStatus = .complete
        XCTAssertEqual(vc.buttonState, .disabled)
    }

    func testAlertNoRequireLiveCapture() {
        let vc = makeViewController(requireLiveCapture: false)
        vc.didTapSelect(for: .front, from: UIButton())
        guard let alert = vc.test_presentedViewController as? UIAlertController else {
            return XCTFail("Expected UIAlertController")
        }

        // NOTE: The photo option is not available on some simulators
        XCTAssert(Set(alert.actions.map { $0.title }).isSuperset(of: ["Photo Library", "Choose File", "Cancel"]))
    }

    func testAlertRequireLiveCaptureOnlyShowsManualCaptureSources() {
        let vc = makeViewController(requireLiveCapture: true)
        vc.didTapSelect(for: .front, from: UIButton())
        guard let alert = vc.test_presentedViewController as? UIAlertController else {
            return XCTFail("Expected UIAlertController")
        }

        let actionTitles = Set(alert.actions.map { $0.title })
        XCTAssertFalse(actionTitles.contains("Photo Library"))
        XCTAssertFalse(actionTitles.contains("Choose File"))
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            XCTAssertTrue(actionTitles.contains("Take Photo"))
        }
    }

    func testSelectPhotoFromLibrary() {
        let vc = makeViewController()
        // Mock that user selected to upload front of document
        vc.didTapSelect(for: .front, from: UIButton())
        // Mock that user chooses to Photo Library
        vc.selectPhotoFromLibrary()
        guard let pickerController = vc.test_presentedViewController as? UIImagePickerController
        else {
            return XCTFail("Expected UIImagePickerController")
        }
        // Mock that user selects a photo
        vc.imagePickerController(
            pickerController,
            didFinishPickingMediaWithInfo: [.originalImage: mockImage]
        )
        // Verify front upload is triggered
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertNil(mockDocumentUploader.uploadedDocumentScannerOutput)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .fileUpload)
    }

    func testTakePhotoCameraPermissions() async {
        // NOTE: The `camera` source type is not available on the simulator
        // which means the UIImagePickerController cannot be instantiated
        // for camera use. So this will only test that camera access is
        // requested.

        let vc = makeViewController()
        // Mock that user selected to upload front of document
        vc.didTapSelect(for: .back, from: UIButton())
        // Mock that user chooses to Take Photo
        vc.takePhoto()
        XCTAssertTrue(mockCameraPermissionsManager.didRequestCameraAccess)

        // Mock that permission is denied
        mockCameraPermissionsManager.respondToRequest(granted: false)
        await fulfillment(of: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)

        // Verify alert is displayed directing user to App Settings
        guard let alertController = vc.test_presentedViewController as? UIAlertController else {
            return XCTFail("Expected UIAlertController")
        }
        XCTAssertEqual(alertController.actions.map { $0.title }, ["App Settings", "OK"])

        let analytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_permission_denied"
        ).first
        XCTAssert(analytic: analytic, hasMetadata: "screen_name", withValue: "file_upload")
        XCTAssert(analytic: analytic, hasMetadata: "camera_source", withValue: "image_picker")
        XCTAssert(analytic: analytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: analytic, hasMetadata: "camera_access_state", withValue: "denied")

        let errorAnalytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "camera_error"
        ).first
        XCTAssert(analytic: errorAnalytic, hasMetadata: "screen_name", withValue: "file_upload")
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_source", withValue: "image_picker")
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_event_kind", withValue: "permission")
        XCTAssert(analytic: errorAnalytic, hasMetadata: "camera_access_state", withValue: "denied")
        let error = (errorAnalytic?["event_metadata"] as? [String: Any])?["error"] as? [String: Any]
        XCTAssertEqual(error?["type"] as? String, "cameraPermissionDenied")
        XCTAssertEqual(error?["file"] as? String, "DocumentFileUploadViewController.swift")
    }

    func testTakePhotoCameraPermissionsGrantedDoesNotLogAnalytics() async {
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        vc.takePhoto()
        XCTAssertTrue(mockCameraPermissionsManager.didRequestCameraAccess)

        mockCameraPermissionsManager.respondToRequest(granted: true)
        await fulfillment(of: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)
        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_permission_granted")
                .count,
            0
        )
        XCTAssertEqual(
            mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "camera_permission_denied")
                .count,
            0
        )
    }

    func testSelectFileFromSystem() async {
        let vc = makeViewController()
        // Mock that user selected to upload front of document
        vc.didTapSelect(for: .front, from: UIButton())
        // Mock that user chooses to Select File
        vc.selectFileFromSystem()
        guard
            let documentPicker = vc.test_presentedViewController as? UIDocumentPickerViewController
        else {
            return XCTFail("Expected UIDocumentPickerViewController")
        }
        vc.documentPicker(documentPicker, didPickDocumentsAt: [mockImageURL])
        // Verify front upload is triggered
        await fulfillment(of: [mockDocumentUploader.uploadImagesExp], timeout: 1)
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertNil(mockDocumentUploader.uploadedDocumentScannerOutput)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .fileUpload)
    }

    func testFileLoadedAfterUploaderResetDoesNotUpload() async {
        // Given a picked file that has not loaded yet
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        vc.selectFileFromSystem()
        guard
            let documentPicker = vc.test_presentedViewController as? UIDocumentPickerViewController
        else {
            return XCTFail("Expected UIDocumentPickerViewController")
        }
        vc.imageLoadingQueue.suspend()
        vc.documentPicker(documentPicker, didPickDocumentsAt: [mockImageURL])

        // When the uploader resets, as on Back or when the sheet closes, and then the file loads
        mockDocumentUploader.reset()
        vc.imageLoadingQueue.resume()
        vc.imageLoadingQueue.sync {}
        // ...and the main queue runs the work that the file load queued
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        // Then no upload starts, and the file stops loading
        XCTAssertNil(mockDocumentUploader.uploadedSide)
        XCTAssertFalse(vc.isLoadingFrontImageFile)
    }

    @MainActor
    func testContinueButton() async throws {
        let vc = makeViewController()

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!
        let backFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentBack)!

        // Mock that files have been uploaded
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)
        mockDocumentUploader.backUploadResultValue = .success(backFileData)
        let frontSaveExp = expectation(description: "Front saved")
        mockSheetController.saveDocumentFrontAndDecideBackCallback = {
            frontSaveExp.fulfill()
        }
        let backSaveExp = expectation(description: "Back saved")
        // The call count below reports a second save.
        backSaveExp.assertForOverFulfill = false
        mockSheetController.saveDocumentBackAndTransitionCallback = {
            backSaveExp.fulfill()
        }

        // mock front upload delegate
        vc.documentUploaderDidUploadFront(mockDocumentUploader)
        await fulfillment(of: [frontSaveExp], timeout: 1)
        // click continue button to upload back
        vc.didTapContinueButton()
        XCTAssertEqual(vc.buttonState, .loading)
        // A second tap while saving does not save again
        vc.didTapContinueButton()
        // Verify data saved and transitioned to next screen
        await fulfillment(of: [backSaveExp], timeout: 1)
        XCTAssertEqual(mockSheetController.saveDocumentBackAndTransitionCallCount, 1)

        guard case .success(let front) = self.mockSheetController.frontUploadedDocumentsResult else {
            return XCTFail("Expected success result")
        }
        guard case .success(let back) = self.mockSheetController.backUploadedDocumentsResult else {
            return XCTFail("Expected success result")
        }
        XCTAssertEqual(front, frontFileData)
        XCTAssertEqual(back, backFileData)
    }

    func testContinueButtonFailureAllowsRetry() async {
        // Given saving the back fails
        let vc = makeViewController()
        mockSheetController.saveDocumentBackAndTransitionError = NSError(domain: "mock_error", code: 100)
        let saveExp = expectation(description: "Back save attempted")
        mockSheetController.saveDocumentBackAndTransitionCallback = {
            saveExp.fulfill()
        }
        vc.documentUploaderDidUploadBack(mockDocumentUploader)

        // When the user taps continue
        vc.didTapContinueButton()

        // Then the button becomes enabled again so the user can retry
        await fulfillment(
            of: [saveExp, expectation(for: vc, keyPath: \.buttonState, equalsToValue: .enabled)],
            timeout: 4
        )
    }

    func testWarningAlertViewModelInitiallyNil() {
        let vc = makeViewController()

        XCTAssertNil(vc.warningAlertViewModel)
    }

    func testWarningAlertViewModelAfterUploadStarts() {
        let vc = makeViewController()
        mockDocumentUploader.frontUploadStatus = .inProgress

        XCTAssertNotNil(vc.warningAlertViewModel)
    }
}

extension DocumentFileUploadViewControllerTest {
    fileprivate func makeViewController(
        requireLiveCapture: Bool = false,
        isDigitalId: Bool = false
    ) -> DocumentFileUploadViewController {
        return .init(
            requireLiveCapture: requireLiveCapture,
            sheetController: mockSheetController,
            documentUploader: mockDocumentUploader,
            cameraPermissionsManager: mockCameraPermissionsManager,
            appSettingsHelper: mockAppSettingsHelper,
            availableIDTypes: ["driving_license", "passport"],
            isDigitalId: isDigitalId
        )
    }
}
