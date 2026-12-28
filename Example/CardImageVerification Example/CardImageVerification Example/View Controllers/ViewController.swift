//
//  ViewController.swift
//  CardImageVerification Example
//
//  Created by Jaime Park on 11/17/21.
//

@_spi(InternalOnlyAPI) import StripeCardScan
import UIKit

class ViewController: UIViewController {
    private let updatedDesignSwitch = UISwitch()

    override func viewDidLoad() {
        super.viewDidLoad()

        let label = UILabel()
        label.text = "Use updated design"
        let stackView = UIStackView(arrangedSubviews: [label, updatedDesignSwitch])
        stackView.spacing = 12
        stackView.alignment = .center
        stackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stackView.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -48
            ),
        ])
    }

    func displayAlert(title: String, message: String) {
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let OKAction = UIAlertAction(title: "OK", style: .default, handler: { _ in
            DispatchQueue.main.async {
                self.navigationController?.popViewController(animated: true)
            }
        })
        alertController.addAction(OKAction)
        present(alertController, animated: true, completion: nil)
    }

    @IBAction func cardScanSheetExample() {
        let cardScanSheet = CardScanSheet()
        cardScanSheet.useUpdatedDesign = updatedDesignSwitch.isOn

        cardScanSheet.present(from: self) { [weak self] result in
            var title = ""
            var message = ""

            switch result {
            case .completed(let card):
                title = "Scan Completed"
                message = card.pan
                message += "\nName: \(card.name ?? "none")"
            case .canceled:
                title = "Scan Canceled"
                message = "Canceled the scan"
            case .failed(let error):
                title = "Scan Failed"
                message = "Failed with error: \(error.localizedDescription)"
            }

            self?.displayAlert(title: title, message: message)
        }
    }
}
