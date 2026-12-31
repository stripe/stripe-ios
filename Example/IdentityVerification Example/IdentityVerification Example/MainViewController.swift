//
//  MainViewController.swift
//  IdentityVerification Example
//
//  Created by Mel Ludowise on 8/27/21.
//

import SwiftUI
import UIKit

class MainViewController: UIViewController {
    @IBOutlet weak var verificationSheetButton: UIButton!
    @IBOutlet weak var buildVersionLabel: UILabel!

    func setupBuildVersionLabel() {
        guard let infoDictionary = Bundle.main.infoDictionary,
              let version = infoDictionary["CFBundleShortVersionString"] as? String,
              let build = infoDictionary["CFBundleVersion"] as? String else {
            return
        }
        buildVersionLabel.text = "v\(version) build \(build)"
    }

    func addSwiftUIExampleButton() {
        let action = UIAction(title: "IdentityVerificationSheet (SwiftUI)") { [weak self] _ in
            self?.show(UIHostingController(rootView: ExampleSwiftUIVerificationView()), sender: nil)
        }
        let button = UIButton(type: .system, primaryAction: action)
        (verificationSheetButton.superview as? UIStackView)?.addArrangedSubview(button)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupBuildVersionLabel()
        addSwiftUIExampleButton()

        verificationSheetButton.isEnabled = true
    }
}
