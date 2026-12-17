//
//  DocumentUploaderMock.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 12/16/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCore
@_spi(InternalOnlyAPI) import StripeCore
import UIKit
import XCTest

@testable import StripeIdentity

final class DocumentUploaderMock: DocumentUploaderProtocol {
    var delegate: DocumentUploaderDelegate?

    var frontUploadStatus: DocumentUploader.UploadStatus = .notStarted
    var backUploadStatus: DocumentUploader.UploadStatus = .notStarted

    var frontUploadResultValue: Result<StripeAPI.VerificationPageDataDocumentFileData, Error>?
    var backUploadResultValue: Result<StripeAPI.VerificationPageDataDocumentFileData, Error>?

    func frontUploadResult() async -> Result<StripeAPI.VerificationPageDataDocumentFileData, Error>? {
        frontUploadResultValue
    }

    func backUploadResult() async -> Result<StripeAPI.VerificationPageDataDocumentFileData, Error>? {
        backUploadResultValue
    }

    private(set) var retriedSides: [DocumentSide] = []

    func retryFailedUploads(for side: DocumentSide) async {
        retriedSides.append(side)
    }

    private(set) var uploadImagesExp = XCTestExpectation(description: "Document Images uploaded")
    private(set) var uploadedSide: DocumentSide?
    private(set) var uploadedDocumentScannerOutput: DocumentScannerOutput?
    private(set) var uploadMethod: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod?
    private(set) var didReset = false
    private var resetCount = 0

    func uploadGeneration(for side: DocumentSide) -> Int {
        resetCount
    }

    func uploadImages(
        for side: DocumentSide,
        originalImage: CGImage,
        documentScannerOutput: DocumentScannerOutput?,
        exifMetadata: CameraExifMetadata?,
        method: StripeAPI.VerificationPageDataDocumentFileData.FileUploadMethod
    ) {
        uploadedSide = side
        uploadedDocumentScannerOutput = documentScannerOutput
        uploadMethod = method
        uploadImagesExp.fulfill()
    }

    func reset() {
        didReset = true
        resetCount += 1
    }
}
