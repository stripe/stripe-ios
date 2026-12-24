//
//  ImageScanningClockTest.swift
//  StripeIdentityTests
//
//  Created by Stripe on 12/24/26.
//  Copyright © 2026 Stripe, Inc. All rights reserved.
//

import XCTest

@testable import StripeIdentity

final class ImageScanningClockTest: XCTestCase {
    /// The other tests use a mock clock, so this is the only one that runs a real timer.
    func testTimerFiresAfterDelay() {
        let clock = ImageScanningClock()
        let startTime = clock.mediaTime
        let timerFired = expectation(description: "Timer fired")

        _ = clock.scheduleTimer(after: 0.1) { timerFired.fulfill() }
        wait(for: [timerFired], timeout: 1)

        XCTAssertGreaterThan(clock.mediaTime - startTime, 0.09)
    }
}
