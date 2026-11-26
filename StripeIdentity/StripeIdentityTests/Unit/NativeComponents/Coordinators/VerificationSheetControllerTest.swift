//
//  VerificationSheetControllerTest.swift
//  StripeIdentityTests
//
//  Created by Mel Ludowise on 10/27/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
import UIKit
import XCTest

@_spi(InternalOnlyAPI) @testable import StripeIdentity

@MainActor
final class VerificationSheetControllerTest: XCTestCase {

    let mockVerificationSessionId = "vs_123"
    let mockEphemeralKeySecret = "sk_test_123"

    private var mockFlowController: VerificationSheetFlowControllerMock!
    private var controller: VerificationSheetController!
    private var mockAPIClient: IdentityAPIClientTestMock!
    // swiftlint:disable:next weak_delegate
    private var mockDelegate: MockDelegate!
    private var mockMLModelLoader: IdentityMLModelLoaderMock!
    private var mockAnalyticsClient: MockAnalyticsClientV2!
    private var identityAnalyticsClient: IdentityAnalyticsClient!
    private var exp: XCTestExpectation!
    private var mockDocumentUploader: DocumentUploaderMock!

    override func setUp() {
        super.setUp()

        mockDocumentUploader = DocumentUploaderMock()
        // Mock the api client
        mockAPIClient = IdentityAPIClientTestMock(
            verificationSessionId: mockVerificationSessionId,
            ephemeralKeySecret: mockEphemeralKeySecret
        )
        mockDelegate = MockDelegate()
        mockMLModelLoader = IdentityMLModelLoaderMock()
        mockFlowController = VerificationSheetFlowControllerMock()
        mockFlowController.documentUploader = mockDocumentUploader
        mockAnalyticsClient = MockAnalyticsClientV2()
        identityAnalyticsClient = .init(
            verificationSessionId: "",
            analyticsClient: mockAnalyticsClient
        )
        controller = VerificationSheetController(
            apiClient: mockAPIClient,
            flowController: mockFlowController,
            mlModelLoader: mockMLModelLoader,
            analyticsClient: identityAnalyticsClient
        )
        controller.delegate = mockDelegate
        exp = XCTestExpectation(description: "Finished API call")
    }

    func testLoadValidResponse() async throws {
        let mockResponse = try VerificationPageMock.response200.make()
        let requestExp = expectation(description: "Request made")
        mockAPIClient.verificationPage.callBackOnRequest {
            requestExp.fulfill()
        }

        // Load
        let loadTask = Task {
            await controller.load()
        }
        await fulfillment(of: [requestExp], timeout: 1)

        // Verify 1 request made with secret
        XCTAssertEqual(mockAPIClient.verificationPage.requestHistory.count, 1)

        // Verify result is nil until API responds to request
        XCTAssertNil(controller.verificationPageResponse)

        // Respond to request with success
        mockAPIClient.verificationPage.respondToRequests(with: .success(mockResponse))

        // Verify load completes
        let result = await loadTask.value
        XCTAssertEqual(try? result.get(), mockResponse)

        // Verify response updated on controller
        XCTAssertEqual(try? controller.verificationPageResponse?.get(), mockResponse)
        XCTAssertTrue(mockMLModelLoader.didStartLoadingDocumentModels)
        XCTAssertTrue(mockMLModelLoader.didStartLoadingFaceModels)
    }

    func testLoadSubmittedValidResponse() async throws {
        let mockResponse = try VerificationPageMock.response200Submitted.make()
        let requestExp = expectation(description: "Request made")
        mockAPIClient.verificationPage.callBackOnRequest {
            requestExp.fulfill()
        }

        // Load
        let loadTask = Task {
            await controller.load()
        }
        await fulfillment(of: [requestExp], timeout: 1)

        // Verify 1 request made with secret
        XCTAssertEqual(mockAPIClient.verificationPage.requestHistory.count, 1)

        // Verify result is nil until API responds to request
        XCTAssertNil(controller.verificationPageResponse)

        // Respond to request with success
        mockAPIClient.verificationPage.respondToRequests(with: .success(mockResponse))

        // Verify load completes
        let result = await loadTask.value
        XCTAssertEqual(try? result.get(), mockResponse)

        // Verify response updated on controller
        XCTAssertEqual(try? controller.verificationPageResponse?.get(), mockResponse)
        XCTAssertTrue(mockMLModelLoader.didStartLoadingDocumentModels)
        XCTAssertTrue(mockMLModelLoader.didStartLoadingFaceModels)
        XCTAssertTrue(controller.isVerificationPageSubmitted)
    }

    func testLoadErrorResponse() async {
        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let requestExp = expectation(description: "Request made")
        mockAPIClient.verificationPage.callBackOnRequest {
            requestExp.fulfill()
        }

        // Load
        let loadTask = Task {
            await controller.load()
        }
        await fulfillment(of: [requestExp], timeout: 1)

        // Respond to request with error
        mockAPIClient.verificationPage.respondToRequests(with: .failure(mockError))

        // Verify load completes with error
        let result = await loadTask.value
        guard case .failure = result else {
            return XCTFail("Expected failure")
        }

        // Verify error updated on controller
        guard case .failure = controller.verificationPageResponse else {
            return XCTFail("Expected failure")
        }
    }

    func testVerificationPageDoesNotMatchNon3DFaceCaptureExperiment() throws {
        let mockResponse = try VerificationPageMock.response200.make()

        XCTAssertFalse(mockResponse.has3DFaceCaptureExperiment)
    }

    func testVerificationPageEnables3DFaceCaptureFromExperiment() throws {
        let mockResponse = try VerificationPageMock.response200.make().copy(experiments: [
            .init(
                experimentName: "idprod_3d_face_capture_mobile",
                eventName: "screen_presented",
                eventMetadata: [
                    "screen_name": "selfie",
                ]
            ),
        ])

        XCTAssertTrue(mockResponse.has3DFaceCaptureExperiment)
        XCTAssertTrue(mockResponse.enable3DFaceCapture)
        XCTAssertTrue(mockResponse.shouldSubmit3DFaceCaptureData)
    }

    func testVerificationPageDoesNotOfferDigitalIdUploadWhenNotEnabled() throws {
        XCTAssertFalse(try VerificationPageMock.response200.make().offersDigitalIdUpload)
    }

    func testVerificationPageDoesNotOfferDigitalIdUploadWhenLiveCaptureIsRequired() throws {
        let mockResponse = try VerificationPageMock.requireLiveCapture.makeWithDigitalIdUploadEnabled()

        XCTAssertFalse(mockResponse.offersDigitalIdUpload)
    }

    func testVerificationPageDoesNotOfferDigitalIdUploadForPassportOnly() throws {
        let mockResponse = try VerificationPageMock.response200.makeWithDigitalIdUploadEnabled(
            idDocumentTypeAllowlist: ["passport": "Passport"]
        )

        XCTAssertFalse(mockResponse.offersDigitalIdUpload)
    }

    func testLoadAndUpdateUI() async throws {
        let mockResponse = try VerificationPageMock.response200.make()
        let requestExp = expectation(description: "Request made")
        mockAPIClient.verificationPage.callBackOnRequest {
            requestExp.fulfill()
        }

        controller.loadAndUpdateUI(skipTestMode: true)
        await fulfillment(of: [requestExp], timeout: 1)

        // Respond to request with success
        mockAPIClient.verificationPage.respondToRequests(with: .success(mockResponse))

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        XCTAssertEqual(
            try? mockFlowController.transitionedWithStaticContentResult?.get(),
            mockResponse
        )
    }

    func testSaveDataValidResponse() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let mockResponse = try VerificationPageDataMock.noErrors.make()
        let mockData = StripeAPI.VerificationPageCollectedData(biometricConsent: true)
        mockFlowController.uncollectedFields = [.idDocumentFront, .idDocumentBack]
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Save data
        let saveTask = Task {
            await controller.saveAndTransition(from: .biometricConsent, collectedData: mockData)
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Verify 1 request made with Id, EAK, and collected data
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first,
            .init(
                clearData: .init(
                    biometricConsent: false,
                    face: true,
                    idDocumentBack: true,
                    idDocumentFront: true,
                    idNumber: false,
                    dob: false,
                    name: false,
                    address: false,
                    phoneOtp: false
                ),
                collectedData: mockData
            )
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        await saveTask.value

        // Verify value cached locally
        XCTAssertEqual(controller.collectedData.biometricConsent, true)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        XCTAssertEqual(
            try? mockFlowController.transitionedWithUpdateDataResult?.get(),
            mockResponse
        )
    }

    func testSaveDataErrorResponse() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let mockError = NSError(domain: "", code: 0, userInfo: nil)
        let mockData = StripeAPI.VerificationPageCollectedData(biometricConsent: true)
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Save data
        let saveTask = Task {
            await controller.saveAndTransition(from: .biometricConsent, collectedData: mockData)
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Respond to request with failure
        mockAPIClient.verificationPageData.respondToRequests(with: .failure(mockError))

        await saveTask.value

        // Verify value not cached locally
        XCTAssertNil(controller.collectedData.biometricConsent)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .failure = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected failure")
        }
    }

    func testSaveSelfieDataIncludesTrainingConsent() async throws {
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let mockResponse = try VerificationPageDataMock.noErrors.make()
        let selfieUploader = SelfieUploaderMock()
        let capturedImages = makeFaceCaptureData()

        let saveRequestExp = expectation(description: "Save selfie request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        selfieUploader.uploadResultValue = .success(try makeUploadedSelfieFiles())
        let saveTask = Task {
            try await controller.saveSelfieFileDataAndTransition(
                from: .selfieCapture,
                selfieUploader: selfieUploader,
                capturedImages: capturedImages,
                trainingConsent: true
            )
        }

        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertNil(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?
                .biometricConsent
        )
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?
                .face?.trainingConsent,
            true
        )

        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        try await saveTask.value
        XCTAssertNil(controller.collectedData.biometricConsent)
        XCTAssertEqual(controller.collectedData.face?.trainingConsent, true)
    }

    func testSaveSelfieDataIncludes3DFieldsWhenExperimentIsEnabled() async throws {
        let verificationPage = try VerificationPageMock.response200.make().copy(experiments: [
            .init(
                experimentName: "idprod_3d_face_capture_mobile",
                eventName: "screen_presented",
                eventMetadata: [
                    "screen_name": "selfie",
                ]
            ),
        ])
        controller.verificationPageResponse = .success(verificationPage)

        let mockResponse = try VerificationPageDataMock.noErrors.make()
        let selfieUploader = SelfieUploaderMock()
        let capturedImages = makeFaceCaptureData(includeSideFrames: true)

        let saveRequestExp = expectation(description: "Save selfie request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        selfieUploader.uploadResultValue = .success(try makeUploadedSelfieFiles(includeSideFrames: true))
        let saveTask = Task {
            try await controller.saveSelfieFileDataAndTransition(
                from: .selfieCapture,
                selfieUploader: selfieUploader,
                capturedImages: capturedImages,
                trainingConsent: true
            )
        }

        await fulfillment(of: [saveRequestExp], timeout: 1)
        let face = mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.face
        XCTAssertEqual(face?.leftHighResImage, "left_low")
        XCTAssertEqual(face?.rightHighResImage, "right_low")
        XCTAssertNotNil(face?.leftFrameData)
        XCTAssertNotNil(face?.rightFrameData)

        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))
        try await saveTask.value
    }

    func testSaveSelfieWithoutUploadThrows() async {
        // Given no upload was started
        // When the controller saves
        do {
            try await controller.saveSelfieFileDataAndTransition(
                from: .selfieCapture,
                selfieUploader: SelfieUploaderMock(),
                capturedImages: makeFaceCaptureData(),
                trainingConsent: true
            )
            XCTFail("Expected error")
        } catch {
            // Then it throws instead of waiting forever, and sends no request
            XCTAssertEqual(error as? VerificationSheetControllerSaveError, .missingUploadTask)
        }
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 0)
        XCTAssertNil(identityAnalyticsClient.timeToScreenStartTime)
        XCTAssertNil(identityAnalyticsClient.timeToScreenFromScreen)
    }

    func testFaceDataIncludes3DFieldsWhenServerSupportIsEnabled() throws {
        let face = StripeAPI.VerificationPageDataFace(
            uploadedFiles: try makeUploadedSelfieFiles(includeSideFrames: true),
            capturedImages: makeFaceCaptureData(includeSideFrames: true),
            bestFrameExifMetadata: nil,
            trainingConsent: true,
            shouldSubmit3DFaceCaptureData: true
        )

        XCTAssertEqual(face.leftHighResImage, "left_low")
        XCTAssertEqual(face.rightHighResImage, "right_low")
        XCTAssertNotNil(face.leftFrameData)
        XCTAssertNotNil(face.rightFrameData)
    }

    func testFrameDataCompactsFaceLandmarkResultToFitServerLimit() throws {
        let verboseFaceLandmarkResult = try makeVerboseFaceLandmarkResult(
            categoryCount: 52,
            categoryNameLength: 20,
            displayNameLength: 20
        )
        XCTAssertGreaterThan(verboseFaceLandmarkResult.count, 5000)

        let frameData = StripeAPI.VerificationPageDataFaceFrameData(
            capturedImage: makeFaceScannerInputOutput(
                faceLandmarkResult: verboseFaceLandmarkResult
            ),
            faceScoreVariance: 0,
            captureOrder: 1
        )

        let compactedFaceLandmarkResult = try XCTUnwrap(frameData.faceLandmarkResult)
        XCTAssertLessThanOrEqual(compactedFaceLandmarkResult.count, 5000)
        XCTAssertNotEqual(compactedFaceLandmarkResult, verboseFaceLandmarkResult)

        let decodedData = try XCTUnwrap(Data(base64Encoded: compactedFaceLandmarkResult))
        let decodedObject = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: decodedData) as? [String: Any]
        )
        let categories = try XCTUnwrap(decodedObject["categories"] as? [[String: Any]])
        XCTAssertEqual(categories.count, 52)
        XCTAssertNotNil(categories.first?["category_name"])
        XCTAssertNotNil(categories.first?["score"])
        XCTAssertNil(categories.first?["index"])
        XCTAssertNil(categories.first?["display_name"])
    }

    func testFrameDataOmitsFaceLandmarkResultWhenCompactedPayloadStillTooLarge() throws {
        let oversizedFaceLandmarkResult = try makeVerboseFaceLandmarkResult(
            categoryCount: 52,
            categoryNameLength: 160,
            displayNameLength: 160
        )

        let frameData = StripeAPI.VerificationPageDataFaceFrameData(
            capturedImage: makeFaceScannerInputOutput(
                faceLandmarkResult: oversizedFaceLandmarkResult
            ),
            faceScoreVariance: 0,
            captureOrder: 1
        )

        XCTAssertNil(frameData.faceLandmarkResult)
    }

    func testSaveDocumentFrontNotNeedbackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!

        let mockResponse = try VerificationPageDataMock.noErrors.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)

        let saveTask = Task {
            try await controller.saveDocumentFrontAndDecideBack(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentFront,
            frontFileData
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))
        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        let isBackRequired = try await saveTask.value
        XCTAssertEqual(isBackRequired, false)

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentFront, frontFileData)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
    }

    func testForceDocumentFrontNotNeedbackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!

        let mockResponse = try VerificationPageDataMock.noErrors.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)

        let saveTask = Task {
            try await controller.forceDocumentFrontAndDecideBack(
                from: .biometricConsent
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentFront,
            frontFileData.withForceConfirm(true)
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))
        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        let isBackRequired = try await saveTask.value
        XCTAssertEqual(isBackRequired, false)

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentFront, frontFileData.withForceConfirm(true))

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
    }

    func testSaveDocumentFrontNeedbackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!

        let mockResponse = try VerificationPageDataMock.noErrorsNeedback.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)

        let saveTask = Task {
            try await controller.saveDocumentFrontAndDecideBack(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentFront,
            frontFileData
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let isBackRequired = try await saveTask.value
        XCTAssertEqual(isBackRequired, true)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentFront, frontFileData)
    }

    func testForceDocumentFrontNeedbackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!

        let mockResponse = try VerificationPageDataMock.noErrorsNeedback.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)

        let saveTask = Task {
            try await controller.forceDocumentFrontAndDecideBack(
                from: .biometricConsent
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentFront,
            frontFileData.withForceConfirm(true)
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let isBackRequired = try await saveTask.value
        XCTAssertEqual(isBackRequired, true)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentFront, frontFileData.withForceConfirm(true))
    }

    func testSaveDocumentFrontFailure() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let mockError = NSError(domain: "", code: 0, userInfo: nil)

        // Mock that document upload failed
        mockDocumentUploader.frontUploadResultValue = .failure(mockError)

        do {
            _ = try await controller.saveDocumentFrontAndDecideBack(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as NSError, mockError)
        }

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentFront, nil)

        // Verify save data request was not made
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 0)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .failure = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected failure")
        }
    }

    func testSaveDocumentFrontInputErrorTransitionsAndThrows() async throws {
        // Given an uploaded front that the server rejects with an input error
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())
        let frontFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentFront)!
        mockDocumentUploader.frontUploadResultValue = .success(frontFileData)
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // When the front is saved
        let saveTask = Task {
            try await controller.saveDocumentFrontAndDecideBack(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)
        mockAPIClient.verificationPageData.respondToRequests(
            with: .success(try VerificationPageDataMock.response200.make())
        )

        // Then it passes the input errors to the flow and tells the caller it already transitioned
        do {
            _ = try await saveTask.value
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? VerificationSheetControllerSaveError, .transitionedToInputError)
        }
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .success(let transitionedData) = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected success")
        }
        XCTAssertFalse(transitionedData.requirements.errors.isEmpty)
    }

    func testSaveDocumentFrontWithoutUploadThrows() async {
        // Given no upload was started
        // When the controller saves
        do {
            _ = try await controller.saveDocumentFrontAndDecideBack(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
            XCTFail("Expected error")
        } catch {
            // Then it throws instead of waiting forever, and sends no request
            XCTAssertEqual(error as? VerificationSheetControllerSaveError, .missingUploadTask)
        }
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 0)
    }

    func testSaveDocumentBackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let backFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentBack)!

        let mockResponse = try VerificationPageDataMock.noErrors.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.backUploadResultValue = .success(backFileData)

        let saveTask = Task {
            try await controller.saveDocumentBackAndTransition(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentBack,
            backFileData
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        try await saveTask.value

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentBack, backFileData)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
    }

    func testForceDocumentBackSuccess() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let backFileData = (VerificationPageDataUpdateMock.default.collectedData?.idDocumentBack)!

        let mockResponse = try VerificationPageDataMock.noErrors.make()

        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock that document upload succeeded
        mockDocumentUploader.backUploadResultValue = .success(backFileData)

        let saveTask = Task {
            try await controller.forceDocumentBackAndTransition(
                from: .biometricConsent
            )
        }

        // Verify save data request was made
        await fulfillment(of: [saveRequestExp], timeout: 1)
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 1)
        XCTAssertEqual(
            mockAPIClient.verificationPageData.requestHistory.first?.collectedData?.idDocumentBack,
            backFileData.withForceConfirm(true)
        )

        // Respond to request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(mockResponse))

        try await saveTask.value

        // Verify analytics client updated
        XCTAssertEqual(identityAnalyticsClient.timeToScreenFromScreen, .biometricConsent)

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentBack, backFileData.withForceConfirm(true))

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
    }

    func testSaveDocumentBackFailure() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let mockError = NSError(domain: "", code: 0, userInfo: nil)

        // Mock that document upload failed
        mockDocumentUploader.backUploadResultValue = .failure(mockError)

        try await controller.saveDocumentBackAndTransition(
            from: .biometricConsent,
            documentUploader: mockDocumentUploader
        )

        // Verify values cached locally
        XCTAssertEqual(controller.collectedData.idDocumentBack, nil)

        // Verify save data request was not made
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 0)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .failure = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected failure")
        }
    }

    func testSaveDocumentBackWithoutUploadThrows() async {
        // Given no upload was started
        // When the controller saves
        do {
            try await controller.saveDocumentBackAndTransition(
                from: .biometricConsent,
                documentUploader: mockDocumentUploader
            )
            XCTFail("Expected error")
        } catch {
            // Then it throws instead of waiting forever, and sends no request
            XCTAssertEqual(error as? VerificationSheetControllerSaveError, .missingUploadTask)
        }
        XCTAssertEqual(mockAPIClient.verificationPageData.requestHistory.count, 0)
        XCTAssertNil(identityAnalyticsClient.timeToScreenStartTime)
        XCTAssertNil(identityAnalyticsClient.timeToScreenFromScreen)
    }

    func testSaveDataSubmitsValidResponse() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        // Mock time to submit
        mockFlowController.isFinishedCollecting = true

        let mockDataResponse = try VerificationPageDataMock.noErrors.make()
        let mockSubmitResponse = try VerificationPageDataMock.submitted.make()
        let mockData = VerificationPageDataUpdateMock.default.collectedData!
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock number of attempted scans
        controller.analyticsClient.countDidStartDocumentScan(for: .front)
        controller.analyticsClient.countDidStartDocumentScan(for: .back)
        controller.analyticsClient.countDidStartDocumentScan(for: .back)

        // Save data
        let saveTask = Task {
            await controller.saveAndTransition(from: .biometricConsent, collectedData: mockData)
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)

        // Respond to save data request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockDataResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(
            with: .success(mockSubmitResponse)
        )

        await saveTask.value

        // Verify value cached locally
        XCTAssertEqual(controller.collectedData, mockData)

        // Verify submitted
        XCTAssertEqual(controller.isVerificationPageSubmitted, true)

        // Verify succeed analytic
        XCTAssertEqual(mockAnalyticsClient.loggedAnalyticsPayloads.count, 1)
        let analytic = mockAnalyticsClient.loggedAnalyticsPayloads.first
        XCTAssert(
            analytic: analytic,
            hasProperty: "event_name",
            withValue: "verification_succeeded"
        )
        XCTAssert(analytic: analytic, hasMetadata: "doc_front_model_score", withValue: Float(1))
        XCTAssert(analytic: analytic, hasMetadata: "doc_back_model_score", withValue: Float(1))
        XCTAssert(analytic: analytic, hasMetadata: "selfie_model_score", withValue: Float(0.9))
        XCTAssert(analytic: analytic, hasMetadata: "doc_front_retry_times", withValue: 0)
        XCTAssert(analytic: analytic, hasMetadata: "doc_back_retry_times", withValue: 1)
        XCTAssert(analytic: analytic, hasMetadata: "selfie_retry_times", withValue: 0)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        XCTAssertEqual(
            try? mockFlowController.transitionedWithUpdateDataResult?.get(),
            mockSubmitResponse
        )
    }

    func testSaveDataSubmitsFallbackResponse() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        // Mock time to submit
        mockFlowController.isFinishedCollecting = true

        let mockDataResponse = try VerificationPageDataMock.noErrors.make()
        let mockSubmitResponse = try VerificationPageDataMock.submittedNotClosed.make()
        let mockData = VerificationPageDataUpdateMock.default.collectedData!
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Mock number of attempted scans
        controller.analyticsClient.countDidStartDocumentScan(for: .front)
        controller.analyticsClient.countDidStartDocumentScan(for: .back)
        controller.analyticsClient.countDidStartDocumentScan(for: .back)

        // Save data
        let saveTask = Task {
            await controller.saveAndTransition(from: .biometricConsent, collectedData: mockData)
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)

        // Respond to save data request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockDataResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Verify submit request
        XCTAssertEqual(mockAPIClient.verificationSessionSubmit.requestHistory.count, 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(
            with: .success(mockSubmitResponse)
        )

        await saveTask.value

        // Verify missing got updated
        XCTAssertEqual(try controller.verificationPageResponse?.get().requirements.missing, mockSubmitResponse.requirements.missing)

        // Verify collectedData got cleared
        XCTAssertEqual(controller.collectedData, StripeAPI.VerificationPageCollectedData())

        // Verify submitted is false
        XCTAssertEqual(controller.isVerificationPageSubmitted, false)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        XCTAssertEqual(
            try? mockFlowController.transitionedWithUpdateDataResult?.get(),
            mockSubmitResponse
        )
    }

    func testSaveDataSubmitsErrorResponse() async throws {
        let mockError = NSError(domain: "", code: 0, userInfo: nil)

        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        // Mock time to submit
        mockFlowController.isFinishedCollecting = true

        let mockData = StripeAPI.VerificationPageCollectedData(biometricConsent: true)
        let mockResponse = try VerificationPageDataMock.response200.make()
        let saveRequestExp = expectation(description: "Save data request was made")
        mockAPIClient.verificationPageData.callBackOnRequest {
            saveRequestExp.fulfill()
        }

        // Save data
        let saveTask = Task {
            await controller.saveAndTransition(from: .biometricConsent, collectedData: mockData)
        }
        await fulfillment(of: [saveRequestExp], timeout: 1)

        // Respond to save data request with success
        mockAPIClient.verificationPageData.respondToRequests(with: .success(mockResponse))

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        await fulfillment(of: [submitRequestExp], timeout: 1)

        // Respond with error
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .failure(mockError))

        await saveTask.value

        // Verify not submitted
        XCTAssertEqual(controller.isVerificationPageSubmitted, false)

        // Verify no succeed analytic
        XCTAssertEqual(mockAnalyticsClient.loggedAnalyticsPayloads.count, 0)

        // Verify response sent to flowController
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .failure = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected failure")
        }
    }

    func testVerifyAndTransitionWithoutDelay() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "verify request made")
        mockAPIClient.verifyUnverifyRequest.callBackOnRequest {
            requestExp.fulfill()
        }
        let verifyTask = Task {
            await controller.verifyAndTransition(simulateDelay: false)
        }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verifyUnverifyRequest.requestHistory.count, 1)

        XCTAssertEqual(
            mockAPIClient.verifyUnverifyRequest.requestHistory.first,
            ["simulateDelay": false]
        )

        mockAPIClient.verifyUnverifyRequest.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))

        await verifyTask.value

        XCTAssertEqual(controller.testModeReturnValue, IdentityVerificationSheet.VerificationFlowResult.flowCompleted)
    }

    func testVerifyAndTransitionWithDelay() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "verify request made")
        mockAPIClient.verifyUnverifyRequest.callBackOnRequest {
            requestExp.fulfill()
        }
        let verifyTask = Task {
            await controller.verifyAndTransition(simulateDelay: true)
        }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verifyUnverifyRequest.requestHistory.count, 1)

        XCTAssertEqual(
            mockAPIClient.verifyUnverifyRequest.requestHistory.first,
            ["simulateDelay": true]
        )

        mockAPIClient.verifyUnverifyRequest.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))

        await verifyTask.value

        XCTAssertEqual(controller.testModeReturnValue, IdentityVerificationSheet.VerificationFlowResult.flowCompleted)
    }

    func testUnverifyAndTransitionWithoutDelay() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "unverify request made")
        mockAPIClient.verifyUnverifyRequest.callBackOnRequest {
            requestExp.fulfill()
        }
        let unverifyTask = Task {
            await controller.unverifyAndTransition(simulateDelay: false)
        }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verifyUnverifyRequest.requestHistory.count, 1)

        XCTAssertEqual(
            mockAPIClient.verifyUnverifyRequest.requestHistory.first,
            ["simulateDelay": false]
        )

        mockAPIClient.verifyUnverifyRequest.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))

        await unverifyTask.value

        XCTAssertEqual(controller.testModeReturnValue, IdentityVerificationSheet.VerificationFlowResult.flowCompleted)
    }

    func testUnverifyAndTransitionWithDelay() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "unverify request made")
        mockAPIClient.verifyUnverifyRequest.callBackOnRequest {
            requestExp.fulfill()
        }
        let unverifyTask = Task {
            await controller.unverifyAndTransition(simulateDelay: true)
        }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verifyUnverifyRequest.requestHistory.count, 1)

        XCTAssertEqual(
            mockAPIClient.verifyUnverifyRequest.requestHistory.first,
            ["simulateDelay": true]
        )

        mockAPIClient.verifyUnverifyRequest.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))

        await unverifyTask.value

        XCTAssertEqual(controller.testModeReturnValue, IdentityVerificationSheet.VerificationFlowResult.flowCompleted)
    }

    func testGeneratePhoneOtp() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "generate OTP request made")
        mockAPIClient.verificationPageGeneratePhoneOtp.callBackOnRequest {
            requestExp.fulfill()
        }
        let generateTask = Task { await controller.generatePhoneOtp() }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verificationPageGeneratePhoneOtp.requestHistory.count, 1)

        // Respond with generatePhoneOtp, trigger callback
        mockAPIClient.verificationPageGeneratePhoneOtp.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))
        _ = await generateTask.value
    }

    func testGeneratePhoneOtpFailureTransitionsAndReturnsNil() async throws {
        // Given the verification page is loaded
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "generate OTP request made")
        mockAPIClient.verificationPageGeneratePhoneOtp.callBackOnRequest {
            requestExp.fulfill()
        }

        // When requesting a new OTP fails
        let generateTask = Task { await controller.generatePhoneOtp() }
        await fulfillment(of: [requestExp], timeout: 1)

        let error = NSError(domain: "test", code: 1)
        mockAPIClient.verificationPageGeneratePhoneOtp.respondToRequests(with: .failure(error))

        // Then the flow gets the failure and the caller gets no data
        await fulfillment(of: [mockFlowController.didTransitionToNextScreenExp], timeout: 1)
        guard case .failure = mockFlowController.transitionedWithUpdateDataResult else {
            return XCTFail("Expected failure")
        }
        let result = await generateTask.value
        XCTAssertNil(result)
    }

    func testCannotVerifyPhoneOtp() async throws {
        // Mock initial VerificationPage request successful
        controller.verificationPageResponse = .success(try VerificationPageMock.response200.make())

        let requestExp = expectation(description: "cannot verify OTP request made")
        mockAPIClient.verificationPageCannotVerifyPhoneOtp.callBackOnRequest {
            requestExp.fulfill()
        }
        let cannotVerifyTask = Task { await controller.sendCannotVerifyPhoneOtpAndTransition() }
        await fulfillment(of: [requestExp], timeout: 1)

        XCTAssertEqual(mockAPIClient.verificationPageCannotVerifyPhoneOtp.requestHistory.count, 1)

        let submitRequestExp = expectation(description: "submit request made")
        mockAPIClient.verificationSessionSubmit.callBackOnRequest {
            submitRequestExp.fulfill()
        }
        mockAPIClient.verificationPageCannotVerifyPhoneOtp.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))
        await fulfillment(of: [submitRequestExp], timeout: 1)
        mockAPIClient.verificationSessionSubmit.respondToRequests(with: .success(try VerificationPageDataMock.response200.make()))

        await cannotVerifyTask.value
    }

    func testDismissResultNotSubmitted() throws {
        controller.verificationSheetFlowControllerDidDismissNativeView(mockFlowController)
        XCTAssertEqual(mockDelegate.result, .flowCanceled)
    }

    func testDismissResultSubmitted() throws {
        controller.isVerificationPageSubmitted = true
        controller.verificationSheetFlowControllerDidDismissNativeView(mockFlowController)
        XCTAssertEqual(mockDelegate.result, .flowCompleted)
    }

    func testClosingADocumentFlowReleasesTheSheetController() throws {
        // Given the document capture screen, which holds the document uploader and a scan manager
        // When the user closes the sheet and the sheet's owner releases it
        // Then nothing keeps the sheet controller in memory
        XCTAssertTrue(
            try sheetControllerIsReleasedAfterClosing { flowController, sheetController in
                flowController.makeDocumentCaptureViewController(
                    documentScannerResult: .success(AnyDocumentScanner(ImageScannerMock<DocumentScannerOutput?>())),
                    staticContent: try VerificationPageMock.response200.make(),
                    sheetController: sheetController
                )
            }
        )
    }

    func testClosingASelfieFlowReleasesTheSheetController() throws {
        // Given the selfie capture screen, which holds the selfie uploader and a scan manager
        // When the user closes the sheet and the sheet's owner releases it
        // Then nothing keeps the sheet controller in memory
        XCTAssertTrue(
            try sheetControllerIsReleasedAfterClosing { flowController, sheetController in
                flowController.makeSelfieCaptureViewController(
                    faceScannerResult: .success(AnyFaceScanner(FaceScannerMock())),
                    staticContent: try VerificationPageMock.response200.make(),
                    sheetController: sheetController
                )
            }
        )
    }
}

private extension VerificationSheetControllerTest {
    func sheetControllerIsReleasedAfterClosing(
        _ makeScreen: (VerificationSheetFlowController, VerificationSheetController) throws -> UIViewController
    ) throws -> Bool {
        weak var weakSheetController: VerificationSheetController?
        // The pool drains autoreleased references, so only a real owner can keep the sheet controller alive.
        try autoreleasepool {
            let flowController = VerificationSheetFlowController(
                configuration: .init(brandLogo: UIImage())
            )
            let sheetController = VerificationSheetController(
                apiClient: mockAPIClient,
                flowController: flowController,
                mlModelLoader: mockMLModelLoader,
                analyticsClient: identityAnalyticsClient
            )
            weakSheetController = sheetController
            flowController.navigationController.setViewControllers(
                [try makeScreen(flowController, sheetController)],
                animated: false
            )

            flowController.identityFlowNavigationControllerDidDismiss(
                try XCTUnwrap(flowController.navigationController as? IdentityFlowNavigationController)
            )
        }
        return weakSheetController == nil
    }

    func makeFaceCaptureData() -> FaceCaptureData {
        let image = CapturedImageMock.frontDriversLicense.image.cgImage!
        let faceRect = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4)
        let samples: [FaceScannerInputOutput] = [0.7, 0.8, 0.9].map { score in
            FaceScannerInputOutput(
                image: image,
                scannerOutput: .init(
                    faceDetectorOutput: .init(
                        predictions: [
                            .init(
                                rect: faceRect,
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
        return FaceCaptureData(samples: samples)!
    }

    func makeFaceCaptureData(includeSideFrames: Bool) -> FaceCaptureData {
        guard includeSideFrames else {
            return makeFaceCaptureData()
        }

        let image = CapturedImageMock.frontDriversLicense.image.cgImage!
        let faceRect = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4)
        let samples: [FaceScannerInputOutput] = [0.7, 0.8, 0.9].enumerated().map { index, score in
            FaceScannerInputOutput(
                image: image,
                scannerOutput: .init(
                    faceDetectorOutput: .init(
                        predictions: [
                            .init(
                                rect: faceRect,
                                score: score
                            ),
                        ]
                    ),
                    cameraProperties: nil,
                    motionBlurResult: nil,
                    isValid: true
                ),
                cameraExifMetadata: nil,
                capturedAt: index
            )
        }
        let leftSide = FaceScannerInputOutput(
            image: image,
            scannerOutput: .init(
                faceDetectorOutput: .init(
                    predictions: [
                        .init(
                            rect: faceRect,
                            score: 0.85
                        ),
                    ]
                ),
                cameraProperties: nil,
                motionBlurResult: nil,
                facePose: .init(yaw: -20, pitch: 0, roll: 0),
                isValid: true
            ),
            cameraExifMetadata: nil,
            capturePose: .left,
            capturedAt: 3
        )
        let rightSide = FaceScannerInputOutput(
            image: image,
            scannerOutput: .init(
                faceDetectorOutput: .init(
                    predictions: [
                        .init(
                            rect: faceRect,
                            score: 0.86
                        ),
                    ]
                ),
                cameraProperties: nil,
                motionBlurResult: nil,
                facePose: .init(yaw: 20, pitch: 0, roll: 0),
                isValid: true
            ),
            cameraExifMetadata: nil,
            capturePose: .right,
            capturedAt: 4
        )
        return FaceCaptureData(
            samples: samples,
            leftSide: leftSide,
            rightSide: rightSide
        )!
    }

    func makeUploadedSelfieFiles(includeSideFrames: Bool = false) throws -> SelfieUploader.FileData {
        return .init(
            bestHighResFile: try StripeFile.mock(id: "best_high"),
            bestLowResFile: try StripeFile.mock(id: "best_low"),
            firstHighResFile: try StripeFile.mock(id: "first_high"),
            firstLowResFile: try StripeFile.mock(id: "first_low"),
            lastHighResFile: try StripeFile.mock(id: "last_high"),
            lastLowResFile: try StripeFile.mock(id: "last_low"),
            leftFullFrameFile: includeSideFrames ? try StripeFile.mock(id: "left_low") : nil,
            rightFullFrameFile: includeSideFrames ? try StripeFile.mock(id: "right_low") : nil
        )
    }

    func makeFaceScannerInputOutput(
        faceLandmarkResult: String?
    ) -> FaceScannerInputOutput {
        let image = CapturedImageMock.frontDriversLicense.image.cgImage!
        let faceRect = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4)
        return FaceScannerInputOutput(
            image: image,
            scannerOutput: .init(
                faceDetectorOutput: .init(
                    predictions: [
                        .init(
                            rect: faceRect,
                            score: 1
                        ),
                    ]
                ),
                cameraProperties: nil,
                motionBlurResult: nil,
                facePose: .init(yaw: 1, pitch: 2, roll: 3),
                faceLandmarkResult: faceLandmarkResult,
                isValid: true
            ),
            cameraExifMetadata: nil
        )
    }

    func makeVerboseFaceLandmarkResult(
        categoryCount: Int,
        categoryNameLength: Int,
        displayNameLength: Int
    ) throws -> String {
        let categories: [[String: Any]] = (0..<categoryCount).map { index in
            let indexString = String(index)
            let category: [String: Any] = [
                "score": 0.123456789 + (Double(index) / 1000),
                "index": index,
                "category_name": String(repeating: "c", count: categoryNameLength - indexString.count) + indexString,
                "display_name": String(repeating: "d", count: displayNameLength - indexString.count) + indexString,
            ]
            return category
        }
        let payload: [String: Any] = [
            "categories": categories,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return data.base64EncodedString()
    }
}

private final class MockDelegate: VerificationSheetControllerDelegate {
    private(set) var result: IdentityVerificationSheet.VerificationFlowResult?

    func verificationSheetController(
        _ controller: VerificationSheetControllerProtocol,
        didFinish result: IdentityVerificationSheet.VerificationFlowResult
    ) {
        self.result = result
    }
}

private final class SelfieUploaderMock: SelfieUploaderProtocol {
    var uploadResultValue: Result<SelfieUploader.FileData, Error>?

    func uploadResult() async -> Result<SelfieUploader.FileData, Error>? {
        uploadResultValue
    }

    var uploadError: Error?

    func retryFailedUploads() async {
        // no-op
    }

    func uploadImages(_ capturedImages: FaceCaptureData) {
        // no-op
    }

    func reset() {
        // no-op
    }
}
