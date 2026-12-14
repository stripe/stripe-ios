//
//  NSDecimalNumber+Stripe_Currency.swift
//  StripePayments
//
//  Created by Jack Flintermann on 4/20/16.
//  Copyright © 2016 Stripe, Inc. All rights reserved.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

extension NSDecimalNumber {
    // These currencies use two decimal places in Stripe's API, but Foundation and PassKit may
    // treat them as zero-decimal. Also used to round Apple Pay summary amounts to whole units.
    @_spi(InternalOnlyAPI) public static let decimalCountSpecialCases = [
        "COP": 2,
        "PKR": 2,
        "LAK": 2,
        "RSD": 2,
        "IDR": 2,
        "ISK": 2,
        "HUF": 2,
        "LBP": 2,
        // Foundation reports zero fraction digits for these, but Stripe's API uses
        // two-decimal minor units for them (e.g. 500000 means 5,000.00).
        "UGX": 2,
        "AFN": 2,
        "ALL": 2,
        "MMK": 2,
    ]

    /// Converts an amount from a currency's minor units to its major units.
    ///
    /// For example, `92_123` USD minor units becomes `921.23`, while
    /// `92_123` JPY minor units remains `92_123`.
    ///
    /// - Parameters:
    ///   - amount: The amount in minor units.
    ///   - currency: The three-letter ISO 4217 currency code.
    /// - Returns: The amount expressed in major units.
    @objc @_spi(InternalOnlyAPI) public class func stp_decimalNumber(
        withAmount amount: Int,
        currency: String?
    ) -> NSDecimalNumber {
        let number = self.init(mantissa: UInt64(amount.magnitude), exponent: 0, isNegative: amount < 0)
        let decimalCount = decimalCount(for: currency)
        return number.multiplying(byPowerOf10: -Int16(decimalCount))
    }

    private class func decimalCount(for currency: String?) -> Int {
        if let currency = currency?.uppercased(),
           let specialCase = Self.decimalCountSpecialCases[currency]
        {
            return specialCase
        }

        let currencyLocaleIdentifier = Locale.availableIdentifiers.first(where: {
            let locale = Locale(identifier: $0)
            return locale.stp_currencyCode?.lowercased() == currency?.lowercased()
        })

        let currencyFormatter = NumberFormatter()
        currencyFormatter.numberStyle = .currency
        currencyFormatter.locale = Locale(identifier: currencyLocaleIdentifier ?? "")

        return currencyFormatter.maximumFractionDigits
    }
}
