//
//  CheckoutElementsController+Session.swift
//  StripePaymentSheet
//
//  Created by Nick Porter on 3/9/26.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
import UIKit

// MARK: - Session

@_spi(ReactNativeSDK)
@_spi(CheckoutSessionPreview)
extension CheckoutElementsController {
    /// A read-only representation of a Stripe Checkout Session.
    public struct Session: Identifiable {
        // MARK: - Public Properties
        // Session's `Hashable` conformance compares and hashes these properties, so add any new
        // public property to `==` and `hash(into:)` below.

        /// The ID of the Checkout Session.
        public let id: String

        /// The business name as configured in the Business Public Details settings of
        /// your Stripe account.
        public let businessName: String?

        /// Three-letter ISO 4217 currency code in lowercase (e.g. `"usd"`).
        public let currency: String?

        /// Details about the currency presented to the customer when adaptive pricing is active.
        public let presentmentDetails: PresentmentDetails?

        /// The aggregate amounts calculated per discount for all line items.
        public let discountAmounts: [DiscountAmount]

        /// The customer's email address.
        public var email: String? {
            return serverEmail ?? localState.email
        }

        /// The items included in the order summary.
        public let orderSummaryItems: [OrderSummaryItem]

        /// `true` if this object exists in live mode, `false` for test mode.
        public let livemode: Bool

        /// The factor used to convert the session's presentment amounts between minor and major
        /// currency units. For USD this is `100`; for JPY this is `1`. `nil` when the session has
        /// no currency.
        public let minorUnitsAmountDivisor: Int?

        /// The currently selected payment option.
        public var paymentOption: PaymentOptionDisplayData? {
            return localState.paymentOption
        }

        /// Shipping address of the customer.
        public var shippingAddress: ShippingAddress? {
            return localState.shippingAddress
        }

        /// Status of the Checkout Session.
        public let status: Status

        /// The tax computation state, if available.
        public let tax: Tax?

        /// The aggregate amounts calculated per tax rate for all line items, or `nil` when
        /// tax has not yet been computed.
        ///
        /// For example, if this contains $5 of exclusive state tax, $2 of exclusive county
        /// tax, and $1 of inclusive VAT, ``totals`` contains $7 in `taxExclusive` and $1 in
        /// `taxInclusive`.
        public let taxAmounts: [TaxAmount]?

        /// Aggregate subtotal, tax, discount, and total amounts for the Checkout Session.
        public let totals: CheckoutElementsController.Session.Totals

        /// Payment methods available after applying configuration and device eligibility.
        /// Supported values are `.applePay` and `.link`.
        /// When empty, Express Checkout Element will render empty content.
        public let availableExpressCheckoutPaymentMethods: Set<ExpressCheckoutElement.PaymentMethod>

        // MARK: - Internal Properties

        /// `availableExpressCheckoutPaymentMethods`, preserving the order Express Checkout Element
        /// should display them in. This is the single source of truth for both button layout and
        /// analytics; avoid recomputing eligibility/ordering elsewhere.
        let availableExpressCheckoutPaymentMethodsOrdered: [ExpressCheckoutElement.PaymentMethod]

        let clientSecret: String
        var checkoutConfigID: String?
        let paymentStatus: Status.PaymentStatus
        let automaticPaymentMethodTypes: Bool?
        let paymentMethodOptions: STPPaymentMethodOptions?
        /// The immutable email provided when creating the Checkout Session, either through
        /// `customer_email` or the Checkout Session's Customer's email.
        let serverEmail: String?
        var localState: LocalState
        let customer: CheckoutClientAPIResponse.Customer?
        let canDetachPaymentMethod: Bool
        let savedPaymentMethodsOfferSave: STPCheckoutSessionSavedPaymentMethodsOfferSave?
        let setupFutureUsageForPaymentMethodType: [String: String]
        let allowedShippingCountries: [String]?
        let localizedPricesMetas: [STPCheckoutSessionLocalizedPriceMeta]
        let exchangeRateMeta: ExchangeRateMeta?
        let adaptivePricingActive: Bool
        let billingAddressCollection: BillingAddressCollection
        let automaticTaxEnabled: Bool
        let automaticTaxAddressSource: String?
        let merchantCountryCode: String
        let elementsSession: STPElementsSession

        enum BillingAddressCollection: String {
            case automatic = "auto"
            case required
        }

        struct LocalState {
            var email: String?
            var shippingAddress: ShippingAddress?
            var paymentOption: PaymentOptionDisplayData?

            static let empty = Self(email: nil, shippingAddress: nil, paymentOption: nil)
        }
    }
}

// MARK: - Hashable

// Session is Hashable so merchants can use it where SwiftUI needs Equatable or Hashable values,
// e.g. `.onChange(of: checkout.session)` or `.task(id: checkout.session)`.
//
// Equality and hashing use only the public properties, which are everything a merchant can
// observe. Internal state is left out: it holds reference types such as `STPElementsSession`
// that compare by identity, so including it would make two snapshots with identical public
// values compare unequal.
extension CheckoutElementsController.Session: Hashable {

    /// Returns `true` if both sessions have the same values for all of their public properties.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.id == rhs.id
            && lhs.businessName == rhs.businessName
            && lhs.currency == rhs.currency
            && lhs.presentmentDetails == rhs.presentmentDetails
            && lhs.discountAmounts == rhs.discountAmounts
            && lhs.email == rhs.email
            && lhs.orderSummaryItems == rhs.orderSummaryItems
            && lhs.livemode == rhs.livemode
            && lhs.minorUnitsAmountDivisor == rhs.minorUnitsAmountDivisor
            && lhs.paymentOption == rhs.paymentOption
            && lhs.shippingAddress == rhs.shippingAddress
            && lhs.status == rhs.status
            && lhs.tax == rhs.tax
            && lhs.taxAmounts == rhs.taxAmounts
            && lhs.totals == rhs.totals
            && lhs.availableExpressCheckoutPaymentMethods == rhs.availableExpressCheckoutPaymentMethods
    }

    /// Hashes the same public properties that `==` compares.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(businessName)
        hasher.combine(currency)
        hasher.combine(presentmentDetails)
        hasher.combine(discountAmounts)
        hasher.combine(email)
        hasher.combine(orderSummaryItems)
        hasher.combine(livemode)
        hasher.combine(minorUnitsAmountDivisor)
        hasher.combine(paymentOption)
        hasher.combine(shippingAddress)
        hasher.combine(status)
        hasher.combine(tax)
        hasher.combine(taxAmounts)
        hasher.combine(totals)
        hasher.combine(availableExpressCheckoutPaymentMethods)
    }
}

extension CheckoutElementsController.Session {
    /// Builds a read-only session snapshot from server-backed and local state.
    init(
        apiResponse: CheckoutClientAPIResponse,
        clientSecret: String,
        localState: LocalState,
        configuration: CheckoutElementsController.Configuration? = nil
    ) {
        let elementsSessionValue = apiResponse.elementsSession.value
        let publicTaxAmounts = apiResponse.totalSummary.totalTaxAmounts.map {
            CheckoutClientAPIResponse.makeSessionTaxAmount(
                from: $0,
                currency: apiResponse.currency,
                locale: .autoupdatingCurrent
            )
        }
        let publicDiscountAmounts = apiResponse.totalSummary.totalDiscountAmounts.map {
            CheckoutClientAPIResponse.makeSessionDiscountAmount(
                from: $0,
                currency: apiResponse.currency,
                locale: .autoupdatingCurrent
            )
        }
        let publicOrderSummaryItems = CheckoutClientAPIResponse.makeOrderSummaryItems(
            from: apiResponse.checkoutItems,
            locale: .autoupdatingCurrent
        )
        let publicTotals = CheckoutClientAPIResponse.makeTotals(
            from: apiResponse.totalSummary,
            currency: apiResponse.currency
        )
        let publicTax = CheckoutClientAPIResponse.makeTax(from: apiResponse.automaticTax)
        let localizedPricesMetas = CheckoutClientAPIResponse.makeLocalizedPricesMetas(
            from: apiResponse.adaptivePricingInfo
        )
        let exchangeRateMeta = CheckoutClientAPIResponse.makeExchangeRateMeta(
            from: apiResponse.adaptivePricingInfo,
            currency: apiResponse.currency
        )
        let presentmentDetails = apiResponse.adaptivePricingInfo.map { _ in
            CheckoutElementsController.Session.PresentmentDetails(presentmentCurrency: apiResponse.currency)
        }
        let automaticTaxEnabled = apiResponse.automaticTax?.enabled ?? false
        let automaticTaxAddressSource = apiResponse.automaticTax?.addressSource
        if automaticTaxEnabled && automaticTaxAddressSource == "billing" {
            elementsSessionValue.disableLinkForAutomaticTaxBilling = true
        }
        let availableExpressCheckoutPaymentMethodsOrdered = configuration.map {
            ExpressCheckoutElementUtilities.availablePaymentMethods(for: apiResponse, configuration: $0)
        } ?? []
        let availableExpressCheckoutPaymentMethods = Set(availableExpressCheckoutPaymentMethodsOrdered)
        let serverEmail = apiResponse.customerEmail ?? apiResponse.customer?.email

        self.init(
            id: apiResponse.sessionId,
            businessName: apiResponse.elementsSession.businessName,
            currency: apiResponse.integrationCurrency,
            presentmentDetails: presentmentDetails,
            discountAmounts: publicDiscountAmounts,
            orderSummaryItems: publicOrderSummaryItems,
            livemode: apiResponse.livemode,
            minorUnitsAmountDivisor: CheckoutClientAPIResponse.makeMinorUnitsAmountDivisor(
                currency: apiResponse.currency
            ),
            status: apiResponse.status,
            tax: publicTax,
            taxAmounts: publicTaxAmounts,
            totals: publicTotals,
            availableExpressCheckoutPaymentMethods: availableExpressCheckoutPaymentMethods,
            availableExpressCheckoutPaymentMethodsOrdered: availableExpressCheckoutPaymentMethodsOrdered,
            clientSecret: clientSecret,
            paymentStatus: apiResponse.paymentStatus,
            automaticPaymentMethodTypes: apiResponse.automaticPaymentMethodTypes,
            paymentMethodOptions: apiResponse.paymentMethodOptions,
            serverEmail: serverEmail,
            localState: localState,
            customer: apiResponse.customer,
            canDetachPaymentMethod: apiResponse.canDetachPaymentMethod,
            savedPaymentMethodsOfferSave: CheckoutClientAPIResponse.makeSavedPaymentMethodsOfferSave(
                from: apiResponse.savedPaymentMethodsOfferSave
            ),
            setupFutureUsageForPaymentMethodType: apiResponse.setupFutureUsageForPaymentMethodType ?? [:],
            allowedShippingCountries: apiResponse.shippingAddressCollection?.allowedCountries.map { $0.uppercased() },
            localizedPricesMetas: localizedPricesMetas,
            exchangeRateMeta: exchangeRateMeta,
            adaptivePricingActive: apiResponse.adaptivePricingInfo != nil,
            billingAddressCollection: apiResponse.billingAddressCollection.flatMap(CheckoutElementsController.Session.BillingAddressCollection.init(rawValue:)) ?? .automatic,
            automaticTaxEnabled: automaticTaxEnabled,
            automaticTaxAddressSource: automaticTaxAddressSource,
            merchantCountryCode: apiResponse.elementsSession.merchantCountryCode,
            elementsSession: elementsSessionValue
        )
        checkoutConfigID = apiResponse.checkoutConfigID
    }
}

extension CheckoutElementsController.Session {
    /// An item included in the order summary.
    @frozen
    public enum OrderSummaryItem: Identifiable, Sendable, Hashable {
        /// The stable identity of this order summary item within its Checkout Session.
        public var id: String {
            switch self {
            case let .oneTimePrice(oneTimePrice):
                return oneTimePrice.key
            }
        }

        /// A group of one-time Prices.
        case oneTimePrice(OneTimePrice)

        /// A group of one-time Prices.
        public struct OneTimePrice: Identifiable, Sendable, Hashable {
            /// The stable identity of this group within its Checkout Session.
            public var id: String { key }

            /// A stable key that uniquely identifies this item within the Checkout Session.
            public let key: String

            /// A description of the one-time Price group.
            public let description: String?

            /// The one-time Prices included in this group.
            public let items: [Item]

            /// A one-time Price included in the group.
            public struct Item: Identifiable, Sendable, Hashable {
                /// The stable identity of this item within its group.
                public var id: String { key }

                /// A stable key that identifies this item.
                public let key: String

                /// The customer-facing name of the product.
                public let displayName: String

                /// URLs of images for the product.
                public let images: [String]

                /// The unit amount for the Price.
                public let unitAmount: Amount

                /// The unit amount with additional decimal precision, if available.
                public let unitAmountDecimal: DecimalAmount?

                /// The label that describes how units of the product are named.
                public let unitLabel: String?

                /// The quantity of the Price included in the Checkout Session.
                public let quantity: Int

                /// The allowed quantity range when the customer can adjust the quantity.
                /// This is `nil` when quantity adjustment is disabled.
                public let adjustableQuantity: AdjustableQuantity?

                /// The computed amounts for this Price.
                public let amountDetails: AmountDetails

                /// The computed amounts for a one-time Price.
                public struct AmountDetails: Sendable, Hashable {
                    /// The total amount for the Price.
                    public let total: Amount

                    /// The subtotal amount for the Price before exclusive tax.
                    public let subtotal: Amount

                    /// The tax amounts applied to the Price, or `nil` when no tax was applied.
                    public let taxAmounts: [TaxAmount]?

                    /// The discount applied to the Price. A positive number reduces the amount to be paid.
                    public let discount: Amount

                    /// The tax amount included in the Price.
                    public let taxInclusive: Amount

                    /// The tax amount added to the Price.
                    public let taxExclusive: Amount
                }
            }
        }
    }

    /// A monetary amount with a localized display string and a value in minor units.
    public struct Amount: Sendable, Hashable {
        /// The localized, formatted representation of the amount.
        ///
        /// For example, an amount of `1000` in `usd` is formatted as `"$10.00"`.
        public let amount: String

        /// The numeric, unformatted representation of the amount in minor units.
        ///
        /// For example, `"$10.00"` is represented as `1000`.
        public let minorUnitsAmount: Int
    }

    /// A monetary amount with a localized display string and a value in fractional minor units.
    public struct DecimalAmount: Sendable, Hashable {
        /// The localized, formatted representation of the amount.
        ///
        /// For example, an amount of `12.345` in `usd` is formatted as `"$0.12345"`.
        public let amount: String

        /// The numeric, unformatted representation of the amount in minor units,
        /// including fractional minor units.
        ///
        /// For example, `"$0.12345"` is represented as `12.345`.
        public let minorUnitsAmount: Decimal
    }

    /// A tax amount included in an order summary item or aggregated across the session.
    public struct TaxAmount: Sendable, Hashable {
        /// The localized, formatted representation of the tax amount.
        public let amount: String

        /// The numeric, unformatted representation of the tax amount in minor units.
        public let minorUnitsAmount: Int

        /// Whether the tax amount is included in the price.
        public let inclusive: Bool

        /// The customer-facing name of the tax rate.
        public let displayName: String

        /// The tax rate percentage, or `nil` for a flat tax amount.
        public let percentage: Double?
    }

    /// The allowed range for a customer-adjustable quantity.
    public struct AdjustableQuantity: Sendable, Hashable {
        /// The maximum quantity the customer can select.
        public let maximum: Int

        /// The minimum quantity the customer can select.
        public let minimum: Int
    }

    /// Contains details about a payment method that can be displayed to the customer
    public struct PaymentOptionDisplayData: Hashable {
        /// An image representing a payment method; e.g. the Apple Pay logo or a VISA logo
        public let image: UIImage
        /// The primary label describing the payment method, such as "Visa" or "Apple Pay".
        public let label: String
        /// Additional payment method details, such as the masked last four digits of a card or bank account.
        /// This is `nil` when there are no additional details to display.
        public let sublabel: String?
        /// The billing details associated with the customer's desired payment method
        public let billingDetails: BillingDetails?
        /// A string representation of the customer's desired payment method
        /// - If this is a Stripe payment method, see https://stripe.com/docs/api/payment_methods/object#payment_method_object-type for possible values.
        /// - If this is an external payment method, see https://stripe.com/docs/payments/external-payment-methods?platform=ios#available-external-payment-methods for possible values.
        /// - If this is Apple Pay, the value is "apple_pay"
        public let paymentMethodType: String
        /// If you set `PaymentElement.Configuration.displaysMandateText = false`, display this text in a `UITextView` (so that URLs are handled) near your “Buy” button.
        public let mandateText: NSAttributedString?

        /// The billing details collected for a payment method.
        public struct BillingDetails: Hashable {
            /// The customer's billing address.
            public let address: Address?

            /// The customer's email address.
            public let email: String?

            /// The customer's full name.
            public let name: String?

            /// The customer's phone number.
            public let phone: String?

            /// A billing address.
            public struct Address: Hashable {
                /// City, district, suburb, town, or village.
                public let city: String?

                /// Two-letter country code (ISO 3166-1 alpha-2).
                public let country: String?

                /// Address line 1 (e.g., street, PO Box, or company name).
                public let line1: String?

                /// Address line 2 (e.g., apartment, suite, unit, or building).
                public let line2: String?

                /// ZIP or postal code.
                public let postalCode: String?

                /// State, county, province, or region.
                public let state: String?
            }
        }
    }
}
