//
//  PaymentMethodFormViewControllerTest.swift
//  StripePaymentSheetTests
//
//  Created by Yuki Tokuhiro on 5/24/24.
//

@_spi(InternalOnlyAPI) @testable import StripeCore
import StripeCoreTestUtils
@_spi(InternalOnlyAPI) @testable @_spi(CheckoutSessionPreview) import StripePaymentSheet
@_spi(InternalOnlyAPI) @testable import StripeUICore
import XCTest

@MainActor
final class PaymentMethodFormViewControllerTest: XCTestCase {
    var didUpdateDelegateMethodCalled: Bool = false
    override func setUp() {
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
    }

    func testUpdatesFormWithLatestShippingDetails() {
        // Given a Configuration w/ shipping details...
        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        var shippingDetails: AddressViewController.AddressDetails?
        configuration.shippingDetails = {
            return shippingDetails
        }
        // ...and collects billing address...
        configuration.billingDetailsCollectionConfiguration = .init(address: .full)
        // ...and no default billing address...
        XCTAssertEqual(configuration.defaultBillingDetails, PaymentSheet.Configuration().defaultBillingDetails)
        // ...PaymentMethodFormVC...
        let sut = PaymentMethodFormViewController(type: .stripe(.card), intent: ._testPaymentIntent(paymentMethodTypes: [.card]), elementsSession: ._testCardValue(), previousCustomerInput: nil, formCache: .init(), configuration: configuration, customerProvider: CustomerProvider(customer: configuration.customer), paymentMethodOrientation: .vertical, headerView: nil, analyticsHelper: ._testValue(), delegate: self)

        // ...should fill its address fields with the shipping address
        sut.beginAppearanceTransition(true, animated: false)
        sut.endAppearanceTransition()
        // ...should show the "autocomplete" line until we have pre-filled address from the shippingDetails
        XCTAssertNil(sut.form.getTextFieldElement("Address line 1"))

        // ...and updating the shipping address...
        shippingDetails = AddressViewController.AddressDetails(address: .init(country: "US", line1: "Updated line1"))

        // ...and simulating a re-display of the form...
        sut.beginAppearanceTransition(true, animated: false)
        sut.endAppearanceTransition()

        // ...should update its address fields with the shipping address
        XCTAssertEqual(sut.form.getTextFieldElement("Address line 1").text, "Updated line1")
    }

    func testHandlesViewDidAppear() {
        // Given a PaymentMethodFormViewController...
        let sut = PaymentMethodFormViewController(
            // ..using cash app as an example b/c it contains a SimpleMandateTextView that we can inspect to test behavior below...
            type: .stripe(.cashApp),
            intent: ._testPaymentIntent(paymentMethodTypes: [.cashApp], setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["cashapp"]),
            previousCustomerInput: nil,
            formCache: .init(),
            configuration: PaymentSheet.Configuration._testValue_MostPermissive(),
            customerProvider: CustomerProvider(customer: nil),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: ._testValue(),
            delegate: self
        )
        // ...when viewDidAppear is called...
        let mandate = sut.form.getMandateElement()!
        XCTAssertFalse(mandate.mandateTextView.viewDidAppear)
        XCTAssertFalse(didUpdateDelegateMethodCalled)
        sut.viewDidAppear(true)
        // ...sut should notify the form...
        XCTAssertTrue(mandate.mandateTextView.viewDidAppear)
        // ...and notify the delegate
        XCTAssertTrue(didUpdateDelegateMethodCalled)
    }

    func testFormCache() {
        let formCache = PaymentMethodFormCache()
        let firstSUT = PaymentMethodFormViewController(
            type: .stripe(.card),
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["cashapp"]),
            previousCustomerInput: nil,
            formCache: formCache,
            configuration: PaymentSheet.Configuration._testValue_MostPermissive(),
            customerProvider: CustomerProvider(customer: nil),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: ._testValue(),
            delegate: self
        )
        firstSUT.form.getTextFieldElement("ZIP").setText("12345")

        let secondSUT = PaymentMethodFormViewController(
            type: .stripe(.card),
            intent: ._testPaymentIntent(paymentMethodTypes: [.card], setupFutureUsage: .offSession),
            elementsSession: ._testValue(paymentMethodTypes: ["cashapp"]),
            previousCustomerInput: nil,
            formCache: formCache,
            configuration: PaymentSheet.Configuration._testValue_MostPermissive(),
            customerProvider: CustomerProvider(customer: nil),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: ._testValue(),
            delegate: self
        )
        XCTAssertEqual(secondSUT.form.getTextFieldElement("ZIP").text, "12345")
    }

    func testCheckoutBankCollectionIncludesClientAttributionMetadata() throws {
        // Given a bank-account form in Checkout's Payment Element
        let session = CheckoutTestHelpers.makeSession([
            "checkout_session_config_id": "config_checkout",
        ]).makePublicSession()
        let configuration = PaymentSheet.Configuration()
        let sut = PaymentMethodFormViewController(
            type: .stripe(.USBankAccount),
            intent: .checkout(session),
            elementsSession: session.elementsSession,
            previousCustomerInput: nil,
            formCache: .init(),
            configuration: configuration,
            customerProvider: CustomerProvider(checkoutSession: session),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: PaymentSheetAnalyticsHelper(
                integrationShape: .embedded,
                configuration: configuration,
                checkoutAttribution: .init(confirmingElement: .paymentElement, configuredElements: [.paymentElement, .shippingAddressElement])
            ),
            delegate: self
        )

        // When building the context passed to bank collection
        let metadata = try XCTUnwrap(sut.elementsSessionContext.clientAttributionMetadata)

        // Then collection receives Checkout attribution before confirmation
        XCTAssertEqual(metadata.merchantIntegrationSource, "mobile-checkout")
        XCTAssertEqual(metadata.merchantIntegrationSubtype, "mobile-payment-element")
        XCTAssertEqual(metadata.checkoutSessionId, session.id)
        XCTAssertEqual(metadata.checkoutConfigId, "config_checkout")
        XCTAssertEqual(metadata.merchantIntegrationAdditionalElements, ["mobile-payment-element", "mobile-shipping-address-element"])
    }

    func testCloseBillingAddressSearchInPaymentSheet() async throws {
        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.defaultBillingDetails.address.country = "US"
        let controller = PaymentMethodFormViewController(
            type: .stripe(.card), intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(), previousCustomerInput: nil, formCache: .init(),
            configuration: configuration, customerProvider: CustomerProvider(customer: nil),
            paymentMethodOrientation: .vertical, headerView: nil, analyticsHelper: ._testValue(), delegate: self
        )
        try await assertClosingBillingAddressSearch(in: controller, form: controller.form)
    }

    func testCloseBillingAddressSearchInCustomerSheet() async throws {
        var configuration = CustomerSheet.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")
        configuration.billingDetailsCollectionConfiguration.address = .full
        configuration.defaultBillingDetails.address.country = "US"
        let controller = CustomerAddPaymentMethodViewController(
            configuration: configuration, paymentMethodTypes: [.stripe(.card)], cbcEligible: false,
            useAutocompleteEndpoints: true, savePaymentMethodConsentBehavior: .legacy, delegate: self
        )
        try await assertClosingBillingAddressSearch(in: controller, form: controller.paymentMethodFormElement)
    }

    private func assertClosingBillingAddressSearch(in controller: UIViewController, form: PaymentMethodElement) async throws {
        // A cold test host may still be connecting its scene.
        let connected = expectation(for: NSPredicate { _, _ in
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene }
        }, evaluatedWith: nil)
        await fulfillment(of: [connected], timeout: 5)

        // Given a billing address search opened from the card form
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let section = try XCTUnwrap(form.getAllUnwrappedSubElements().compactMap { $0 as? AddressSectionElement }.first)
        let originalAddress = section.addressDetails
        section.didTapAutocompleteButton()
        let sheet = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let presented = expectation(for: NSPredicate { _, _ in !sheet.isBeingPresented }, evaluatedWith: nil)
        await fulfillment(of: [presented], timeout: 3)

        // When the customer closes the search with a partially typed address
        let search = try XCTUnwrap(sheet.topViewController as? AutoCompleteViewController)
        search.autoCompleteLine.setText("35")
        XCTAssertFalse(sheet.isNavigationBarHidden)
        let close = try XCTUnwrap(sheet.navigationBar.topItem?.leftBarButtonItem)
        let action = try XCTUnwrap(close.action)
        XCTAssertTrue(UIApplication.shared.sendAction(action, to: close.target, from: close, for: nil))

        // Then the form is still open, with no selection or switch to manual entry
        let dismissed = expectation(for: NSPredicate { _, _ in controller.presentedViewController == nil }, evaluatedWith: nil)
        await fulfillment(of: [dismissed], timeout: 3)
        XCTAssertIdentical(controller.view.window, window)
        XCTAssertNotNil(section.autoCompleteLine)
        XCTAssertEqual(section.addressDetails, originalAddress)
    }

    // MARK: - logBillingAddressCompletionIfNeeded

    func testLogBillingAddressCompletionIfNeeded_withoutAutocomplete() {
        STPAnalyticsClient.sharedClient._testLogHistory = []
        defer { STPAnalyticsClient.sharedClient._testLogHistory = [] }

        var configuration = PaymentSheet.Configuration._testValue_MostPermissive()
        configuration.billingDetailsCollectionConfiguration = .init(address: .full)
        configuration.apiClient = STPAPIClient(publishableKey: "pk_test_123")

        let sut = PaymentMethodFormViewController(
            type: .stripe(.card),
            intent: ._testPaymentIntent(paymentMethodTypes: [.card]),
            elementsSession: ._testCardValue(),
            previousCustomerInput: nil,
            formCache: .init(),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: PaymentSheetAnalyticsHelper(
                integrationShape: .flowController,
                configuration: configuration,
                checkoutSessionID: "cs_test_123"
            ),
            delegate: self
        )

        sut.logBillingAddressCompletionIfNeeded()

        let event = STPAnalyticsClient.sharedClient._testLogHistory.first(where: {
            $0["event"] as? String == "mc_billing_address_completed"
        })
        XCTAssertNotNil(event)
        XCTAssertEqual(event?["checkout_session_id"] as? String, "cs_test_123")
        let blob = event?["address_data_blob"] as? [String: Any?]
        XCTAssertEqual(blob?["auto_complete_result_selected"] as? Bool, false)
        XCTAssertNil(blob?["edit_distance"] as? Int)
    }

}

extension PaymentMethodFormViewControllerTest: PaymentMethodFormViewControllerDelegate, CustomerAddPaymentMethodViewControllerDelegate {

    @nonobjc func didUpdate(_ viewController: CustomerAddPaymentMethodViewController) {}

    func didUpdate(_ viewController: StripePaymentSheet.PaymentMethodFormViewController) {
        didUpdateDelegateMethodCalled = true
    }

    func updateErrorLabel(for error: (any Error)?) {

    }
}
