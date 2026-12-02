import PassKit
import StripeCore
import XCTest

final class StripeAPITests: XCTestCase {
    func testPaymentRequestSetsEMVOnlyForChinaUnionPay() {
        let originalNetworks = StripeAPI.additionalEnabledApplePayNetworks
        defer { StripeAPI.additionalEnabledApplePayNetworks = originalNetworks }
        let cases: [(networks: [PKPaymentNetwork], capabilities: PKMerchantCapability)] = [
            ([], .threeDSecure),
            ([.cartesBancaires], .threeDSecure),
            ([.chinaUnionPay], [.threeDSecure, .emv]),
        ]

        for testCase in cases {
            StripeAPI.additionalEnabledApplePayNetworks = testCase.networks
            let request = StripeAPI.paymentRequest(withMerchantIdentifier: "merchant_id", country: "CN", currency: "CNY")

            XCTAssertTrue(testCase.networks.allSatisfy { request.supportedNetworks.contains($0) })
            XCTAssertEqual(request.supportedNetworks.contains(.chinaUnionPay), testCase.networks.contains(.chinaUnionPay))
            XCTAssertEqual(request.merchantCapabilities, testCase.capabilities, "\(testCase.networks)")
        }
    }
}
