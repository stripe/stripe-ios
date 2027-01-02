//
//  FCLiteAPIClientSelectionTests.swift
//  StripeFinancialConnectionsLiteTests
//

import XCTest

@_spi(InternalOnlyAPI) import StripeCore
@testable @_spi(InternalOnlyAPI) import StripeFinancialConnectionsLite

class FCLiteAPIClientSelectionTests: XCTestCase {
    private class MockURLProtocol: URLProtocol {
        static var requestHandler: ((URLRequest) -> Void)?

        override class func canInit(with request: URLRequest) -> Bool {
            return true
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            return request
        }

        override func startLoading() {
            Self.requestHandler?(request)
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        }

        override func stopLoading() {}
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testMakeAPIClientUsesConfiguredClientAndConnectedAccount() async {
        let originalSharedKey = STPAPIClient.shared.publishableKey
        let originalSharedAccount = STPAPIClient.shared.stripeAccount
        let originalSharedSession = STPAPIClient.shared.urlSession
        STPAPIClient.shared.publishableKey = "pk_test_shared" // swiftlint:disable:this no_shared_api_client_mutation_in_tests
        STPAPIClient.shared.stripeAccount = nil // swiftlint:disable:this no_shared_api_client_mutation_in_tests
        STPAPIClient.shared.urlSession = stubbedURLSession()
        defer {
            STPAPIClient.shared.publishableKey = originalSharedKey // swiftlint:disable:this no_shared_api_client_mutation_in_tests
            STPAPIClient.shared.stripeAccount = originalSharedAccount // swiftlint:disable:this no_shared_api_client_mutation_in_tests
            STPAPIClient.shared.urlSession = originalSharedSession
        }

        let backingAPIClient = STPAPIClient(publishableKey: "pk_test_fc_lite")
        backingAPIClient.stripeAccount = "acct_123"
        backingAPIClient.urlSession = stubbedURLSession()

        let lite = FinancialConnectionsLite(clientSecret: "las_123_secret_456", returnUrl: nil)
        lite.apiClient = backingAPIClient
        lite.hasRequestedDataPermissions = true

        let requestExpectation = expectation(description: "Synchronize request used the configured client.")
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path.contains("financial_connections/sessions/synchronize") == true else {
                return
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_fc_lite")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Stripe-Account"), "acct_123")
            requestExpectation.fulfill()
        }

        _ = try? await lite.makeAPIClient().synchronize(
            clientSecret: "las_123_secret_456",
            returnUrl: nil,
            canUseNativeLink: false,
            secureWebviewFeatureFlagEnabled: false
        )

        await fulfillment(of: [requestExpectation], timeout: 2)
    }

    func testMakeAPIClientUsesConsumerPublishableKeyAndOmitsConnectedAccount() async {
        let originalSharedSession = STPAPIClient.shared.urlSession
        STPAPIClient.shared.urlSession = stubbedURLSession()
        defer {
            STPAPIClient.shared.urlSession = originalSharedSession
        }

        let backingAPIClient = STPAPIClient(publishableKey: "pk_test_fc_lite")
        backingAPIClient.stripeAccount = "acct_123"
        backingAPIClient.urlSession = stubbedURLSession()

        let lite = FinancialConnectionsLite(clientSecret: "las_123_secret_456", returnUrl: nil)
        lite.apiClient = backingAPIClient
        lite.existingConsumer = FinancialConnectionsConsumer(
            publishableKey: "pk_test_consumer",
            clientSecret: "cas_123_secret_456",
            emailAddress: "jane@example.com",
            redactedFormattedPhoneNumber: "(***) *** **55",
            verificationSessions: []
        )
        lite.hasRequestedDataPermissions = false

        let requestExpectation = expectation(description: "Synchronize request used the consumer key.")
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path.contains("financial_connections/sessions/synchronize") == true else {
                return
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_consumer")
            XCTAssertNil(request.value(forHTTPHeaderField: "Stripe-Account"))
            requestExpectation.fulfill()
        }

        _ = try? await lite.makeAPIClient().synchronize(
            clientSecret: "las_123_secret_456",
            returnUrl: nil,
            canUseNativeLink: false,
            secureWebviewFeatureFlagEnabled: false
        )

        await fulfillment(of: [requestExpectation], timeout: 2)
    }

    private func stubbedURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}
