//
//  CheckoutPresentWhileUpdatingTimeoutReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

/// The CS <> MPE auto updates design says that when the Payment Element sheet is presented while Checkout updates are
/// in flight, the SDK should "await them with a 20 second timeout (matching Checkout.runServerUpdate())" and fail the
/// present by not showing the sheet if the wait doesn't succeed.
///
/// This test queues two merchant server updates that each finish well within runServerUpdate's own 20 second limit,
/// but together take about 26 seconds, and then presents the Payment Element sheet.
@MainActor
final class CheckoutPresentWhileUpdatingTimeoutReproTests: XCTestCase {

    /// How long each queued merchant server update takes. Each one stays under runServerUpdate's own 20 second limit,
    /// but two of them back to back land between the documented 20 second wait and the 30 second default.
    private let serverUpdateDuration: TimeInterval = 13

    /// Seconds after presenting at which the present should have given up: the documented 20 second timeout, plus a
    /// few seconds for the loading sheet's dismiss animation and main actor scheduling.
    private let presentTimeoutCheckpoint: TimeInterval = 23

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        super.tearDown()
    }

    func testPresentStopsWaitingForQueuedUpdatesAfterTwentySeconds() async throws {
        // The payment options sheet builds address fields, so load the specs up front
        await AddressSpecProvider.shared.loadAddressSpecs()

        // Given a stubbed open Checkout Session with a Payment Element
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(expressCheckoutElementConfiguration: nil)
        )
        let paymentElement = checkout.getPaymentElement()
        let flowController = paymentElement.paymentSheetFlowController
        XCTAssertEqual(
            CheckoutElementsController.serverUpdateTimeout,
            20,
            "Precondition: runServerUpdate's own timeout is 20 seconds, which the docs say presenting should match"
        )
        XCTAssertTrue(checkout.pendingOperations.isEmpty, "Precondition: Checkout starts with no queued updates")

        // ...and a key window to present from
        let window = try await makePresentWhileUpdatingKeyWindow()
        let host = try XCTUnwrap(window.rootViewController)
        XCTAssertNil(host.presentedViewController, "Precondition: nothing is presented yet")

        // ...and two merchant server updates queued back to back, each taking 13 seconds
        let updateNanoseconds = UInt64(serverUpdateDuration * 1_000_000_000)
        let firstUpdate = Task { @MainActor in
            try await checkout.runServerUpdate {
                try await Task.sleep(nanoseconds: updateNanoseconds)
            }
        }
        let secondUpdate = Task { @MainActor in
            try await checkout.runServerUpdate {
                try await Task.sleep(nanoseconds: updateNanoseconds)
            }
        }
        let bothUpdatesQueued = try await pollPresentWhileUpdatingCondition(timeout: 5) {
            checkout.pendingOperations.count == 2
        }
        XCTAssertTrue(bothUpdatesQueued, "Precondition: both server updates are queued before presenting")

        // When the merchant presents the Payment Element sheet while the updates are in flight
        var presentFinished = false
        let presentedAt = Date()
        paymentElement.present(from: host) {
            presentFinished = true
        }

        // ...preconditions: a loading sheet is shown instead of the payment options
        let initialSheetContent = host.presentedViewController?.bottomSheetController?.contentStack.first
        XCTAssertTrue(
            initialSheetContent is LoadingViewController,
            "Precondition: a loading sheet is shown while updates are in flight, got \(String(describing: initialSheetContent))"
        )
        XCTAssertFalse(flowController.isPresentingPaymentUI, "Precondition: payment options aren't shown while updates are in flight")
        XCTAssertFalse(presentFinished, "Precondition: the present hasn't finished yet")

        // ...and the documented 20 second wait passes, with a little time for the loading sheet to dismiss
        _ = try await pollPresentWhileUpdatingCondition(
            timeout: presentTimeoutCheckpoint - Date().timeIntervalSince(presentedAt)
        ) {
            presentFinished
        }
        let stillShowingLoadingSheet =
            host.presentedViewController?.bottomSheetController?.contentStack.first is LoadingViewController

        // Then the present has given up on the queued updates, dismissed its loading sheet, and called its completion
        XCTAssertTrue(
            presentFinished,
            "Payment Element was still waiting on the queued server updates \(Int(presentTimeoutCheckpoint)) seconds after "
                + "present() was called (loading sheet still shown: \(stillShowingLoadingSheet)). The docs say presenting "
                + "waits for in-flight updates with a 20 second timeout, matching runServerUpdate, and then fails without "
                + "showing the sheet. It keeps waiting until the 30 second default pending-operations timeout instead."
        )

        // ...and when the queued updates finish later, each within runServerUpdate's own limit
        for (name, update) in [("first", firstUpdate), ("second", secondUpdate)] {
            if case .failure(let error) = await update.result {
                XCTFail("Precondition: the \(name) server update succeeds on its own, got \(error)")
            }
        }
        _ = try await pollPresentWhileUpdatingCondition(timeout: 5) {
            presentFinished || flowController.isPresentingPaymentUI
        }
        let secondsUntilUpdatesFinished = Int(Date().timeIntervalSince(presentedAt).rounded())

        // Then the failed present stays failed instead of showing payment options once the updates catch up
        XCTAssertFalse(
            flowController.isPresentingPaymentUI,
            "When the queued updates finished about \(secondsUntilUpdatesFinished) seconds after present() was called, "
                + "Payment Element swapped its loading sheet for the payment options sheet. Per the docs, the present "
                + "should already have failed at 20 seconds, so the payment options shouldn't be shown."
        )

        // Close the sheet if it's still up, so its completion runs and the window is clean when the test ends
        if flowController.isPresentingPaymentUI {
            flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: true)
        }
        _ = try await pollPresentWhileUpdatingCondition(timeout: 5) {
            presentFinished && host.presentedViewController == nil
        }
    }

    // MARK: - Helpers

    /// Makes a key window in the app's scene to present the Payment Element sheet from, and tears it down when the test ends.
    private func makePresentWhileUpdatingKeyWindow() async throws -> UIWindow {
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        return window
    }

    /// Polls on the main actor until `condition` is true or `timeout` seconds pass, and returns whether it became true.
    private func pollPresentWhileUpdatingCondition(
        timeout: TimeInterval,
        _ condition: () -> Bool
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                return false
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }
}
