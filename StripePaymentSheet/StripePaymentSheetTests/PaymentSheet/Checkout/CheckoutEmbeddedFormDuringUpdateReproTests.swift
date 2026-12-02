//
//  CheckoutEmbeddedFormDuringUpdateReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) @_spi(ReactNativeSDK) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

/// While a Checkout Session update is in flight, Payment Element's embedded list should be frozen (or its form should wait
/// for the update, as the FlowController sheet does), and an update should never rebuild Payment Element underneath a form
/// sheet it presented. Otherwise a card entered in a form the customer opened mid-update is disconnected from Payment
/// Element and dropped when they tap Continue.
@MainActor
final class CheckoutEmbeddedFormDuringUpdateReproTests: XCTestCase {

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        super.tearDown()
    }

    func testCardEnteredInFormOpenedDuringServerUpdateIsKeptAfterContinue() async throws {
        // Given a card-only Checkout Session with nothing selected
        await AddressSpecProvider.shared.loadAddressSpecs()
        let checkout = try await CheckoutElementsController(
            configuration: CheckoutTestHelpers.makeConfiguration(expressCheckoutElementConfiguration: nil)
        )
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        XCTAssertNil(checkout.session.paymentOption, "Precondition: nothing is selected before the customer opens the card form")
        XCTAssertEqual(checkout.session.totals.total.minorUnitsAmount, 1000, "Precondition: the session starts at $10.00")

        // ...and Payment Element's UIKit view on screen in a key window, as a UIKit integration would show it
        let window = try await makeEmbeddedFormDuringUpdateWindow()
        let hostView = try XCTUnwrap(window.rootViewController?.view)
        let paymentElementView = paymentElement.uiView
        paymentElementView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(paymentElementView)
        NSLayoutConstraint.activate([
            paymentElementView.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor),
            paymentElementView.leadingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.leadingAnchor),
            paymentElementView.trailingAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.trailingAnchor),
            paymentElementView.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
        ])
        window.layoutIfNeeded()
        let cardRow = try XCTUnwrap(embeddedCardRow(in: embedded), "Precondition: Payment Element shows a card row")
        // ...and precondition that the card row accepts touches while Checkout is idle, so the tap helper can deliver taps
        XCTAssertTrue(
            embeddedRowAcceptsTouches(cardRow, in: window),
            "Precondition: the card row accepts touches while Checkout is idle"
        )

        // ...and the merchant's server will return a new total on the next refresh, e.g. after a quantity change
        var updatedSessionJSON = CheckoutTestHelpers.openSessionJSON
        updatedSessionJSON["items"] = CheckoutTestHelpers.makeOneTimePriceCheckoutItems(unitAmount: 2000)
        updatedSessionJSON["total_summary"] = CheckoutTestHelpers.makeTotalSummaryJSON(subtotal: 2000)
        CheckoutTestHelpers.stubCheckoutSessionRequests(
            sessionId: checkout.session.id,
            requestRecorder: CheckoutSessionRequestRecorder(),
            sessionJSON: { updatedSessionJSON }
        )

        // ...and a merchant server update, e.g. from a quantity stepper, that is still waiting on the merchant's server
        let gate = EmbeddedFormDuringUpdateServerGate()
        let serverUpdateTask = Task {
            try await checkout.runServerUpdate {
                await gate.wait()
            }
        }
        try await waitUntilEmbeddedFormDuringUpdate("the server update to start") {
            checkout.isUpdating && gate.isWaiting
        }

        // When the customer taps the card row while the update is in flight
        let tapDuringUpdateWasDelivered = tapEmbeddedRowIfItAcceptsTouches(cardRow, in: window)
        XCTAssertTrue(checkout.isUpdating, "Precondition: the update is still in flight after the customer's tap")
        // ...and any sheet Payment Element opened for the tap finishes appearing before the update finishes
        if embedded.presentedSheet != nil {
            try await waitForEmbeddedSheetOnScreen(in: embedded, requiresForm: false)
            XCTAssertTrue(checkout.isUpdating, "Precondition: the sheet appeared while the update was still in flight")
        }
        // ...and the merchant's server update then finishes, after which Checkout refreshes the session
        gate.release()
        try await serverUpdateTask.value
        XCTAssertFalse(checkout.isUpdating, "Precondition: the update finished")
        XCTAssertEqual(
            checkout.session.totals.total.minorUnitsAmount,
            2000,
            "Precondition: the refreshed session was committed"
        )
        // ...and if Payment Element ignored the tap while updating, the customer taps the card row again now that it's idle.
        // The update rebuilds the row list, so wait for the new card row to accept touches first.
        if !tapDuringUpdateWasDelivered {
            try await waitUntilEmbeddedFormDuringUpdate("the card row to accept touches once Checkout is idle") {
                window.layoutIfNeeded()
                return embeddedCardRow(in: embedded).map { embeddedRowAcceptsTouches($0, in: window) } ?? false
            }
            let currentCardRow = try XCTUnwrap(embeddedCardRow(in: embedded), "Precondition: Payment Element shows a card row")
            let retapWasDelivered = tapEmbeddedRowIfItAcceptsTouches(currentCardRow, in: window)
            XCTAssertTrue(retapWasDelivered, "Precondition: the card row accepts taps once Checkout is idle")
        }
        let presentedForm = try await waitForEmbeddedSheetOnScreen(in: embedded, requiresForm: true)
        let openForm = try XCTUnwrap(presentedForm, "Precondition: the card form is on screen")

        // Then the card form on screen is still the form Payment Element reads the customer's selection from
        XCTAssertIdentical(
            embedded.selectedFormViewController,
            openForm,
            "The update rebuilt Payment Element underneath the card form the customer opened while Checkout was updating, "
                + "so the open form is no longer connected to Payment Element"
        )

        // When the customer enters a valid card in the open form
        try fillEmbeddedFormDuringUpdateTestCard(in: openForm)
        guard openForm.selectedPaymentOption != nil else {
            return XCTFail("Precondition: the card form is complete after entering the card")
        }
        // ...and taps Continue
        openForm.didTapPrimaryButton()
        try await waitUntilEmbeddedFormDuringUpdate("the card form to close") {
            !embedded.isPresentingPaymentUI
        }

        // Then the session's payment option is the card the customer entered
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "card",
            "The card the customer entered in the form opened during the update was dropped when they tapped Continue"
        )
        XCTAssertEqual(
            checkout.session.paymentOption?.sublabel,
            "•••• 4242",
            "The session's payment option isn't the 4242 card the customer entered"
        )
        // ...and Payment Element shows the card row as selected
        XCTAssertEqual(
            embedded.embeddedPaymentMethodsView.selectedRowButton?.type,
            .new(paymentMethodType: .stripe(.card)),
            "Payment Element doesn't show the card row as selected after the customer continued from the card form"
        )
    }

    // MARK: - Helpers

    /// Makes a key window in the app's scene and dismisses anything it presented when the test ends.
    private func makeEmbeddedFormDuringUpdateWindow() async throws -> UIWindow {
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

    /// Returns Payment Element's current card row. Updates rebuild the row list, so look it up again after an update.
    private func embeddedCardRow(in embedded: EmbeddedPaymentElement) -> RowButton? {
        return embedded.embeddedPaymentMethodsView.rowButtons.first {
            $0.type == .new(paymentMethodType: .stripe(.card))
        }
    }

    /// Models UIKit touch delivery to the center of `row`. Hit-testing honors `isUserInteractionEnabled`, `isHidden`,
    /// and `alpha` on the row and its ancestors, and a disabled row ignores taps.
    private func embeddedRowAcceptsTouches(_ row: RowButton, in window: UIWindow) -> Bool {
        let center = row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: window)
        guard let hitView = window.hitTest(center, with: nil), hitView.isDescendant(of: row) else {
            return false
        }
        return row.isEnabled
    }

    /// Taps `row` the way a customer would, returning whether UIKit would have delivered the tap.
    private func tapEmbeddedRowIfItAcceptsTouches(_ row: RowButton, in window: UIWindow) -> Bool {
        guard embeddedRowAcceptsTouches(row, in: window) else {
            return false
        }
        // This is the row's tap gesture handler
        row.handleTap()
        return true
    }

    /// Waits until the sheet Payment Element presented has finished appearing. If `requiresForm` is true, also waits
    /// until the sheet shows a payment method form, e.g. after a loading state. Returns the form on top of the sheet, if any.
    @discardableResult
    private func waitForEmbeddedSheetOnScreen(
        in embedded: EmbeddedPaymentElement,
        requiresForm: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws -> EmbeddedFormViewController? {
        try await waitUntilEmbeddedFormDuringUpdate(
            requiresForm ? "Payment Element's card form to appear" : "Payment Element's sheet to appear",
            file: file,
            line: line
        ) {
            guard let sheet = embedded.presentedSheet,
                  sheet.presentingViewController != nil,
                  sheet.viewIfLoaded?.window != nil,
                  !sheet.isBeingPresented,
                  sheet.transitionCoordinator == nil else {
                return false
            }
            return !requiresForm || (sheet.contentStack.first as? EmbeddedFormViewController) != nil
        }
        return embedded.presentedSheet?.contentStack.first as? EmbeddedFormViewController
    }

    /// Enters a valid Visa 4242 card into the card form the way a customer would type it.
    private func fillEmbeddedFormDuringUpdateTestCard(in formViewController: EmbeddedFormViewController) throws {
        let fieldValues: [(label: String, text: String)] = [
            ("Card number", "4242424242424242"),
            ("MM / YY", "1240"),
            ("CVC", "123"),
            ("ZIP", "94103"),
        ]
        for fieldValue in fieldValues {
            let textField: TextFieldElement? = formViewController.form.getTextFieldElement(fieldValue.label)
            try XCTUnwrap(textField, "Precondition: the card form has a \(fieldValue.label) field").setText(fieldValue.text)
        }
    }

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitUntilEmbeddedFormDuringUpdate(
        _ description: String,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out after \(timeout) seconds waiting for \(description)", file: file, line: line)
                throw EmbeddedFormDuringUpdateTimeoutError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Holds a merchant server update open until the test releases it.
@MainActor
private final class EmbeddedFormDuringUpdateServerGate {

    private var continuation: CheckedContinuation<Void, Never>?

    var isWaiting: Bool {
        continuation != nil
    }

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private struct EmbeddedFormDuringUpdateTimeoutError: Error {}
