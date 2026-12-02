//
//  CheckoutSavedPaymentMethodWillPresentReproTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

/// `PaymentElementViewDelegate.paymentElementViewWillPresent` is documented as "Called immediately before the
/// PaymentElement view presents", and the embedded API it mirrors says the view presents sheets both to collect
/// payment details and to show saved payment methods. These tests tap the saved payment method row's accessory
/// ("View more" or "Edit") and check that the merchant hears about the sheet before it appears.
@MainActor
final class CheckoutSavedPaymentMethodWillPresentReproTests: XCTestCase {

    private static let sessionID = "cs_test_123"
    private static let customerID = "cus_will_present_repro"

    override func setUp() async throws {
        try await super.setUp()
        // Card forms in the saved payment method sheets read address specs
        await AddressSpecProvider.shared.loadAddressSpecs()
        // Start from no remembered default, so the saved row and its accessory don't depend on other tests
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: Self.customerID)
    }

    override func tearDown() {
        HTTPStubs.removeAllStubs()
        CustomerPaymentOption.setLocalDefaultPaymentMethod(nil, forCustomer: Self.customerID)
        // Checkout's Link lookup can leave an account behind, which could leak into other tests
        LinkAccountContext.shared.account = nil
        super.tearDown()
    }

    func testViewMoreSavedPaymentMethodsCallsWillPresentBeforePresenting() async throws {
        // Given a Checkout Session whose Customer has two saved cards
        // ...and the merchant's uiView in a window, with a delegate that implements paymentElementViewWillPresent
        let fixture = try await loadHostedPaymentElementForWillPresentRepro(savedCardIDs: ["pm_card_one", "pm_card_two"])
        let accessoryButton = fixture.accessoryButton
        let viewMoreTypes: [RowButton.RightAccessoryButton.AccessoryType] = [.viewMore, .viewMoreChevron]
        XCTAssertTrue(
            viewMoreTypes.contains(accessoryButton.accessoryType),
            "Precondition: with two saved cards the saved row shows View more, but it shows \(accessoryButton.accessoryType)"
        )
        fixture.assertForwardsDelegateCalls()

        // When the customer taps View more on the saved row
        accessoryButton.handleTap()

        // Then, as preconditions, Payment Element presented its saved payment methods list
        let sheet = try XCTUnwrap(
            fixture.embeddedPaymentElement.presentedSheet,
            "Precondition: tapping View more presented a sheet"
        )
        XCTAssertTrue(
            sheet.contentStack.first is VerticalSavedPaymentMethodsViewController,
            "Precondition: the presented sheet is the saved payment methods list, but it shows \(sheet.contentStack.map { type(of: $0) })"
        )

        // Then the merchant's delegate was told before the list appeared
        XCTAssertEqual(
            fixture.delegateSpy.willPresentCallCount,
            1,
            "Payment Element presented its saved payment methods list without calling paymentElementViewWillPresent first "
                + "(called \(fixture.delegateSpy.willPresentCallCount) times), so the merchant can't prepare for the sheet"
        )

        // ...and clean up by dismissing the sheet
        await dismissSheetForWillPresentRepro(sheet)
    }

    func testEditSavedPaymentMethodCallsWillPresentBeforePresenting() async throws {
        // Given a Checkout Session whose Customer has one saved card, which Checkout always lets the customer edit
        // ...and the merchant's uiView in a window, with a delegate that implements paymentElementViewWillPresent
        let fixture = try await loadHostedPaymentElementForWillPresentRepro(savedCardIDs: ["pm_card_one"])
        let accessoryButton = fixture.accessoryButton
        XCTAssertEqual(
            accessoryButton.accessoryType,
            .edit,
            "Precondition: with one saved card the saved row shows Edit"
        )
        fixture.assertForwardsDelegateCalls()

        // When the customer taps Edit on the saved row
        accessoryButton.handleTap()

        // Then, as preconditions, Payment Element presented the editor for that card
        let sheet = try XCTUnwrap(
            fixture.embeddedPaymentElement.presentedSheet,
            "Precondition: tapping Edit presented a sheet"
        )
        XCTAssertTrue(
            sheet.contentStack.first is UpdatePaymentMethodViewController,
            "Precondition: the presented sheet is the saved card editor, but it shows \(sheet.contentStack.map { type(of: $0) })"
        )

        // Then the merchant's delegate was told before the editor appeared
        XCTAssertEqual(
            fixture.delegateSpy.willPresentCallCount,
            1,
            "Payment Element presented its saved card editor without calling paymentElementViewWillPresent first "
                + "(called \(fixture.delegateSpy.willPresentCallCount) times), so the merchant can't prepare for the sheet"
        )

        // ...and clean up by dismissing the sheet
        await dismissSheetForWillPresentRepro(sheet)
    }

    /// Control for the tests above: with the same setup, the card form sheet does call willPresent, so the spy and
    /// the forwarding from the embedded element to uiView's delegate work. Only the saved payment method sheets skip it.
    func testCardFormRowCallsWillPresentBeforePresenting() async throws {
        // Given the same Checkout Session with two saved cards, hosted with the merchant's delegate
        let fixture = try await loadHostedPaymentElementForWillPresentRepro(savedCardIDs: ["pm_card_one", "pm_card_two"])
        let embeddedView = fixture.embeddedPaymentElement.embeddedPaymentMethodsView
        let cardRow = try XCTUnwrap(
            embeddedView.rowButtons.first { $0.type == .new(paymentMethodType: .stripe(.card)) },
            "Precondition: Payment Element shows a new card row"
        )
        fixture.assertForwardsDelegateCalls()

        // When the customer taps the new card row
        embeddedView.didTap(rowButton: cardRow)

        // Then Payment Element presented the card form
        let sheet = try XCTUnwrap(
            fixture.embeddedPaymentElement.presentedSheet,
            "Precondition: tapping the new card row presented a sheet"
        )
        XCTAssertTrue(
            sheet.contentStack.first is EmbeddedFormViewController,
            "Precondition: the presented sheet is the card form, but it shows \(sheet.contentStack.map { type(of: $0) })"
        )

        // ...and the merchant's delegate was told once before it appeared
        XCTAssertEqual(fixture.delegateSpy.willPresentCallCount, 1)

        // ...and clean up by dismissing the sheet
        await dismissSheetForWillPresentRepro(sheet)
    }

    // MARK: - Helpers

    @MainActor
    private struct HostedPaymentElementForWillPresentRepro {

        // The merchant keeps Checkout alive while the customer uses Payment Element. Without it, Checkout and
        // Payment Element are released, and the embedded element's weak delegate goes nil.
        let checkout: CheckoutElementsController
        let paymentElement: PaymentElement
        let delegateSpy: PaymentElementWillPresentReproSpy
        let accessoryButton: RowButton.RightAccessoryButton

        var embeddedPaymentElement: EmbeddedPaymentElement {
            paymentElement.embeddedPaymentElement
        }

        /// Checks, right before the tap, that the embedded element's delegate calls reach uiView's delegate.
        func assertForwardsDelegateCalls(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertIdentical(
                embeddedPaymentElement.delegate,
                paymentElement,
                "Precondition: Payment Element forwards its embedded element's delegate calls to uiView",
                file: file,
                line: line
            )
            XCTAssertIdentical(
                paymentElement.uiView.delegate,
                delegateSpy,
                "Precondition: the merchant's delegate is set on uiView",
                file: file,
                line: line
            )
        }
    }

    /// Loads a stubbed Checkout Session whose Customer has the given saved cards, hosts Payment Element's uiView in a
    /// key window the way a merchant would, sets a delegate spy on it, and returns the saved row's accessory button.
    private func loadHostedPaymentElementForWillPresentRepro(
        savedCardIDs: [String]
    ) async throws -> HostedPaymentElementForWillPresentRepro {
        // Load Checkout with Payment Element. The configuration also stubs every other request Payment Element makes.
        let sessionJSON = CheckoutTestHelpers.makeSessionJSON([
            "id": Self.sessionID,
            "customer": [
                "id": Self.customerID,
                "payment_methods": savedCardIDs.map { savedCardJSONForWillPresentRepro(id: $0) },
            ],
        ])
        let configuration = CheckoutTestHelpers.makeConfiguration(
            apiResponse: try CheckoutClientAPIResponse.decode(fromAPIResponse: sessionJSON),
            expressCheckoutElementConfiguration: nil
        )
        let checkout = try await CheckoutElementsController(configuration: configuration)
        let paymentElement = checkout.getPaymentElement()
        let embeddedPaymentElement = paymentElement.embeddedPaymentElement
        XCTAssertEqual(
            Set(embeddedPaymentElement.savedPaymentMethods.map(\.stripeId)),
            Set(savedCardIDs),
            "Precondition: Payment Element lists exactly the Customer's saved cards"
        )

        // Host uiView in a key window, so Payment Element can find a view controller to present from
        let window = try await makeKeyWindowForWillPresentRepro()
        let host = try XCTUnwrap(window.rootViewController)
        host.view.addSubview(paymentElement.uiView)
        XCTAssertIdentical(
            embeddedPaymentElement.resolvedPresentingViewController,
            host,
            "Precondition: Payment Element presents from the view controller hosting uiView"
        )

        // ...and set the merchant's delegate on uiView
        let delegateSpy = PaymentElementWillPresentReproSpy()
        paymentElement.uiView.delegate = delegateSpy
        XCTAssertNil(embeddedPaymentElement.presentedSheet, "Precondition: nothing is presented before the tap")
        XCTAssertEqual(delegateSpy.willPresentCallCount, 0, "Precondition: nothing called willPresent before the tap")

        // Find the accessory on the saved payment method row
        let savedRow = try XCTUnwrap(
            embeddedPaymentElement.embeddedPaymentMethodsView.rowButtons.first { $0.type.isSaved },
            "Precondition: Payment Element shows a saved payment method row"
        )
        let accessoryButton = try XCTUnwrap(
            savedRow.accessoryView as? RowButton.RightAccessoryButton,
            "Precondition: the saved payment method row has an accessory button"
        )
        XCTAssertFalse(accessoryButton.isHidden, "Precondition: the saved row's accessory button is visible")

        return .init(
            checkout: checkout,
            paymentElement: paymentElement,
            delegateSpy: delegateSpy,
            accessoryButton: accessoryButton
        )
    }

    /// A saved Visa card with the given ID.
    private func savedCardJSONForWillPresentRepro(id: String) -> [String: Any] {
        [
            "id": id,
            "type": "card",
            "created": "12345",
            "card": [
                "last4": "4242",
                "brand": "visa",
                "exp_month": 12,
                "exp_year": 2040,
            ],
        ]
    }

    /// Makes a visible key window in the test host's scene, hidden again when the test ends.
    private func makeKeyWindowForWillPresentRepro() async throws -> UIWindow {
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

    /// Dismisses a presented sheet so it doesn't linger into other tests.
    private func dismissSheetForWillPresentRepro(_ sheet: UIViewController) async {
        let dismissed = expectation(description: "Saved payment method sheet dismissed")
        sheet.dismiss(animated: false) {
            dismissed.fulfill()
        }
        await fulfillment(of: [dismissed], timeout: 5)
    }
}

/// A merchant's Payment Element view delegate that counts willPresent calls.
@MainActor
private final class PaymentElementWillPresentReproSpy: PaymentElementViewDelegate {

    private(set) var willPresentCallCount = 0

    func paymentElementViewDidUpdateHeight(paymentElementView: PaymentElementUIView) {
        // Height changes aren't relevant to these tests
    }

    func paymentElementViewWillPresent(paymentElementView: PaymentElementUIView) {
        willPresentCallCount += 1
    }
}
