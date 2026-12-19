//
//  LinkAttachedBillingDetails.swift
//  StripePaymentSheet
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

/// The merchant's `defaultBillingDetails` that fill in billing details missing from saved Link payment details.
///
/// When `attachDefaultsToPaymentMethod` is enabled, PaymentMethods created from the payment form carry the merchant's
/// default billing details. Saved Link payment details have billing details of their own, so those take priority and
/// the defaults only fill what Link is missing. These values are attached to the PaymentMethod for this payment only;
/// they are never saved to the customer's Link payment details.
struct LinkAttachedBillingDetails: Equatable {
    /// The default name, used when the Link payment details have no billing name.
    var name: String?

    /// The default phone number. Link payment details don't store a billing phone number, so callers should only use
    /// this when Link didn't provide one through `LinkConfirmationExtras`.
    var phone: String?

    /// The default address, used when Link only has a country, or when every address field Link has matches it and it adds at least one field.
    /// The default address replaces Link's address as a whole, so street, ZIP, and country are never mixed between two addresses.
    var address: PaymentSheet.Address?

    /// Returns `nil` when `attachDefaultsToPaymentMethod` is disabled or the defaults don't add anything.
    init?(paymentDetails: ConsumerPaymentDetails, configuration: PaymentElementConfiguration) {
        guard configuration.billingDetailsCollectionConfiguration.attachDefaultsToPaymentMethod else {
            return nil
        }
        let defaults = configuration.defaultBillingDetails
        let linkAddress = paymentDetails.billingAddress

        name = linkAddress?.name.nonEmpty == nil ? defaults.name.nonEmpty : nil
        phone = defaults.phone.nonEmpty
        address = Self.address(filling: linkAddress, with: defaults.address)

        if name == nil && phone == nil && address == nil {
            return nil
        }
    }

    /// Returns `defaultAddress` if it contains every address field Link has, with matching values, plus at least one more.
    /// Also returns `defaultAddress` if Link only has a country and the default has a country plus more, since a
    /// country-only Link address may have come from the device region rather than from the customer.
    /// Otherwise returns `nil` and Link's address is kept.
    static func address(filling linkAddress: BillingAddress?, with defaultAddress: PaymentSheet.Address) -> PaymentSheet.Address? {
        let fieldPairs: [(link: String?, default: String?)] = [
            (linkAddress?.line1, defaultAddress.line1),
            (linkAddress?.line2, defaultAddress.line2),
            (linkAddress?.city, defaultAddress.city),
            (linkAddress?.state, defaultAddress.state),
            (linkAddress?.postalCode, defaultAddress.postalCode),
            (linkAddress?.countryCode, defaultAddress.country),
        ]

        let linkHasOnlyCountry = linkAddress?.countryCode.nonEmpty != nil
            && fieldPairs.dropLast().allSatisfy { $0.link.nonEmpty == nil }
        let defaultHasCountryAndMore = defaultAddress.country.nonEmpty != nil
            && fieldPairs.dropLast().contains { $0.default.nonEmpty != nil }
        if linkHasOnlyCountry && defaultHasCountryAndMore {
            // `ConsumerSession.createPaymentDetails` saves the device region when no country was collected, so the
            // merchant's address is the more reliable one.
            return defaultAddress
        }

        var addsField = false
        for pair in fieldPairs {
            switch (pair.link.nonEmpty, pair.default.nonEmpty) {
            case let (linkValue?, defaultValue?):
                guard matches(linkValue, defaultValue) else {
                    // The default is a different address than the one Link has.
                    return nil
                }
            case (.some, nil):
                // Replacing Link's address would drop a field Link has.
                return nil
            case (nil, .some):
                addsField = true
            case (nil, nil):
                break
            }
        }
        return addsField ? defaultAddress : nil
    }

    /// Applies these values to `paymentMethodParams`, which were created from the Link payment details.
    func apply(to paymentMethodParams: STPPaymentMethodParams) {
        let billingDetails = paymentMethodParams.nonnil_billingDetails
        if let name {
            billingDetails.name = name
        }
        if let address {
            billingDetails.address = STPPaymentMethodAddress(address: address)
        }
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        let normalizedLHS = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedRHS = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedLHS.caseInsensitiveCompare(normalizedRHS) == .orderedSame
    }
}

private extension Optional where Wrapped == String {
    /// The trimmed value, or `nil` if it's missing or blank.
    var nonEmpty: String? {
        guard let trimmed = self?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
