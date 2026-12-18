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
            failedPane.screen.bodyText(withId: "manual_entry_failed_failure_type"),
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
