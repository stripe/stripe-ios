//
//  PaymentDetails.swift
//  StripePaymentSheet
//
//  Created by Cameron Sabol on 3/12/21.
//  Copyright © 2021 Stripe, Inc. All rights reserved.
//

@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments
@_spi(InternalOnlyAPI) import StripePaymentsUI
import UIKit

typealias ConsumerSessionWithPaymentDetails = (session: ConsumerSession, paymentDetails: [ConsumerPaymentDetails])

/**
 PaymentDetails response for Link accounts
 
 For internal SDK use only
 */
final class ConsumerPaymentDetails: Decodable {
    let stripeID: String
    let details: Details
    let billingAddress: BillingAddress?
    let billingEmailAddress: String?
    let nickname: String?
    let display: DisplayMetadata?
    var isDefault: Bool

    init(stripeID: String,
         details: Details,
         billingAddress: BillingAddress?,
         billingEmailAddress: String?,
         nickname: String?,
         display: DisplayMetadata? = nil,
         isDefault: Bool) {
        self.stripeID = stripeID
        self.details = details
        self.billingAddress = billingAddress
        self.billingEmailAddress = billingEmailAddress
        self.nickname = nickname
        self.display = display
        self.isDefault = isDefault
    }

    private enum CodingKeys: String, CodingKey {
        case stripeID = "id"
        case billingAddress = "billing_address"
        case billingEmailAddress = "billing_email_address"
        case nickname
        case display
        case isDefault
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.stripeID = try container.decode(String.self, forKey: .stripeID)
        self.billingAddress = try? container.decode(BillingAddress.self, forKey: .billingAddress)
        self.billingEmailAddress = try? container.decode(String.self, forKey: .billingEmailAddress)
        let decodedNickname = try? container.decode(String.self, forKey: .nickname)
        if let decodedNickname, !decodedNickname.isEmpty {
            self.nickname = decodedNickname
        } else {
            self.nickname = nil
        }
        self.display = try? container.decode(DisplayMetadata.self, forKey: .display)
        // The payment details are included in the dictionary, so we pass the whole dict to Details
        self.details = try decoder.singleValueContainer().decode(Details.self)
        self.isDefault = try container.decode(Bool.self, forKey: .isDefault)
    }
}

extension ConsumerPaymentDetails {
    var billingDetails: STPPaymentMethodBillingDetails? {
        return STPPaymentMethodBillingDetails(billingAddress: billingAddress, email: billingEmailAddress)
    }

    func isSupported(linkAccount: PaymentSheetLinkAccount,
                     elementsSession: STPElementsSession,
                     configuration: PaymentElementConfiguration,
                     cardBrandFilter: CardBrandFilter,
                     cardFundingFilter: CardFundingFilter) -> Bool {
        guard linkAccount.supportedPaymentDetailsTypes(for: elementsSession).contains(type) else {
            return false
        }

        if case let .card(details) = details,
           !cardBrandFilter.isAccepted(cardBrand: details.stpBrand),
           elementsSession.linkCardBrandFilteringEnabled {
            return false
        }

        // Check if card funding type is accepted
        if case let .card(details) = details,
           !cardFundingFilter.isAccepted(cardFundingType: details.funding.stpFundingType) {
            return false
        }

        if !isSupportedForAllowedCountries(configuration.billingDetailsCollectionConfiguration.allowedCountries) {
            return false
        }

        return true
    }

    private func isSupportedForAllowedCountries(_ allowedCountries: Set<String>) -> Bool {
        guard !allowedCountries.isEmpty else {
            // No filtering required
            return true
        }

        switch details {
        case .card, .generic:
            // If the merchant is filtering, only allow cards with a billing country
            if let country = billingAddress?.countryCode {
                return allowedCountries.contains(country)
            } else {
                return false
            }
        case .bankAccount:
            // These are US bank accounts, so only check for US country code
            return allowedCountries.contains("US")
        }
    }

    var isValidCard: Bool {
        guard case let .card(cardDetails) = details else {
            return false
        }
        return !cardDetails.hasExpired && !cardDetails.shouldRecollectCardCVC
    }
}

// MARK: - Details
/// :nodoc:
extension ConsumerPaymentDetails {

    // swiftlint:disable:next enum_safe_decodable
    enum DetailsType: String, SafeParsedEnumCodable {
        case card = "CARD"
        case bankAccount = "BANK_ACCOUNT"
    }

    struct DisplayMetadata: Decodable {
        let label: String
        let sublabel: String?

        let icon: Icon?
        struct Icon: Decodable {
            let main: URL?
            let type: IconType?

            enum CodingKeys: String, CodingKey {
                case main = "default"
                case type
            }
        }

        enum IconType: String, SafeEnumDecodable {
            /// Card art for the specific card program.
            case cardArt = "card_art"
            /// A generic fallback icon for cards without card art.
            case cardBrand = "card_brand"
            /// The bank account's institution icon.
            case institution
            /// An icon for any other payment details type.
            case generic
            // Catch all
            case unparsable = ""
        }
    }

    // swiftlint:disable:next enum_safe_decodable
    enum Details: Decodable {
        case card(card: Card)
        case bankAccount(bankAccount: BankAccount)
        case generic(rawValue: String)

        private enum CodingKeys: String, CodingKey {
            case type
            case card = "cardDetails"
            case bankAccount = "bankAccountDetails"
        }

        // Our JSON structure doesn't align with Swift's expected structure for enums with associated values, so we do custom decoding.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let parsedType = try container.decode(ParsedEnum<DetailsType>.self, forKey: CodingKeys.type)
            switch parsedType.value {
            case .card:
                self = .card(card: try container.decode(Card.self, forKey: CodingKeys.card))
            case .bankAccount:
                self = .bankAccount(bankAccount: try container.decode(BankAccount.self, forKey: CodingKeys.bankAccount))
            case nil:
                self = .generic(rawValue: parsedType.rawValue)
            }
        }
    }

    var type: ParsedEnum<DetailsType> {
        switch details {
        case .card:
            return ParsedEnum(.card)
        case .bankAccount:
            return ParsedEnum(.bankAccount)
        case .generic(let rawValue):
            return ParsedEnum(rawValue: rawValue)
        }
    }
}

extension ConsumerPaymentDetails.DisplayMetadata.Icon {
    // Defined in an extension to keep the synthesized memberwise initializer.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.main = try container.decodeIfPresent(URL.self, forKey: .main)
        // Not every decoder maps unknown values to `.unparsable`, so don't let an unknown type fail decoding the icon.
        self.type = try? container.decodeIfPresent(ConsumerPaymentDetails.DisplayMetadata.IconType.self, forKey: .type)
    }
}

// MARK: - Card checks

extension ConsumerPaymentDetails.Details {
    /// For internal SDK use only
    final class CardChecks: Codable {
        enum CVCCheck: String, SafeEnumCodable {
            case pass = "PASS"
            case fail = "FAIL"
            case unchecked = "UNCHECKED"
            case unavailable = "UNAVAILABLE"
            case stateInvalid = "STATE_INVALID"
            // Catch all
            case unparsable = ""
        }

        let cvcCheck: CVCCheck

        init(cvcCheck: CVCCheck) {
            self.cvcCheck = cvcCheck
        }
    }
}

// MARK: - Details.Card
extension ConsumerPaymentDetails.Details {
    final class Card: Codable {
        let expiryYear: Int
        let expiryMonth: Int
        let brand: String
        let networks: [String]
        let last4: String
        let funding: Funding
        let checks: CardChecks?

        private enum CodingKeys: String, CodingKey {
            case expiryYear = "expYear"
            case expiryMonth = "expMonth"
            case brand
            case networks
            case last4
            case funding
            case checks
        }

        /// A frontend convenience property, i.e. not part of the API Object
        /// As such this is deliberately omitted from CodingKeys
        var cvc: String?

        init(expiryYear: Int,
             expiryMonth: Int,
             brand: String,
             networks: [String],
             last4: String,
             funding: Funding,
             checks: CardChecks?
        ) {
            self.expiryYear = expiryYear
            self.expiryMonth = expiryMonth
            self.brand = brand
            self.networks = networks
            self.last4 = last4
            self.funding = funding
            self.checks = checks
        }
    }
}

// MARK: - Details.Card - Helpers
extension ConsumerPaymentDetails.Details.Card {
    enum Funding: String, SafeEnumCodable {
        case credit = "CREDIT"
        case debit = "DEBIT"
        case prepaid = "PREPAID"
        // Catch all
        case unparsable = ""

        var displayNameWithBrand: String {
            switch self {
            case .credit: String.Localized.Funding.credit
            case .debit: String.Localized.Funding.debit
            case .prepaid: String.Localized.Funding.prepaid
            case .unparsable: String.Localized.Funding.default
            }
        }

        var stpFundingType: STPCardFundingType {
            switch self {
            case .credit: return .credit
            case .debit: return .debit
            case .prepaid: return .prepaid
            case .unparsable: return .other
            }
        }
    }

    var shouldRecollectCardCVC: Bool {
        switch checks?.cvcCheck {
        case .fail, .unavailable, .unchecked, .stateInvalid:
            return true
        case .pass, .unparsable, nil:
            return false
        }
    }

    var expiryDate: CardExpiryDate {
        return CardExpiryDate(month: expiryMonth, year: expiryYear)
    }

    var hasExpired: Bool {
        return expiryDate.expired()
    }

    var stpBrand: STPCardBrand {
        return STPCard.brand(from: brand)
    }

    var secondaryName: String {
        Self.last4WithMask(last4)
    }

    private static func last4WithMask(_ last4: String) -> String {
        "•••• \(last4)"
    }

    func displayName(with nickname: String?) -> String? {
        Self.displayName(brand: stpBrand, funding: funding, nickname: nickname)
    }

    private static func displayName(brand: STPCardBrand, funding: Funding, nickname: String?) -> String? {
        if let nickname {
            return nickname
        }

        guard let formattedBrandName = STPCardBrandUtilities.stringFrom(brand) else {
            return nil
        }

        return String(
            format: funding.displayNameWithBrand,
            formattedBrandName
        )
    }

    static func formattedString(brand: STPCardBrand, funding: Funding, last4: String, nickname: String? = nil) -> String {
        let secondaryName = last4WithMask(last4)
        let label = displayName(brand: brand, funding: funding, nickname: nickname) ?? secondaryName
        return [label, secondaryName].joined(separator: " ")
    }
}

// MARK: - Details.BankAccount
extension ConsumerPaymentDetails.Details {
    struct BankAccount: Codable {
        let iconCode: String?
        let bankName: String
        /// The account's name (e.g. "Total Checking"). This can be null for some bank accounts.
        let accountName: String?
        let last4: String
        let country: String

        /// The name to display for this bank account, preferring the account name over the bank name.
        var name: String {
            accountName ?? bankName
        }

        private enum CodingKeys: String, CodingKey {
            case iconCode = "bankIconCode"
            case bankName
            case accountName = "bankAccountName"
            case last4
            case country
        }

        func displayName(with nickname: String?) -> String {
            if let nickname {
                return nickname
            }
            return name
        }
    }
}

// MARK: - Details.BankAccount - Helpers
extension ConsumerPaymentDetails.Details.BankAccount {
    var asPassthroughPaymentMethodType: STPPaymentMethodType? {
        // We don't support non-US bank accounts today.
        country == "COUNTRY_US" ? .USBankAccount : nil
    }

    /// The code for this bank's icon, preferring the server-provided code over matching on the bank name.
    var resolvedIconCode: String {
        iconCode ?? PaymentSheetImageLibrary.bankIconCode(for: bankName)
    }
}

extension ConsumerPaymentDetails {
    var paymentSheetLabel: String {
        switch details {
        case .card(let card):
            return card.displayName(with: nickname) ?? card.secondaryName
        case .bankAccount(let bank):
            return bank.displayName(with: nickname)
        case .generic:
            return display?.label ?? ""
        }
    }

    /// The line shown below `paymentSheetLabel`, e.g. "•••• 4242", if any.
    var paymentSheetSublabel: String? {
        switch details {
        case .card(let card):
            // Without a display name, the label is already "•••• 4242".
            return card.displayName(with: nickname) != nil ? card.secondaryName : nil
        case .bankAccount(let bankAccount):
            return "•••• \(bankAccount.last4)"
        case .generic:
            guard let sublabel = display?.sublabel, !sublabel.isEmpty else { return nil }
            return sublabel
        }
    }

    var linkPaymentDetailsFormattedString: String? {
        switch details {
        case .card(let card):
            return ConsumerPaymentDetails.Details.Card.formattedString(
                brand: card.stpBrand,
                funding: card.funding,
                last4: card.last4,
                nickname: nickname
            )
        case .bankAccount(let bankAccount):
            let label = bankAccount.displayName(with: nickname)
            let sublabel = "•••• \(bankAccount.last4)"
            return [label, sublabel].joined(separator: " ")
        case .generic:
            guard let display else { return nil }
            let components = [display.label, display.sublabel].compactMap { $0 }
            return components.joined(separator: " ")
        }
    }

    var cvc: String? {
        switch details {
        case .card(let card):
            return card.cvc
        case .bankAccount:
            return nil
        case .generic:
            return nil
        }
    }

    var accessibilityDescription: String {
        switch details {
        case .card(let card):
            // TODO(ramont): investigate why this returns optional
            let cardBrandName = STPCardBrandUtilities.stringFrom(card.stpBrand) ?? ""
            let digits = card.last4.map({ String($0) }).joined(separator: ", ")
            return String(
                format: String.Localized.card_brand_ending_in_last_4,
                cardBrandName,
                digits
            )
        case .bankAccount(let bank):
            let digits = bank.last4.map({ String($0) }).joined(separator: ", ")
            return String(
                format: String.Localized.bank_name_account_ending_in_last_4,
                bank.name,
                digits
            )
        case .generic:
            guard let display else { return "" }
            let components = [display.label, display.sublabel].compactMap { $0 }
            return components.joined(separator: " ")
        }
    }

}
