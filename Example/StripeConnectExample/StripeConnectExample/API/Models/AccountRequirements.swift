//
//  AccountRequirements.swift
//  StripeConnect Example
//

import Foundation

struct AccountRequirements: Codable {
    /// What the account's notification banner should show, for the accounts in the picker
    let expectedBanner: String?
    let disabledReason: String?
    let currentlyDue: [String]
    let pastDue: [String]
    let pendingVerification: [String]
}
