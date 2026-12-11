//
//  KYCLevel.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 3/9/26.
//

import Foundation

/// KYC tiers in ascending order of verification requirements.
enum KYCLevel: String, CaseIterable, Identifiable {

    /// No known tier is pending, rejected, or verified.
    case none

    /// Name and address, in addition to the email and phone number provided to Link.
    case level0 = "l0"

    /// Level 0 fields + date of birth and id number (e.g. SSN).
    case level1 = "l1"

    /// Level 1 fields + an identity document and selfie.
    case level2 = "l2"

    /// Whether the receiver is level 0 or higher.
    var includesLevel0: Bool {
        switch self {
        case .none:
            return false
        case .level0, .level1, .level2:
            return true
        }
    }

    /// Whether the receiver is level 1 or higher.
    var includesLevel1: Bool {
        switch self {
        case .level1, .level2:
            return true
        case .none, .level0:
            return false
        }
    }

    /// Whether the receiver is level 2 or higher.
    var includesLevel2: Bool {
        switch self {
        case .level2:
            return true
        case .none, .level0, .level1:
            return false
        }
    }

    // MARK: - Identifiable

    var id: String {
        rawValue
    }
}
