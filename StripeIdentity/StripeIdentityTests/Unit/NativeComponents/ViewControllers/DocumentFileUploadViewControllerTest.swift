//
//  DocumentFileUploadViewControllerTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 1/18/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
import ImageIO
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

    func testSelectPhotoFromLibraryDownsamplesToUploadSize() {
        // Given a 3024x4032 photo and an uploader that keeps at most 1000px
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        vc.selectPhotoFromLibrary()
        guard let pickerController = vc.test_presentedViewController as? UIImagePickerController
        else {
            return XCTFail("Expected UIImagePickerController")
        }

        // When the user picks the photo, which the picker also provides as a file
        vc.imagePickerController(
            pickerController,
            didFinishPickingMediaWithInfo: [.imageURL: mockImageURL, .originalImage: mockImage]
        )

        // Then the image handed to the uploader is already scaled down
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.width, 750)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.height, 1000)
    }

    func testPhotoWithoutFileUploadsUpright() throws {
        // Given a portrait photo the way the camera returns it: only a UIImage, whose pixels are
        // landscape and whose imageOrientation rotates them to portrait
        let photo = try XCTUnwrap(UIImage(data: makeRotatedPortraitJPEG()))
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        // The simulator has no camera; the library picker takes the same path when it gives no file
        vc.selectPhotoFromLibrary()
        guard let pickerController = vc.test_presentedViewController as? UIImagePickerController
        else {
            return XCTFail("Expected UIImagePickerController")
        }

        // When the user picks the photo
        vc.imagePickerController(
            pickerController,
            didFinishPickingMediaWithInfo: [.originalImage: photo]
        )

        // Then the uploader gets it upright, scaled to its 1000px max
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.width, 750)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.height, 1000)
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
        // Verify the 3024x4032 file is decoded at the uploader's max size (1000px in the mock)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.width, 750)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.height, 1000)
    }

    func testSelectFileFromSystemUploadsUpright() throws {
        // Given a portrait photo file whose pixels are landscape and whose EXIF orientation rotates them
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rotated_portrait.jpg")
        try makeRotatedPortraitJPEG().write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let vc = makeViewController()
        vc.didTapSelect(for: .front, from: UIButton())
        vc.selectFileFromSystem()
        guard
            let documentPicker = vc.test_presentedViewController as? UIDocumentPickerViewController
        else {
            return XCTFail("Expected UIDocumentPickerViewController")
        }

        // When the user picks the file
        vc.documentPicker(documentPicker, didPickDocumentsAt: [url])

        // Then the uploader gets it upright, scaled to its 1000px max
        wait(for: [mockDocumentUploader.uploadImagesExp], timeout: 1)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.width, 750)
        XCTAssertEqual(mockDocumentUploader.uploadedImage?.height, 1000)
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

    /// A 1600x1200 JPEG with EXIF orientation 6, so it displays as 1200x1600,
    /// the way an iPhone saves a portrait photo.
    fileprivate func makeRotatedPortraitJPEG() -> Data {
        let context = CGContext(
            data: nil,
            width: 1600,
            height: 1200,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(
            destination,
            context.makeImage()!,
            [kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue] as CFDictionary
        )
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
