//
//  ImageScanningClock.swift
//  StripeIdentity
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import Foundation
import QuartzCore

/// The time source of document and selfie capture. Tests subclass it to move time forward without waiting.
class ImageScanningClock {
    var now: Date {
        return Date()
    }

    /// Unlike `now`, not affected when the device's date changes.
    var mediaTime: CFTimeInterval {
        return CACurrentMediaTime()
    }

    /// Schedules a timer that fires once, on the run loop of the current thread.
    func scheduleTimer(after delay: TimeInterval, block: @escaping () -> Void) -> Timer {
        return Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in block() }
    }
}
