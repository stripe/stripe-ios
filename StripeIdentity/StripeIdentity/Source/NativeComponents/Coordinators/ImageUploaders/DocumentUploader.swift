//
//  DocumentUploader.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 12/8/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
import UIKit

protocol DocumentUploaderDelegate: AnyObject {
    func documentUploaderDidUpdateStatus(_ documentUploader: DocumentUploader)

    func documentUploaderDidUploadFront(_ documentUploader: DocumentUploaderProtocol)

    func documentUploaderDidUploadBack(_ documentUploader: DocumentUploaderProtocol)
}

protocol DocumentUploaderProtocol: AnyObject {

    /// Tuple of front and back document file data
    typealias CombinedFileData = (
        front: StripeAPI.VerificationPageDataDocumentFileData?,
        back: StripeAPI.VerificationPageDataDocumentFileData?
    )

    var delegate: DocumentUploaderDelegate? { get set }

    var frontUploadStatus: DocumentUploader.UploadStatus { get }
    var backUploadStatus: DocumentUploader.UploadStatus { get }

    var frontUploadFuture: Future<StripeAPI.VerificationPageDataDocumentFileData>? { get }
    var backUploadFuture: Future<StripeAPI.VerificationPageDataDocumentFileData>? { get }

    var highResImageMaxDimension: Int { get }

    func uploadImages(
        for side: DocumentSide,
        originalImage: CGImage,
        documentScannerOutput: DocumentScannerOutput?,
        exifMetadata: CameraExifMetadata?,
        method: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod
    )

    func reset()
}

final class DocumentUploader: DocumentUploaderProtocol {

    enum UploadStatus {
        case notStarted
        case inProgress
        case complete
        case error(Error)
    }

    weak var delegate: DocumentUploaderDelegate?

    let imageUploader: IdentityImageUploader
    let isTestMode: Bool

    var highResImageMaxDimension: Int {
        imageUploader.configuration.highResImageMaxDimension
    }

    /// Future that is fulfilled when front images are uploaded to the server.
    /// Value is nil if upload has not been requested.
    private(set) var frontUploadFuture: Future<StripeAPI.VerificationPageDataDocumentFileData>? {
        didSet {
            guard oldValue !== frontUploadFuture else {
                return
            }
            frontUploadStatus = (frontUploadFuture == nil) ? .notStarted : .inProgress
            frontUploadFuture?.observe { [weak self, weak frontUploadFuture] result in
                // Only update `frontUploadStatus` if `frontUploadFuture` has not been reassigned
                guard let self = self,
                    frontUploadFuture === self.frontUploadFuture
                else {
                    return
                }
                switch result {
                case .success:
                    self.frontUploadStatus = .complete
                case .failure(let error):
                    self.frontUploadStatus = .error(error)
                }
            }
        }
    }

    /// Future that is fulfilled when back images are uploaded to the server.
    /// Value is nil if upload has not been requested.
    private(set) var backUploadFuture: Future<StripeAPI.VerificationPageDataDocumentFileData>? {
        didSet {
            guard oldValue !== backUploadFuture else {
                return
            }
            backUploadStatus = (backUploadFuture == nil) ? .notStarted : .inProgress
            backUploadFuture?.observe { [weak self, weak backUploadFuture] result in
                // Only update `backUploadStatus` if `backUploadFuture` has not been reassigned
                guard let self = self,
                    backUploadFuture === self.backUploadFuture
                else {
                    return
                }
                switch result {
                case .success:
                    self.backUploadStatus = .complete
                case .failure(let error):
                    self.backUploadStatus = .error(error)
                }
            }
        }
    }

    /// Status of whether the front images have finished uploading
    private(set) var frontUploadStatus: UploadStatus = .notStarted {
        didSet {
            delegate?.documentUploaderDidUpdateStatus(self)

            if case .complete = frontUploadStatus {
                delegate?.documentUploaderDidUploadFront(self)
            }
        }
    }
    /// Status of whether the back images have finished uploading
    private(set) var backUploadStatus: UploadStatus = .notStarted {
        didSet {
            delegate?.documentUploaderDidUpdateStatus(self)

            if case .complete = backUploadStatus {
                delegate?.documentUploaderDidUploadBack(self)
            }
        }
    }

    init(
        imageUploader: IdentityImageUploader,
        isTestMode: Bool = false
    ) {
        self.imageUploader = imageUploader
        self.isTestMode = isTestMode
    }

    /// Uploads a high and low resolution image for a specific side of the
    /// document and updates either `frontUploadFuture` or `backUploadFuture`.
    /// - Note: If `idDetectorOutput` is non-nil, high- and low-resolution images
    /// are uploaded. In live mode, the high-resolution image is cropped. If
    /// `idDetectorOutput` is nil, only an uncropped high-resolution image is uploaded.
    /// - Parameters:
    ///   - side: The side of the image (front or back) to upload.
    ///   - originalImage: The original image captured or uploaded by the user.
    ///   - documentScannerOutput: The output from the DocumentScanner.
    ///   - method: The method the image was obtained.
    func uploadImages(
        for side: DocumentSide,
        originalImage: CGImage,
        documentScannerOutput: DocumentScannerOutput?,
        exifMetadata: CameraExifMetadata?,
        method: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod
    ) {
        let uploadFuture: Future<StripeAPI.VerificationPageDataDocumentFileData>
        do {
            let imageToUpload: CGImage
            if isTestMode {
                imageToUpload = try side.testModeImage.makeCGImage()
            } else {
                imageToUpload = originalImage
            }
            uploadFuture = uploadImages(
                imageToUpload,
                documentScannerOutput: documentScannerOutput,
                exifMetadata: exifMetadata,
                method: method,
                fileNamePrefix: "\(imageUploader.apiClient.verificationSessionId)_\(side.rawValue)",
                shouldCrop: !isTestMode
            )
        } catch {
            uploadFuture = Promise(error: error)
        }

        switch side {
        case .front:
            self.frontUploadFuture = uploadFuture
        case .back:
            self.backUploadFuture = uploadFuture
        }
    }

    /// Uploads both a high and low resolution image
    func uploadImages(
        _ originalImage: CGImage,
        documentScannerOutput: DocumentScannerOutput?,
        exifMetadata: CameraExifMetadata?,
        method: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod,
        fileNamePrefix: String,
        shouldCrop: Bool = true
    ) -> Future<StripeAPI.VerificationPageDataDocumentFileData> {

        // Only upload a low-res image when document bounds are available.
        if let documentBounds = documentScannerOutput?.idDetectorOutput.documentBounds {
            let uploadFuture: Future<IdentityImageUploader.LowHighResFiles>
            if shouldCrop {
                uploadFuture = imageUploader.uploadLowAndHighResImages(
                    originalImage,
                    highResRegionOfInterest: documentBounds,
                    cropPaddingComputationMethod: .maxImageWidthOrHeight,
                    lowResFileName: "\(fileNamePrefix)_full_frame",
                    highResFileName: fileNamePrefix
                )
            } else {
                uploadFuture = imageUploader.uploadLowAndHighResImagesNoCropping(
                    highResImage: originalImage,
                    lowResImage: originalImage,
                    highResFileName: fileNamePrefix,
                    lowResFileName: "\(fileNamePrefix)_full_frame"
                )
            }
            return uploadFuture.chained { (lowResFile, highResFile) in
                return Promise(
                    value: StripeAPI.VerificationPageDataDocumentFileData(
                        documentScannerOutput: documentScannerOutput,
                        highResImage: highResFile.id,
                        lowResImage: lowResFile.id,
                        exifMetadata: exifMetadata,
                        uploadMethod: method
                    )
                )
            }
        } else {
            return imageUploader.uploadHighResImage(
                originalImage,
                regionOfInterest: nil,
                cropPaddingComputationMethod: .maxImageWidthOrHeight,
                fileName: fileNamePrefix
            ).chained { highResFile in
                return Promise(
                    value: StripeAPI.VerificationPageDataDocumentFileData(
                        documentScannerOutput: documentScannerOutput,
                        highResImage: highResFile.id,
                        lowResImage: nil,
                        exifMetadata: exifMetadata,
                        uploadMethod: method
                    )
                )
            }
        }
    }

    /// Resets the status of the uploader
    func reset() {
        frontUploadFuture = nil
        backUploadFuture = nil
    }
}

private extension DocumentSide {
    var testModeImage: TestModeImage {
        switch self {
        case .front:
            return .documentFront
        case .back:
            return .documentBack
        }
    }
}
