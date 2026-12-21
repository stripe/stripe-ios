//
//  CheckoutClientAPIResponse+Session.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 3/9/26.
//

import Foundation
@_spi(InternalOnlyAPI) import StripePayments

// MARK: - Public model conversion

extension CheckoutClientAPIResponse {
    static func makeAmount(
        _ minorUnitsAmount: Int,
        currency: String,
        locale: Locale = .autoupdatingCurrent
    ) -> CheckoutElementsController.Session.Amount {
        return CheckoutElementsController.Session.Amount(
            amount: formatAmount(Decimal(minorUnitsAmount), currency: currency, locale: locale),
            minorUnitsAmount: minorUnitsAmount
        )
    }

    // TODO: Have Checkout Client return Session.Amount-shaped values so clients don't duplicate
    // minor-to-major conversion and locale-aware currency formatting.
    private static func formatAmount(
        _ minorUnitsAmount: Decimal,
        currency: String,
        locale: Locale,
        supportsSubcentPrecision: Bool = false
    ) -> String {
        let minorUnitValueInMajorUnits = NSDecimalNumber.stp_decimalNumber(withAmount: 1, currency: currency) // e.g. USD: 0.01
        let decimalizedAmount = NSDecimalNumber(decimal: minorUnitsAmount).multiplying(by: minorUnitValueInMajorUnits) // e.g. 49,900 × 0.01 = 499.00
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.usesGroupingSeparator = true
        formatter.locale = locale
        formatter.currencyCode = currency
        if supportsSubcentPrecision {
            // Match EwCS and preserve the API's supported 12 decimal places beyond the
            // currency's normal precision (e.g. up to 14 fraction digits for USD).
            formatter.maximumFractionDigits += 12
        }
        let formatted = formatter.string(from: decimalizedAmount)
            ?? "\(formatter.currencySymbol ?? "")\(decimalizedAmount)"
        return formatted
    }

    static func makeMinorUnitsAmountDivisor(currency: String) -> Int {
        let oneMinorUnitInMajor = NSDecimalNumber.stp_decimalNumber(withAmount: 1, currency: currency)
        return Int(truncating: NSDecimalNumber(value: 1).dividing(by: oneMinorUnitInMajor))
    }

    static func makeOrderSummaryItems(
        from checkoutItems: [CheckoutItem],
        locale: Locale
    ) -> [CheckoutElementsController.Session.OrderSummaryItem] {
        checkoutItems.map { item in
            let oneTimePrice = item.oneTimePrice
            let publicItems: [CheckoutElementsController.Session.OrderSummaryItem.OneTimePrice.Item] =
                oneTimePrice.items.map { item in
                    let price = item.price
                    let product = price.product
                    let currency = price.currency
                    let unitAmount = item.unitAmount ?? price.unitAmount ?? 0
                    let adjustableQuantity: CheckoutElementsController.Session.AdjustableQuantity?
                    if let rawAdjustableQuantity = item.adjustableQuantity,
                       rawAdjustableQuantity.enabled,
                       let maximum = rawAdjustableQuantity.maximum,
                       let minimum = rawAdjustableQuantity.minimum {
                        adjustableQuantity = CheckoutElementsController.Session.AdjustableQuantity(
                            maximum: maximum,
                            minimum: minimum
                        )
                    } else {
                        adjustableQuantity = nil
                    }
                    let amountDetails = item.amountDetails
                    let taxAmounts = (amountDetails.taxAmounts ?? []).map {
                        makeSessionTaxAmount(from: $0, currency: currency, locale: locale)
                    }
                    let publicAmountDetails = CheckoutElementsController.Session.OrderSummaryItem.OneTimePrice.Item.AmountDetails(
                        total: makeAmount(amountDetails.total, currency: currency, locale: locale),
                        subtotal: makeAmount(amountDetails.subtotal, currency: currency, locale: locale),
                        taxAmounts: taxAmounts.isEmpty ? nil : taxAmounts,
                        discount: makeAmount(amountDetails.discount, currency: currency, locale: locale),
                        taxInclusive: makeAmount(amountDetails.taxInclusive, currency: currency, locale: locale),
                        taxExclusive: makeAmount(amountDetails.taxExclusive, currency: currency, locale: locale)
                    )
                    return CheckoutElementsController.Session.OrderSummaryItem.OneTimePrice.Item(
                        key: item.innerItemKey,
                        displayName: product.name,
                        images: product.images,
                        unitAmount: makeAmount(
                            unitAmount,
                            currency: currency,
                            locale: locale
                        ),
                        unitAmountDecimal: item.unitAmountDecimal.map {
                            .init(
                                amount: formatAmount(
                                    $0,
                                    currency: currency,
                                    locale: locale,
                                    supportsSubcentPrecision: true
                                ),
                                minorUnitsAmount: $0
                            )
                        },
                        unitLabel: item.unitLabel,
                        quantity: item.quantity,
                        adjustableQuantity: adjustableQuantity,
                        amountDetails: publicAmountDetails
                    )
                }

            return .oneTimePrice(
                CheckoutElementsController.Session.OrderSummaryItem.OneTimePrice(
                    key: item.key,
                    description: nil,
                    items: publicItems
                )
            )
        }
    }

    static func makeSessionTaxAmount(
        from taxAmount: TaxAmount,
        currency: String,
        locale: Locale
    ) -> CheckoutElementsController.Session.TaxAmount {
        let publicAmount = makeAmount(taxAmount.amount, currency: currency, locale: locale)
        return CheckoutElementsController.Session.TaxAmount(
            amount: publicAmount.amount,
            minorUnitsAmount: publicAmount.minorUnitsAmount,
            inclusive: taxAmount.inclusive,
            displayName: taxAmount.taxRate.displayName,
            percentage: taxAmount.taxRate.rateType == "flat_amount"
                ? nil
                : taxAmount.taxRate.percentage
        )
    }

    static func makeSessionDiscountAmount(
        from discountAmount: DiscountAmount,
        currency: String,
        locale: Locale
    ) -> CheckoutElementsController.Session.DiscountAmount {
        let publicAmount = makeAmount(discountAmount.amount, currency: currency, locale: locale)
        return CheckoutElementsController.Session.DiscountAmount(
            amount: publicAmount.amount,
            minorUnitsAmount: publicAmount.minorUnitsAmount,
            displayName: discountAmount.displayName,
            promotionCode: discountAmount.promotionCode,
            percentOff: discountAmount.percentOff
        )
    }

    static func makeTotals(
        from totalSummary: TotalSummary,
        currency: String
    ) -> CheckoutElementsController.Session.Totals {
        return CheckoutElementsController.Session.Totals(
            subtotal: makeAmount(totalSummary.subtotal, currency: currency),
            taxExclusive: makeAmount(totalSummary.taxExclusive, currency: currency),
            taxInclusive: makeAmount(totalSummary.taxInclusive, currency: currency),
            // The server sends no aggregate discount, so sum the per-discount amounts.
            discount: makeAmount(totalSummary.totalDiscountAmounts.reduce(0) { $0 + $1.amount }, currency: currency),
            total: makeAmount(totalSummary.total, currency: currency)
        )
    }

    static func makeTax(from automaticTax: AutomaticTax?) -> CheckoutElementsController.Session.Tax? {
        guard let automaticTax else { return nil }
        guard automaticTax.enabled else {
            return CheckoutElementsController.Session.Tax(status: .ready)
        }
        switch automaticTax.status {
        case "ready":
            return CheckoutElementsController.Session.Tax(status: .ready)
        case "requires_address":
            switch automaticTax.addressSource {
            case "shipping":
                return CheckoutElementsController.Session.Tax(status: .requiresShippingAddress)
            case "billing":
                return CheckoutElementsController.Session.Tax(status: .requiresBillingAddress)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    static func makeSavedPaymentMethodsOfferSave(
        from value: SavedPaymentMethodsOfferSave?
    ) -> STPCheckoutSessionSavedPaymentMethodsOfferSave? {
        guard let value else { return nil }
        return STPCheckoutSessionSavedPaymentMethodsOfferSave(
            enabled: value.enabled
        )
    }

    static func makeLocalizedPricesMetas(
        from adaptivePricingInfo: AdaptivePricingInfo?
    ) -> [STPCheckoutSessionLocalizedPriceMeta] {
        guard let adaptivePricingInfo else {
            return []
        }
        var metas: [STPCheckoutSessionLocalizedPriceMeta] = adaptivePricingInfo.localCurrencyOptions.map { option in
            return STPCheckoutSessionLocalizedPriceMeta(
                currency: option.currency,
                total: option.amount
            )
        }

        // Always include the integration currency as an option.
        if !metas.contains(where: {
            $0.currency.lowercased() == adaptivePricingInfo.integrationCurrency.lowercased()
        }) {
            metas.append(
                STPCheckoutSessionLocalizedPriceMeta(
                    currency: adaptivePricingInfo.integrationCurrency,
                    total: adaptivePricingInfo.integrationAmount
                )
            )
        }

        return metas
    }

    static func makeExchangeRateMeta(
        from adaptivePricingInfo: AdaptivePricingInfo?,
        currency: String
    ) -> CheckoutElementsController.Session.ExchangeRateMeta? {
        guard let adaptivePricingInfo,
              let selectedOption = adaptivePricingInfo.localCurrencyOptions.first(where: {
                  $0.currency.lowercased() == currency.lowercased()
              }) ?? adaptivePricingInfo.localCurrencyOptions.first else {
            return nil
        }

        // CheckoutClient returns localized disclosures instead of raw exchange rates.
        return CheckoutElementsController.Session.ExchangeRateMeta(
            integrationCurrency: adaptivePricingInfo.integrationCurrency,
            localizedCurrency: selectedOption.currency,
            caption: selectedOption.disclosureCaption,
            details: selectedOption.disclosureDetails,
            integrationCaption: adaptivePricingInfo.integrationCurrencyDisclosureCaption
        )
    }

}

extension CheckoutElementsController.Session.Status {
    static func decode<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key,
        paymentStatus: CheckoutElementsController.Session.Status.PaymentStatus
    ) throws -> CheckoutElementsController.Session.Status {
        let string = try container.decode(String.self, forKey: key)
        switch string.lowercased() {
        case "open": return .open
        case "complete": return .complete(paymentStatus)
        case "expired": return .expired
        default:
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "Unsupported Checkout Session status: \(string)"
            )
        }
    }
}
