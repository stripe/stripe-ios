//
//  UIImage+utils.swift
//  StripeIdentity
//
//  Created by Chen Cen on 2/28/24.
//

import Foundation
import UIKit

extension UIImage {
    /// Redraws the image with its `imageOrientation` applied, scaled down so that neither side
    /// is longer than `maxDimension` pixels.
    func uprightCGImage(maxDimension: Int) -> CGImage? {
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        let ratio = min(1, CGFloat(maxDimension) / max(pixelSize.width, pixelSize.height))
        let targetSize = CGSize(
            width: (pixelSize.width * ratio).rounded(),
            height: (pixelSize.height * ratio).rounded()
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // On wide-color devices the default range uses 16 bits per channel, which a JPEG can't keep.
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: targetSize))
        }.cgImage
    }
}
