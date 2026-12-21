//
//  FinancialConnectionsMicrodeposits.swift
//  StripeFinancialConnections
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation

/// Server-driven content for one of the instant microdeposit verification panes.
struct FinancialConnectionsMicrodepositPane: Decodable {
    let screen: FinancialConnectionsGenericInfoScreen
}

/// Server-driven copy for the success pane shown after the microdeposit amounts are verified.
struct FinancialConnectionsMicrodepositSuccessPane: Decodable {
    let caption: String?
    let subCaption: String?
}

/// The response of the `microdeposit_status`, `verify_microdeposit` and `detach_payment_account` endpoints,
/// which wrap the updated manifest.
struct FinancialConnectionsMicrodepositUpdate: Decodable {
    let manifest: FinancialConnectionsSessionManifest
    let text: Text?

    struct Text: Decodable {
        let successPane: FinancialConnectionsMicrodepositSuccessPane?
        let manualEntryFailedPane: FinancialConnectionsMicrodepositPane?
        let manualEntryFailedVerificationAttempt: FailedVerificationAttempt?
    }

    struct FailedVerificationAttempt: Decodable {
        let errorMessage: String?
    }
}

extension FinancialConnectionsGenericInfoScreen {

    /// Returns the text of the body text entry with the given `id`, if present.
    func bodyText(withId id: String) -> String? {
        for entry in body?.entries ?? [] {
            if case .text(let textEntry) = entry, textEntry.id == id {
                return textEntry.text
            }
        }
        return nil
    }
}

extension FinancialConnectionsMicrodepositUpdate {

    enum VerificationOutcome {
        /// Both amounts were correct, so the bank account is verified.
        case verified(successPane: FinancialConnectionsMicrodepositSuccessPane?, nextPane: FinancialConnectionsSessionManifest.NextPane)
        /// The amounts were incorrect, but the customer has attempts remaining.
        case invalidAttempt(errorMessage: String)
        /// The account can't be verified in this session, for example because the customer used all of their attempts.
        case failed(FinancialConnectionsMicrodepositPane)
        /// The response doesn't match a known outcome, so we follow the backend's navigation.
        case unrecognized(nextPane: FinancialConnectionsSessionManifest.NextPane)
    }

    /// Interprets a `verify_microdeposit` response.
    var verificationOutcome: VerificationOutcome {
        if let errorMessage = text?.manualEntryFailedVerificationAttempt?.errorMessage {
            return .invalidAttempt(errorMessage: errorMessage)
        } else if let failedPane = text?.manualEntryFailedPane {
            return .failed(failedPane)
        } else if let successPane = text?.successPane {
            return .verified(successPane: successPane, nextPane: manifest.nextPane)
        } else {
            return .unrecognized(nextPane: manifest.nextPane)
        }
    }
}
