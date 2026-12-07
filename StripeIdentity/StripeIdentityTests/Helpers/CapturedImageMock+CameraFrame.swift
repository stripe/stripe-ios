//
//  CapturedImageMock+CameraFrame.swift
//  StripeIdentityTests
//

import CoreImage
import XCTest

@testable import StripeIdentity

extension CapturedImageMock {
    /// A 4K portrait frame in the camera's pixel format, with the photo fit to its width.
    func cameraFrame(blurSigma: Double = 0) throws -> CVPixelBuffer {
        let size = CGSize(width: 2160, height: 3840)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            IDDetectorConstants.mbRequiredPixelFormat,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        let frame = try XCTUnwrap(pixelBuffer)

        var photo = CIImage(cgImage: try XCTUnwrap(image.cgImage))
        if blurSigma > 0 {
            photo = photo.clampedToExtent().applyingGaussianBlur(sigma: blurSigma).cropped(to: photo.extent)
        }
        let scale = size.width / photo.extent.width
        photo = photo
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: 0, y: (size.height - photo.extent.height * scale) / 2))
        let background = CIImage(color: CIColor(red: 0.2, green: 0.22, blue: 0.25))
            .cropped(to: CGRect(origin: .zero, size: size))
        CIContext().render(photo.composited(over: background), to: frame)
        return frame
    }
}
