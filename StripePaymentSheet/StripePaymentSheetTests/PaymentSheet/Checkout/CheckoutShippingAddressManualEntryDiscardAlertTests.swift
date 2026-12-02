//
//  CheckoutShippingAddressManualEntryDiscardAlertTests.swift
//  StripePaymentSheetTests
//
//  Created by George Birch on 12/1/26.
//

import OHHTTPStubs
@testable @_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripePayments
@testable @_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
@testable @_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable @_spi(InternalOnlyAPI) import StripeUICore
import UIKit
import XCTest

extension CheckoutTests {

    /// Tapping X with no address changes should close the Shipping Address Element without a
    /// "Discard changes?" alert. Switching an empty form to manual entry, without typing anything,
    /// isn't a change.
    func testLiveShippingAddressElementClosesWithoutDiscardAlertAfterManualEntryWithoutTyping() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a live US Checkout Session with no shipping address, and its Shipping Address Element presented
        let sheet = try await makeDiscardAlertReproSheet()

        // When the customer taps the address line and then "Enter address manually" without typing anything
        try await enterManualEntryWithoutTypingForDiscardAlertRepro(sheet)
        let formAddress = try XCTUnwrap(sheet.addressViewController.addressSection).addressDetails.address

        // ...and taps X
        let alert = try await tapCloseForDiscardAlertRepro(sheet)

        // Then the sheet closes without asking to discard changes, because nothing was entered
        XCTAssertNil(
            alert,
            "Tapping X showed a \"\(alert?.title ?? "")\" alert although the customer typed nothing. Manual entry replaced the "
                + "hidden street fields (nil when the form opened) with empty strings, which counts as a change: \(formAddress)"
        )
        XCTAssertEqual(
            sheet.closeCount,
            1,
            "Tapping X with no edits should close the sheet, but it stayed open behind the discard alert"
        )
    }

    /// The Shipping Address Element reuses one form across presentations. After the customer
    /// discards, the reopened sheet has nothing to discard, so tapping X should close it directly.
    func testLiveReopenedShippingAddressElementClosesWithoutDiscardAlertAfterDiscardingManualEntry() async throws {
        // Talk to the live test backend instead of recorded network traffic.
        HTTPStubs.removeAllStubs()

        // Given a live US Checkout Session with no shipping address, and its Shipping Address Element presented
        let sheet = try await makeDiscardAlertReproSheet()

        // ...and the customer switched to manual entry without typing anything, then tapped X
        try await enterManualEntryWithoutTypingForDiscardAlertRepro(sheet)
        if let alert = try await tapCloseForDiscardAlertRepro(sheet) {
            // ...and, when asked, tapped "Discard". Tapping it closes the alert and then runs its
            // handler, which calls discardChanges().
            XCTAssertTrue(
                alert.actions.contains { $0.style == .destructive },
                "Precondition: the alert offers to discard changes"
            )
            alert.dismiss(animated: false)
            try await waitForDiscardAlertReproCondition("the discard alert to close") {
                sheet.addressViewController.presentedViewController == nil
            }
            sheet.addressViewController.discardChanges()
        }
        try await waitForDiscardAlertReproCondition("the shipping address sheet to close") {
            sheet.closeCount == 1 && sheet.host.presentedViewController == nil
        }

        // When the merchant presents the same element again
        try await presentDiscardAlertReproSheet(sheet)
        let navigationController = try XCTUnwrap(sheet.host.presentedViewController as? UINavigationController)
        XCTAssertTrue(
            navigationController.viewControllers.first === sheet.addressViewController,
            "Precondition: the element reuses the same address form"
        )
        let reopenedDetails = try XCTUnwrap(sheet.addressViewController.addressSection).addressDetails
        let reopenedValues = [
            reopenedDetails.name,
            reopenedDetails.address.line1,
            reopenedDetails.address.line2,
            reopenedDetails.address.city,
            reopenedDetails.address.state,
            reopenedDetails.address.postalCode,
        ].compactMap { $0 }.filter { !$0.isEmpty }
        XCTAssertEqual(reopenedValues, [], "Precondition: the reopened form contains no customer input")
        XCTAssertEqual(
            sheet.addressViewController.addressSection?.selectedCountryCode,
            "US",
            "Precondition: the reopened form is still set to the US"
        )

        // ...and the customer taps X without editing anything
        let alert = try await tapCloseForDiscardAlertRepro(sheet)

        // Then the sheet closes without asking to discard changes
        XCTAssertNil(
            alert,
            "After discarding, the reopened sheet showed \"\(alert?.title ?? "")\" again when X was tapped with no edits. "
                + "Discarding rebuilt the form with empty-string street fields while the baseline still has none, "
                + "so every later presentation asks to discard until the customer saves: \(reopenedDetails.address)"
        )
        XCTAssertEqual(
            sheet.closeCount,
            2,
            "The reopened sheet should close when X is tapped with no edits, but it stayed open behind the discard alert"
        )
    }

    // MARK: - Helpers

    /// Creates a live Checkout Session that collects a US shipping address and has no shipping
    /// address yet, loads it with the Shipping Address Element, and presents the element from a key window.
    private func makeDiscardAlertReproSheet() async throws -> DiscardAlertReproSheet {
        let response = try await STPTestingAPIClient.shared.createCheckoutSession(
            allowedShippingCountries: ["US"]
        )
        var configuration = CheckoutElementsController.Configuration(
            clientSecret: response.clientSecret,
            returnURL: "stripe-ios-test://checkout-return"
        )
        configuration.apiClient = STPAPIClient(publishableKey: response.publishableKey)
        configuration.shippingAddressElement = .init()
        let checkout = try await CheckoutElementsController(configuration: configuration)
        XCTAssertNil(checkout.session.shippingAddress, "Precondition: the session has no shipping address")
        XCTAssertEqual(
            checkout.session.allowedShippingCountries,
            ["US"],
            "Precondition: the session collects a US shipping address"
        )

        let shippingAddressElement = checkout.getShippingAddressElement()
        let addressViewController = try XCTUnwrap(shippingAddressElement.addressViewController)
        XCTAssertTrue(
            addressViewController.configuration.defaultValues.address.isEmpty,
            "Precondition: the address form has no default address"
        )
        XCTAssertTrue(
            addressViewController.configuration.autocompleteCountries.contains("US"),
            "Precondition: the address form offers autocomplete for the US"
        )

        let window = try await makeDiscardAlertReproWindow()
        let host = try XCTUnwrap(window.rootViewController)
        let sheet = DiscardAlertReproSheet(
            checkout: checkout,
            shippingAddressElement: shippingAddressElement,
            addressViewController: addressViewController,
            window: window,
            host: host
        )
        try await presentDiscardAlertReproSheet(sheet)
        return sheet
    }

    /// Presents the element and waits until its address form is on screen.
    private func presentDiscardAlertReproSheet(_ sheet: DiscardAlertReproSheet) async throws {
        sheet.shippingAddressElement.present(from: sheet.host) { [weak sheet] in
            sheet?.closeCount += 1
        }
        try await waitForDiscardAlertReproCondition("the shipping address sheet to finish presenting") {
            guard let navigationController = sheet.host.presentedViewController as? UINavigationController else {
                return false
            }
            return !navigationController.isBeingPresented
                && navigationController.transitionCoordinator == nil
                && sheet.addressViewController.addressSection != nil
        }
    }

    /// Taps the empty form's address line, which opens the autocomplete screen, then taps
    /// "Enter address manually" without typing, and waits to return to the address form.
    private func enterManualEntryWithoutTypingForDiscardAlertRepro(_ sheet: DiscardAlertReproSheet) async throws {
        let addressViewController = sheet.addressViewController
        let addressSection = try XCTUnwrap(addressViewController.addressSection)
        let navigationController = try XCTUnwrap(addressViewController.navigationController)
        XCTAssertEqual(addressSection.selectedCountryCode, "US", "Precondition: the form is set to the US")
        XCTAssertNil(addressSection.line1, "Precondition: the empty form hides the street fields before manual entry")
        XCTAssertFalse(addressViewController.hasChanges, "Precondition: the freshly opened form has no changes")
        let autoCompleteLine = try XCTUnwrap(
            addressSection.autoCompleteLine,
            "Precondition: the empty US form shows the compact autocomplete address line"
        )

        // Tap the address line, which pushes the autocomplete screen
        autoCompleteLine._didTap()
        try await waitForDiscardAlertReproCondition("the autocomplete screen to open") {
            navigationController.topViewController is AutoCompleteViewController
                && navigationController.transitionCoordinator == nil
        }
        let autoCompleteViewController = try XCTUnwrap(
            navigationController.topViewController as? AutoCompleteViewController
        )
        XCTAssertEqual(
            autoCompleteViewController.autoCompleteLine.text,
            "",
            "Precondition: the customer hasn't typed anything on the autocomplete screen"
        )

        // Tap "Enter address manually", which pops back to the form and shows the manual entry fields
        autoCompleteViewController.manualEntryButton.sendActions(for: .touchUpInside)
        try await waitForDiscardAlertReproCondition("the address form to return after manual entry") {
            navigationController.topViewController === addressViewController
                && navigationController.transitionCoordinator == nil
        }
        XCTAssertNil(addressSection.autoCompleteLine, "Precondition: manual entry replaced the compact address line")
        let line1 = try XCTUnwrap(addressSection.line1, "Precondition: manual entry shows the street field")
        XCTAssertEqual(line1.text, "", "Precondition: the street field is empty")
    }

    /// Taps the sheet's X button and waits until the sheet closes or shows an alert.
    /// - Returns: The alert the sheet showed, or nil if it closed.
    private func tapCloseForDiscardAlertRepro(_ sheet: DiscardAlertReproSheet) async throws -> UIAlertController? {
        let closeCountBeforeTap = sheet.closeCount
        let closeButton = try XCTUnwrap(
            sheet.addressViewController.navigationItem.leftBarButtonItem?.customView as? UIButton,
            "Precondition: the sheet shows an X button"
        )
        closeButton.sendActions(for: .touchUpInside)
        try await waitForDiscardAlertReproCondition("the sheet to close or show an alert after tapping X") {
            if sheet.closeCount > closeCountBeforeTap {
                return true
            }
            guard let alert = sheet.addressViewController.presentedViewController as? UIAlertController else {
                return false
            }
            return !alert.isBeingPresented
        }
        return sheet.addressViewController.presentedViewController as? UIAlertController
    }

    /// Makes a key window to present the sheet from. When the test ends, any sheet or alert it
    /// presents is dismissed and the window is hidden.
    private func makeDiscardAlertReproWindow() async throws -> UIWindow {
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

    /// Polls on the main actor until `condition` is true, failing the test if it takes longer than `timeout`.
    private func waitForDiscardAlertReproCondition(
        _ description: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting for \(description)", file: file, line: line)
                throw CheckoutError.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// A presented Shipping Address Element and the objects these tests use to drive it.
@MainActor
private final class DiscardAlertReproSheet {

    /// Kept alive for the whole test because the element only holds its Checkout weakly.
    let checkout: CheckoutElementsController
    let shippingAddressElement: ShippingAddressElement
    let addressViewController: AddressViewController
    /// Kept alive so the sheet presented from it stays on screen.
    let window: UIWindow
    /// The view controller the sheet is presented from.
    let host: UIViewController
    /// How many times the element's presentation completion has run, i.e. how many times the sheet has closed.
    var closeCount = 0

    init(
        checkout: CheckoutElementsController,
        shippingAddressElement: ShippingAddressElement,
        addressViewController: AddressViewController,
        window: UIWindow,
        host: UIViewController
    ) {
        self.checkout = checkout
        self.shippingAddressElement = shippingAddressElement
        self.addressViewController = addressViewController
        self.window = window
        self.host = host
    }
}
