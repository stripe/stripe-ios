//
//  CheckoutPaymentElementUIKitHeightReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
import UIKit
import XCTest

/// The integration guide's UIKit sample adds `PaymentElement.uiView` to a scrollable stack view and, in
/// `paymentElementViewDidUpdateHeight`, invalidates the view's intrinsic size and lays out again.
/// These tests follow that sample and check that the view ends up as tall as its payment method rows.
@MainActor
final class CheckoutPaymentElementUIKitHeightReproTests: XCTestCase {

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        // Checkout's Link lookup can leave an account behind, which could leak into other tests
        LinkAccountContext.shared.account = nil
        super.tearDown()
    }

    /// Control: when nothing updates the session before the view is first shown, the guide's integration works.
    func testUIKitPaymentElementViewSizesToItsRowsWhenShownRightAfterLoading() async throws {
        // Given a loaded card-only Checkout Session with Payment Element
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let paymentElement = checkout.getPaymentElement()
        XCTAssertNil(paymentElement.uiView.window, "Precondition: uiView has not been shown yet")

        // When the merchant shows uiView in a scrollable stack view, as the integration guide does
        let (window, heightDelegate) = try showPaymentElementViewLikeIntegrationGuide(paymentElement)

        // Then the view is sized to its rows
        try assertPaymentElementViewIsSizedToItsRows(paymentElement, in: window, heightDelegate: heightDelegate)
    }

    /// A session update that runs before the view is first shown (here, an email the customer entered on an
    /// earlier screen) rebuilds Payment Element's rows. The view should still size itself when it's shown.
    func testUIKitPaymentElementViewSizesToItsRowsWhenShownAfterEmailUpdate() async throws {
        // Given a loaded card-only Checkout Session with Payment Element
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration())
        let paymentElement = checkout.getPaymentElement()
        let rowsBeforeUpdate = paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView

        // ...and the merchant updates the email before showing Payment Element, e.g. on an earlier screen
        try await checkout.updateEmail("jenny.rosen@example.com")
        XCTAssertEqual(checkout.session.email, "jenny.rosen@example.com", "Precondition: the email update was applied")
        XCTAssertFalse(
            paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView === rowsBeforeUpdate,
            "Precondition: the email update rebuilt Payment Element's rows"
        )
        XCTAssertNil(paymentElement.uiView.window, "Precondition: uiView has not been shown yet")

        // When the merchant shows uiView in a scrollable stack view, as the integration guide does
        let (window, heightDelegate) = try showPaymentElementViewLikeIntegrationGuide(paymentElement)

        // Then the view is sized to its rows, just as it is when no update runs first
        try assertPaymentElementViewIsSizedToItsRows(paymentElement, in: window, heightDelegate: heightDelegate)
    }

    // MARK: - Helpers

    /// Shows `uiView` in a 320pt-wide key window the way the integration guide's UIKit sample does: as an arranged
    /// subview of a vertical stack view inside a scroll view, followed here by the merchant's own pay button.
    private func showPaymentElementViewLikeIntegrationGuide(
        _ paymentElement: PaymentElement
    ) throws -> (UIWindow, PaymentElementUIKitHeightReproDelegate) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let hostViewController = UIViewController()
        window.rootViewController = hostViewController
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }
        let hostView = try XCTUnwrap(hostViewController.view)

        // A scroll view filling the screen, containing a vertical stack view as wide as the scroll view
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(scrollView)
        let contentStackView = UIStackView()
        contentStackView.axis = .vertical
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStackView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: hostView.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
            contentStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        // ...with Payment Element's view and a delegate that responds to height changes as the guide does
        let heightDelegate = PaymentElementUIKitHeightReproDelegate(hostView: hostView)
        paymentElement.uiView.delegate = heightDelegate
        contentStackView.addArrangedSubview(paymentElement.uiView)
        // ...followed by the merchant's pay button
        let payButton = UIButton(type: .system)
        payButton.setTitle("Pay", for: .normal)
        contentStackView.addArrangedSubview(payButton)

        // Lay out twice so that any layout the delegate requested during the first pass has settled
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        return (window, heightDelegate)
    }

    /// Checks that the delegate heard about the initial height, and that `uiView` is as tall as its rows and lets
    /// taps reach them.
    private func assertPaymentElementViewIsSizedToItsRows(
        _ paymentElement: PaymentElement,
        in window: UIWindow,
        heightDelegate: PaymentElementUIKitHeightReproDelegate,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let paymentElementView = paymentElement.uiView
        // The embedded view that holds the payment method rows, which uiView pins to its top, leading and trailing edges
        let rowsView = paymentElement.embeddedPaymentElement.view
        let rowsHeight = rowsView.frame.height
        let firstRow = try XCTUnwrap(
            paymentElement.embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first,
            "Precondition: Payment Element shows a payment method row",
            file: file,
            line: line
        )
        XCTAssertGreaterThan(rowsHeight, 0, "Precondition: Payment Element's rows were laid out", file: file, line: line)
        XCTAssertGreaterThan(firstRow.bounds.height, 0, "Precondition: the first payment method row was laid out", file: file, line: line)

        // The delegate is told about the view's initial height, so the merchant can resize the view
        XCTAssertGreaterThan(
            heightDelegate.heightUpdateCount,
            0,
            "PaymentElementViewDelegate never got paymentElementViewDidUpdateHeight when uiView was first laid out, so the guide's delegate never resized it",
            file: file,
            line: line
        )
        // ...and the view is as tall as its rows, so they don't draw over the pay button below it
        XCTAssertEqual(
            paymentElementView.frame.height,
            rowsHeight,
            accuracy: 1,
            "uiView is \(paymentElementView.frame.height)pt tall but its payment method rows are \(rowsHeight)pt tall, so the rows draw outside it, over the pay button below",
            file: file,
            line: line
        )
        // ...and a tap in the middle of the first row reaches that row
        let rowCenter = firstRow.convert(CGPoint(x: firstRow.bounds.midX, y: firstRow.bounds.midY), to: window)
        let tappedView = window.hitTest(rowCenter, with: nil)
        let tappedViewDescription = tappedView.map { String(describing: type(of: $0)) } ?? "nothing"
        XCTAssertTrue(
            tappedView?.isDescendant(of: firstRow) == true,
            "A tap in the middle of the payment method row lands on \(tappedViewDescription) instead of the row, because the row lies outside uiView's bounds",
            file: file,
            line: line
        )
    }
}

/// Responds to height changes the way the integration guide's UIKit sample does, and counts the callbacks.
@MainActor
private final class PaymentElementUIKitHeightReproDelegate: PaymentElementViewDelegate {

    private weak var hostView: UIView?
    private(set) var heightUpdateCount = 0

    init(hostView: UIView) {
        self.hostView = hostView
    }

    func paymentElementViewDidUpdateHeight(paymentElementView: PaymentElementUIView) {
        heightUpdateCount += 1
        // The guide's sample: re-read uiView's intrinsic height, then lay the screen out again
        paymentElementView.invalidateIntrinsicContentSize()
        hostView?.layoutIfNeeded()
    }
}
