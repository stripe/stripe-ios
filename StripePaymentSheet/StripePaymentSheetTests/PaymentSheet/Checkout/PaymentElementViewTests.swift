//
//  PaymentElementViewTests.swift
//  StripePaymentSheetTests
//
//  Created by Yuki Tokuhiro on 7/13/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import SwiftUI
import UIKit
import XCTest

@MainActor
final class PaymentElementViewTests: XCTestCase {

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        // Checkout's Link lookup can leave an account behind, which could leak into other tests
        LinkAccountContext.shared.account = nil
        super.tearDown()
    }

    func testUIKitViewReportsInitialHeightWhenSessionUpdatesBeforeFirstLayout() async throws {
        // Given a loaded Checkout Session with Payment Element
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let paymentElement = checkout.getPaymentElement()
        let rowsViewBeforeUpdate = paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView

        // ...and a session update that rebuilds Payment Element's rows before uiView is first shown
        try await checkout.updateEmail("jenny.rosen@example.com")
        XCTAssertFalse(
            paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView === rowsViewBeforeUpdate,
            "Precondition: the update rebuilt Payment Element's rows"
        )
        XCTAssertNil(paymentElement.uiView.window, "Precondition: uiView hasn't been shown yet")

        // When the merchant shows uiView in a vertical stack view, with a delegate that resizes uiView on height updates
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let hostViewController = UIViewController()
        window.rootViewController = hostViewController
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        let hostView = try XCTUnwrap(hostViewController.view)
        let heightDelegate = PaymentElementUIViewHeightDelegate(hostView: hostView)
        paymentElement.uiView.delegate = heightDelegate
        let stackView = UIStackView(arrangedSubviews: [paymentElement.uiView])
        stackView.axis = .vertical
        stackView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: hostView.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
        ])
        // Lay out twice so that any layout the delegate requested during the first pass has settled
        window.layoutIfNeeded()
        window.layoutIfNeeded()

        // Then the delegate is told about the initial height
        XCTAssertGreaterThan(heightDelegate.heightUpdateCount, 0)
        // ...and uiView is as tall as its payment method rows
        let rowsHeight = paymentElement.embeddedPaymentElement.view.frame.height
        XCTAssertGreaterThan(rowsHeight, 0, "Precondition: Payment Element's rows were laid out")
        XCTAssertEqual(paymentElement.uiView.frame.height, rowsHeight, accuracy: 1)
    }

    func testSwiftUIViewUpdatesHeightWhenEmbeddedPaymentElementHeightChanges() async throws {
        // Given a PaymentElement SwiftUI view hosted in a window
        var configuration = CheckoutElementsController.Configuration(clientSecret: "cs_test_123_secret_abc", returnURL: "stripe-ios-test://checkout-return")
        var paymentElementConfiguration = PaymentElement.Configuration()
        paymentElementConfiguration.displaysMandateText = true
        configuration.paymentElement = paymentElementConfiguration
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(configuration: configuration))
        let paymentElement = checkout.getPaymentElement()

        let hostingController = UIHostingController(
            rootView: paymentElement.view.transaction { $0.animation = nil }
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds

        // When the initial SwiftUI height has been resolved
        layout(hostingController)
        try await waitUntil {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            layout(hostingController)
            return hostingController.sizeThatFits(in: window.bounds.size).height > 0
        }
        let initialHeight = hostingController.sizeThatFits(in: window.bounds.size).height

        // ...and the embedded payment element updates its height
        paymentElement.embeddedPaymentElement.testHeightChange()

        // Then the hosted SwiftUI view updates its height
        try await waitUntil {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            layout(hostingController)
            return abs(hostingController.sizeThatFits(in: window.bounds.size).height - initialHeight) > 1
        }
    }

    private func layout(_ viewController: UIViewController) {
        viewController.view.setNeedsLayout()
        viewController.view.layoutIfNeeded()
    }

    private func waitUntil(
        timeout: TimeInterval = 2,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Condition not met within \(timeout) seconds", file: file, line: line)
                throw PaymentElementViewTestTimeoutError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

private struct PaymentElementViewTestTimeoutError: Error {}

/// Responds to height updates the way the integration guide's UIKit sample does, and counts them.
@MainActor
private final class PaymentElementUIViewHeightDelegate: PaymentElementViewDelegate {

    private weak var hostView: UIView?
    private(set) var heightUpdateCount = 0

    init(hostView: UIView) {
        self.hostView = hostView
    }

    func paymentElementViewDidUpdateHeight(paymentElementView: PaymentElementUIView) {
        heightUpdateCount += 1
        // Re-read uiView's intrinsic height, then lay the screen out again
        paymentElementView.invalidateIntrinsicContentSize()
        hostView?.layoutIfNeeded()
    }
}
