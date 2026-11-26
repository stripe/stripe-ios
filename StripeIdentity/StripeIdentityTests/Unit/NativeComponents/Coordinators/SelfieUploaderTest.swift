//
//  SelfieUploaderTest.swift
//  StripeIdentityTests
//
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCore

@testable import StripeIdentity

final class SelfieUploaderTest: XCTestCase {
    private var mockAPIClient: IdentityAPIClientTestMock!
    // The image uploader holds the sheet controller weakly, so the test keeps it alive.
    private var mockSheetController: VerificationSheetControllerMock!
    private var uploader: SelfieUploader!
    private let mockUploadMetrics = STPAPIClient.ImageUploadMetrics(timeToUpload: 0, fileSizeBytes: 0)

    override func setUp() {
        super.setUp()
        mockAPIClient = IdentityAPIClientTestMock(
            verificationSessionId: "VS_123",
            ephemeralKeySecret: "EAK_123"
        )
        uploader = makeUploader(isTestMode: true)
    }

    func testUploadImagesInTestModeUsesPlaceholderImage() async throws {
        // Given a captured selfie
        let capturedImages = try makeFaceCaptureData()
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)

        // When the images are uploaded in test mode
        uploader.uploadImages(capturedImages)
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then the requests use the bundled selfie placeholder
        let placeholder = try TestModeImage.selfie.makeCGImage()
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 6)
        XCTAssertEqual(
            uploadRequest(named: "VS_123_face")?.image.pngData(),
            try resizedPNGData(
                for: placeholder,
                maxDimension: IdentityImageUploaderTest.mockConfig.highResImageMaxDimension
            )
        )
        XCTAssertEqual(
            uploadRequest(named: "VS_123_face_full_frame")?.image.pngData(),
            try resizedPNGData(
                for: placeholder,
                maxDimension: IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension
            )
        )
    }

    func testUploadImagesInLiveModeUsesCapturedImage() async throws {
        // Given a live mode uploader and captured selfie
        uploader = makeUploader(isTestMode: false)
        let capturedImages = try makeFaceCaptureData()
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)

        // When the images are uploaded
        uploader.uploadImages(capturedImages)
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then the upload requests use the captured image instead of the placeholder
        let highResRequest = uploadRequest(named: "VS_123_face")
        let lowResRequest = uploadRequest(named: "VS_123_face_full_frame")
        let placeholder = try TestModeImage.selfie.makeCGImage()

        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 6)
        XCTAssertEqual(
            lowResRequest?.image.pngData(),
            try resizedPNGData(
                for: capturedImages.bestMiddle.image,
                maxDimension: IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension
            )
        )
        XCTAssertNotEqual(
            highResRequest?.image.pngData(),
            try resizedPNGData(
                for: placeholder,
                maxDimension: IdentityImageUploaderTest.mockConfig.highResImageMaxDimension
            )
        )
        XCTAssertNotEqual(
            lowResRequest?.image.pngData(),
            try resizedPNGData(
                for: placeholder,
                maxDimension: IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension
            )
        )
    }

    func testMediaPipeDefaultsExpandAllFrontCropsAndPreserveFullFrames() async throws {
        // Given distinct front and side images with an 80-by-160-pixel face at (120, 200)
        // ...and a legacy crop padding that MediaPipe crops don't use
        uploader = makeUploader(isTestMode: false, legacyCropPadding: 0.125)
        let first = makePatternedCapture(colorOffset: 0)
        let best = makePatternedCapture(colorOffset: 1)
        let last = makePatternedCapture(colorOffset: 2)
        let left = makePatternedCapture(colorOffset: 3)
        let right = makePatternedCapture(colorOffset: 4)
        let captures = try XCTUnwrap(
            FaceCaptureData(samples: [first, best, last], leftSide: left, rightSide: right)
        )
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 8)

        // When all captures are uploaded with the default MediaPipe padding
        uploader.uploadImages(captures)
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then each front crop expands the face box and pads it as web does
        let expectedCrop = CGRect(x: 74, y: 65, width: 173, height: 420)
        for (capture, name) in [
            (best, "VS_123_face"),
            (first, "VS_123_face_first_crop_frame"),
            (last, "VS_123_face_last_crop_frame"),
        ] {
            try assertUploadedImage(named: name, matches: capture.image, croppedTo: expectedCrop)
        }

        // ...and all front and side full-frame images retain the complete image
        for (capture, name) in [
            (best, "VS_123_face_full_frame"),
            (first, "VS_123_face_first_full_frame"),
            (last, "VS_123_face_last_full_frame"),
            (left, "VS_123_face_left_full_frame"),
            (right, "VS_123_face_right_full_frame"),
        ] {
            try assertUploadedImage(named: name, matches: capture.image)
        }
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 8)
    }

    func testMediaPipeOverridesDoNotChangeLegacyCropForTheSameImage() async throws {
        // Given the same image and face rect from each detector, with distinct padding settings
        uploader = makeUploader(
            isTestMode: false,
            legacyCropPadding: 0.125,
            mediaPipeCropSidePadding: 0.25,
            mediaPipeCropTopPadding: 0.5,
            mediaPipeCropBottomPadding: 0.125
        )
        let mediaPipeCapture = makePatternedCapture()
        let legacyCapture = makePatternedCapture(isFromMediaPipe: false)
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)

        // When both are uploaded by the same uploader
        uploader.uploadImages(try XCTUnwrap(FaceCaptureData(samples: [legacyCapture, mediaPipeCapture, mediaPipeCapture])))
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then MediaPipe pads the expanded face box with the configured fractions
        try assertUploadedImage(
            named: "VS_123_face",
            matches: mediaPipeCapture.image,
            croppedTo: CGRect(x: 96, y: 34, width: 130, height: 383)
        )

        // ...and legacy retains its configured 10 pixels of padding on every side
        try assertUploadedImage(
            named: "VS_123_face_first_crop_frame",
            matches: legacyCapture.image,
            croppedTo: CGRect(x: 110, y: 190, width: 100, height: 180)
        )
        try assertUploadedImage(named: "VS_123_face_full_frame", matches: mediaPipeCapture.image)
        try assertUploadedImage(named: "VS_123_face_first_full_frame", matches: legacyCapture.image)
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 6)
    }

    func testMediaPipeZeroPaddingCropsToTheExpandedFaceBox() async throws {
        // Given explicit zero MediaPipe padding and nonzero legacy padding
        uploader = makeUploader(
            isTestMode: false,
            legacyCropPadding: 0.5,
            mediaPipeCropSidePadding: 0,
            mediaPipeCropTopPadding: 0,
            mediaPipeCropBottomPadding: 0
        )
        let capture = makePatternedCapture()
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)

        // When the MediaPipe image is uploaded
        uploader.uploadImages(try XCTUnwrap(FaceCaptureData(samples: [capture, capture, capture])))
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then the crop still contains the fixed face box expansion
        try assertUploadedImage(
            named: "VS_123_face",
            matches: capture.image,
            croppedTo: CGRect(x: 118, y: 160, width: 86, height: 209)
        )
    }

    func testMediaPipeCropsStayInsideImageEdges() async throws {
        // Given faces whose padded crops extend beyond opposite image corners
        uploader = makeUploader(isTestMode: false)
        let topLeft = makePatternedCapture(
            faceRect: CGRect(x: 0.0625, y: 0.0625, width: 0.25, height: 0.25)
        )
        let bottomRight = makePatternedCapture(
            faceRect: CGRect(x: 0.6875, y: 0.6875, width: 0.25, height: 0.25)
        )
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)

        // When both images are uploaded
        uploader.uploadImages(try XCTUnwrap(FaceCaptureData(samples: [topLeft, topLeft, bottomRight])))
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Then the crops contain only image pixels, without a border
        try assertUploadedImage(
            named: "VS_123_face_first_crop_frame",
            matches: topLeft.image,
            croppedTo: CGRect(x: 0, y: 0, width: 165, height: 359)
        )
        try assertUploadedImage(
            named: "VS_123_face_last_crop_frame",
            matches: bottomRight.image,
            croppedTo: CGRect(x: 170, y: 241, width: 150, height: 399)
        )
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 6)
    }

    func testRetryFailedUploadsUploadsOnlyFailedFile() async throws {
        // Given a selfie upload where one file failed and the others succeeded
        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let failedFileName = "VS_123_face_first_crop_frame"
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 7)
        uploader.uploadImages(try makeFaceCaptureData())
        await fulfillment(of: Array(uploadRequestExpectations.prefix(6)), timeout: 1)
        mockAPIClient.imageUpload.respondToRequests { request in
            guard request.fileName != failedFileName,
                let file = try? StripeFile.mock(id: request.fileName)
            else {
                return .failure(mockError)
            }
            return .success((file: file, metrics: mockUploadMetrics))
        }
        let failedResult = await uploader.uploadResult()
        XCTAssertThrowsError(try XCTUnwrap(failedResult).get())

        // When the failed uploads are retried
        await uploader.retryFailedUploads()
        await fulfillment(of: [uploadRequestExpectations[6]], timeout: 1)
        let retriedFile = try StripeFile.mock(id: "retried")
        mockAPIClient.imageUpload.respondToRequests(
            with: .success((file: retriedFile, metrics: mockUploadMetrics))
        )

        // Then only the failed file is uploaded again, and the other files are kept
        let result = await uploader.uploadResult()
        let fileData = try XCTUnwrap(result).get()
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.last?.fileName, failedFileName)
        XCTAssertEqual(fileData.firstHighResFile.id, "retried")
        XCTAssertEqual(fileData.bestHighResFile.id, "VS_123_face")
        XCTAssertEqual(fileData.firstLowResFile.id, "VS_123_face_first_full_frame")
    }

    func testResetCancelsTheRunningUploads() async throws {
        // Given selfie uploads that are still running
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)
        uploader.uploadImages(try makeFaceCaptureData())
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // When the uploader resets
        uploader.reset()

        // Then every upload request is cancelled
        XCTAssertEqual(mockAPIClient.imageUpload.cancellationHistory.count, 6)
    }

    @MainActor
    func testResetAfterTheUploadFinishedReturnsNoResult() async throws {
        // Given a save that waits for the selfie uploads
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 6)
        uploader.uploadImages(try makeFaceCaptureData())
        await fulfillment(of: uploadRequestExpectations, timeout: 1)
        let resultTask = Task { await uploader.uploadResult() }
        await Task.yield()

        // When the requests succeed, and the uploader resets before the result reaches the save
        mockAPIClient.imageUpload.respondToRequests(
            with: .success((file: try FileMock.identityDocument.make(), metrics: mockUploadMetrics))
        )
        uploader.reset()

        // Then the save gets no result, because the reset discarded the capture
        let result = await resultTask.value
        XCTAssertNil(result)
    }
}

private extension SelfieUploaderTest {
    func uploadRequest(
        named fileName: String
    ) -> IdentityAPIClientTestMock.ImageUploadRequestParams? {
        return mockAPIClient.imageUpload.requestHistory.first { $0.fileName == fileName }
    }

    func makeUploader(
        isTestMode: Bool,
        legacyCropPadding: CGFloat = 0.5,
        mediaPipeCropSidePadding: CGFloat? = nil,
        mediaPipeCropTopPadding: CGFloat? = nil,
        mediaPipeCropBottomPadding: CGFloat? = nil
    ) -> SelfieUploader {
        mockSheetController = VerificationSheetControllerMock(
            apiClient: mockAPIClient,
            analyticsClient: .init(verificationSessionId: "")
        )
        let config = IdentityImageUploaderTest.mockConfig
        return SelfieUploader(
            imageUploader: IdentityImageUploader(
                configuration: .init(
                    filePurpose: config.filePurpose,
                    highResImageCompressionQuality: config.highResImageCompressionQuality,
                    highResImageCropPadding: legacyCropPadding,
                    highResImageMaxDimension: config.highResImageMaxDimension,
                    lowResImageCompressionQuality: config.lowResImageCompressionQuality,
                    lowResImageMaxDimension: config.lowResImageMaxDimension
                ),
                sheetController: mockSheetController
            ),
            isTestMode: isTestMode,
            mediaPipeCropSidePadding: mediaPipeCropSidePadding,
            mediaPipeCropTopPadding: mediaPipeCropTopPadding,
            mediaPipeCropBottomPadding: mediaPipeCropBottomPadding
        )
    }

    func makePatternedCapture(
        colorOffset: Int = 0,
        faceRect: CGRect = CGRect(x: 0.375, y: 0.3125, width: 0.25, height: 0.25),
        isFromMediaPipe: Bool = true
    ) -> FaceScannerInputOutput {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 640), format: format).image { context in
            for y in stride(from: 0, to: 640, by: 16) {
                for x in stride(from: 0, to: 320, by: 16) {
                    UIColor(
                        red: CGFloat(x) / 320,
                        green: CGFloat(y) / 640,
                        blue: CGFloat(colorOffset) / 4,
                        alpha: 1
                    ).setFill()
                    context.fill(CGRect(x: x, y: y, width: 16, height: 16))
                }
            }
        }
        return FaceScannerInputOutput(
            image: image.cgImage!,
            scannerOutput: FaceScannerOutput(
                faceDetectorOutput: .init(predictions: [.init(rect: faceRect, score: 1)]),
                cameraProperties: nil,
                motionBlurResult: nil,
                isFromMediaPipe: isFromMediaPipe,
                isValid: true
            ),
            cameraExifMetadata: nil
        )
    }

    func assertUploadedImage(
        named fileName: String,
        matches image: CGImage,
        croppedTo crop: CGRect? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let request = try XCTUnwrap(uploadRequest(named: fileName), file: file, line: line)
        let expectedImage: CGImage
        let maxDimension: Int
        if let crop {
            expectedImage = try XCTUnwrap(image.cropping(to: crop), file: file, line: line)
            maxDimension = IdentityImageUploaderTest.mockConfig.highResImageMaxDimension
        } else {
            expectedImage = image
            maxDimension = IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension
        }
        XCTAssertEqual(
            request.image.pngData(),
            try resizedPNGData(for: expectedImage, maxDimension: maxDimension),
            fileName,
            file: file,
            line: line
        )
    }

    func makeFaceCaptureData() throws -> FaceCaptureData {
        let image = try XCTUnwrap(CapturedImageMock.frontDriversLicense.image.cgImage)
        let samples = [0.7, 0.8, 0.9].map { score in
            FaceScannerInputOutput(
                image: image,
                scannerOutput: FaceScannerOutput(
                    faceDetectorOutput: .init(
                        predictions: [
                            .init(
                                rect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                score: score
                            ),
                        ]
                    ),
                    cameraProperties: nil,
                    motionBlurResult: nil,
                    isValid: true
                ),
                cameraExifMetadata: nil
            )
        }
        return try XCTUnwrap(FaceCaptureData(samples: samples))
    }

    func resizedPNGData(for image: CGImage, maxDimension: Int) throws -> Data {
        let resizedImage = try image.scaledDown(
            toMaxPixelDimension: CGSize(width: maxDimension, height: maxDimension)
        )
        return try XCTUnwrap(UIImage(cgImage: resizedImage).pngData())
    }
}
