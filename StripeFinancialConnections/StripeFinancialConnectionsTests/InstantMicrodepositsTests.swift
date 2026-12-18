//
//  InstantMicrodepositsTests.swift
//  StripeFinancialConnectionsTests
//
//  Created by Mat Schmid on 2026-12-07.
//

import Foundation
@_spi(InternalOnlyAPI) @testable import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable @_spi(InternalOnlyAPI) import StripeFinancialConnections
import XCTest

enum FinancialConnectionsPaymentAccountResourceMock: String, MockData {
    typealias ResponseType = FinancialConnectionsPaymentAccountResource
    var bundle: Bundle { return Bundle(for: ClassForBundle.self) }

    case instantMicrodeposits = "FinancialConnectionsPaymentAccountResource_instant_microdeposits"
}

// Dummy class to determine this bundle
private class ClassForBundle {}

final class InstantMicrodepositsTests: XCTestCase {

    // MARK: - Decoding

    func testAttachResponseDecodesInstantMicrodepositContent() throws {
        // When
        let resource = try FinancialConnectionsPaymentAccountResourceMock.instantMicrodeposits.make()

        // Then
        XCTAssertEqual(resource.nextPane, .manualEntrySendingMicrodepositPane)
        XCTAssertEqual(resource.microdepositVerificationMethod, .amounts)
        let display = try XCTUnwrap(resource.display)
        XCTAssertEqual(display.manualEntrySendingMicrodepositPane?.screen.header?.title, "Sending deposits")
        XCTAssertEqual(display.manualEntrySendingMicrodepositPane?.screen.footer?.primaryCta?.label, "Continue")
        XCTAssertEqual(display.manualEntryAmountsVerificationPane?.screen.body?.entries.count, 10)
        XCTAssertEqual(display.manualEntryFailedPane?.screen.header?.title, "Verify your bank account later")
        XCTAssertNil(display.manualEntryFailedPane?.screen.footer?.primaryCta?.action)
        XCTAssertEqual(display.successPane?.caption, "Success")
    }

    func testNewPanesDecode() throws {
        let panes: [String: FinancialConnectionsSessionManifest.NextPane] = [
            "manual_entry_sending_microdeposit_pane": .manualEntrySendingMicrodepositPane,
            "manual_entry_amounts_verification_pane": .manualEntryAmountsVerificationPane,
            "manual_entry_success_pane": .manualEntrySuccessPane,
            "manual_entry_failed_pane": .manualEntryFailedPane,
            "manual_entry_success": .manualEntrySuccess,
            // Mobile shows troubleshooting in drawers instead of this pane.
            "manual_entry_having_trouble_pane": .unparsable,
        ]
        for (rawValue, expectedPane) in panes {
            // When
            let update = try makeUpdate(nextPane: rawValue)

            // Then
            XCTAssertEqual(update.manifest.nextPane, expectedPane, rawValue)
        }
    }

    // MARK: - Amounts pane content

    func testAmountsContentLooksUpEntriesById() throws {
        // Given
        let screen = try XCTUnwrap(amountsVerificationScreen())

        // When
        let content = try XCTUnwrap(ManualEntryAmountsVerificationContent(screen: screen))

        // Then
        XCTAssertEqual(content.title, "Verify your bank account")
        XCTAssertEqual(content.verifyCta, "Verify")
        XCTAssertEqual(content.body, "We sent 2 small deposits to your bank account ending in 6789. Confirm the amounts below.")
        XCTAssertEqual(content.havingTroubleCta, "Having trouble?")
        XCTAssertEqual(content.stillHavingTroubleCta, "Still having trouble?")
        XCTAssertEqual(content.drawerCta, "OK")
        XCTAssertEqual(content.verifyLaterCta, "Verify later")
        // ...and the second drawer combines the instructions and the follow-up.
        XCTAssertEqual(
            content.secondDrawerBody,
            "Wait 1–2 minutes for 2 deposits to appear in your bank account.\n\nIf you don't see the deposits, return to Example Business to finish up. You'll receive an email with instructions."
        )
    }

    func testAmountsContentDoesNotDependOnEntryOrder() throws {
        // Given
        let screen = try XCTUnwrap(amountsVerificationScreen())
        let reversedScreen = FinancialConnectionsGenericInfoScreen(
            id: screen.id,
            header: screen.header,
            body: FinancialConnectionsGenericInfoScreen.Body(entries: Array(try XCTUnwrap(screen.body).entries.reversed())),
            footer: screen.footer,
            options: screen.options
        )

        // When
        let content = try XCTUnwrap(ManualEntryAmountsVerificationContent(screen: reversedScreen))

        // Then
        XCTAssertEqual(content.havingTroubleCta, "Having trouble?")
        XCTAssertEqual(content.verifyLaterCta, "Verify later")
    }

    func testAmountsContentIsNilWhenAnEntryIsMissing() throws {
        // Given
        let screen = try XCTUnwrap(amountsVerificationScreen())
        let incompleteScreen = FinancialConnectionsGenericInfoScreen(
            id: screen.id,
            header: screen.header,
            body: FinancialConnectionsGenericInfoScreen.Body(
                entries: try XCTUnwrap(screen.body).entries.filter { entry in
                    guard case .text(let textEntry) = entry else { return true }
                    return textEntry.id != ManualEntryAmountsVerificationContent.EntryId.verifyLaterCta
                }
            ),
            footer: screen.footer,
            options: screen.options
        )

        // When
        let content = ManualEntryAmountsVerificationContent(screen: incompleteScreen)

        // Then
        XCTAssertNil(content)
    }

    // MARK: - Failed pane

    func testFailedPaneReadsFailureType() throws {
        // Given
        let resource = try FinancialConnectionsPaymentAccountResourceMock.instantMicrodeposits.make()
        let failedPane = try XCTUnwrap(resource.display?.manualEntryFailedPane)

        // When
        let viewController = ManualEntryMicrodepositInfoViewController(
            pane: .manualEntryFailedPane,
            screen: failedPane.screen,
            appearance: .stripe,
            analyticsClient: makeAnalyticsClient()
        )

        // Then
        XCTAssertEqual(viewController.failureType, .deferredVerification)
    }

    // MARK: - Verification outcomes

    func testVerificationOutcomeForInvalidAttempt() throws {
        // Given
        let update = try makeUpdate(
            nextPane: "manual_entry_amounts_verification_pane",
            text: [
                "manual_entry_failed_verification_attempt": [
                    "error_message": "Invalid amounts. 2 verification attempts remaining.",
                ],
            ]
        )

        // When
        let outcome = update.verificationOutcome

        // Then
        guard case .invalidAttempt(let errorMessage) = outcome else {
            return XCTFail("Unexpected outcome: \(outcome)")
        }
        XCTAssertEqual(errorMessage, "Invalid amounts. 2 verification attempts remaining.")
    }

    func testVerificationOutcomeForExhaustedAttempts() throws {
        // Given
        let update = try makeUpdate(
            nextPane: "manual_entry_failed_pane",
            text: [
                "manual_entry_failed_pane": makeFailedPaneJSON(failureType: "verification_failure", action: "manual_entry"),
            ]
        )

        // When
        let outcome = update.verificationOutcome

        // Then
        guard case .failed(let failedPane) = outcome else {
            return XCTFail("Unexpected outcome: \(outcome)")
        }
        XCTAssertEqual(failedPane.screen.footer?.primaryCta?.action, "manual_entry")
        XCTAssertEqual(
            failedPane.screen.bodyText(withId: ManualEntryMicrodepositInfoViewController.FailureType.bodyEntryId),
            "verification_failure"
        )
    }

    func testVerificationOutcomeForSuccess() throws {
        // Given
        let update = try makeUpdate(
            nextPane: "manual_entry_success_pane",
            text: [
                "success_pane": [
                    "caption": "Success",
                    "sub_caption": "Your bank account was verified.",
                ],
            ]
        )

        // When
        let outcome = update.verificationOutcome

        // Then
        guard case .verified(let successPane, let nextPane) = outcome else {
            return XCTFail("Unexpected outcome: \(outcome)")
        }
        XCTAssertEqual(successPane?.caption, "Success")
        XCTAssertEqual(successPane?.subCaption, "Your bank account was verified.")
        XCTAssertEqual(nextPane, .manualEntrySuccessPane)
    }

    func testVerificationOutcomeForUnrecognizedResponse() throws {
        // Given
        let update = try makeUpdate(nextPane: "success")

        // When
        let outcome = update.verificationOutcome

        // Then
        guard case .unrecognized(let nextPane) = outcome else {
            return XCTFail("Unexpected outcome: \(outcome)")
        }
        XCTAssertEqual(nextPane, .success)
    }

    // MARK: - Amount formatting

    func testTypingDigitsAppendsUpToTwoDigits() {
        XCTAssertEqual(typeAtEnd("3", into: ""), "3")
        XCTAssertEqual(typeAtEnd("2", into: "3"), "32")
        XCTAssertEqual(typeAtEnd("1", into: "32"), "32")
        XCTAssertEqual(typeAtEnd("a", into: ""), "")
    }

    func testDeletingRemovesTheLastDigit() {
        XCTAssertEqual(deleteBackwardAtEnd(in: "32"), "3")
        XCTAssertEqual(deleteBackwardAtEnd(in: "3"), "")
        XCTAssertEqual(deleteBackwardAtEnd(in: ""), "")
    }

    func testPastingAFullAmountUsesItsCents() {
        XCTAssertEqual(typeAtEnd("$0.32", into: "4"), "32")
        XCTAssertEqual(typeAtEnd("0.05", into: ""), "05")
        XCTAssertEqual(typeAtEnd("45", into: ""), "45")
    }

    func testPastingAnAmountWithADecimalCommaUsesItsCents() {
        XCTAssertEqual(typeAtEnd("0,32", into: ""), "32")
        XCTAssertEqual(typeAtEnd("$0,32", into: "4"), "32")
    }

    func testReplacingTheSelectionUsesTheNewDigits() {
        // Given "$0.11" with everything selected
        let allText = NSRange(location: 0, length: 5)

        // When the customer pastes or types over the selection
        // Then the selected digits are replaced
        XCTAssertEqual(edit("11", replacing: allText, with: "32"), "32")
        XCTAssertEqual(edit("11", replacing: allText, with: "3"), "3")
        // ...and selecting only the cents digits works the same way
        XCTAssertEqual(edit("11", replacing: NSRange(location: 3, length: 2), with: "32"), "32")
        // ...and replacing one digit keeps the other
        XCTAssertEqual(edit("11", replacing: NSRange(location: 3, length: 1), with: "4"), "41")
    }

    func testDeletingTheSelectionRemovesTheSelectedDigits() {
        XCTAssertEqual(edit("11", replacing: NSRange(location: 0, length: 5), with: ""), "")
        XCTAssertEqual(edit("32", replacing: NSRange(location: 3, length: 1), with: ""), "2")
    }

    func testEditingThePrefixDoesNotChangeTheDigits() {
        // Deleting the "." in "$0.32"
        XCTAssertEqual(edit("32", replacing: NSRange(location: 2, length: 1), with: ""), "32")
        // Typing before the digits of a full field
        XCTAssertEqual(edit("32", replacing: NSRange(location: 3, length: 0), with: "1"), "32")
    }

    func testDisplayTextKeepsTheFixedPrefix() {
        XCTAssertEqual(ManualEntryAmountsFormatter.displayText(forCentsDigits: ""), "")
        XCTAssertEqual(ManualEntryAmountsFormatter.displayText(forCentsDigits: "3"), "$0.3")
        XCTAssertEqual(ManualEntryAmountsFormatter.centsDigits(fromDisplayText: "$0.32"), "32")
        XCTAssertEqual(ManualEntryAmountsFormatter.centsDigits(fromDisplayText: ""), "")
    }

    func testAmountInCentsRequiresBothDigits() {
        XCTAssertNil(ManualEntryAmountsFormatter.amountInCents(fromCentsDigits: ""))
        XCTAssertNil(ManualEntryAmountsFormatter.amountInCents(fromCentsDigits: "3"))
        XCTAssertEqual(ManualEntryAmountsFormatter.amountInCents(fromCentsDigits: "32"), 32)
        XCTAssertEqual(ManualEntryAmountsFormatter.amountInCents(fromCentsDigits: "05"), 5)
    }

    // MARK: - Delivery status polling

    func testPollingStopsWhenTheDepositsFailToArrive() throws {
        // Given
        let delivered = try makeUpdate(nextPane: "manual_entry_amounts_verification_pane")
        let failed = try makeUpdate(
            nextPane: "manual_entry_failed_pane",
            text: ["manual_entry_failed_pane": makeFailedPaneJSON(failureType: "sending_failure", action: nil)]
        )
        let apiClient = MicrodepositStatusAPIClient(results: [.success(delivered), .success(failed), .success(delivered)])
        let dataSource = try makeDataSource(apiClient: apiClient, schedule: { _, block in block() })
        let didFail = expectation(description: "delivery failure reported")

        // When
        var reportedUpdate: FinancialConnectionsMicrodepositUpdate?
        dataSource.startPollingForDeliveryFailure { update in
            reportedUpdate = update
            didFail.fulfill()
        }
        wait(for: [didFail], timeout: 5)
        drainMainQueue()

        // Then
        XCTAssertEqual(apiClient.statusCallCount, 2)
        XCTAssertEqual(reportedUpdate?.manifest.nextPane, .manualEntryFailedPane)
    }

    func testPollingContinuesThroughErrorsAndStopsAfterTheMaxNumberOfPolls() throws {
        // Given
        let delivered = try makeUpdate(nextPane: "manual_entry_amounts_verification_pane")
        let apiClient = MicrodepositStatusAPIClient(
            results: [.failure(NSError(domain: "test", code: 0))],
            fallbackResult: .success(delivered)
        )
        let maxNumberOfPolls = ManualEntryAmountsVerificationDataSourceImplementation.maxNumberOfPolls
        let reachedLastPoll = expectation(description: "scheduled after the last poll")
        var scheduleCount = 0
        var scheduledDelays: Set<TimeInterval> = []
        let dataSource = try makeDataSource(apiClient: apiClient, schedule: { delay, block in
            scheduleCount += 1
            scheduledDelays.insert(delay)
            if scheduleCount == maxNumberOfPolls {
                reachedLastPoll.fulfill()
            }
            block()
        })

        // When
        dataSource.startPollingForDeliveryFailure { _ in
            XCTFail("The deposits didn't fail.")
        }
        wait(for: [reachedLastPoll], timeout: 10)
        drainMainQueue()

        // Then
        XCTAssertEqual(apiClient.statusCallCount, maxNumberOfPolls)
        XCTAssertEqual(scheduledDelays, [ManualEntryAmountsVerificationDataSourceImplementation.pollInterval])
    }

    func testPollingStopsWhenStopped() throws {
        // Given
        let delivered = try makeUpdate(nextPane: "manual_entry_amounts_verification_pane")
        let apiClient = MicrodepositStatusAPIClient(results: [], fallbackResult: .success(delivered))
        var scheduledBlock: (() -> Void)?
        let scheduled = expectation(description: "next poll scheduled")
        let dataSource = try makeDataSource(apiClient: apiClient, schedule: { _, block in
            scheduledBlock = block
            scheduled.fulfill()
        })
        dataSource.startPollingForDeliveryFailure { _ in }
        wait(for: [scheduled], timeout: 5)

        // When
        dataSource.stopPollingForDeliveryFailure()
        scheduledBlock?()
        drainMainQueue()

        // Then
        XCTAssertEqual(apiClient.statusCallCount, 1)
    }

    // MARK: - Host result

    func testBankAccountIsInstantlyVerifiedOnlyAfterVerifyingMicrodeposits() throws {
        // Given
        let manifest = try makeUpdate(nextPane: "success", manualEntryUsesMicrodeposits: true).manifest
        let result = HostControllerResult.completed(.financialConnections(try makeSessionWithBankAccount()))

        // When
        let unverifiedResult = result.updateWith(manifest)
        let verifiedResult = result.updateWith(manifest, microdepositsVerified: true)

        // Then
        XCTAssertEqual(try instantlyVerified(unverifiedResult), false)
        XCTAssertEqual(try instantlyVerified(verifiedResult), true)
    }

    // MARK: - Helpers

    /// Returns the cents digits after replacing `range` of the displayed text of a field that contains `digits`.
    private func edit(_ digits: String, replacing range: NSRange, with string: String) -> String {
        ManualEntryAmountsFormatter.updatedCentsDigits(currentDigits: digits, range: range, replacementString: string)
    }

    private func typeAtEnd(_ string: String, into digits: String) -> String {
        let length = ManualEntryAmountsFormatter.displayText(forCentsDigits: digits).utf16.count
        return edit(digits, replacing: NSRange(location: length, length: 0), with: string)
    }

    private func deleteBackwardAtEnd(in digits: String) -> String {
        let length = ManualEntryAmountsFormatter.displayText(forCentsDigits: digits).utf16.count
        return edit(digits, replacing: NSRange(location: max(length - 1, 0), length: min(length, 1)), with: "")
    }

    private func amountsVerificationScreen() throws -> FinancialConnectionsGenericInfoScreen? {
        try FinancialConnectionsPaymentAccountResourceMock.instantMicrodeposits.make()
            .display?.manualEntryAmountsVerificationPane?.screen
    }

    private func makeAnalyticsClient() -> FinancialConnectionsAnalyticsClient {
        FinancialConnectionsAnalyticsClient(analyticsClient: MockAnalyticsClientV2())
    }

    private func makeDataSource(
        apiClient: FinancialConnectionsAPI,
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void
    ) throws -> ManualEntryAmountsVerificationDataSourceImplementation {
        let screen = try XCTUnwrap(amountsVerificationScreen())
        return ManualEntryAmountsVerificationDataSourceImplementation(
            manifest: try makeUpdate(nextPane: "manual_entry_amounts_verification_pane").manifest,
            content: try XCTUnwrap(ManualEntryAmountsVerificationContent(screen: screen)),
            apiClient: apiClient,
            clientSecret: "las_client_secret_123",
            analyticsClient: makeAnalyticsClient(),
            schedule: schedule
        )
    }

    /// Lets pending `Future` callbacks, which are delivered asynchronously on the main queue, run.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
    }

    private func makeFailedPaneJSON(failureType: String, action: String?) -> [String: Any] {
        return [
            "screen": [
                "id": "manual_entry_failed_content",
                "header": ["title": "We couldn't verify this account"],
                "body": [
                    "entries": [
                        ["type": "text", "id": "manual_entry_failed_body", "text": "Connect a different bank account to continue."],
                        ["type": "text", "id": "manual_entry_failed_failure_type", "text": failureType],
                    ],
                ],
                "footer": [
                    "primary_cta": ["id": "try_again", "label": "Connect another account", "action": action.map { $0 as Any } ?? NSNull()],
                ],
            ],
        ]
    }

    private func makeUpdate(
        nextPane: String,
        manualEntryUsesMicrodeposits: Bool = false,
        text: [String: Any]? = nil
    ) throws -> FinancialConnectionsMicrodepositUpdate {
        var payload: [String: Any] = [
            "manifest": [
                "allow_manual_entry": true,
                "consent_required": false,
                "custom_manual_entry_handling": false,
                "disable_link_more_accounts": false,
                "id": "las_123",
                "instant_verification_disabled": false,
                "institution_search_disabled": false,
                "livemode": false,
                "manual_entry_mode": "automatic",
                "manual_entry_uses_microdeposits": manualEntryUsesMicrodeposits,
                "next_pane": nextPane,
                "permissions": [],
                "product": "bank_account",
                "single_account": false,
            ],
            "visual": [:],
        ]
        payload["text"] = text
        return try decode(payload)
    }

    private func makeSessionWithBankAccount() throws -> StripeAPI.FinancialConnectionsSession {
        try decode([
            "id": "fcsess_123",
            "client_secret": "las_client_secret_123",
            "livemode": false,
            "accounts": ["data": [], "has_more": false],
            "payment_account": [
                "id": "ba_123",
                "bank_name": "Test Bank",
                "last4": "6789",
                "routing_number": "110000000",
            ],
        ])
    }

    private func instantlyVerified(_ result: HostControllerResult) throws -> Bool {
        guard
            case .completed(.financialConnections(let session)) = result,
            case .bankAccount(let bankAccount) = session.paymentAccount
        else {
            throw NSError(domain: "InstantMicrodepositsTests", code: 0)
        }
        return bankAccount.instantlyVerified
    }

    private func decode<T: Decodable>(_ payload: [String: Any]) throws -> T {
        let response = HTTPURLResponse(
            url: URL(string: "https://api.stripe.com/v1/link_account_sessions/verify_microdeposit")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["request-id": "req_123"]
        )
        let result: Result<T, Error> = STPAPIClient.decodeResponse(
            data: try JSONSerialization.data(withJSONObject: payload),
            error: nil,
            response: response
        )
        return try result.get()
    }
}

private final class MicrodepositStatusAPIClient: EmptyFinancialConnectionsAPIClient {
    private var results: [Result<FinancialConnectionsMicrodepositUpdate, Error>]
    private let fallbackResult: Result<FinancialConnectionsMicrodepositUpdate, Error>?
    private(set) var statusCallCount = 0

    init(
        results: [Result<FinancialConnectionsMicrodepositUpdate, Error>],
        fallbackResult: Result<FinancialConnectionsMicrodepositUpdate, Error>? = nil
    ) {
        self.results = results
        self.fallbackResult = fallbackResult
    }

    override func fetchMicrodepositStatus(clientSecret: String) -> Future<FinancialConnectionsMicrodepositUpdate> {
        statusCallCount += 1
        guard let result = results.isEmpty ? fallbackResult : results.removeFirst() else {
            XCTFail("Unexpected microdeposit status request.")
            return Promise<FinancialConnectionsMicrodepositUpdate>()
        }
        switch result {
        case .success(let update):
            return Promise(value: update)
        case .failure(let error):
            return Promise(error: error)
        }
    }
}
