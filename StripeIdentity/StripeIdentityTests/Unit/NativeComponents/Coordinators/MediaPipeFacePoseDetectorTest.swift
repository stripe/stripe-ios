//
//  MediaPipeFacePoseDetectorTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 7/6/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
import XCTest

@_spi(InternalOnlyAPI) @testable import StripeIdentity

final class MediaPipeFacePoseDetectorTest: XCTestCase {
    private let modelURL = Bundle(for: MediaPipeFacePoseDetectorTest.self).url(
        forResource: "face_landmarker",
        withExtension: "task"
    )!

    func testDetectorInitializes() {
        XCTAssertNoThrow(try FaceGeometryDetectorFactory.makeDetector(modelPath: modelURL.path))
    }

    func testDownloadedModelIsCachedAndInitializesDetector() throws {
        // Given a model at a remote URL and an empty cache
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let remoteDirectory = directory.appendingPathComponent("remote")
        let cacheDirectory = directory.appendingPathComponent("cache")
        try fileManager.createDirectory(at: remoteDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        let remoteURL = remoteDirectory.appendingPathComponent("face_landmarker.task")
        try fileManager.copyItem(at: modelURL, to: remoteURL)
        let loader = MLModelLoader(
            fileDownloader: FileDownloader(urlSession: .shared),
            cacheDirectory: cacheDirectory
        )

        // When the model loads, and loads again after the remote file is gone
        let downloadedURL = try load(loader.loadFile(fromRemote: remoteURL))
        try fileManager.removeItem(at: remoteURL)
        let cachedURL = try load(loader.loadFile(fromRemote: remoteURL))

        // Then the second load uses the cache, and MediaPipe accepts the file
        XCTAssertEqual(cachedURL, downloadedURL)
        XCTAssertNoThrow(try FaceGeometryDetectorFactory.makeDetector(modelPath: cachedURL.path))
    }

    private func load(_ future: Future<URL>) throws -> URL {
        let expectation = expectation(description: "file loaded")
        var result: Result<URL, Error>?
        future.observe { r in
            result = r
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 10)
        return try XCTUnwrap(result).get()
    }
}
