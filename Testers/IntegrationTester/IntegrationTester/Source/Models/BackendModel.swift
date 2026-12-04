//
//  BackendModel.swift
//  IntegrationTester
//
//  Created by David Estes on 2/10/21.
//

import Foundation
import IntegrationTesterCommon
import Stripe

class BackendModel {
    // You can replace this with your own backend URL.
    static let backendAPIURL = URL(string: "https://stripe-mobile-example-ci-backends.vercelapp.stripe.dev/playground/")!

    static let returnURL = "stp-integration-tester://stripe-redirect"

    public static let shared = BackendModel()

    func fetchPaymentIntent(integrationMethod: IntegrationMethod = .card, completion: @escaping (STPPaymentIntentConfirmParams?) -> Void) {
        let (paymentMethodType, currency, merchantCountryCode) = integrationMethod.backendPaymentIntentParams
        let params: [String: Any] = [
            "mode": "payment",
            "amount": 1000,
            "currency": currency,
            "merchant_country_code": merchantCountryCode,
            "supported_payment_methods": [paymentMethodType],
        ]
        postAPI(method: "checkout", params: params) { (json) in
            guard let paymentIntentClientSecret = json["intentClientSecret"] as? String else {
                completion(nil)
                return
            }
            completion(STPPaymentIntentConfirmParams(clientSecret: paymentIntentClientSecret))
        }
    }

    func fetchSetupIntent(completion: @escaping (STPSetupIntentConfirmParams?) -> Void)  {
        let params: [String: Any] = [
            "mode": "setup",
            "customer": "new",
            "merchant_country_code": "US",
            "supported_payment_methods": ["card"],
        ]
        postAPI(method: "checkout", params: params) { (json) in
            guard let setupIntentClientSecret = json["intentClientSecret"] as? String else {
                completion(nil)
                return
            }
            completion(STPSetupIntentConfirmParams(clientSecret: setupIntentClientSecret))
        }
    }

    func loadPublishableKey(completion: @escaping (String) -> Void) {
        var components = URLComponents(url: Self.backendAPIURL.appendingPathComponent("publishable_key"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "merchant", value: "US")]
        var request = URLRequest(url: components.url!)
        request.addValue("application/json", forHTTPHeaderField: "Accept")
        send(request) { json in
            if let publishableKey = json["publishable_key"] as? String {
                STPAPIClient.shared.publishableKey = publishableKey
                completion(publishableKey)
            } else {
                assertionFailure("Could not fetch publishable key from backend")
            }
        }
    }

    private func postAPI(method: String, params: [String: Any] = [:], completion: @escaping ([String: Any]) -> Void) {
        var request = URLRequest(url: Self.backendAPIURL.appendingPathComponent(method))
        request.httpMethod = "POST"

        // Create intents and ephemeral keys with the SDK's API version, which doesn't accept `payment_method_types`
        let bodyParams = params.merging([
            "stripe_version": STPAPIClient.apiVersion,
            "use_allowed_payment_method_types": true,
        ]) { current, _ in current }
        request.httpBody = try! JSONSerialization.data(withJSONObject: bodyParams, options: .prettyPrinted)
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("application/json", forHTTPHeaderField: "Accept")

        send(request) { json in
            guard let publishableKey = json["publishableKey"] as? String else {
                print("\(json)")
                return
            }
            // Your app will generally only use one publishable key. In this example app, we use a variety of
            // different Stripe accounts based in different countries, so we'll want to set the publishable key
            // each time we set up a new PaymentIntent.
            STPAPIClient.shared.publishableKey = publishableKey
            completion(json)
        }
    }

    private func send(_ request: URLRequest, completion: @escaping ([String: Any]) -> Void) {
        let task = URLSession.shared.dataTask(with: request, completionHandler: { (data, _, error) in
          guard let unwrappedData = data,
                let json = try? JSONSerialization.jsonObject(with: unwrappedData, options: []) as? [String: Any] else {
            if let data = data {
                print("\(String(data: data, encoding: .utf8) ?? "")")
            } else {
                print("\(error ?? NSError())")  // swiftlint:disable:this discouraged_direct_init
            }
            return
          }
          DispatchQueue.main.async {
            completion(json)
          }
        })
        task.resume()
    }
}

private extension IntegrationMethod {
    /// The payment method type, currency, and playground merchant of the PaymentIntent this method confirms.
    var backendPaymentIntentParams: (paymentMethodType: String, currency: String, merchantCountryCode: String) {
        switch self {
        case .iDEAL: return ("ideal", "eur", "US")
        case .sepaDebit: return ("sepa_debit", "eur", "US")
        case .przelewy24: return ("p24", "eur", "US")
        case .bancontact: return ("bancontact", "eur", "US")
        case .eps: return ("eps", "eur", "US")
        case .alipay: return ("alipay", "cny", "US")
        case .afterpay: return ("afterpay_clearpay", "usd", "US")
        case .bacsDebit: return ("bacs_debit", "gbp", "GB")
        case .paypal: return ("paypal", "gbp", "GB")
        case .klarna: return ("klarna", "gbp", "GB")
        case .grabpay: return ("grabpay", "myr", "MY")
        case .oxxo: return ("oxxo", "mxn", "MX")
        case .weChatPay: return ("wechat_pay", "usd", "CN")
        case .card, .cardSetupIntents, .applePay, .aubecsDebit: return ("card", "usd", "US")
        }
    }
}
