//
//  ImageScanningClockMock.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Foundation

@testable import StripeIdentity

/// A clock that only moves when a test calls `advance(by:)`, in steps of whole milliseconds.
final class ImageScanningClockMock: ImageScanningClock {
    private var milliseconds = 0
    private var lateness: TimeInterval = 0
    private var timers: [(dueTime: Int, timer: Timer)] = []

    override var now: Date {
        return Date(timeIntervalSinceReferenceDate: mediaTime)
    }

    override var mediaTime: CFTimeInterval {
        return TimeInterval(milliseconds) / 1000 + lateness
    }

    override func scheduleTimer(after delay: TimeInterval, block: @escaping () -> Void) -> Timer {
        // This timer is not on a run loop, so only `advance(by:)` fires it
        let timer = Timer(timeInterval: delay, repeats: false) { _ in block() }
        timers.append((milliseconds + Int((delay * 1000).rounded()), timer))
        return timer
    }

    /// Moves time forward and fires the due timers in order, including the ones that they schedule.
    func advance(by interval: TimeInterval) {
        let endTime = milliseconds + Int((interval * 1000).rounded())
        while let next = timers
            .filter({ $0.timer.isValid && $0.dueTime <= endTime })
            .min(by: { $0.dueTime < $1.dueTime })
        {
            milliseconds = next.dueTime
            // A run loop fires a timer slightly after its due time, never exactly at it
            lateness += 0.000_001
            next.timer.fire()
        }
        milliseconds = endTime
    }
}
