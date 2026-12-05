//
//  ExampleCustomDeferredCheckoutViewController.swift
//  PaymentSheet Example
//
//  Created by Nick Porter on 3/27/23.
//
// This is an example of an integration using PaymentSheet.FlowController where you collect payment details before creating an Intent.

@_spi(InternalOnlyAPI) import StripePaymentSheet
import UIKit

class ExampleCustomDeferredCheckoutViewController: UIViewController {
    @IBOutlet weak var buyButton: UIButton!
    @IBOutlet weak var paymentMethodButton: UIButton!
    @IBOutlet weak var paymentMethodImage: UIImageView!

    @IBOutlet weak var hotDogQuantityLabel: UILabel!
    @IBOutlet weak var saladQuantityLabel: UILabel!
    @IBOutlet weak var hotDogStepper: UIStepper!
    @IBOutlet weak var saladStepper: UIStepper!
    @IBOutlet weak var subtotalLabel: UILabel!
    @IBOutlet weak var salesTaxLabel: UILabel!
    @IBOutlet weak var totalLabel: UILabel!
    @IBOutlet weak var subscribeSwitch: UISwitch!

    private var paymentSheetFlowController: PaymentSheet.FlowController!

    private var computedTotals: ExampleDeferredCheckoutBackend.Totals!

    private var intentConfig: PaymentSheet.IntentConfiguration {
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

    private var currencyFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 2
        return formatter
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        buyButton.addTarget(self, action: #selector(didTapCheckoutButton), for: .touchUpInside)
        buyButton.isEnabled = false

        paymentMethodButton.addTarget(self, action: #selector(didTapPaymentMethodButton), for: .touchUpInside)
        paymentMethodButton.isEnabled = false

        hotDogStepper.isEnabled = false
        saladStepper.isEnabled = false
        subscribeSwitch.isEnabled = false

        self.loadCheckout()
    }

    // MARK: - Button handlers

    @objc
    func didTapPaymentMethodButton() {
        // MARK: Present payment options to the customer
        paymentSheetFlowController.presentPaymentOptions(from: self) {
            self.updateButtons()
        }
    }

    @objc
    func didTapCheckoutButton() {
        // MARK: Confirm payment
        paymentSheetFlowController.confirm(from: self) { paymentResult in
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
        paymentMethodButton.isEnabled = false

        fetchTotals { [weak self] in
            guard let self = self else { return }
            self.updateLabels()

            // Update PaymentSheet with the latest `intentConfig`
            self.paymentSheetFlowController.update(intentConfiguration: self.intentConfig) { [weak self] error in
                if let error = error {
                    print(error)
                    self?.displayAlert("\(error)", success: false)
                    // Retry - production code should use an exponential backoff
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                        self?.updateUI()
                    }
                } else {
                    // Re-enable your "Buy" and "Payment method" buttons
                    self?.updateButtons()
                  }
            }
        }
    }

    func updateButtons() {
        paymentMethodButton.isEnabled = true

        // MARK: Update the payment method and buy buttons
        if let paymentOption = paymentSheetFlowController.paymentOption {
            paymentMethodButton.setTitle(paymentOption.label, for: .normal)
            paymentMethodButton.setTitleColor(.label, for: .normal)
            paymentMethodImage.image = paymentOption.image
            buyButton.isEnabled = true
        } else {
            paymentMethodButton.setTitle("Select", for: .normal)
            paymentMethodButton.setTitleColor(.systemBlue, for: .normal)
            paymentMethodImage.image = nil
            buyButton.isEnabled = false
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

            // MARK: Create a PaymentSheet.FlowController instance
            var configuration = PaymentSheet.Configuration()
            configuration.merchantDisplayName = "Example, Inc."
            configuration.applePay = .init(
                merchantId: "merchant.com.stripe.umbrella.test", // Be sure to use your own merchant ID here!
                merchantCountryCode: "US"
            )
            configuration.customer = .init(
                id: keys.customerID, ephemeralKeySecret: keys.customerEphemeralKeySecret)
            configuration.returnURL = "payments-example://stripe-redirect"
            // Set allowsDelayedPaymentMethods to true if your business can handle payment methods that complete payment after a delay, like SEPA Debit.
            configuration.allowsDelayedPaymentMethods = true
            PaymentSheet.FlowController.create(
                intentConfiguration: self.intentConfig,
                configuration: configuration
            ) { [weak self] result in
                switch result {
                case .failure(let error):
                    print(error)
                case .success(let paymentSheetFlowController):
                    self?.paymentSheetFlowController = paymentSheetFlowController
                    self?.paymentMethodButton.isEnabled = true
                    self?.hotDogStepper.isEnabled = true
                    self?.saladStepper.isEnabled = true
                    self?.subscribeSwitch.isEnabled = true
                    self?.updateButtons()
                    self?.updateLabels()
                }
            }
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
                    customerID: paymentSheetFlowController.configuration.customer?.id,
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
