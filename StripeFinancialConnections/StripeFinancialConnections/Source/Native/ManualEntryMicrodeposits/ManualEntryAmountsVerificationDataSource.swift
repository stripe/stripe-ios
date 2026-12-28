//
//  ManualEntryAmountsVerificationDataSource.swift
//  StripeFinancialConnections
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

/// The server-driven copy of the amounts verification pane, looked up by body entry ID.
struct ManualEntryAmountsVerificationContent {

    enum EntryId {
        static let body = "manual_entry_verify_amounts_text_body"
        static let firstDrawerHeading = "manual_entry_verify_descriptor_code_drawer_heading"
        static let firstDrawerBody = "manual_entry_verify_descriptor_code_drawer_body"
        static let drawerCta = "manual_entry_verify_descriptor_code_drawer_cta"
        static let havingTroubleCta = "manual_entry_verify_descriptor_code_link_cta"
        static let stillHavingTroubleCta = "manual_entry_verify_descriptor_code_cta_after_first_click"
        static let secondDrawerHeading = "manual_entry_verify_amounts_still_having_trouble_drawer_heading"
        static let secondDrawerInstructions = "manual_entry_verify_amounts_still_having_trouble_drawer_instructions"
        static let secondDrawerFollowUp = "manual_entry_verify_amounts_still_having_trouble_drawer_follow_up"
        static let verifyLaterCta = "manual_entry_verify_amounts_still_having_trouble_drawer_cta"
    }

    let title: String
    let body: String
    let verifyCta: String
    let havingTroubleCta: String
    let stillHavingTroubleCta: String
    let firstDrawerHeading: String
    let firstDrawerBody: String
    let drawerCta: String
    let secondDrawerHeading: String
    let secondDrawerBody: String
    let verifyLaterCta: String

    /// Returns `nil` if the screen is missing any of the copy the pane needs.
    init?(screen: FinancialConnectionsGenericInfoScreen) {
        guard
            let title = screen.header?.title,
            let verifyCta = screen.footer?.primaryCta?.label,
            let body = screen.bodyText(withId: EntryId.body),
            let havingTroubleCta = screen.bodyText(withId: EntryId.havingTroubleCta),
            let stillHavingTroubleCta = screen.bodyText(withId: EntryId.stillHavingTroubleCta),
            let firstDrawerHeading = screen.bodyText(withId: EntryId.firstDrawerHeading),
            let firstDrawerBody = screen.bodyText(withId: EntryId.firstDrawerBody),
            let drawerCta = screen.bodyText(withId: EntryId.drawerCta),
            let secondDrawerHeading = screen.bodyText(withId: EntryId.secondDrawerHeading),
            let secondDrawerInstructions = screen.bodyText(withId: EntryId.secondDrawerInstructions),
            let secondDrawerFollowUp = screen.bodyText(withId: EntryId.secondDrawerFollowUp),
            let verifyLaterCta = screen.bodyText(withId: EntryId.verifyLaterCta)
        else {
            return nil
        }
        self.title = title
        self.body = body
        self.verifyCta = verifyCta
        self.havingTroubleCta = havingTroubleCta
        self.stillHavingTroubleCta = stillHavingTroubleCta
        self.firstDrawerHeading = firstDrawerHeading
        self.firstDrawerBody = firstDrawerBody
        self.drawerCta = drawerCta
        self.secondDrawerHeading = secondDrawerHeading
        self.secondDrawerBody = secondDrawerInstructions + "\n\n" + secondDrawerFollowUp
        self.verifyLaterCta = verifyLaterCta
    }
}

protocol ManualEntryAmountsVerificationDataSource: AnyObject {
    var manifest: FinancialConnectionsSessionManifest { get }
    var analyticsClient: FinancialConnectionsAnalyticsClient { get }
    var content: ManualEntryAmountsVerificationContent { get }

    func verifyAmounts(_ amountsInCents: [Int]) -> Future<FinancialConnectionsMicrodepositUpdate>

    /// Checks whether the deposits failed to arrive, periodically, in the background.
    /// `onDeliveryFailure` is called on the main queue at most once.
    func startPollingForDeliveryFailure(
        onDeliveryFailure: @escaping (FinancialConnectionsMicrodepositUpdate) -> Void
    )
    func stopPollingForDeliveryFailure()
}

final class ManualEntryAmountsVerificationDataSourceImplementation: ManualEntryAmountsVerificationDataSource {

    // Matches the web implementation: check every 10 seconds for up to 10 minutes.
    static let pollInterval: TimeInterval = 10
    static let maxNumberOfPolls = 60

    let manifest: FinancialConnectionsSessionManifest
    let analyticsClient: FinancialConnectionsAnalyticsClient
    let content: ManualEntryAmountsVerificationContent

    private let apiClient: any FinancialConnectionsAPI
    private let clientSecret: String
    private let schedule: (_ delay: TimeInterval, _ block: @escaping () -> Void) -> Void
    // Incremented whenever polling starts or stops so that in-flight polls from an
    // earlier generation are ignored. Only accessed on the main queue.
    private var pollingGeneration = 0

    init(
        manifest: FinancialConnectionsSessionManifest,
        content: ManualEntryAmountsVerificationContent,
        apiClient: any FinancialConnectionsAPI,
        clientSecret: String,
        analyticsClient: FinancialConnectionsAnalyticsClient,
        schedule: @escaping (_ delay: TimeInterval, _ block: @escaping () -> Void) -> Void = { delay, block in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
        }
    ) {
        self.manifest = manifest
        self.content = content
        self.apiClient = apiClient
        self.clientSecret = clientSecret
        self.analyticsClient = analyticsClient
        self.schedule = schedule
    }

    func verifyAmounts(_ amountsInCents: [Int]) -> Future<FinancialConnectionsMicrodepositUpdate> {
        apiClient.verifyMicrodepositAmounts(clientSecret: clientSecret, amountsInCents: amountsInCents)
    }

    func startPollingForDeliveryFailure(
        onDeliveryFailure: @escaping (FinancialConnectionsMicrodepositUpdate) -> Void
    ) {
        pollingGeneration += 1
        poll(
            remainingPolls: Self.maxNumberOfPolls,
            generation: pollingGeneration,
            onDeliveryFailure: onDeliveryFailure
        )
    }

    func stopPollingForDeliveryFailure() {
        pollingGeneration += 1
    }

    private func poll(
        remainingPolls: Int,
        generation: Int,
        onDeliveryFailure: @escaping (FinancialConnectionsMicrodepositUpdate) -> Void
    ) {
        guard remainingPolls > 0, generation == pollingGeneration else {
            return
        }
        apiClient
            .fetchMicrodepositStatus(clientSecret: clientSecret)
            .observe(on: .main) { [weak self] result in
                guard let self, generation == self.pollingGeneration else { return }
                switch result {
                case .success(let update):
                    if update.text?.manualEntryFailedPane != nil {
                        self.stopPollingForDeliveryFailure()
                        onDeliveryFailure(update)
                        return
                    }
                case .failure(let error):
                    // A failed check doesn't block the customer from verifying, so keep checking.
                    self.analyticsClient.logExpectedError(
                        error,
                        errorName: "MicrodepositStatusPollingError",
                        pane: .manualEntryAmountsVerificationPane
                    )
                }
                self.schedule(Self.pollInterval) { [weak self] in
                    self?.poll(
                        remainingPolls: remainingPolls - 1,
                        generation: generation,
                        onDeliveryFailure: onDeliveryFailure
                    )
                }
            }
    }
}
