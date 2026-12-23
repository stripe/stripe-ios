//
//  LaplacianBlurDetectorTest.swift
//  StripeIdentityTests
//

import XCTest

@testable import StripeIdentity

final class LaplacianBlurDetectorTest: XCTestCase {
    /// The `document_capture.blur_threshold` the server sends iOS clients; update it if that changes.
    private let productionBlurThreshold: Float = 2

    func testSharpFramesPassAndBlurredFramesFail() throws {
        let detector = LaplacianBlurDetector(blurThreshold: productionBlurThreshold)
        for image in [CapturedImageMock.frontDriversLicense, .backDriversLicense] {
            XCTAssertFalse(try isBlurry(image.cameraFrame(), detector), "\(image) sharp")
            XCTAssertTrue(try isBlurry(image.cameraFrame(blurSigma: 4), detector), "\(image) blurred")
        }
    }

    private func isBlurry(_ frame: CVPixelBuffer, _ detector: LaplacianBlurDetector) throws -> Bool {
        try detector.calculateBlurOutput(
            pixelBuffer: frame,
            // Where the card sits in a `cameraFrame()`.
            documentBounds: CGRect(x: 0.04, y: 0.36, width: 0.88, height: 0.3),
            cropPadding: 0.08
        ).isBlurry
    }
}
