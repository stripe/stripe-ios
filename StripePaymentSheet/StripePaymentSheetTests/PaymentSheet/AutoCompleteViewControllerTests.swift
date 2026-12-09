//
//  AutoCompleteViewControllerTests.swift
//  StripePaymentSheetTests
//
//  Created by Joyce Qin on 10/28/26.
//

import Contacts
import MapKit
import OHHTTPStubs
import OHHTTPStubsSwift
import XCTest

@testable import StripePaymentSheet

#if !os(visionOS)
class AutoCompleteViewControllerTests: XCTestCase {
    @MainActor
    func testAutocompleteFallsBackToMapKitWhenSuggestionsFail() async throws {
        // Given an autocomplete request that fails
        let autocompleteRequested = expectation(description: "Autocomplete suggestions requested")
        let autocompleteStub = stub(condition: isPath("/v1/elements/address/autocomplete")) { _ in
            autocompleteRequested.fulfill()
            return HTTPStubsResponse(jsonObject: ["error": ["message": "Autocomplete unavailable"]], statusCode: 400, headers: nil)
        }
        defer { HTTPStubs.removeStub(autocompleteStub) }

        var configuration = AddressViewController.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")

        // When the controller fetches suggestions for the initial search text
        let viewController = AutoCompleteViewController(
            configuration: configuration,
            initialLine1Text: "354 Oyster Point Blvd, South San Francisco, CA",
            selectedCountry: "US"
        )
        await fulfillment(of: [autocompleteRequested], timeout: 5)

        // Then the controller falls back to querying MapKit's on-device completer directly, without
        // waiting on (or asserting against) MapKit's live, network-dependent results: `MKLocalSearchCompletion`
        // can't be constructed directly (see `AddressSearchResult.swift`), so its results can't be stubbed.
        let deadline = Date().addingTimeInterval(5)
        while viewController.addressSearchCompleter.queryFragment.isEmpty && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(viewController.addressSearchCompleter.queryFragment, "354 Oyster Point Blvd, South San Francisco, CA")
    }

    @MainActor
    func testSelectingSuggestionFallsBackToMapKitWhenAddressDetailsFail() async throws {
        // Given a suggestion whose address details request fails
        let detailsStub = stub(condition: isPath("/v1/elements/address/details")) { _ in
            HTTPStubsResponse(jsonObject: ["error": ["message": "Address details unavailable"]], statusCode: 400, headers: nil)
        }
        defer { HTTPStubs.removeStub(detailsStub) }

        var configuration = AddressViewController.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        let viewController = AutoCompleteViewController(
            configuration: configuration,
            initialLine1Text: nil,
            selectedCountry: "US"
        )
        viewController.currentSource = "google"
        viewController.results = [
            try XCTUnwrap(AddressSuggestion.decodedObject(fromAPIResponse: [
                "display_data": [
                    "title": "354 Oyster Point Blvd",
                    "subtitle": "South San Francisco, CA 94080",
                    "matches": [],
                ],
                "place_id": "place_123",
            ])),
        ]

        // ...and MapKit can resolve the suggestion to a full address
        let postalAddress = CNMutablePostalAddress()
        postalAddress.street = "354 Oyster Point Blvd"
        postalAddress.city = "South San Francisco"
        postalAddress.state = "CA"
        postalAddress.postalCode = "94080"
        postalAddress.isoCountryCode = "US"
        let mapItem = MockAddressMapItem()
        mapItem.addressPlacemark = MockAddressPlacemark(
            coordinate: CLLocationCoordinate2D(latitude: 37.665, longitude: -122.384),
            postalAddress: postalAddress
        )
        let mapKitSearched = expectation(description: "MapKit searches for the selected suggestion")
        viewController.searchMapKit = { request in
            XCTAssertEqual(request.naturalLanguageQuery, "354 Oyster Point Blvd, South San Francisco, CA 94080")
            XCTAssertEqual(request.resultTypes, .address)
            mapKitSearched.fulfill()
            return [mapItem]
        }

        let addressSelected = expectation(description: "Delegate receives the MapKit address")
        let delegate = AddressSelectionDelegate { address in
            XCTAssertEqual(address?.line1, "354 Oyster Point Blvd")
            XCTAssertEqual(address?.city, "South San Francisco")
            XCTAssertEqual(address?.state, "CA")
            XCTAssertEqual(address?.postalCode, "94080")
            XCTAssertEqual(address?.country, "US")
            XCTAssertNil(address?.line2)
            addressSelected.fulfill()
        }
        viewController.delegate = delegate

        // When the user selects the suggestion
        viewController.tableView(viewController.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))

        // Then MapKit resolves it and the delegate receives the populated address
        await fulfillment(of: [mapKitSearched, addressSelected], timeout: 5)
    }

    @MainActor
    func testManualEntryClearsAKeyboardThatWasAlreadyUp() async throws {
        // Given an address form with the cursor already in a field, so the keyboard is up
        let (window, navigationController) = try await hostNavigationController()
        defer { close(window) }
        let nameField = UITextField(frame: CGRect(x: 0, y: 100, width: 300, height: 44))
        try XCTUnwrap(navigationController.viewControllers.first).view.addSubview(nameField)
        // Measure the keyboard from its own notification, so the assertions don't depend on the layout
        // guide this screen happens to use.
        let keyboard = KeyboardFrame()
        let keyboardShown = expectation(forNotification: UIResponder.keyboardDidShowNotification, object: nil) { keyboard.record($0) }
        // A window that has just been made key focuses the field on a later turn of the run loop, so take
        // the keyboard's own notification as the signal rather than this call's return value.
        nameField.becomeFirstResponder()
        await fulfillment(of: [keyboardShown], timeout: 5)

        // When the customer taps the address field, opening the search screen against a keyboard that is
        // already up, which posts no keyboard notification for the new screen to hear
        let viewController = AutoCompleteViewController(
            configuration: configurationWithPublishableKey(),
            initialLine1Text: nil,
            selectedCountry: "US",
            keyboardAlreadyShowing: true
        )
        navigationController.pushViewController(viewController, animated: false)
        viewController.view.layoutIfNeeded()

        // Then "Enter address manually", the only way on from an empty search, is above the keyboard
        assertManualEntryClears(keyboard, in: viewController)
    }

    @MainActor
    func testManualEntryClearsAKeyboardThatOpensWithTheScreen() async throws {
        // Given the search screen opened with no keyboard up, so it brings up its own
        let (window, navigationController) = try await hostNavigationController()
        defer { close(window) }
        let viewController = AutoCompleteViewController(
            configuration: configurationWithPublishableKey(),
            initialLine1Text: nil,
            selectedCountry: "US"
        )
        let keyboard = KeyboardFrame()
        let keyboardShown = expectation(forNotification: UIResponder.keyboardDidShowNotification, object: nil) { keyboard.record($0) }

        // When the keyboard opens for the search field, after the screen is on screen
        navigationController.pushViewController(viewController, animated: false)
        await fulfillment(of: [keyboardShown], timeout: 5)
        viewController.view.layoutIfNeeded()

        // Then manual entry clears it on this path too
        assertManualEntryClears(keyboard, in: viewController)
    }

    /// Appearing on screen logs an analytics event, which asserts on a missing publishable key.
    private func configurationWithPublishableKey() -> AddressViewController.Configuration {
        var configuration = AddressViewController.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        return configuration
    }

    @MainActor
    private func hostNavigationController() async throws -> (UIWindow, UINavigationController) {
        // A cold test-host launch may still be connecting its window scene.
        let sceneConnected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, object: nil)
        await fulfillment(of: [sceneConnected], timeout: 5)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let navigationController = UINavigationController(rootViewController: UIViewController())
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        return (window, navigationController)
    }

    @MainActor
    private func close(_ window: UIWindow) {
        window.endEditing(true)
        window.isHidden = true
    }

    @MainActor
    private func assertManualEntryClears(
        _ keyboard: KeyboardFrame,
        in viewController: AutoCompleteViewController,
        line: UInt = #line
    ) {
        let view = viewController.view!
        let keyboardTop = view.convert(keyboard.frameInWindow, from: nil).minY
        XCTAssertGreaterThan(keyboardTop, 0, "The keyboard should be on screen and measurable.", line: line)
        XCTAssertLessThan(keyboardTop, view.bounds.maxY - view.safeAreaInsets.bottom, line: line)
        let manualEntry = viewController.manualEntryButton
        XCTAssertTrue(manualEntry.isDescendant(of: view), line: line)
        XCTAssertLessThanOrEqual(manualEntry.convert(manualEntry.bounds, to: view).maxY, keyboardTop, line: line)
    }

    @MainActor
    func testScreenIsTitledForEveryHost() {
        // Given the address search screen
        let viewController = AutoCompleteViewController(
            configuration: AddressViewController.Configuration(),
            initialLine1Text: nil,
            selectedCountry: "US"
        )

        // Then it names itself for whichever navigation bar shows it, as an inline title
        XCTAssertEqual(viewController.title, AutoCompleteViewController.navigationTitle)
        XCTAssertEqual(viewController.navigationItem.title, AutoCompleteViewController.navigationTitle)
        XCTAssertEqual(viewController.navigationItem.largeTitleDisplayMode, .never)
    }
}

/// The keyboard's position, as the keyboard itself reported it.
private final class KeyboardFrame {
    var frameInWindow: CGRect = .zero

    func record(_ notification: Notification) -> Bool {
        frameInWindow = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
        return true
    }
}

private final class AddressSelectionDelegate: AutoCompleteViewControllerDelegate {
    let onSelectAddress: (PaymentSheet.Address?) -> Void

    init(onSelectAddress: @escaping (PaymentSheet.Address?) -> Void) {
        self.onSelectAddress = onSelectAddress
    }

    func didSelectAddress(_ address: PaymentSheet.Address?) {
        onSelectAddress(address)
    }

    func didSelectManualEntry(_ line1: String) {
        XCTFail("Expected an autocomplete address selection")
    }
}

private final class MockAddressPlacemark: MKPlacemark {
    // MapKit search results include a name, but initializing a placemark with a postal address does not.
    override var name: String? { postalAddress?.street }
}

private final class MockAddressMapItem: MKMapItem {
    var addressPlacemark: MKPlacemark?

    override var placemark: MKPlacemark { addressPlacemark ?? super.placemark }
}

#endif
