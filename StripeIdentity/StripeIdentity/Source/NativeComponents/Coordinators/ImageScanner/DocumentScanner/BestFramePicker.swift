//
//  BestFramePicker.swift
//  StripeIdentity
//
//  Created by Kenneth Ackerson on 8/21/24.
//

import CoreGraphics
import Foundation
@_spi(InternalOnlyAPI) import StripeCameraCore

final class BestFramePicker {
    struct Candidate {
        let cgImage: CGImage
        let output: DocumentScannerOutput
        let exif: CameraExifMetadata?
        let score: Float
    }

    enum State {
        case idle
        case holding(remaining: TimeInterval, bestScore: Float)
        case picked(Candidate)
    }

    private let window: TimeInterval
    private let timeProvider: () -> Date
    private var deadline: Date?
    private var best: Candidate?

    init(window: TimeInterval = 1.0, timeProvider: @escaping () -> Date = Date.init) {
        self.window = window
        self.timeProvider = timeProvider
    }

    func reset() {
        deadline = nil
        best = nil
    }

    func consider(cgImage: CGImage,
                  output: DocumentScannerOutput,
                  exif: CameraExifMetadata?,
                  score: Float) -> State {
        func deadlineCheck() -> State {
            guard let deadline else { return .idle }
            let remaining = deadline.timeIntervalSince(now)
            if remaining <= 0 {
                let picked = best
                reset()
                if let picked { return .picked(picked) }
                return .idle
            } else {
                return .holding(remaining: remaining, bestScore: best?.score ?? 0)
            }
        }
        let now = timeProvider()

        if deadline == nil {
            best = Candidate(cgImage: cgImage, output: output, exif: exif, score: score)
            deadline = now.addingTimeInterval(window)

            return deadlineCheck()
        }

        if let current = best, score > current.score {
            best = Candidate(cgImage: cgImage, output: output, exif: exif, score: score)
        }

        return deadlineCheck()
    }
}
