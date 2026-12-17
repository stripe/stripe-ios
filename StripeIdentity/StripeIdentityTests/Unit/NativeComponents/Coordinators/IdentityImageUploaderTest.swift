//
//  IdentityImageUploaderTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 5/31/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import XCTest

// swift-format-ignore
@testable @_spi(InternalOnlyAPI) import StripeCore

@testable import StripeIdentity

final class IdentityImageUploaderTest: XCTestCase {
    static let mockConfig = IdentityImageUploader.Configuration(
        filePurpose: "mock_purpose",
        highResImageCompressionQuality: 0.9,
        highResImageCropPadding: 0,
        highResImageMaxDimension: 600,
        lowResImageCompressionQuality: 0.8,
        lowResImageMaxDimension: 200
    )

    let mockImage = CapturedImageMock.frontDriversLicense.image.cgImage!

    var mockAPIClient: IdentityAPIClientTestMock!
    var uploader: IdentityImageUploader!
    var mockAnalyticsClient: MockAnalyticsClientV2!
    // The uploader holds the sheet controller weakly, so the test keeps it alive.
    var mockSheetController: VerificationSheetControllerMock!
    var mockStripeFile: StripeFile!
    var mockUploadMetrics = STPAPIClient.ImageUploadMetrics(
        timeToUpload: 0,
        fileSizeBytes: 0
    )

    override func setUp() {
        super.setUp()
        mockStripeFile = try! FileMock.identityDocument.make()
        mockAPIClient = IdentityAPIClientTestMock(
            verificationSessionId: "VS_123",
            ephemeralKeySecret: "EAK_123"
        )
        mockAnalyticsClient = MockAnalyticsClientV2()
        mockSheetController = VerificationSheetControllerMock(
            apiClient: mockAPIClient,
            analyticsClient: IdentityAnalyticsClient(
                verificationSessionId: "",
                analyticsClient: mockAnalyticsClient
            )
        )
        uploader = IdentityImageUploader(
            configuration: IdentityImageUploaderTest.mockConfig,
            sheetController: mockSheetController
        )
    }

    func testSetup() {
        // The config max dimensions must be smaller than the image size for
        // this test to be valid
        XCTAssertLessThan(
            IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension,
            mockImage.width
        )
        XCTAssertLessThan(
            IdentityImageUploaderTest.mockConfig.lowResImageMaxDimension,
            mockImage.height
        )
        XCTAssertLessThan(
            IdentityImageUploaderTest.mockConfig.highResImageMaxDimension,
            mockImage.width
        )
        XCTAssertLessThan(
            IdentityImageUploaderTest.mockConfig.highResImageMaxDimension,
            mockImage.height
        )

        // This test also assumes that the test image is in portrait
        XCTAssertLessThan(mockImage.width, mockImage.height)
    }

    // Tests that JPEG is uploaded at the specified
    func testUploadJPEG() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)
        let fileName = "test_name"
        let compressionQuality: CGFloat = 0.1

        let uploadTask = Task {
            try await uploader.uploadJPEG(
                image: mockImage,
                fileName: fileName,
                jpegCompressionQuality: compressionQuality
            )
        }

        // Wait until request is made
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // Verify request params match expected values
        XCTAssertEqual(mockAPIClient.imageUpload.requestHistory.count, 1)

        let uploadRequest = mockAPIClient.imageUpload.requestHistory.first
        XCTAssertNotNil(uploadRequest?.image)
        XCTAssertEqual(uploadRequest?.compressionQuality, compressionQuality)
        XCTAssertEqual(uploadRequest?.purpose, "mock_purpose")
        XCTAssertEqual(uploadRequest?.fileName, fileName)

        // Complete the upload request
        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: mockUploadMetrics
                )
            )
        )

        let stripeFile = try await uploadTask.value
        XCTAssertEqual(stripeFile, mockStripeFile)
    }

    func testAnalytics() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        let uploadTask = Task {
            try await uploader.uploadJPEG(
                image: mockImage,
                fileName: "mock_file_name",
                jpegCompressionQuality: 0.9
            )
        }

        // Respond to request
        await fulfillment(of: uploadRequestExpectations, timeout: 1)
        mockAPIClient.imageUpload.respondToRequests(
            with: .success(
                (
                    file: mockStripeFile,
                    metrics: .init(
                        timeToUpload: 3.5,  // 3500ms
                        fileSizeBytes: 2500  // 2.44kB
                    )
                )
            )
        )

        _ = try await uploadTask.value

        let uploadAnalytic = mockAnalyticsClient.loggedAnalyticPayloads(
            withEventName: "image_upload"
        ).first

        XCTAssertEqual(mockAnalyticsClient.loggedAnalyticsPayloads.count, 1)
        XCTAssert(
            analytic: uploadAnalytic,
            hasMetadata: "compression_quality",
            withValue: CGFloat(0.9)
        )
        XCTAssert(analytic: uploadAnalytic, hasMetadata: "id", withValue: "file_id")
        XCTAssert(analytic: uploadAnalytic, hasMetadata: "file_name", withValue: "mock_file_name")
        XCTAssert(analytic: uploadAnalytic, hasMetadata: "file_size", withValue: 2)
        XCTAssert(analytic: uploadAnalytic, hasMetadata: "value", withValue: Double(3500))
    }

    func testUploadLowResImage() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        Task {
            _ = try await uploader.uploadLowResImage(
                mockImage,
                fileName: "low-res-prefix_full_frame"
            )
        }

        // Wait until request is made
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        guard let uploadRequest = mockAPIClient.imageUpload.requestHistory.first else {
            return XCTFail("Expected an upload request")
        }
        // Verify image has been resized correctly
        // (assumes original image is in portrait)
        XCTAssertEqual(uploadRequest.image.size.height, 200)
        XCTAssertLessThan(uploadRequest.image.size.width, 200)
        XCTAssertEqual(uploadRequest.compressionQuality, 0.8)
        XCTAssertEqual(uploadRequest.fileName, "low-res-prefix_full_frame")

        // Verify jpeg data is the expected size
        let (data, imageSize) = uploadRequest.image.jpegDataAndDimensions(
            maxBytes: nil,
            compressionQuality: 0.5
        )
        let imageFromData = UIImage(data: data)
        XCTAssertEqual(imageFromData?.scale, 1)
        XCTAssertEqual(imageFromData?.size, imageSize)
    }

    func testUploadHighResImageUncropped() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        Task {
            _ = try await uploader.uploadHighResImage(
                mockImage,
                regionOfInterest: nil,
                cropPaddingComputationMethod: .maxImageWidthOrHeight,
                fileName: "high-res-prefix"
            )
        }

        // Wait until request is made
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        guard let uploadRequest = mockAPIClient.imageUpload.requestHistory.first else {
            return XCTFail("Expected an upload request")
        }
        // Verify image has been resized correctly
        // (assumes original image is in portrait)
        XCTAssertEqual(uploadRequest.image.size.height, 600)
        XCTAssertLessThan(uploadRequest.image.size.width, 600)
        XCTAssertEqual(uploadRequest.compressionQuality, 0.9)
        XCTAssertEqual(uploadRequest.fileName, "high-res-prefix")

        // Verify jpeg data is the expected size
        let (data, imageSize) = uploadRequest.image.jpegDataAndDimensions(
            maxBytes: nil,
            compressionQuality: 0.5
        )
        let imageFromData = UIImage(data: data)
        XCTAssertEqual(imageFromData?.scale, 1)
        XCTAssertEqual(imageFromData?.size, imageSize)
    }

    func testUploadHighResImageCropped() async throws {
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)

        Task {
            _ = try await uploader.uploadHighResImage(
                mockImage,
                regionOfInterest: DocumentUploaderTest.mockRegionOfInterest,
                cropPaddingComputationMethod: .maxImageWidthOrHeight,
                fileName: "high-res-prefix"
            )
        }

        // Wait until request is made
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        guard let uploadRequest = mockAPIClient.imageUpload.requestHistory.first else {
            return XCTFail("Expected an upload request")
        }
        // Verify image has been resized correctly
        // (assumes ROI is in landscape)
        XCTAssertLessThan(uploadRequest.image.size.height, 600)
        XCTAssertEqual(uploadRequest.image.size.width, 600)
        XCTAssertEqual(uploadRequest.compressionQuality, 0.9)
        XCTAssertEqual(uploadRequest.fileName, "high-res-prefix")

        // Verify jpeg data is the expected size
        let (data, imageSize) = uploadRequest.image.jpegDataAndDimensions(
            maxBytes: nil,
            compressionQuality: 0.5
        )
        let imageFromData = UIImage(data: data)
        XCTAssertEqual(imageFromData?.scale, 1)
        XCTAssertEqual(imageFromData?.size, imageSize)
    }

    func testHighResUploadFailureLogsOneUploadError() async throws {
        // Given a cropped high-res upload request is in flight
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)
        let uploadTask = Task {
            try await uploader.uploadHighResImage(
                mockImage,
                regionOfInterest: DocumentUploaderTest.mockRegionOfInterest,
                cropPaddingComputationMethod: .maxImageWidthOrHeight,
                fileName: "high-res-prefix"
            )
        }
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // When the network request fails
        mockAPIClient.imageUpload.respondToRequests(with: .failure(NSError(domain: "test", code: 1)))
        _ = try? await uploadTask.value

        // Then exactly one error is logged, for the upload stage
        let errorAnalytics = mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "generic_error")
        XCTAssertEqual(errorAnalytics.count, 1)
        XCTAssert(
            analytic: errorAnalytics.first,
            hasMetadata: "image_upload_stage",
            withValue: "imageUpload"
        )
    }

    func testCancelledUploadLogsNoError() async throws {
        // Given an upload request is in flight
        let uploadRequestExpectations = mockAPIClient.makeUploadRequestExpectations(count: 1)
        let uploadTask = Task {
            try await uploader.uploadLowResImage(mockImage, fileName: "low-res")
        }
        await fulfillment(of: uploadRequestExpectations, timeout: 1)

        // When the upload is cancelled
        uploadTask.cancel()

        // Then it throws CancellationError, and no error is logged
        do {
            _ = try await uploadTask.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(mockAnalyticsClient.loggedAnalyticPayloads(withEventName: "generic_error").isEmpty)
    }
}
