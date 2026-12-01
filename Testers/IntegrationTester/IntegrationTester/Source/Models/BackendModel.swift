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
    // If you want to edit our backend, visit https://codesandbox.io/p/devbox/3c3ymr, login, and fork.
    static let backendAPIURL = URL(string: "https://stripe-mobile-example-ci-backends.vercelapp.stripe.dev/integration-tester/")!

    static let returnURL = "stp-integration-tester://stripe-redirect"

    public static let shared = BackendModel()

    func fetchPaymentIntent(integrationMethod: IntegrationMethod = .card, completion: @escaping (STPPaymentIntentConfirmParams?) -> Void) {
        let params = ["integration_method": integrationMethod.rawValue]
        getAPI(method: "create_pi", params: params) { (json) in
            guard let paymentIntentClientSecret = json["paymentIntent"] as? String else {
                completion(nil)
                return
            }
            completion(STPPaymentIntentConfirmParams(clientSecret: paymentIntentClientSecret))
        }
    }

    func fetchSetupIntent(params: [String: Any] = [:], completion: @escaping (STPSetupIntentConfirmParams?) -> Void)  {
        getAPI(method: "setup", params: params) { (json) in
            guard let setupIntentClientSecret = json["setupIntent"] as? String else {
                completion(nil)
                return
            }
            completion(STPSetupIntentConfirmParams(clientSecret: setupIntentClientSecret))
        }
    }

    func loadPublishableKey(integrationMethod: IntegrationMethod = .card, completion: @escaping (String) -> Void) {
        let params = ["integration_method": integrationMethod.rawValue]
        getAPI(method: "get_pub_key", params: params) { (json) in
          if let publishableKey = json["publishableKey"] as? String {
            completion(publishableKey)
          } else {
            assertionFailure("Could not fetch publishable key from backend")
          }
        }
    }

    private func getAPI(method: String, params: [String: Any] = [:], completion: @escaping ([String: Any]) -> Void) {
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

        let task = URLSession.shared.dataTask(with: request, completionHandler: { (data, _, error) in
          guard let unwrappedData = data,
                let json = try? JSONSerialization.jsonObject(with: unwrappedData, options: []) as? [String: Any],
                let publishableKey = json["publishableKey"] as? String else {
            if let data = data {
                print("\(String(data: data, encoding: .utf8) ?? "")")
            } else {
                print("\(error ?? NSError())")  // swiftlint:disable:this discouraged_direct_init
            }
            return
          }

          // Your app will generally only use one publishable key. In this example app, we use a variety of
          // different Stripe accounts based in different countries, so we'll want to set the publishable key
          // each time we set up a new PaymentIntent.
          STPAPIClient.shared.publishableKey = publishableKey

          DispatchQueue.main.async {
            completion(json)
          }
        })
        task.resume()
    }
}
