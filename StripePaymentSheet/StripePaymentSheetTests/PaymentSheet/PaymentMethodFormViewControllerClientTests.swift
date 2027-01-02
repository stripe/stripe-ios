//
//  PaymentMethodFormViewControllerClientTests.swift
//  StripePaymentSheetTests
//

import OHHTTPStubs
import OHHTTPStubsSwift
import StripeCoreTestUtils
import XCTest

@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripePaymentsTestUtils
@testable@_spi(InternalOnlyAPI) import StripeUICore

@MainActor
final class PaymentMethodFormViewControllerClientTests: APIStubbedTestCase {
    private let window = UIWindow(frame: .init(x: 0, y: 0, width: 428, height: 926))

    override func setUp() {
        super.setUp()
        let expectation = expectation(description: "Load address specs")
        AddressSpecProvider.shared.loadAddressSpecs {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
    }

    func testUSBankAccountLinkingUsesConfiguredClient() async {
        let apiClient = stubbedAPIClient()
        apiClient.publishableKey = "pk_test_form_us_bank"

        let originalSharedKey = STPAPIClient.shared.publishableKey
        let originalSharedSession = STPAPIClient.shared.urlSession
        STPAPIClient.shared.publishableKey = "pk_test_shared" // swiftlint:disable:this no_shared_api_client_mutation_in_tests
        STPAPIClient.shared.urlSession = URLSession(configuration: APIStubbedTestCase.stubbedURLSessionConfig())
        defer {
            STPAPIClient.shared.publishableKey = originalSharedKey // swiftlint:disable:this no_shared_api_client_mutation_in_tests
            STPAPIClient.shared.urlSession = originalSharedSession
        }

        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = apiClient

        let paymentIntent = STPPaymentIntent.decodedObject(fromAPIResponse: [
            "id": "pi_123",
            "client_secret": "pi_123_secret_abc",
            "amount": 1000,
            "currency": "usd",
            "status": "requires_payment_method",
            "livemode": false,
            "created": 1_652_736_692.0,
            "payment_method_types": ["us_bank_account"],
        ])!

        let sut = PaymentMethodFormViewController(
            type: .stripe(.USBankAccount),
            intent: .paymentIntent(paymentIntent),
            elementsSession: ._testValue(paymentMethodTypes: ["us_bank_account"]),
            previousCustomerInput: nil,
            formCache: .init(),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: ._testValue(),
            delegate: self
        )
        window.rootViewController = sut
        sut.viewDidAppear(false)

        let form = sut.form as! USBankAccountPaymentMethodElement
        form.getTextFieldElement("Full name").setText("Jane Doe")
        form.getTextFieldElement("Email").setText("jane@example.com")

        let responseExpectation = expectation(description: "The stubbed request was provided and checked.")
        stub { $0.url?.path.contains("link_account_sessions") ?? false } response: { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_form_us_bank")
            responseExpectation.fulfill()
            return HTTPStubsResponse(jsonObject: [
                "error": ["type": "invalid_request_error", "code": "test_error"],
            ], statusCode: 400, headers: nil)
        }

        sut.handleCollectBankAccount(from: sut)
        await fulfillment(of: [responseExpectation], timeout: 2)
    }

    func testInstantDebitsLinkingUsesConfiguredClient() async {
        let apiClient = stubbedAPIClient()
        apiClient.publishableKey = "pk_test_form_instant_debits"

        let originalSharedKey = STPAPIClient.shared.publishableKey
        let originalSharedSession = STPAPIClient.shared.urlSession
        STPAPIClient.shared.publishableKey = "pk_test_shared" // swiftlint:disable:this no_shared_api_client_mutation_in_tests
        STPAPIClient.shared.urlSession = URLSession(configuration: APIStubbedTestCase.stubbedURLSessionConfig())
        defer {
            STPAPIClient.shared.publishableKey = originalSharedKey // swiftlint:disable:this no_shared_api_client_mutation_in_tests
            STPAPIClient.shared.urlSession = originalSharedSession
        }

        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = apiClient

        let paymentIntent = STPPaymentIntent.decodedObject(fromAPIResponse: [
            "id": "pi_123",
            "client_secret": "pi_123_secret_abc",
            "amount": 1000,
            "currency": "usd",
            "status": "requires_payment_method",
            "livemode": false,
            "created": 1_652_736_692.0,
            "payment_method_types": ["link"],
        ])!

        let sut = PaymentMethodFormViewController(
            type: .instantDebits,
            intent: .paymentIntent(paymentIntent),
            elementsSession: ._testValue(paymentMethodTypes: ["link"]),
            previousCustomerInput: nil,
            formCache: .init(),
            configuration: configuration,
            customerProvider: CustomerProvider(customer: configuration.customer),
            paymentMethodOrientation: .vertical,
            headerView: nil,
            analyticsHelper: ._testValue(),
            delegate: self
        )
        window.rootViewController = sut
        sut.viewDidAppear(false)

        let form = sut.form as! InstantDebitsPaymentMethodElement
        form.getTextFieldElement("Email").setText("jane@example.com")

        let responseExpectation = expectation(description: "The stubbed request was provided and checked.")
        stub { $0.url?.path.contains("link_account_sessions") ?? false } response: { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_form_instant_debits")
            responseExpectation.fulfill()
            return HTTPStubsResponse(jsonObject: [
                "error": ["type": "invalid_request_error", "code": "test_error"],
            ], statusCode: 400, headers: nil)
        }

        sut.didTapCallToActionButton(from: sut)
        await fulfillment(of: [responseExpectation], timeout: 2)
    }
}

extension PaymentMethodFormViewControllerClientTests: PaymentMethodFormViewControllerDelegate {
    func didUpdate(_ viewController: PaymentMethodFormViewController) {}

    func updateErrorLabel(for error: Error?) {}
}
