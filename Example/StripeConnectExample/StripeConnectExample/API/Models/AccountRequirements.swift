//
//  AccountRequirements.swift
//  StripeConnect Example
//

import Foundation

struct AccountRequirements: Codable {
    let disabledReason: String?
    let currentlyDue: [String]
    let pastDue: [String]
    let pendingVerification: [String]

    /// What the notification banner should show, judging by the requirements. Risk interventions aren't
    /// requirements, so an account with only an intervention still expects no banner here.
    var expectedBanner: String {
        if let disabledReason {
            return "Banner: account disabled (\(disabledReason))"
        }
        if !pastDue.isEmpty {
            return "Banner: \(tasks(currentlyDue.count)), \(pastDue.count) past due"
        }
        if !currentlyDue.isEmpty {
            return "Banner: \(tasks(currentlyDue.count))"
        }
        if !pendingVerification.isEmpty {
            return "Banner: information in review"
        }
        return "No banner expected"
    }

    private func tasks(_ count: Int) -> String {
        count == 1 ? "1 task" : "\(count) tasks"
    }
}
