//
//  CustomerAddPaymentMethodViewControllerTests.swift
//  StripePaymentSheetTests
//

import OHHTTPStubs
import OHHTTPStubsSwift
import StripeCoreTestUtils
import XCTest

@testable@_spi(InternalOnlyAPI) import StripeCore
@testable@_spi(InternalOnlyAPI) import StripePayments
@testable@_spi(InternalOnlyAPI) import StripePaymentSheet
@testable@_spi(InternalOnlyAPI) import StripeUICore

@MainActor
final class CustomerAddPaymentMethodViewControllerTests: APIStubbedTestCase {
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
        apiClient.publishableKey = "pk_test_customer_sheet_us_bank"

        let originalSharedKey = STPAPIClient.shared.publishableKey
        let originalSharedSession = STPAPIClient.shared.urlSession
        STPAPIClient.shared.publishableKey = "pk_test_shared" // swiftlint:disable:this no_shared_api_client_mutation_in_tests
        STPAPIClient.shared.urlSession = URLSession(configuration: APIStubbedTestCase.stubbedURLSessionConfig())
        defer {
            STPAPIClient.shared.publishableKey = originalSharedKey // swiftlint:disable:this no_shared_api_client_mutation_in_tests
            STPAPIClient.shared.urlSession = originalSharedSession
        }

        var configuration = CustomerSheet.Configuration()
        configuration.apiClient = apiClient

        let sut = CustomerAddPaymentMethodViewController(
            configuration: configuration,
            paymentMethodTypes: [.stripe(.USBankAccount)],
            cbcEligible: false,
            useAutocompleteEndpoints: false,
            savePaymentMethodConsentBehavior: .legacy,
            delegate: self
        )
        window.rootViewController = sut
        sut.viewDidAppear(false)

        let form = sut.paymentMethodFormElement as! USBankAccountPaymentMethodElement
        form.getTextFieldElement("Full name").setText("Jane Doe")
        form.getTextFieldElement("Email").setText("jane@example.com")

        let responseExpectation = expectation(description: "The stubbed request was provided and checked.")
        stub { $0.url?.path.contains("link_account_sessions") ?? false } response: { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_customer_sheet_us_bank")
            responseExpectation.fulfill()
            return HTTPStubsResponse(jsonObject: [
                "error": ["type": "invalid_request_error", "code": "test_error"],
            ], statusCode: 400, headers: nil)
        }

        sut.handleCollectBankAccount(from: sut, clientSecret: "seti_123_secret_abc")
        await fulfillment(of: [responseExpectation], timeout: 2)
    }
}

extension CustomerAddPaymentMethodViewControllerTests: CustomerAddPaymentMethodViewControllerDelegate {
    func didUpdate(_ viewController: CustomerAddPaymentMethodViewController) {}

    func updateErrorLabel(for error: Error?) {}
}
