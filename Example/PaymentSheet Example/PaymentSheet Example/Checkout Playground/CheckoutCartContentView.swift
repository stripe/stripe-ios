//
//  CheckoutCartContentView.swift
//  PaymentSheet Example
//
//  Created by Nick Porter on 3/3/26.
//

import StripePayments
@_spi(InternalOnlyAPI) @_spi(CheckoutSessionPreview) import StripePaymentSheet
import SwiftUI

struct CheckoutCartContentView: View {
    @ObservedObject var checkout: CheckoutElementsController
    var emailSource: CheckoutPlayground.EmailSource
    var showsCurrencySelectorElement: Bool
    var showsShippingAddressSection: Bool
    var errorMessage: String?
    var showExpressCheckoutElement: Bool
    var integrationType: CheckoutPlayground.IntegrationType
    let onConfirm: (CheckoutElementsController.ConfirmResult) -> Void
    @State private var showsTaxDetails = false
    @State private var showsEmailEditor = false
    @State private var emailDraft = ""
    @State private var emailUpdateError: String?
    @State private var promotionCodeDraft = ""
    @State private var promotionCodeError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let error = errorMessage {
                    Text(error)
                        .foregroundColor(.white)
                        .padding()
                        .background(Color.red.opacity(0.8).cornerRadius(10))
                        .padding(.horizontal)
                }

                currencySelectorSection
                lineItemsSection
                emailSection
                promotionCodeSection
                expressCheckoutSection
                if showsShippingAddressSection {
                    shippingAddressSection
                }
                if integrationType != .eceOnly {
                    CheckoutCartPaymentMethodSection(
                        checkout: checkout,
                        integrationType: integrationType
                    )
                }
                orderSummarySection
                if integrationType != .eceOnly {
                    CheckoutCartBuyButton(checkout: checkout, onConfirm: onConfirm)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 24)
            .disabled(checkout.isUpdating)
        }
        .sheet(isPresented: $showsTaxDetails) {
            CheckoutTaxDetailsView(taxAmounts: checkout.session.taxAmounts ?? [])
        }
        .alert("Edit email", isPresented: $showsEmailEditor) {
            TextField("Email address", text: $emailDraft)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save email") { updateEmail(emailDraft) }
            Button("Clear email", role: .destructive) { updateEmail(nil) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Updates the local Checkout email.")
        }
    }

    // MARK: - Sections

    private var emailSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Email").font(.title2).bold()
                Spacer()
                Button("Edit email") {
                    emailDraft = checkout.session.email ?? ""
                    showsEmailEditor = true
                }
                .disabled(emailSource != .local)
            }
            Text(checkout.session.email ?? "No email")
                .accessibilityIdentifier("checkout_session_email")
            Text(emailSource.isServer ? "Server email cannot be changed in checkout." : emailSource == .local ? "Local email" : "No email source selected.")
                .font(.caption)
                .foregroundColor(.secondary)
            if let emailUpdateError {
                Text(emailUpdateError).foregroundColor(.red)
            }
        }
        .padding(.horizontal)
    }

    private func updateEmail(_ email: String?) {
        Task {
            emailUpdateError = nil
            do {
                let trimmed = email?.trimmingCharacters(in: .whitespacesAndNewlines)
                try await checkout.updateEmail(trimmed?.isEmpty == true ? nil : trimmed)
            } catch {
                emailUpdateError = error.localizedDescription
            }
        }
    }

    // Shown whether or not the session allows promotion codes, so the server's error can be tried too.
    // Apply and Remove stay enabled for the same reason, so a blank code or a remove with nothing applied can be tried.
    private var promotionCodeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Promotion code").font(.title2).bold()
            HStack {
                TextField("Promotion code", text: $promotionCodeDraft)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { updatePromotionCode(promotionCodeDraft) }
                Button("Apply") { updatePromotionCode(promotionCodeDraft) }
                Button("Remove", role: .destructive) { updatePromotionCode(nil) }
            }
            .buttonStyle(.bordered)
            Text(checkout.session.discountAmounts.compactMap(\.promotionCode).first.map { "Applied: \($0)" } ?? "No promotion code")
                .accessibilityIdentifier("checkout_promotion_code")
            // Fills the field rather than applying, so the code can still be edited first.
            HStack {
                Text("Test codes:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                ForEach(CheckoutPlayground.TestPromotionCode.all) { testCode in
                    Button("\(testCode.code) (\(testCode.summary))") {
                        promotionCodeDraft = testCode.code
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if let promotionCodeError {
                Text(promotionCodeError).foregroundColor(.red)
            }
        }
        .padding(.horizontal)
    }

    /// Applies `code`, or removes the applied promotion code when `code` is `nil`.
    private func updatePromotionCode(_ code: String?) {
        Task {
            promotionCodeError = nil
            do {
                if let code {
                    try await checkout.applyPromotionCode(code)
                    // Like a merchant's checkout, clear the field once the code shows as applied.
                    promotionCodeDraft = ""
                } else {
                    try await checkout.removePromotionCode()
                }
            } catch {
                promotionCodeError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var lineItemsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Items")
                .font(.title2).bold()
                .padding(.horizontal)

            let items = checkout.session.orderSummaryItems.flatMap { orderSummaryItem in
                switch orderSummaryItem {
                case .oneTimePrice(let oneTimePrice):
                    return oneTimePrice.items
                }
            }
            if items.isEmpty {
                Text("No items")
                    .foregroundColor(.secondary)
                    .padding(.horizontal)
            } else {
                VStack(spacing: 0) {
                    ForEach(items, id: \.key) { item in
                        HStack(alignment: .top, spacing: 16) {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(UIColor.secondarySystemBackground))
                                .frame(width: 80, height: 80)
                                .overlay(
                                    Image(systemName: "photo")
                                        .foregroundColor(.gray)
                                )

                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.displayName)
                                    .font(.headline)
                                    .foregroundColor(.primary)
                                Text("\(item.unitAmountDecimal?.amount ?? item.unitAmount.amount) × \(item.quantity)")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .accessibilityIdentifier("checkout_line_item_amount")
                            }
                            Spacer()
                        }
                        .padding()

                        if item.key != items.last?.key {
                            Divider().padding(.leading, 112)
                        }
                    }
                }
                .background(Color(UIColor.systemBackground))
                .cornerRadius(16)
                .padding(.horizontal)
                .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
            }
        }
    }

    @ViewBuilder
    private var shippingAddressSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Shipping Address")
                .font(.title2).bold()
                .padding(.horizontal)

            if let override = checkout.session.shippingAddress {
                addressCard(
                    name: override.name,
                    address: override.address,
                    onEdit: presentShippingAddressElement
                )
            } else {
                emptyAddressCard(label: "Add shipping address", onAdd: presentShippingAddressElement)
            }
        }
    }

    // MARK: - Address Helpers

    @ViewBuilder
    private func addressCard(name: String?, address: CheckoutElementsController.Address, onEdit: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .foregroundColor(.blue)
                .font(.system(size: 24))

            VStack(alignment: .leading, spacing: 4) {
                if let name, !name.isEmpty {
                    Text(name)
                        .font(.headline)
                }
                if let line1 = address.line1, !line1.isEmpty {
                    Text(line1)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                if let line2 = address.line2, !line2.isEmpty {
                    Text(line2)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                let cityStateZip = [address.city, address.state, address.postalCode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                if !cityStateZip.isEmpty {
                    Text(cityStateZip)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                if !address.country.isEmpty {
                    Text(address.country)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button("Edit", action: onEdit)
                .foregroundColor(.blue)
                .font(.subheadline)
        }
        .padding()
        .background(Color(UIColor.systemBackground))
        .cornerRadius(16)
        .padding(.horizontal)
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }

    @ViewBuilder
    private func emptyAddressCard(label: String, onAdd: @escaping () -> Void) -> some View {
        Button(action: onAdd) {
            HStack {
                Image(systemName: "plus.circle.fill")
                    .foregroundColor(.blue)
                    .font(.system(size: 24))
                Text(label)
                    .font(.body)
                    .foregroundColor(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundColor(.secondary)
            }
            .padding()
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .background(Color(UIColor.systemBackground))
        .cornerRadius(16)
        .padding(.horizontal)
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }

    @ViewBuilder
    private var currencySelectorSection: some View {
        if showsCurrencySelectorElement,
           let currencySelectorElement = checkout.getCurrencySelectorElement() {
            currencySelectorElement.view
                .padding(.horizontal)
        }
    }

    @ViewBuilder
    private var expressCheckoutSection: some View {
        if showExpressCheckoutElement,
           !checkout.session.availableExpressCheckoutPaymentMethods.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("Express Checkout")
                    .font(.title2).bold()
                    .padding(.horizontal)

                checkout.getExpressCheckoutElement().view
                    .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private var orderSummarySection: some View {
        let totals = checkout.session.totals
        let hasTaxDetails = checkout.session.taxAmounts?.isEmpty == false
        let taxAddressPrompt = taxAddressPrompt(for: checkout.session.tax?.status)
        VStack(alignment: .leading, spacing: 16) {
            Text("Order Summary")
                .font(.title2).bold()
                .padding(.horizontal)

            VStack(spacing: 12) {
                HStack {
                    Text("Subtotal")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(totals.subtotal.amount)
                        .foregroundColor(.primary)
                        .accessibilityIdentifier("checkout_subtotal_amount")
                }
                if totals.discount.minorUnitsAmount > 0 {
                    HStack {
                        Text("Discount")
                            .foregroundColor(.green)
                        Spacer()
                        Text("-" + totals.discount.amount)
                            .foregroundColor(.green)
                            .accessibilityIdentifier("checkout_discount_amount")
                    }
                }

                if let taxAddressPrompt {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tax")
                            .foregroundColor(.secondary)
                        Text(taxAddressPrompt)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("checkout_tax_prompt")
                } else if totals.taxExclusive.minorUnitsAmount > 0 {
                    HStack {
                        HStack(spacing: 4) {
                            Text("Tax")
                                .foregroundColor(.secondary)
                            if hasTaxDetails {
                                taxDetailsButton
                            }
                        }
                        Spacer()
                        Text(totals.taxExclusive.amount)
                            .foregroundColor(.primary)
                            .accessibilityIdentifier("checkout_tax_amount")
                    }
                }

                Divider()
                    .padding(.vertical, 4)

                HStack {
                    Text("Total")
                        .font(.title3).bold()
                    Spacer()
                    Text(totals.total.amount)
                        .font(.title3).bold()
                        .accessibilityIdentifier("checkout_total_amount")
                }

                if taxAddressPrompt == nil && totals.taxInclusive.minorUnitsAmount > 0 {
                    HStack(spacing: 4) {
                        Text("Includes \(totals.taxInclusive.amount) in tax")
                            .foregroundColor(.secondary)
                        if hasTaxDetails && totals.taxExclusive.minorUnitsAmount == 0 {
                            taxDetailsButton
                        }
                        Spacer()
                    }
                }
            }
            .padding()
            .background(Color(UIColor.systemBackground))
            .cornerRadius(16)
            .padding(.horizontal)
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
        }
    }

    private var taxDetailsButton: some View {
        Button {
            showsTaxDetails = true
        } label: {
            Image(systemName: "info.circle")
        }
        .accessibilityLabel("Show tax details")
    }

    private func taxAddressPrompt(for status: CheckoutElementsController.Session.Tax.Status?) -> String? {
        switch status {
        case .requiresShippingAddress:
            return "Enter shipping address to calculate"
        case .requiresBillingAddress:
            return "Enter billing address to calculate"
        case .ready, nil:
            return nil
        }
    }

    private func presentShippingAddressElement() {
        Task {
            await checkout.getShippingAddressElement().present()
        }
    }

}

private struct CheckoutTaxDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let taxAmounts: [CheckoutElementsController.Session.TaxAmount]

    @ViewBuilder
    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        } else {
            content
        }
    }

    private var content: some View {
        NavigationView {
            List(Array(taxAmounts.enumerated()), id: \.offset) { _, taxAmount in
                HStack {
                    Text(taxAmount.displayName + (taxAmount.inclusive ? " (included)" : ""))
                    Spacer()
                    Text(taxAmount.amount)
                }
            }
            .navigationTitle("Tax details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct CheckoutCartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var checkout: CheckoutElementsController

    var body: some View {
        NavigationView {
            ZStack {
                Color(UIColor.systemGroupedBackground)
                    .ignoresSafeArea()

                CheckoutCartContentView(
                    checkout: checkout,
                    emailSource: .local,
                    showsCurrencySelectorElement: false,
                    showsShippingAddressSection: true,
                    errorMessage: nil,
                    showExpressCheckoutElement: false,
                    integrationType: .flowController,
                    onConfirm: { _ in }
                )
            }
            .navigationTitle("Cart")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .foregroundColor(.primary)
                    }
                }
            }
        }
    }
}
