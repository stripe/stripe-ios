//
//  ExampleCheckoutDeferredViewController.swift
//  PaymentSheet Example
//
//  Created by Yuki Tokuhiro on 3/31/23.
//
// This is an example of an integration using PaymentSheet where you collect payment details before creating an Intent.

import StripePaymentSheet
import UIKit

class ExampleDeferredCheckoutViewController: UIViewController {
    @IBOutlet weak var buyButton: UIButton!

    @IBOutlet weak var hotDogQuantityLabel: UILabel!
    @IBOutlet weak var saladQuantityLabel: UILabel!
    @IBOutlet weak var hotDogStepper: UIStepper!
    @IBOutlet weak var saladStepper: UIStepper!
    @IBOutlet weak var subtotalLabel: UILabel!
    @IBOutlet weak var salesTaxLabel: UILabel!
    @IBOutlet weak var totalLabel: UILabel!
    @IBOutlet weak var subscribeSwitch: UISwitch!

    private var computedTotals: ExampleDeferredCheckoutBackend.Totals!

    private var currencyFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 2
        return formatter
    }

    private var intentConfiguration: PaymentSheet.IntentConfiguration {
        return .init(mode: .payment(amount: Int(computedTotals.total),
                                    currency: "USD",
                                    setupFutureUsage: subscribeSwitch.isOn ? .offSession : nil,
                                    captureMethod: .automaticAsync)
        ) { [weak self] paymentMethod, shouldSavePaymentMethod in
            try await withCheckedThrowingContinuation { continuation in
                self?.serverSideConfirmHandler(paymentMethod.stripeId, shouldSavePaymentMethod) { result in
                    continuation.resume(with: result)
                }
            }
        }
    }

    lazy var paymentSheetConfiguration: PaymentSheet.Configuration = {
        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "Example, Inc."
        configuration.applePay = .init(
            merchantId: "merchant.com.stripe.umbrella.test", // Be sure to use your own merchant ID here!
            merchantCountryCode: "US"
        )
        configuration.returnURL = "payments-example://stripe-redirect"
        // Set allowsDelayedPaymentMethods to true if your business can handle payment methods that complete payment after a delay, like SEPA Debit.
        configuration.allowsDelayedPaymentMethods = true
        return configuration
    }()

    override func viewDidLoad() {
        super.viewDidLoad()

        buyButton.addTarget(self, action: #selector(didTapCheckoutButton), for: .touchUpInside)
        buyButton.isEnabled = false

        hotDogStepper.isEnabled = false
        saladStepper.isEnabled = false
        subscribeSwitch.isEnabled = false

        self.loadCheckout()
    }

    // MARK: - Button handlers

    @objc
    func didTapCheckoutButton() {
        // MARK: Start the checkout process
        let paymentSheet = PaymentSheet(intentConfiguration: intentConfiguration, configuration: paymentSheetConfiguration)
        paymentSheet.present(from: self) { paymentResult in
            // MARK: Handle the payment result
            switch paymentResult {
            case .completed:
                self.displayAlert("Your order is confirmed!", success: true)
            case .canceled:
                print("Canceled!")
            case .failed(let error):
                print(error)
                self.displayAlert("Payment failed: \n\(error.localizedDescription)", success: false)
            }
        }
    }

    @IBAction func hotDogStepperDidChange() {
        updateUI()
    }

    @IBAction func saladStepperDidChange() {
        updateUI()
    }

    @IBAction func subscribeSwitchDidChange() {
        updateUI()
    }

    // MARK: - Helper methods

    private func updateUI() {
        // Disable buy and payment method buttons
        buyButton.isEnabled = false

        fetchTotals { [weak self] in
            guard let self = self else { return }
            self.updateLabels()
            self.buyButton.isEnabled = true
        }
    }

    func updateLabels() {
        hotDogQuantityLabel.text = "\(Int(hotDogStepper.value))"
        saladQuantityLabel.text = "\(Int(saladStepper.value))"

        subtotalLabel.text = "\(currencyFormatter.string(from: NSNumber(value: computedTotals.subtotal / 100)) ?? "")"
        salesTaxLabel.text = "\(currencyFormatter.string(from: NSNumber(value: computedTotals.tax / 100)) ?? "")"
        totalLabel.text = "\(currencyFormatter.string(from: NSNumber(value: computedTotals.total / 100)) ?? "")"
    }

    func displayAlert(_ message: String, success: Bool) {
        let alertController = UIAlertController(title: "", message: message, preferredStyle: .alert)
        let OKAction = UIAlertAction(title: "OK", style: .default) { (_) in
            alertController.dismiss(animated: true) {
                if success {
                    self.navigationController?.popViewController(animated: true)
                }
            }
        }
        alertController.addAction(OKAction)
        present(alertController, animated: true, completion: nil)
    }

    // MARK: Server-side confirm handler

    func serverSideConfirmHandler(_ paymentMethodID: String,
                                  _ shouldSavePaymentMethod: Bool,
                                  _ intentCreationCallback: @escaping (Result<String, Error>) -> Void) {

        // Create and confirm an intent on your server and invoke `intentCreationCallback` with the client secret
        confirmIntent(paymentMethodID: paymentMethodID, shouldSavePaymentMethod: shouldSavePaymentMethod) { result in
            switch result {
            case .success(let clientSecret):
                intentCreationCallback(.success(clientSecret))
            case .failure(let error):
                intentCreationCallback(.failure(error))
            }
        }
    }

    // MARK: Networking helpers

    private func fetchTotals(completion: @escaping () -> Void) {
        // MARK: Fetch the current amounts from the server
        Task { @MainActor in
            do {
                self.computedTotals = try await ExampleDeferredCheckoutBackend.computeTotals(
                    hotDogCount: hotDogStepper.value,
                    saladCount: saladStepper.value,
                    isSubscribing: subscribeSwitch.isOn
                )
            } catch {
                fatalError("Failed to fetch totals: \(error)")
            }
            completion()
        }
    }

    private func loadCheckout() {
        // MARK: Fetch the publishable key, Customer information, and order information from the backend
        Task { @MainActor in
            let keys: ExampleDeferredCheckoutBackend.CheckoutKeys
            do {
                keys = try await ExampleDeferredCheckoutBackend.loadCheckoutKeys()
                self.computedTotals = try await ExampleDeferredCheckoutBackend.computeTotals(
                    hotDogCount: hotDogStepper.value,
                    saladCount: saladStepper.value,
                    isSubscribing: subscribeSwitch.isOn
                )
            } catch {
                // Handle error
                return
            }
            // MARK: Set your Stripe publishable key - this allows the SDK to make requests to Stripe for your account
            STPAPIClient.shared.publishableKey = keys.publishableKey

            // MARK: Update the configuration.customer details
            self.paymentSheetConfiguration.customer = .init(id: keys.customerID, ephemeralKeySecret: keys.customerEphemeralKeySecret)
            [self.hotDogStepper, self.saladStepper, self.subscribeSwitch, self.buyButton].forEach { $0?.isEnabled = true }
            self.updateLabels()
        }
    }

    func confirmIntent(paymentMethodID: String,
                       shouldSavePaymentMethod: Bool,
                       completion: @escaping (Result<String, Error>) -> Void) {
        Task { @MainActor in
            do {
                let clientSecret = try await ExampleDeferredCheckoutBackend.createAndConfirmPaymentIntent(
                    paymentMethodID: paymentMethodID,
                    amount: Int(computedTotals.total),
                    customerID: paymentSheetConfiguration.customer?.id,
                    isSubscribing: subscribeSwitch.isOn,
                    shouldSavePaymentMethod: shouldSavePaymentMethod
                )
                completion(.success(clientSecret))
            } catch {
                completion(.failure(error))
            }
        }
    }

    struct ExampleError: LocalizedError {
       var errorDescription: String?
    }
}
