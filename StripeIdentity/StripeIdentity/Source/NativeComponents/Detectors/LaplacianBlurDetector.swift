//
//  LaplacianBlurDetector.swift
//  StripeIdentity
//
//  Created by Chen Cen on 8/22/23.
//

import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders

/// Detector to determine if an image is blurry based on the laplacian of its luma, implemented with Metal.
final class LaplacianBlurDetector {
    struct Output: Equatable {
        let isBlurry: Bool
        let variance: Float
    }

    let blurThreshold: Float

    private let mtlDevice: MTLDevice?
    private let mtlCommandQueue: MTLCommandQueue?
    private let textureCache: CVMetalTextureCache?

    init(blurThreshold: Float) {
        self.blurThreshold = blurThreshold
        mtlDevice = MTLCreateSystemDefaultDevice()
        mtlCommandQueue = mtlDevice?.makeCommandQueue()
        var textureCache: CVMetalTextureCache?
        if let mtlDevice {
            CVMetalTextureCacheCreate(nil, nil, mtlDevice, nil, &textureCache)
        }
        self.textureCache = textureCache
    }

    /// Default non blurry result if error occurs.
    static let defaultOutput = Output(isBlurry: false, variance: 0)

    /// Calculate the blur output of the document region of a camera frame. Returns `defaultOutput`, not
    /// blurry, if the frame can't be read on the GPU, and throws if the document region is outside the frame.
    ///
    /// - Parameter pixelBuffer: An IOSurface-backed, bi-planar YCbCr camera frame.
    func calculateBlurOutput(
        pixelBuffer: CVPixelBuffer,
        documentBounds: CGRect,
        cropPadding: CGFloat
    ) throws -> Output {
        guard let mtlDevice,
            let textureCache,
            let commandBuffer = mtlCommandQueue?.makeCommandBuffer()
        else {
            return LaplacianBlurDetector.defaultOutput
        }

        // Reads the luma plane in place, without converting the frame to RGB.
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        var cvTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixelBuffer, nil, .r8Unorm, width, height, 0, &cvTexture)
        guard let cvTexture, let lumaTexture = CVMetalTextureGetTexture(cvTexture) else {
            return LaplacianBlurDetector.defaultOutput
        }

        // Matches `CGImage.cropping(toNormalizedRegion:withPadding:computationMethod: .maxImageWidthOrHeight)`,
        // which the server's `blurThreshold` was tuned with.
        let padding = cropPadding * CGFloat(max(width, height))
        let cropRect = CGRect(
            x: documentBounds.minX * CGFloat(width),
            y: documentBounds.minY * CGFloat(height),
            width: documentBounds.width * CGFloat(width),
            height: documentBounds.height * CGFloat(height)
        )
        .insetBy(dx: -padding, dy: -padding)
        .integral
        .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !cropRect.isEmpty else {
            throw STPCGImageError.unableToCrop
        }

        let laplacianDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: Int(cropRect.width),
            height: Int(cropRect.height),
            mipmapped: false
        )
        laplacianDescriptor.usage = [.shaderRead, .shaderWrite]
        let statisticsDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: 2,
            height: 1,
            mipmapped: false
        )
        statisticsDescriptor.usage = [.shaderRead, .shaderWrite]
        guard let laplacianTexture = mtlDevice.makeTexture(descriptor: laplacianDescriptor),
            let statisticsTexture = mtlDevice.makeTexture(descriptor: statisticsDescriptor)
        else {
            return LaplacianBlurDetector.defaultOutput
        }

        let laplacian = MPSImageLaplacian(device: mtlDevice)
        laplacian.offset = MPSOffset(x: Int(cropRect.minX), y: Int(cropRect.minY), z: 0)
        laplacian.encode(commandBuffer: commandBuffer, sourceTexture: lumaTexture, destinationTexture: laplacianTexture)
        MPSImageStatisticsMeanAndVariance(device: mtlDevice).encode(
            commandBuffer: commandBuffer,
            sourceTexture: laplacianTexture,
            destinationTexture: statisticsTexture
        )
        // The camera frame must outlive the GPU work that reads it.
        withExtendedLifetime(cvTexture) {
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }

        // Pixel (0, 0) holds the mean and (1, 0) the variance. The score has always been the mean,
        // and the server's `blurThreshold` is tuned against it.
        var statistics = [UInt8](repeating: 0, count: 2)
        statisticsTexture.getBytes(&statistics, bytesPerRow: 2, from: MTLRegionMake2D(0, 0, 2, 1), mipmapLevel: 0)
        let score = Float(statistics[0])
        return Output(isBlurry: score < blurThreshold, variance: score)
    }
}
