//
//  ExampleDeferredCheckoutBackend.swift
//  PaymentSheet Example
//
// The backend calls of the sample screens that collect payment details before creating an Intent:
// a new Customer with an ephemeral key, the cart's totals, and creating and confirming the
// PaymentIntent on the server ("server-side confirmation").

import Foundation
import StripePaymentSheet

enum ExampleDeferredCheckoutBackend {
    private static let baseUrl = URL(string: "https://stripe-mobile-example-ci-backends.vercelapp.stripe.dev/playground")!

    /// The keys a checkout screen needs to show PaymentSheet: the account's publishable key, and a new Customer with an ephemeral key.
    struct CheckoutKeys {
        let publishableKey: String
        let customerID: String
        let customerEphemeralKeySecret: String
    }

    /// Amounts in cents.
    struct Totals: Decodable {
        let subtotal: Double
        let tax: Double
        let total: Double
    }

    struct BackendError: LocalizedError {
        var errorDescription: String?
    }

    /// Creates a new Customer and an ephemeral key for it, and returns them with the account's publishable key.
    static func loadCheckoutKeys() async throws -> CheckoutKeys {
        let (data, _) = try await post("customer_ephemeral_key", [
            "customer_type": "new",
            "merchant_country_code": "US",
            // Create the ephemeral key with the SDK's API version
            "stripe_version": STPAPIClient.apiVersion,
        ])
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let publishableKey = json["publishableKey"] as? String,
            let customerId = json["customerId"] as? String,
            let ephemeralKeySecret = json["customerEphemeralKeySecret"] as? String
        else {
            throw BackendError(errorDescription: "Bad network response")
        }
        return CheckoutKeys(publishableKey: publishableKey, customerID: customerId, customerEphemeralKeySecret: ephemeralKeySecret)
    }

    static func computeTotals(hotDogCount: Double, saladCount: Double, isSubscribing: Bool) async throws -> Totals {
        let (data, _) = try await post("compute_totals", [
            "hot_dog_count": hotDogCount,
            "salad_count": saladCount,
            "is_subscribing": isSubscribing,
        ])
        return try JSONDecoder().decode(Totals.self, from: data)
    }

    /// Creates a PaymentIntent for `amount` US cents, confirms it with the payment method, and returns its client secret.
    static func createAndConfirmPaymentIntent(
        paymentMethodID: String,
        amount: Int,
        customerID: String?,
        isSubscribing: Bool,
        shouldSavePaymentMethod: Bool
    ) async throws -> String {
        var checkoutBody: [String: Any] = [
            // `payment_with_setup` sets up the payment method for future use
            "mode": isSubscribing || shouldSavePaymentMethod ? "payment_with_setup" : "payment",
            "currency": "usd",
            "amount": amount,
            "customer_key_type": "none",
            "automatic_payment_methods": true,
            "merchant_country_code": "US",
            // Create the PaymentIntent with the SDK's API version
            "stripe_version": STPAPIClient.apiVersion,
        ]
        if let customerID {
            checkoutBody["customer"] = customerID
        }
        let (checkoutData, _) = try await post("checkout", checkoutBody)
        let checkout = try? JSONSerialization.jsonObject(with: checkoutData) as? [String: Any]
        guard let intentClientSecret = checkout?["intentClientSecret"] as? String else {
            throw BackendError(errorDescription: checkout?["error"] as? String ?? "An unknown error occurred.")
        }

        let (confirmData, confirmResponse) = try await post("confirm_intent", [
            "client_secret": intentClientSecret,
            "payment_method_id": paymentMethodID,
            "mode": "payment",
            "return_url": "payments-example://stripe-redirect",
            "merchant_country_code": "US",
            "stripe_version": STPAPIClient.apiVersion,
        ])
        guard
            (confirmResponse as? HTTPURLResponse)?.statusCode == 200,
            let confirm = try? JSONSerialization.jsonObject(with: confirmData) as? [String: Any],
            let clientSecret = confirm["client_secret"] as? String
        else {
            // confirm_intent answers an error with its message as plain text
            let message = String(data: confirmData, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
            throw BackendError(errorDescription: message ?? "An unknown error occurred.")
        }
        return clientSecret
    }

    private static func post(_ route: String, _ body: [String: Any]) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: baseUrl.appendingPathComponent(route))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await URLSession.shared.data(for: request)
    }
}
