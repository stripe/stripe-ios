//
//  NSDecimalNumber+ApplePay.swift
//  StripeApplePay
//
//  Created by George Birch on 11/30/26.
//

import Foundation

extension NSDecimalNumber {

    /// Rounds up to the number of decimal places this device's currency data allows for `currencyCode`.
    /// PassKit validates amounts against that data, which can change between iOS versions
    /// (e.g. iOS 26.4 dropped HUF's decimal places), and rejects requests and updates with more precise amounts.
    /// Stripe.js and PaymentSheet also round up, so the displayed total is never lower than the amount charged.
    func roundedUpToApplePayPrecision(currencyCode: String) -> NSDecimalNumber {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode.uppercased()
        return rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .up,
            scale: Int16(formatter.maximumFractionDigits),
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        ))
    }
}
