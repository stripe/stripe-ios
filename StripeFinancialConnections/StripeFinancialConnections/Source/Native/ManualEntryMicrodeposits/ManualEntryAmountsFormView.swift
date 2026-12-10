//
//  ManualEntryAmountsFormView.swift
//  StripeFinancialConnections
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

/// Formats the deposit amount fields. Each microdeposit is less than $1, so the customer
/// only enters the 2 cents digits after a fixed `$0.` prefix.
enum ManualEntryAmountsFormatter {
    static let prefix = "$0."
    static let numberOfCentsDigits = 2

    /// Returns the cents digits after the customer edits a field that currently contains `currentDigits`.
    ///
    /// The cursor is treated as always being at the end of the field:
    /// - Deleting removes the last digit.
    /// - Typing appends digits, up to `numberOfCentsDigits`.
    /// - Pasting a full amount (for example, "$0.32" or "0.32") replaces the digits with the cents of that amount.
    static func updatedCentsDigits(currentDigits: String, replacementString: String) -> String {
        if replacementString.isEmpty {
            return String(currentDigits.dropLast())
        }
        if let decimalSeparatorIndex = replacementString.lastIndex(of: ".") {
            let cents = replacementString[replacementString.index(after: decimalSeparatorIndex)...]
            return String(asciiDigits(in: cents).prefix(numberOfCentsDigits))
        }
        return String((currentDigits + asciiDigits(in: replacementString)).prefix(numberOfCentsDigits))
    }

    /// Returns the text to display in a field for the given cents digits.
    static func displayText(forCentsDigits digits: String) -> String {
        digits.isEmpty ? "" : prefix + digits
    }

    /// Returns the cents digits from the displayed text of a field.
    static func centsDigits(fromDisplayText text: String) -> String {
        guard text.hasPrefix(prefix) else { return "" }
        return String(asciiDigits(in: text.dropFirst(prefix.count)).prefix(numberOfCentsDigits))
    }

    /// Returns the amount in cents if the customer entered all of the cents digits.
    static func amountInCents(fromCentsDigits digits: String) -> Int? {
        guard digits.count == numberOfCentsDigits else { return nil }
        return Int(digits)
    }

    private static func asciiDigits<S: StringProtocol>(in string: S) -> String {
        String(string.filter { ("0"..."9").contains($0) })
    }
}

protocol ManualEntryAmountsFormViewDelegate: AnyObject {
    func manualEntryAmountsFormViewTextDidChange(_ view: ManualEntryAmountsFormView)
    func manualEntryAmountsFormViewDidSelectHavingTrouble(_ view: ManualEntryAmountsFormView)
}

final class ManualEntryAmountsFormView: UIView {

    weak var delegate: ManualEntryAmountsFormViewDelegate?

    private let appearance: FinancialConnectionsAppearance
    private lazy var firstAmountTextField = makeAmountTextField(
        accessibilityIdentifier: "manual_entry_amounts_first_amount_text_field"
    )
    private lazy var secondAmountTextField = makeAmountTextField(
        accessibilityIdentifier: "manual_entry_amounts_second_amount_text_field"
    )
    private lazy var havingTroubleButton: StripeUICore.Button = {
        let button = Button.secondary(appearance: appearance)
        button.configuration.font = FinancialConnectionsFont.label(.mediumEmphasized).uiFont
        button.accessibilityIdentifier = "manual_entry_amounts_having_trouble_button"
        button.addTarget(self, action: #selector(didSelectHavingTrouble), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: appearance.buttonHeight),
        ])
        return button
    }()

    /// The title of the button that opens the troubleshooting drawers.
    var havingTroubleTitle: String? {
        get { havingTroubleButton.title }
        set { havingTroubleButton.title = newValue }
    }

    /// Both amounts in cents, or `nil` if the customer hasn't finished entering them.
    var amountsInCents: [Int]? {
        let amounts = [firstAmountTextField, secondAmountTextField].compactMap { textField in
            ManualEntryAmountsFormatter.amountInCents(
                fromCentsDigits: ManualEntryAmountsFormatter.centsDigits(fromDisplayText: textField.text)
            )
        }
        return amounts.count == 2 ? amounts : nil
    }

    init(appearance: FinancialConnectionsAppearance) {
        self.appearance = appearance
        super.init(frame: .zero)

        let verticalStackView = UIStackView(
            arrangedSubviews: [
                firstAmountTextField,
                secondAmountTextField,
                havingTroubleButton,
            ]
        )
        verticalStackView.axis = .vertical
        verticalStackView.spacing = 8
        verticalStackView.setCustomSpacing(16, after: secondAmountTextField)
        addAndPinSubview(verticalStackView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Focuses the first amount so the customer can start typing right away.
    func focusFirstAmount() {
        _ = firstAmountTextField.becomeFirstResponder()
    }

    @objc private func didSelectHavingTrouble() {
        delegate?.manualEntryAmountsFormViewDidSelectHavingTrouble(self)
    }

    private func makeAmountTextField(accessibilityIdentifier: String) -> RoundedTextField {
        let textField = RoundedTextField(
            placeholder: STPLocalizedString(
                "Deposit amount",
                "The title of a user-input-field where the user enters the amount of a small deposit that Stripe sent to their bank account to verify it."
            ),
            showDoneToolbar: true,
            appearance: appearance
        )
        textField.editingPlaceholder = "$0.00"
        textField.textField.keyboardType = .numberPad
        textField.textField.accessibilityIdentifier = accessibilityIdentifier
        textField.delegate = self
        return textField
    }
}

// MARK: - RoundedTextFieldDelegate

extension ManualEntryAmountsFormView: RoundedTextFieldDelegate {

    func roundedTextField(
        _ textField: RoundedTextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        // We manage the text ourselves to keep the fixed `$0.` prefix in front of the digits.
        let updatedDigits = ManualEntryAmountsFormatter.updatedCentsDigits(
            currentDigits: ManualEntryAmountsFormatter.centsDigits(fromDisplayText: textField.text),
            replacementString: string
        )
        textField.text = ManualEntryAmountsFormatter.displayText(forCentsDigits: updatedDigits)
        delegate?.manualEntryAmountsFormViewTextDidChange(self)

        // Move to the second field once the first amount is complete.
        if
            textField === firstAmountTextField,
            updatedDigits.count == ManualEntryAmountsFormatter.numberOfCentsDigits,
            secondAmountTextField.text.isEmpty
        {
            _ = secondAmountTextField.becomeFirstResponder()
        }
        return false
    }

    func roundedTextField(_ textField: RoundedTextField, textDidChange text: String) {
        delegate?.manualEntryAmountsFormViewTextDidChange(self)
    }

    func roundedTextFieldUserDidPressReturnKey(_ textField: RoundedTextField) {
        // no-op
    }

    func roundedTextFieldDidEndEditing(_ textField: RoundedTextField) {
        // no-op
    }
}
