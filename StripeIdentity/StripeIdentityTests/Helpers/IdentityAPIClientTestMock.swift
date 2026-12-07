//
//  IdentityAPIClientTestMock.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 11/4/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
import UIKit
import XCTest

@testable import StripeIdentity

final class IdentityAPIClientTestMock: IdentityAPIClient {

    var apiVersion: Int = IdentityAPIClientImpl.productionApiVersion
    var supportsNetworkedIdentity = false

    struct ImageUploadRequestParams {
        let image: UIImage
        let compressionQuality: CGFloat
        let purpose: String
        let fileName: String
    }

    let verificationPage = MockAPIRequests<Void, StripeAPI.VerificationPage>()
    let verificationPageData = MockAPIRequests<
        StripeAPI.VerificationPageDataUpdate, StripeAPI.VerificationPageData
    >()
    let verifyUnverifyRequest = MockAPIRequests<
        [String: Bool], StripeAPI.VerificationPageData
    >()
    let verificationSessionSubmit = MockAPIRequests<Void, StripeAPI.VerificationPageData>()
    let verificationPageGeneratePhoneOtp = MockAPIRequests<Void, StripeAPI.VerificationPageData>()
    let verificationPageCannotVerifyPhoneOtp = MockAPIRequests<Void, StripeAPI.VerificationPageData>()
    let attachNetworkedIdentityDocument = NetworkedIdentityMockAPIRequests<String, StripeAPI.VerificationPageData>()
    let prepareNetworkedIdentityDocumentSave = NetworkedIdentityMockAPIRequests<String, StripeAPI.VerificationPageData>()
    let networkedIdentitySkip = NetworkedIdentityMockAPIRequests<Void, StripeAPI.VerificationPageData>()
    let imageUpload = MockAPIRequests<ImageUploadRequestParams, STPAPIClient.FileAndUploadMetrics>()

    var verificationSessionId: String
    var ephemeralKeySecret: String

    init(
        verificationSessionId: String = "",
        ephemeralKeySecret: String = ""
    ) {
        self.verificationSessionId = verificationSessionId
        self.ephemeralKeySecret = ephemeralKeySecret
    }

    func getIdentityVerificationPage() -> Promise<StripeAPI.VerificationPage> {
        return verificationPage.makeRequest(with: ())
    }

    func updateIdentityVerificationPageData(
        updating verificationData: StripeAPI.VerificationPageDataUpdate
    ) -> Promise<StripeAPI.VerificationPageData> {
        return verificationPageData.makeRequest(with: verificationData)
    }

    func submitIdentityVerificationPage() -> Promise<StripeAPI.VerificationPageData> {
        return verificationSessionSubmit.makeRequest(with: ())
    }

    func uploadImage(
        _ image: UIImage,
        compressionQuality: CGFloat,
        purpose: String,
        fileName: String
    ) -> Future<STPAPIClient.FileAndUploadMetrics> {
        return imageUpload.makeRequest(
            with: .init(
                image: image,
                compressionQuality: compressionQuality,
                purpose: purpose,
                fileName: fileName
            )
        )
    }
    func verifyTestVerificationSession(simulateDelay: Bool) -> StripeCore.Promise<StripeCore.StripeAPI.VerificationPageData> {
        return verifyUnverifyRequest.makeRequest(with: ["simulateDelay": simulateDelay])
    }

    func unverifyTestVerificationSession(simulateDelay: Bool) -> StripeCore.Promise<StripeCore.StripeAPI.VerificationPageData> {
        return verifyUnverifyRequest.makeRequest(with: ["simulateDelay": simulateDelay])
    }

    func generatePhoneOtp() -> StripeCore.Promise<StripeCore.StripeAPI.VerificationPageData> {
        return verificationPageGeneratePhoneOtp.makeRequest(with: ())
    }

    func cannotPhoneVerifyOtp() -> StripeCore.Promise<StripeCore.StripeAPI.VerificationPageData> {
        return verificationPageCannotVerifyPhoneOtp.makeRequest(with: ())
    }

    func attachNetworkedIdentityDocument(
        associationToken: String
    ) -> Promise<StripeAPI.VerificationPageData> {
        attachNetworkedIdentityDocument.makeRequest(with: associationToken)
    }

    func prepareNetworkedIdentityDocumentSave(
        associationToken: String
    ) -> Promise<StripeAPI.VerificationPageData> {
        prepareNetworkedIdentityDocumentSave.makeRequest(with: associationToken)
    }

    func skipNetworkedIdentity() -> Promise<StripeAPI.VerificationPageData> {
        networkedIdentitySkip.makeRequest(with: ())
    }

    // Ensures `count` number of files are uploaded
    func makeUploadRequestExpectations(
        count: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> [XCTestExpectation] {
        var expectations: [XCTestExpectation] = []
        expectations.reserveCapacity(count)
        (1...count).forEach { expectations.append(.init(description: "Uploaded image \($0)")) }

        var uploadCount = 0

        self.imageUpload.callBackOnRequest {
            // Increment uploadCount last
            defer {
                uploadCount += 1
            }
            guard uploadCount < count else {
                return XCTFail(
                    "Images were uploaded \(uploadCount+1) times. Only expected \(count) times.",
                    file: file,
                    line: line
                )
            }
            expectations[uploadCount].fulfill()
        }

        return expectations
    }
}

class MockAPIRequests<ParamsType, ResponseType> {
    private var requests: [Promise<ResponseType>] = []
    private(set) var requestHistory: [ParamsType] = []
    private var requestCallbacks: [(() -> Void)] = []

    fileprivate func makeRequest(with params: ParamsType) -> Promise<ResponseType> {
        requestHistory.append(params)
        let promise = Promise<ResponseType>()
        requests.append(promise)
        requestCallbacks.forEach { $0() }
        return promise
    }

    func respondToRequests(with result: Result<ResponseType, Error>) {
        requests.forEach { promise in
            promise.fullfill(with: result)
        }
    }

    func callBackOnRequest(_ block: @escaping () -> Void) {
        requestCallbacks.append(block)
    }
}
