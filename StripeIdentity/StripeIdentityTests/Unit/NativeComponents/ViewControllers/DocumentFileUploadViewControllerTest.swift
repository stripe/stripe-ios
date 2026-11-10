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

    func testTakePhotoCameraPermissions() {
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
        wait(for: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)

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

    func testTakePhotoCameraPermissionsGrantedDoesNotLogAnalytics() {
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        vc.takePhoto()
        XCTAssertTrue(mockCameraPermissionsManager.didRequestCameraAccess)

        mockCameraPermissionsManager.respondToRequest(granted: true)
        wait(for: [mockCameraPermissionsManager.didCompleteExpectation], timeout: 1)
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

    func testSelectFileFromSystem() {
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
        wait(for: [mockDocumentUploader.uploadImagesExp], timeout: 1)
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
        XCTAssertNil(mockDocumentUploader.uploadedDocumentScannerOutput)
        XCTAssertEqual(mockDocumentUploader.uploadMethod, .fileUpload)
    }

    func testUnreadableFileCanBeRetried() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let vc = makeViewController()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image])

        // Given an unreadable image selected for the front of the document
        vc.didTapSelect(for: .front, from: UIButton())
        vc.documentPicker(picker, didPickDocumentsAt: [url])
        waitForImageLoading(vc)

        // Then loading ends with an explanation and no upload
        XCTAssertFalse(vc.isLoadingFrontImageFile)
        XCTAssertNil(mockDocumentUploader.uploadedSide)
        let alert = try XCTUnwrap(vc.test_presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.message, "We couldn't read this image. Please select another image.")
        XCTAssertEqual(alert.actions.map { $0.title }, ["OK"])

        // When the same side is selected again with a valid image, it uploads
        vc.didTapSelect(for: .front, from: UIButton())
        vc.documentPicker(picker, didPickDocumentsAt: [mockImageURL])
        wait(for: [mockDocumentUploader.uploadImagesExp], timeout: 1)
        waitForImageLoading(vc)
        XCTAssertFalse(vc.isLoadingFrontImageFile)
        XCTAssertEqual(mockDocumentUploader.uploadedSide, .front)
    }

    func testMissingFileDisplaysRetryableError() throws {
        let vc = makeViewController()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        vc.didTapSelect(for: .back, from: UIButton())
        vc.documentPicker(picker, didPickDocumentsAt: [url])
        waitForImageLoading(vc)

        XCTAssertFalse(vc.isLoadingBackImageFile)
        XCTAssertNil(mockDocumentUploader.uploadedSide)
        let alert = try XCTUnwrap(vc.test_presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.message, "We couldn't read this image. Please select another image.")
    }

    private func waitForImageLoading(_ vc: DocumentFileUploadViewController) {
        vc.imageLoadingQueue.sync {}
        let completed = expectation(description: "Image loading UI updated")
        DispatchQueue.main.async { completed.fulfill() }
        wait(for: [completed], timeout: 1)
    }

    func testContinueButton() {
        let vc = makeViewController()

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!
        let backFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentBack)!

        // Mock that files have been uploaded
        mockDocumentUploader.frontUploadPromise.resolve(with: frontFileData)
        mockDocumentUploader.backUploadPromise.resolve(with: backFileData)

        // mock front upload delegate
        vc.documentUploaderDidUploadFront(mockDocumentUploader)
        // click continue button to upload back
        vc.didTapContinueButton()
        // Verify data saved and transitioned to next screen
        let e = expectation(description: "back upload result")
        mockDocumentUploader.frontUploadPromise.observe { _ in
            guard case .success(let front) = self.mockSheetController.frontUploadedDocumentsResult else {
                return XCTFail("Expected success result")
            }
            guard case .success(let back) = self.mockSheetController.backUploadedDocumentsResult else {
                return XCTFail("Expected success result")
            }
            XCTAssertEqual(front, frontFileData)
            XCTAssertEqual(back, backFileData)
            e.fulfill()
        }
        waitForExpectations(timeout: 1)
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
