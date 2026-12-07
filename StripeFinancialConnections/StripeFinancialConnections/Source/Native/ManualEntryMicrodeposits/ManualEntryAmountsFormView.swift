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
                ManualEntryDepositsIllustrationView(appearance: appearance),
                firstAmountTextField,
                secondAmountTextField,
            ]
        )
        verticalStackView.axis = .vertical
        verticalStackView.spacing = 16
        addAndPinSubview(verticalStackView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

/// A static illustration of how the deposits appear on a bank statement.
private final class ManualEntryDepositsIllustrationView: UIView {

    init(appearance: FinancialConnectionsAppearance) {
        super.init(frame: .zero)
        backgroundColor = appearance.colors.surfaceSecondary
        layer.cornerRadius = 6
        layer.borderWidth = 1
        layer.borderColor = FinancialConnectionsAppearance.Colors.borderNeutral.cgColor

        let headerRow = Self.makeRow(
            leading: Self.makeLabel(
                text: STPLocalizedString(
                    "Transaction",
                    "The header of a column in an illustration of a bank statement. The column lists the names of transactions, like small deposits that Stripe sent to verify a bank account."
                ),
                font: FinancialConnectionsFont.label(.small).uiFont,
                color: FinancialConnectionsAppearance.Colors.textSubdued
            ),
            trailing: Self.makeLabel(
                text: STPLocalizedString(
                    "Amount",
                    "The header of a column in an illustration of a bank statement. The column lists the amounts of transactions, like small deposits that Stripe sent to verify a bank account."
                ),
                font: FinancialConnectionsFont.label(.small).uiFont,
                color: FinancialConnectionsAppearance.Colors.textSubdued
            )
        )
        let firstDepositRow = Self.makeDepositRow(appearance: appearance)
        let secondDepositRow = Self.makeDepositRow(appearance: appearance)
        secondDepositRow.alpha = 0.5

        let verticalStackView = UIStackView(arrangedSubviews: [headerRow, firstDepositRow, secondDepositRow])
        verticalStackView.axis = .vertical
        verticalStackView.spacing = 4
        verticalStackView.isLayoutMarginsRelativeArrangement = true
        verticalStackView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        addAndPinSubview(verticalStackView)

        // The illustration is decorative; the subtitle already explains where to find the deposits.
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        layer.borderColor = FinancialConnectionsAppearance.Colors.borderNeutral.resolvedColor(with: traitCollection).cgColor
    }

    private static func makeDepositRow(appearance: FinancialConnectionsAppearance) -> UIView {
        let monospacedFont = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .monospacedSystemFont(ofSize: 12, weight: .medium)
        )
        return makeRow(
            // The statement descriptor isn't localized because it's what appears on the customer's bank statement.
            leading: makeLabel(
                text: "ACCTVERIFY",
                font: monospacedFont,
                color: FinancialConnectionsAppearance.Colors.textSubdued
            ),
            trailing: makeLabel(
                text: "$0.XX",
                font: monospacedFont,
                color: appearance.colors.textAction
            )
        )
    }

    private static func makeRow(leading: UIView, trailing: UIView) -> UIView {
        let rowStackView = UIStackView(arrangedSubviews: [leading, trailing])
        rowStackView.axis = .horizontal
        rowStackView.distribution = .equalSpacing
        rowStackView.alignment = .center
        return rowStackView
    }

    private static func makeLabel(text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.adjustsFontForContentSizeCategory = true
        return label
    }
}
