//
//  IdentityMLModelLoaderTest.swift
//  StripeIdentityTests
//
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
import StripeCoreTestUtils
import XCTest

@_spi(InternalOnlyAPI) @testable import StripeIdentity

final class IdentityMLModelLoaderTest: XCTestCase {
    private let fileManager = FileManager.default
    private let cacheDirectory = IdentityMLModelLoader.createCacheDirectory()
    private var remoteDirectory: URL!
    private var cachedFilesBefore: Set<String> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        remoteDirectory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: remoteDirectory, withIntermediateDirectories: true)
        cachedFilesBefore = try cachedFiles()
    }

    override func tearDownWithError() throws {
        for file in try cachedFiles().subtracting(cachedFilesBefore) {
            try fileManager.removeItem(at: cacheDirectory.appendingPathComponent(file))
        }
        try fileManager.removeItem(at: remoteDirectory)
        try super.tearDownWithError()
    }

    func testFaceModelsWaitForTheModelFromTheServerURL() throws {
        // Given a 3D face capture session whose server sends a face landmarker URL
        let modelURL = remoteDirectory.appendingPathComponent("face_landmarker.task")
        try fileManager.copyItem(
            at: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "face_landmarker", withExtension: "task")),
            to: modelURL
        )
        let loader = IdentityMLModelLoader()

        // When the selfie screen asks for the face models while the model still loads
        loader.startLoadingFaceModels(from: try makeVerificationPage(faceLandmarkerURL: modelURL))
        let result = waitForFaceModels(of: loader)

        // Then it gets a face scanner made from that model
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(try cachedFiles().subtracting(cachedFilesBefore).count, 1)
    }

    func testBadModelFailsAndIsRemovedFromCache() throws {
        // Given a 3D face capture session whose server URL serves a file that is not a model
        let modelURL = remoteDirectory.appendingPathComponent("face_landmarker.task")
        try Data("<html>Not Found</html>".utf8).write(to: modelURL)
        let loader = IdentityMLModelLoader()

        // When the face models load
        loader.startLoadingFaceModels(from: try makeVerificationPage(faceLandmarkerURL: modelURL))
        let result = waitForFaceModels(of: loader)

        // Then loading fails, and the bad file is not kept for the next session
        guard case .failure(IdentityMLModelLoaderError.mediaPipeFaceDetectorUnavailable) = result else {
            return XCTFail("Expected mediaPipeFaceDetectorUnavailable, got \(result)")
        }
        XCTAssertEqual(try cachedFiles(), cachedFilesBefore)
    }

    func testFailedDownloadFailsFaceModels() throws {
        // Given a 3D face capture session whose server URL cannot be downloaded
        let modelURL = remoteDirectory.appendingPathComponent("missing_face_landmarker.task")
        let loader = IdentityMLModelLoader()

        // When the face models load
        loader.startLoadingFaceModels(from: try makeVerificationPage(faceLandmarkerURL: modelURL))
        let result = waitForFaceModels(of: loader)

        // Then loading fails with the same error as a model that MediaPipe cannot load, and nothing is cached
        guard case .failure(IdentityMLModelLoaderError.mediaPipeFaceDetectorUnavailable) = result else {
            return XCTFail("Expected mediaPipeFaceDetectorUnavailable, got \(result)")
        }
        XCTAssertEqual(try cachedFiles(), cachedFilesBefore)
    }
}

private extension IdentityMLModelLoaderTest {
    func cachedFiles() throws -> Set<String> {
        return Set(try fileManager.contentsOfDirectory(atPath: cacheDirectory.path))
    }

    func makeVerificationPage(faceLandmarkerURL: URL) throws -> StripeAPI.VerificationPage {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: VerificationPageMock.response200.data()) as? [String: Any]
        )
        json["experiments"] = [
            [
                "experiment_name": "idprod_3d_face_capture_mobile",
                "event_name": "screen_presented",
                "event_metadata": ["screen_name": "selfie"],
            ],
        ]
        var selfie = try XCTUnwrap(json["selfie"] as? [String: Any])
        var models = try XCTUnwrap(selfie["models"] as? [String: Any])
        models["face_landmarker_url"] = faceLandmarkerURL.absoluteString
        selfie["models"] = models
        json["selfie"] = selfie

        let result: Result<StripeAPI.VerificationPage, Error> = STPAPIClient.decodeResponse(
            data: try JSONSerialization.data(withJSONObject: json),
            error: nil,
            response: HTTPURLResponse(url: faceLandmarkerURL, statusCode: 200, httpVersion: nil, headerFields: nil)
        )
        let page = try result.get()
        XCTAssertTrue(page.enable3DFaceCapture)
        return page
    }

    func waitForFaceModels(of loader: IdentityMLModelLoader) -> Result<AnyFaceScanner, Error> {
        let expectation = expectation(description: "face models loaded")
        var result: Result<AnyFaceScanner, Error>?
        loader.faceModelsFuture.observe { loadResult in
            result = loadResult
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 10)
        return result ?? .failure(IdentityMLModelLoaderError.mlModelNeverLoaded)
    }
}
