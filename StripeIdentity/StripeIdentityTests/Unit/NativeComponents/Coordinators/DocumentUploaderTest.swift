//
//  DocumentUploaderTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 1/7/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import CoreMedia
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCameraCore

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCore

@testable import StripeIdentity

final class DocumentUploaderTest: XCTestCase {

    var uploader: DocumentUploader!
    private var mockDelegate: MockDocumentUploaderDelegate!
    var mockAPIClient: IdentityAPIClientTestMock!
    // The image uploader holds the sheet controller weakly, so the test keeps it alive.
    private var mockSheetController: VerificationSheetControllerMock!
    var mockStripeFile: StripeFile!
    var mockUploadMetrics = STPAPIClient.ImageUploadMetrics(
        timeToUpload: 0,
        fileSizeBytes: 0
    )

    let mockVS = "VS_123"
    let mockEAK = "EAK_123"
    let mockConfig = IdentityImageUploaderTest.mockConfig
    let mockExifData = CameraExifMetadata(exifDictionary: [
        kCGImagePropertyExifBrightnessValue: Double(0.5),
        kCGImagePropertyExifLensModel: "mock_model",
        kCGImagePropertyExifFocalLength: Double(33),
    ])
    let mockImage = CapturedImageMock.frontDriversLicense.image.cgImage!

    // This is the bounds of the document in the mock photo in image-coordinates
    // This must be a landscape region for the test to work
    static let mockRegionOfInterest = CGRect(
        x: 0.03042328042,
        y: 0.3115079365,
        width: 0.8908730159,
        height: 0.4164186508
    )

    static let mockDocumentScannerOutputLegacy = DocumentScannerOutput.legacy(
        .init(
            classification: .idCardFront,
            documentBounds: mockRegionOfInterest,
            allClassificationScores: [
                .idCardFront: 0.9,
                .idCardBack: 0.8,
                .passport: 0.7,
                .invalid: 0.6,
            ]
        ),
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
                exposureDuration: CMTime(value: 250, timescale: 1000),
                cameraDeviceType: .builtInDualCamera,
                isVirtualDevice: true,
                lensPosition: 0.3,
                exposureISO: 0.4,
                isAdjustingFocus: false
            )
        ),
        .init(isBlurry: false, variance: 0.1)
    )

    override func setUp() {
        super.setUp()
        mockStripeFile = try! FileMock.identityDocument.make()
        mockAPIClient = IdentityAPIClientTestMock(
            verificationSessionId: mockVS,
            ephemeralKeySecret: mockEAK
        )
        uploader = makeUploader()
        mockDelegate = MockDocumentUploaderDelegate()
        uploader.delegate = mockDelegate
    }

    func testUploadImagesInTestModeUsesPlaceholderImages() async throws {
        // Given a test mode uploader
        uploader = makeUploader(isTestMode: true)
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 4)

        // When real front and back document images are provided
        for side in [DocumentSide.front, .back] {
            uploader.uploadImages(
                for: side,
                originalImage: mockImage,
                documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
                exifMetadata: mockExifData,
                method: .autoCapture
            )
        }
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then every request uses the correct bundled placeholder without cropping
        let frontPlaceholder = try TestModeImage.documentFront.makeCGImage()
        let backPlaceholder = try TestModeImage.documentBack.makeCGImage()
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 4)
        XCTAssertEqual(
            uploadRequest(named: "\(mockVS)_front")?.image.pngData(),
            try resizedPNGData(
                for: frontPlaceholder,
                maxDimension: mockConfig.highResImageMaxDimension
            )
        )
        XCTAssertEqual(
            uploadRequest(named: "\(mockVS)_front_full_frame")?.image.pngData(),
            try resizedPNGData(
                for: frontPlaceholder,
                maxDimension: mockConfig.lowResImageMaxDimension
            )
        )
        XCTAssertEqual(
            uploadRequest(named: "\(mockVS)_back")?.image.pngData(),
            try resizedPNGData(
                for: backPlaceholder,
                maxDimension: mockConfig.highResImageMaxDimension
            )
        )
        XCTAssertEqual(
            uploadRequest(named: "\(mockVS)_back_full_frame")?.image.pngData(),
            try resizedPNGData(
                for: backPlaceholder,
                maxDimension: mockConfig.lowResImageMaxDimension
            )
        )

        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )
    }

    func testUploadImagesInTestModeWithoutROIUsesPlaceholderImage() async throws {
        // Given a test mode uploader and no document scanner output
        uploader = makeUploader(isTestMode: true)
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        // When a real front document image is provided
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: nil,
            exifMetadata: nil,
            method: .fileUpload
        )
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then only the bundled front placeholder is uploaded at high resolution
        let frontPlaceholder = try TestModeImage.documentFront.makeCGImage()
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 1)
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.first?.fileName, "\(mockVS)_front")
        XCTAssertEqual(
            mockAPIClient.imageUpload.requestHistory.first?.image.pngData(),
            try resizedPNGData(
                for: frontPlaceholder,
                maxDimension: mockConfig.highResImageMaxDimension
            )
        )

        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )
    }

    // Tests the happy path where both images are uploaded successfully
    func testUploadImagesWithROISuccess() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 2)
        let method = StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod.autoCapture

        // Upload images
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: method
        )

        // Verify a request is made for each of the high & low res uploads
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Sort requests by fileName since order of requests isn't determinate
        let uploadRequests = mockAPIClient.imageUpload.requestHistory.sorted(by: {
            $0.fileName < $1.fileName
        })
        let highResRequest = uploadRequests[0]
        let lowResRequest = uploadRequests[1]

        XCTAssertEqual(uploadRequests.count, 2)

        XCTAssertEqual(highResRequest.fileName, "\(mockVS)_front")
        XCTAssertEqual(lowResRequest.fileName, "\(mockVS)_front_full_frame")

        // Verify high res image was cropped & low res wasn't based on which is
        // in portrait mode
        XCTAssertLessThan(
            highResRequest.image.size.height,
            CGFloat(mockConfig.highResImageMaxDimension)
        )
        XCTAssertEqual(
            highResRequest.image.size.width,
            CGFloat(mockConfig.highResImageMaxDimension)
        )
        XCTAssertEqual(lowResRequest.image.size.height, CGFloat(mockConfig.lowResImageMaxDimension))
        XCTAssertLessThan(
            lowResRequest.image.size.width,
            CGFloat(mockConfig.lowResImageMaxDimension)
        )

        // Verify the upload completes after API responds to request
        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )

        let result = await uploader.frontUploadResult()
        let data = try XCTUnwrap(result).get()
        DocumentUploaderTest.verifyFileData(
            data,
            expectedHighResImage: mockStripeFile.id,
            expectedLowResImage: mockStripeFile.id,
            expectedUploadMethod: method
        )
    }

    // Tests the happy path where one uncropped image is uploaded successfully
    // because there is no ROI
    func testUploadImagesNoROISuccess() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        // Upload images
        let method = StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod.fileUpload
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: nil,
            exifMetadata: nil,
            method: method
        )

        // Verify a request is made for the high res upload
        await fulfillment(of: uploadRequestExpectations, timeout: 1)
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 1)

        guard let uploadRequest = mockAPIClient.imageUpload.requestHistory.first else {
            return XCTFail("Expected an upload request")
        }
        XCTAssertEqual(uploadRequest.fileName, "\(mockVS)_front")
        XCTAssertEqual(
            uploadRequest.image.size.height,
            CGFloat(mockConfig.highResImageMaxDimension)
        )
        XCTAssertLessThan(
            uploadRequest.image.size.width,
            CGFloat(mockConfig.highResImageMaxDimension)
        )

        // Verify the upload completes after API responds to request
        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )

        let result = await uploader.frontUploadResult()
        let data = try XCTUnwrap(result).get()
        XCTAssertEqual(data.highResImage, mockStripeFile.id)
        XCTAssertNil(data.lowResImage)
        XCTAssertEqual(data.uploadMethod, method)
    }

    // Tests when the image upload errors
    func testUploadImagesError() async throws {
        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)
        let method = StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod.fileUpload

        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: nil,
            exifMetadata: mockExifData,
            method: method
        )

        // Verify a request is made for the high res upload
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Verify the upload completes after API responds to request
        mockAPIClient.imageUpload.respondToRequests(with: .failure(mockError))
        let result = await uploader.frontUploadResult()
        XCTAssertThrowsError(try XCTUnwrap(result).get()) { error in
            XCTAssertTrue((error as NSError).isEqual(mockError))
        }
    }

    func testRetryFailedUploadsUploadsOnlyFailedFile() async throws {
        // Given a front upload where the high-res file failed and the low-res file succeeded
        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let highResFileName = "\(mockVS)_front"
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 3)
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )
        await fulfillment(of: Array(uploadRequestExpectations.prefix(2)), timeout: 1)
        let lowResFile = try StripeFile.mock(id: "low_res")
        mockAPIClient.imageUpload.respondToRequests { request in
            request.fileName == highResFileName
                ? .failure(mockError)
                : .success((file: lowResFile, metrics: mockUploadMetrics))
        }
        _ = await uploader.frontUploadResult()
        XCTAssertEqual(uploader.frontUploadStatus, .error(mockError))

        // When the failed uploads are retried
        await uploader.retryFailedUploads(for: .front)
        await fulfillment(of: [uploadRequestExpectations[2]], timeout: 1)
        let highResFile = try StripeFile.mock(id: "high_res")
        mockAPIClient.imageUpload.respondToRequests(
            with: .success((file: highResFile, metrics: mockUploadMetrics))
        )

        // Then only the high-res file is uploaded again, and the low-res file is kept
        let result = await uploader.frontUploadResult()
        let fileData = try XCTUnwrap(result).get()
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.last?.fileName, highResFileName)
        XCTAssertEqual(fileData.highResImage, "high_res")
        XCTAssertEqual(fileData.lowResImage, "low_res")
        XCTAssertEqual(uploader.frontUploadStatus, .complete)
    }

    @MainActor
    func testResetDuringRetryDoesNotUploadOldImagesAgain() async throws {
        // Given a front upload where the high-res file failed and the low-res file is still uploading
        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let highResFileName = "\(mockVS)_front"
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 3)
        let unexpectedUpload = uploadRequestExpectations[2]
        unexpectedUpload.isInverted = true
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )
        await fulfillment(of: Array(uploadRequestExpectations.prefix(2)), timeout: 1)
        mockAPIClient.imageUpload.respondToRequests { request in
            request.fileName == highResFileName ? .failure(mockError) : nil
        }
        _ = await uploader.frontUploadResult()

        // When a retry waits for the low-res file, and the uploader resets, which cancels the low-res file
        let retryProgress = RetryProgress()
        let retryTask = Task {
            await uploader.retryFailedUploads(for: .front)
            retryProgress.didReturn = true
        }
        // Let the retry run until it waits for the low-res file.
        await Task.yield()
        XCTAssertFalse(retryProgress.didReturn, "The retry must wait for the low-res file")
        uploader.reset()
        await retryTask.value

        // Then neither file of the old capture is uploaded again
        await fulfillment(of: [unexpectedUpload], timeout: 0.1)
        XCTAssertEqual(uploader.frontUploadStatus, .notStarted)
    }

    func testResetCancelsTheRunningUploads() async {
        // Given front and back uploads that are still running
        await fulfillment(of: uploadMockFrontAndBack(), timeout: 1)

        // When the uploader resets
        uploader.reset()

        // Then every upload request is cancelled
        XCTAssertEqual(mockAPIClient.imageUpload.cancellationHistory.count, 4)
    }

    func testUploadingASideAgainCancelsItsRunningUpload() async {
        // Given a front upload that is still running
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 4)
        let uploadFront = {
            self.uploader.uploadImages(
                for: .front,
                originalImage: self.mockImage,
                documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
                exifMetadata: self.mockExifData,
                method: .autoCapture
            )
        }
        uploadFront()
        await fulfillment(of: Array(uploadRequestExpectations.prefix(2)), timeout: 1)

        // When the user captures the front again
        uploadFront()
        await fulfillment(of: Array(uploadRequestExpectations.suffix(2)), timeout: 1)

        // Then only the first front upload is cancelled
        XCTAssertEqual(
            mockAPIClient.imageUpload.cancellationHistory.map(\.fileName).sorted(),
            ["\(mockVS)_front", "\(mockVS)_front_full_frame"]
        )
    }

    @MainActor
    func testResetWhileWaitingForTheUploadReturnsNoResult() async {
        // Given a save that waits for a front upload that is still running
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 2)
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )
        await fulfillment(of: uploadRequestExpectations, timeout: 1)
        let resultTask = Task { await uploader.frontUploadResult() }
        await Task.yield()

        // When the uploader resets, which cancels the upload
        uploader.reset()

        // Then the save gets no result, the same as for an upload that was never started
        let result = await resultTask.value
        XCTAssertNil(result)
    }

    @MainActor
    func testResetAfterTheUploadFinishedReturnsNoResult() async {
        // Given a save that waits for a front upload
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 2)
        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )
        await fulfillment(of: uploadRequestExpectations, timeout: 1)
        let resultTask = Task { await uploader.frontUploadResult() }
        await Task.yield()

        // When the requests succeed, and the uploader resets before the result reaches the save
        mockAPIClient.imageUpload.respondToRequests(
            with: .success((file: mockStripeFile, metrics: mockUploadMetrics))
        )
        uploader.reset()

        // Then the save gets no result, because the reset discarded the capture
        let result = await resultTask.value
        XCTAssertNil(result)
    }

    // Test that both images for the front side of the doc are uploaded
    func testUploadImagesForFrontSide() async throws {
        try await verifyUploadSide(
            .front,
            getThisSideUploadResult: { await uploader.frontUploadResult() },
            getOtherSideUploadResult: { await uploader.backUploadResult() },
            getThisSideUploadStatus: { uploader.frontUploadStatus }
        )
    }

    // Test that both images for the back side of the doc are uploaded
    func testUploadImagesForBackSide() async throws {
        try await verifyUploadSide(
            .back,
            getThisSideUploadResult: { await uploader.backUploadResult() },
            getOtherSideUploadResult: { await uploader.frontUploadResult() },
            getThisSideUploadStatus: { uploader.backUploadStatus }
        )
    }

    // Start to upload some images and reset them before they've completed upload
    func testResetFromInProgress() async {
        let uploadRequestExpectations = uploadMockFrontAndBack()

        // Upload state should be "in progress"
        XCTAssertEqual(uploader.frontUploadStatus, .inProgress)
        XCTAssertEqual(uploader.backUploadStatus, .inProgress)

        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Reset
        uploader.reset()

        // Verify status is reset
        XCTAssertEqual(uploader.frontUploadStatus, .notStarted)
        XCTAssertEqual(uploader.backUploadStatus, .notStarted)
        let resetFrontResult = await uploader.frontUploadResult()
        let resetBackResult = await uploader.backUploadResult()
        XCTAssertNil(resetFrontResult)
        XCTAssertNil(resetBackResult)

        // Ensure status doesn't update when uploads complete
        let staleStatusUpdate = expectation(description: "Stale upload updates status")
        staleStatusUpdate.isInverted = true
        mockDelegate.callback = {
            staleStatusUpdate.fulfill()
        }
        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )
        await fulfillment(of: [staleStatusUpdate], timeout: 0.1)

        XCTAssertEqual(uploader.frontUploadStatus, .notStarted)
        XCTAssertEqual(uploader.backUploadStatus, .notStarted)
        let completedFrontResult = await uploader.frontUploadResult()
        let completedBackResult = await uploader.backUploadResult()
        XCTAssertNil(completedFrontResult)
        XCTAssertNil(completedBackResult)
    }

    func testResetFromComplete() async {
        let uploadRequestExpectations = uploadMockFrontAndBack()

        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )
        _ = await uploader.frontUploadResult()
        _ = await uploader.backUploadResult()

        XCTAssertEqual(uploader.frontUploadStatus, .complete)
        XCTAssertEqual(uploader.backUploadStatus, .complete)

        // Reset
        uploader.reset()

        // Verify status is reset
        XCTAssertEqual(uploader.frontUploadStatus, .notStarted)
        XCTAssertEqual(uploader.backUploadStatus, .notStarted)
        let resetFrontResult = await uploader.frontUploadResult()
        let resetBackResult = await uploader.backUploadResult()
        XCTAssertNil(resetFrontResult)
        XCTAssertNil(resetBackResult)
    }
}

private extension DocumentUploaderTest {
    func uploadRequest(
        named fileName: String
    ) -> IdentityAPIClientTestMock.ImageUploadRequestParams? {
        return mockAPIClient.imageUpload.requestHistory.first { $0.fileName == fileName }
    }

    func makeUploader(isTestMode: Bool = false) -> DocumentUploader {
        mockSheetController = VerificationSheetControllerMock(
            apiClient: mockAPIClient,
            analyticsClient: .init(verificationSessionId: "")
        )
        return DocumentUploader(
            imageUploader: IdentityImageUploader(
                configuration: mockConfig,
                sheetController: mockSheetController
            ),
            isTestMode: isTestMode
        )
    }

    func resizedPNGData(for image: CGImage, maxDimension: Int) throws -> Data {
        let resizedImage = try image.scaledDown(
            toMaxPixelDimension: CGSize(width: maxDimension, height: maxDimension)
        )
        return try XCTUnwrap(UIImage(cgImage: resizedImage).pngData())
    }

    func uploadMockFrontAndBack() -> [XCTestExpectation] {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 4)

        uploader.uploadImages(
            for: .front,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )
        uploader.uploadImages(
            for: .back,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )

        return uploadRequestExpectations
    }

    static func verifyFileData(
        _ data: StripeAPI.VerificationPageDataDocumentFileData,
        expectedHighResImage: String,
        expectedLowResImage: String?,
        expectedUploadMethod: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(data.backScore?.value, 0.8, "backScore", file: file, line: line)
        XCTAssertEqual(data.brightnessValue?.value, 0.5, "brightnessValue", file: file, line: line)
        XCTAssertEqual(
            data.cameraLensModel,
            "mock_model",
            "cameraLensModel",
            file: file,
            line: line
        )
        XCTAssertEqual(data.exposureDuration, 250, "exposureDuration", file: file, line: line)
        XCTAssertEqual(data.exposureIso?.value, 0.4, "exposureIso", file: file, line: line)
        XCTAssertEqual(data.focalLength?.value, 33, "focalLength", file: file, line: line)
        XCTAssertEqual(data.frontCardScore?.value, 0.9, "frontCardScore", file: file, line: line)
        XCTAssertEqual(
            data.highResImage,
            expectedHighResImage,
            "highResImage",
            file: file,
            line: line
        )
        XCTAssertEqual(data.invalidScore?.value, 0.6, "invalidScore", file: file, line: line)
        XCTAssertEqual(data.iosBarcodeDecoded, true, "iosBarcodeDecoded", file: file, line: line)
        XCTAssertEqual(
            data.iosBarcodeSymbology,
            "pdf417",
            "iosBarcodeSymbology",
            file: file,
            line: line
        )
        XCTAssertEqual(
            data.iosTimeToFindBarcode,
            1000,
            "iosTimeToFindBarcode",
            file: file,
            line: line
        )
        XCTAssertEqual(data.isVirtualCamera, true, "isVirtualCamera", file: file, line: line)
        XCTAssertEqual(data.lowResImage, expectedLowResImage, "lowResImage", file: file, line: line)
        XCTAssertEqual(data.passportScore?.value, 0.7, "passportScore", file: file, line: line)
        XCTAssertEqual(
            data.uploadMethod,
            expectedUploadMethod,
            "uploadMethod",
            file: file,
            line: line
        )
    }

    func verifyUploadSide(
        _ side: DocumentSide,
        getThisSideUploadResult: () async -> Result<StripeAPI.VerificationPageDataDocumentFileData, Error>?,
        getOtherSideUploadResult: () async -> Result<StripeAPI.VerificationPageDataDocumentFileData, Error>?,
        getThisSideUploadStatus: () -> DocumentUploader.UploadStatus
    ) async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 2)
        var delegateCallCount = 0

        mockDelegate.callback = {
            delegateCallCount += 1
        }

        XCTAssertEqual(getThisSideUploadStatus(), .notStarted)
        XCTAssertEqual(delegateCallCount, 0)

        // Upload images
        uploader.uploadImages(
            for: side,
            originalImage: mockImage,
            documentScannerOutput: DocumentUploaderTest.mockDocumentScannerOutputLegacy,
            exifMetadata: mockExifData,
            method: .autoCapture
        )

        XCTAssertEqual(getThisSideUploadStatus(), .inProgress)
        XCTAssertEqual(delegateCallCount, 1)

        // Verify a request is made for each of the high & low res uploads
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        XCTAssertEqual(getThisSideUploadStatus(), .inProgress)
        XCTAssertEqual(delegateCallCount, 1)

        // Sort requests by fileName since order of requests isn't determinate
        let uploadRequests = mockAPIClient.imageUpload.requestHistory.sorted(by: {
            $0.fileName < $1.fileName
        })
        let highResRequest = uploadRequests[0]
        let lowResRequest = uploadRequests[1]

        XCTAssertEqual(uploadRequests.count, 2)

        XCTAssertEqual(highResRequest.fileName, "\(mockVS)_\(side.rawValue)")
        XCTAssertEqual(lowResRequest.fileName, "\(mockVS)_\(side.rawValue)_full_frame")

        // Verify only this side is uploading
        let otherSideUploadResult = await getOtherSideUploadResult()
        XCTAssertNil(otherSideUploadResult)

        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )

        guard let result = await getThisSideUploadResult() else {
            return XCTFail("Expected non-nil \(side.rawValue) upload result")
        }
        let fileData = try result.get()
        DocumentUploaderTest.verifyFileData(
            fileData,
            expectedHighResImage: mockStripeFile.id,
            expectedLowResImage: mockStripeFile.id,
            expectedUploadMethod: .autoCapture
        )

        XCTAssertEqual(getThisSideUploadStatus(), .complete)
        XCTAssertEqual(delegateCallCount, 2)
    }
}

private final class RetryProgress {
    var didReturn = false
}

private class MockDocumentUploaderDelegate: DocumentUploaderDelegate {
    func documentUploaderDidUploadFront(_ documentUploader: DocumentUploaderProtocol) {}

    func documentUploaderDidUploadBack(_ documentUploader: DocumentUploaderProtocol) {}

    var callback: () -> Void = {}

    func documentUploaderDidUpdateStatus(_ documentUploader: DocumentUploader) {
        callback()
    }
}

extension DocumentUploader.UploadStatus: Equatable {
    public static func == (
        lhs: DocumentUploader.UploadStatus,
        rhs: DocumentUploader.UploadStatus
    ) -> Bool {
        switch (lhs, rhs) {
        case (.notStarted, .notStarted),
            (.inProgress, .inProgress),
            (.complete, .complete):
            return true
        case (.error(let leftError), .error(let rightError)):
            return (leftError as NSError).isEqual(rightError as NSError)
        default:
            return false
        }
    }
}
