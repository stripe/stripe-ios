//
//  CheckoutSheetPresentedMutationReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

/// The Two-Way Binding design says every mutating function, including confirmation, must first check that no
/// Stripe sheet is open and fail otherwise. These tests call `confirm(from:)` and `clearPaymentOption()` while a
/// Payment Element sheet is fully presented and expect both to fail with `sheetCurrentlyPresented`.
@MainActor
final class CheckoutSheetPresentedMutationReproTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // The card form needs address specs to build its fields
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        // Tapping a row persists a local default payment method, so start and end from a clean slate
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
    }

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: nil)
        super.tearDown()
    }

    func testConfirmWhilePaymentElementSheetIsPresentedFailsWithoutSendingConfirm() async throws {
        // Given a stubbed card + PayNow Checkout Session without automatic tax
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: CheckoutTestHelpers.makeSession(["ordered_payment_method_types_and_wallets": ["card", "paynow"]])
        ))
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        XCTAssertFalse(checkout.session.shouldSendTaxRegion(for: "billing"), "Precondition: billing is not the tax address source")

        // ...and the customer has already selected PayNow in the embedded view, which commits it as the session's payment option
        let payNowRow = try XCTUnwrap(
            embedded.embeddedPaymentMethodsView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.paynow)) },
            "Precondition: the embedded view shows a PayNow row"
        )
        embedded.embeddedPaymentMethodsView.didTap(rowButton: payNowRow)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow", "Precondition: PayNow is the session's payment option")
        XCTAssertTrue(checkout.pendingOperations.isEmpty, "Precondition: Checkout has no queued updates")
        XCTAssertTrue(checkout.sessionIsOpen, "Precondition: the session is open")

        // ...and every /confirm request is recorded and fails, so nothing else can change the session
        let confirmRequests = SheetPresentedConfirmRequestLog()
        stub { request in
            guard let pathComponents = request.url?.pathComponents else { return false }
            return pathComponents.contains("checkout_client") && pathComponents.last == "confirm"
        } response: { request in
            confirmRequests.append(RequestBodyTestHelpers.formEncodedBodyParams(from: request))
            return HTTPStubsResponse(
                jsonObject: ["error": ["type": "invalid_request_error", "message": "Stubbed /confirm failure"]],
                statusCode: 400,
                headers: nil
            )
        }

        // ...and the merchant presents the Payment Element sheet from a view controller in a key window, without awaiting it
        let window = try await makeSheetPresentedReproKeyWindow()
        let host = try XCTUnwrap(window.rootViewController)
        let sheetClosed = expectation(description: "Payment Element sheet closed")
        paymentElement.present(from: host) {
            sheetClosed.fulfill()
        }
        try await waitForSheetPresentedReproCondition("the Payment Element sheet finishes presenting") {
            host.presentedViewController.map { !$0.isBeingPresented } ?? false
        }
        XCTAssertTrue(paymentElement.paymentSheetFlowController.isPresentingPaymentUI, "Precondition: FlowController's sheet is presented")
        XCTAssertTrue(paymentElement.isPresentingPaymentUI, "Precondition: Payment Element reports that its sheet is presented")

        // When the merchant confirms while the customer is still choosing in the sheet
        let result = await checkout.confirm(from: host)

        // Then no /confirm request was sent while the sheet was presented
        XCTAssertEqual(
            confirmRequests.params.count,
            0,
            "Checkout sent /confirm while the Payment Element sheet was still presented, "
                + "using the previously committed payment method type(s) \(confirmRequests.params.map { $0["payment_method_data[type]"] ?? "none" })"
        )
        // ...and confirm failed with sheetCurrentlyPresented
        let failedBecauseSheetIsPresented: Bool = {
            guard case .failed(let error) = result, case .sheetCurrentlyPresented? = error as? CheckoutError else {
                return false
            }
            return true
        }()
        XCTAssertTrue(
            failedBecauseSheetIsPresented,
            "Expected confirm to fail with sheetCurrentlyPresented while the Payment Element sheet is presented, got \(result)"
        )

        // Clean up by canceling the sheet
        let flowController = paymentElement.paymentSheetFlowController
        flowController.flowControllerViewControllerShouldClose(flowController.viewController, didCancel: true)
        await fulfillment(of: [sheetClosed], timeout: 5)
    }

    func testClearPaymentOptionWhileEmbeddedFormSheetIsPresentedThrowsAndKeepsSelection() async throws {
        // Given a stubbed card + PayNow Checkout Session without automatic tax
        let checkout = try await CheckoutElementsController(configuration: CheckoutTestHelpers.makeConfiguration(
            apiResponse: CheckoutTestHelpers.makeSession(["ordered_payment_method_types_and_wallets": ["card", "paynow"]])
        ))
        let paymentElement = checkout.getPaymentElement()
        let embedded = paymentElement.embeddedPaymentElement
        let embeddedView = embedded.embeddedPaymentMethodsView
        XCTAssertFalse(
            checkout.session.shouldSendTaxRegion(for: "billing"),
            "Precondition: billing is not the tax address source, so clearPaymentOption() makes no tax update"
        )
        XCTAssertFalse(
            paymentElement.paymentSheetFlowController.didPresentAndContinue,
            "Precondition: FlowController's sheet was never continued, so clearPaymentOption() isn't the unimplemented no-op path"
        )

        // ...and the Payment Element view is hosted in a key window
        let window = try await makeSheetPresentedReproKeyWindow()
        let host = try XCTUnwrap(window.rootViewController)
        host.view.addSubview(paymentElement.uiView)

        // ...and the customer has selected PayNow, which commits it as the session's payment option
        let payNowRow = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.paynow)) },
            "Precondition: the embedded view shows a PayNow row"
        )
        embeddedView.didTap(rowButton: payNowRow)
        XCTAssertEqual(checkout.session.paymentOption?.paymentMethodType, "paynow", "Precondition: PayNow is the session's payment option")

        // ...and then tapped the card row, which opens the card form sheet
        let cardRow = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) },
            "Precondition: the embedded view shows a card row"
        )
        embeddedView.didTap(rowButton: cardRow)
        _ = try XCTUnwrap(embedded.presentedSheet, "Precondition: tapping the card row presents the card form sheet")
        try await waitForSheetPresentedReproCondition("the card form sheet finishes presenting") {
            host.presentedViewController.map { !$0.isBeingPresented } ?? false
        }
        XCTAssertTrue(embedded.isPresentingPaymentUI, "Precondition: the embedded card form sheet is presented")
        XCTAssertTrue(paymentElement.isPresentingPaymentUI, "Precondition: Payment Element reports that its sheet is presented")
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "paynow",
            "Precondition: opening the card form doesn't change the session's payment option"
        )
        XCTAssertTrue(checkout.pendingOperations.isEmpty, "Precondition: Checkout has no queued updates")

        // When the merchant clears the payment option while the form sheet is presented
        let thrownError: Error?
        do {
            try await checkout.clearPaymentOption()
            thrownError = nil
        } catch {
            thrownError = error
        }

        // Then clearPaymentOption() throws sheetCurrentlyPresented
        let threwBecauseSheetIsPresented: Bool = {
            guard case .sheetCurrentlyPresented? = thrownError as? CheckoutError else {
                return false
            }
            return true
        }()
        XCTAssertTrue(
            threwBecauseSheetIsPresented,
            thrownError.map { "clearPaymentOption() threw \($0) instead of sheetCurrentlyPresented while the card form sheet was presented" }
                ?? "clearPaymentOption() returned normally while the card form sheet was presented, instead of throwing sheetCurrentlyPresented"
        )
        // ...and the session keeps its payment option
        XCTAssertEqual(
            checkout.session.paymentOption?.paymentMethodType,
            "paynow",
            "clearPaymentOption() cleared the session's PayNow payment option while the card form sheet was still presented"
        )

        // Clean up by dismissing the form sheet
        await withCheckedContinuation { continuation in
            host.dismiss(animated: false) {
                continuation.resume()
            }
        }
    }

    // MARK: - Helpers

    /// Makes a visible key window in the app's scene and hides it when the test ends.
    private func makeSheetPresentedReproKeyWindow() async throws -> UIWindow {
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
            window.isHidden = true
        }
        return window
    }

    /// Polls on the main actor until `condition` is true, failing as a precondition if it takes longer than `timeout`.
    private func waitForSheetPresentedReproCondition(
        _ description: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Precondition: \(description) within \(timeout) seconds", file: file, line: line)
                throw CheckoutError.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Records the form parameters of each Checkout Session /confirm request. OHHTTPStubs calls its response
/// blocks off the main thread, so access is locked.
private final class SheetPresentedConfirmRequestLog: @unchecked Sendable {

    private let lock = NSLock()
    private var _params: [[String: String]] = []

    var params: [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        return _params
    }

    func append(_ requestParams: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        _params.append(requestParams)
    }
}
