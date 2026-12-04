//
//  CustomerInformationResponse.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 8/19/25.
//

import Foundation

struct CustomerInformationResponse: Decodable {

    enum VerificationStatus: String {
        case notAvailable = "not_available"
        case notStarted = "not_started"
        case pending
        case rejected
        case verified
        case unknown

        var isPendingOrVerified: Bool {
            self == .pending || self == .verified
        }
    }

    struct KYCTier: Decodable {
        enum VerificationErrorCode: String {
            case personVerificationFailed = "person_verification_failed"
            case addressValidationFailed = "address_validation_failed"
            case idDocumentVerificationFailed = "id_document_verification_failed"
            case maxVerificationAttemptsReached = "user_has_reached_max_verification_attempts"
            case unknown
        }

        let tier: String
        private let status: String
        private let errors: [String]?

        var verificationStatus: VerificationStatus {
            VerificationStatus(rawValue: status) ?? .unknown
        }

        var verificationErrors: [VerificationErrorCode]? {
            errors?.map { VerificationErrorCode(rawValue: $0) ?? .unknown }
        }

        var hasReachedAttemptLimit: Bool {
            verificationErrors?.contains(.maxVerificationAttemptsReached) == true
        }

        // MARK: - Decodable

        private enum CodingKeys: String, CodingKey {
            case tier
            case status = "verificationStatus"
            case errors = "verificationErrors"
        }
    }

    struct Verification: Decodable {
        let errors: [String]
        let name: String

        /// The status string returned by the backend, including values unknown to `VerificationStatus`.
        private let status: String

        var verificationStatus: VerificationStatus {
            VerificationStatus(rawValue: status) ?? .unknown
        }
    }

    let id: String
    let object: String
    let providedFields: [String]
    let kycRegion: String?
    let kycTiers: [KYCTier]
    let verifications: [Verification]
}

extension CustomerInformationResponse.KYCTier: CustomStringConvertible {

    // MARK: - CustomStringConvertible

    var description: String {
        formattedVerification(name: tier, status: status, errors: errors ?? [])
    }
}

extension CustomerInformationResponse.Verification: CustomStringConvertible {

    // MARK: - CustomStringConvertible

    var description: String {
        formattedVerification(name: name, status: status, errors: errors)
    }
}

private func formattedVerification(name: String, status: String, errors: [String]) -> String {
    let row = "- \(name): \(status)"
    let errors = errors.joined(separator: ", ")
    return errors.isEmpty ? row : "\(row) [errors: \(errors)]"
}

extension CustomerInformationResponse: CustomStringConvertible {

    // MARK: - CustomStringConvertible

    var description: String {
        let providedFields = providedFields
            .map { "- \($0)" }
            .joined(separator: "\n")
        let verifications = verifications
            .map(\.description)
            .joined(separator: "\n")
        let kycTiers = kycTiers
            .map(\.description)
            .joined(separator: "\n")

        return """
        id: \(id)
        object: \(object)
        kycRegion: \(kycRegion ?? "none")
        providedFields:
        \(providedFields)
        verifications:
        \(verifications)
        kycTiers:
        \(kycTiers)
        """
    }
}

extension CustomerInformationResponse {
    var kycResidence: KYCResidence? {
        guard let kycRegion else {
            return nil
        }

        return KYCResidence(rawValue: kycRegion.uppercased())
    }

    var hasSubmittedIdentifiers: Bool {
        providedFields.contains("identifiers")
    }

    var hasAcceptedUserAttestation: Bool {
        providedFields.contains("attestation")
    }

    /// The highest tier the customer has attempted, including pending and rejected verifications.
    var kycLevel: KYCLevel {
        highestKYCLevel { $0.isPendingOrVerified || $0 == .rejected } ?? .none
    }

    /// The next tier that needs input from the customer during onboarding or after a purchase requires more verification.
    func nextKYCLevelToCollect(for requiredLevel: KYCLevel, livemode: Bool) -> KYCLevel? {
        if kycRegion == nil && kycLevel == .none {
            // Submitting an address establishes the customer's region and available tiers.
            return requiredLevel == .level0 ? .level0 : .level1
        }

        if kycResidence == .europeanUnion {
            switch tier(for: .level2)?.verificationStatus {
            case nil, .notStarted: return .level1
            case .pending:
                // EU L2 goes pending after personal details alone. Only skip the upload once documents are on file.
                return requiredLevel == .level2 && !hasSubmittedEUDocuments ? .level2 : nil
            case .rejected:
                guard requiredLevel == .level2 else { return nil }

            case .notAvailable, .verified, .unknown: return nil
            }
        }

        let submitted = highestKYCLevel(where: \.isPendingOrVerified) ?? .none
        if submitted == .level2 || submitted == requiredLevel || (requiredLevel == .level0 && submitted.includesLevel0) {
            return nil
        }

        var level = requiredLevel
        if requiredLevel.includesLevel1,
           let personal = tier(for: .level1), personal.verificationStatus == .rejected, personal.hasReachedAttemptLimit {
            // Eligible live US customers can submit documents after exhausting L1 person verification attempts.
            // See https://docs.stripe.com/crypto/onramp/kyc-integration-guide#l2-fallback
            let errors = personal.verificationErrors ?? []
            let documentStatus = tier(for: .level2)?.verificationStatus
            guard livemode, kycResidence == .unitedStates,
                  errors.contains(.personVerificationFailed), !errors.contains(.addressValidationFailed),
                  documentStatus == .notStarted || documentStatus == .rejected else {
                return nil
            }

            level = .level2
        } else if level == .level2 && !kycLevel.includesLevel1 {
            level = .level1
        }

        let tier = tier(for: level)
        if tier?.verificationStatus == .notAvailable || tier?.hasReachedAttemptLimit == true {
            return nil
        }

        if level == .level2, tier?.verificationStatus == .rejected,
           tier?.verificationErrors?.contains(.idDocumentVerificationFailed) != true {
            return nil
        }

        return level
    }

    private var hasSubmittedEUDocuments: Bool {
        if providedFields.contains("id_document") && providedFields.contains("selfie") {
            return true
        }

        return verifications.contains {
            $0.name == "id_document_verified" && $0.verificationStatus.isPendingOrVerified
        }
    }

    private func tier(for level: KYCLevel) -> KYCTier? {
        kycTiers.first { $0.tier == level.rawValue }
    }

    private func highestKYCLevel(where matchesStatus: (VerificationStatus) -> Bool) -> KYCLevel? {
        KYCLevel.allCases.reversed().first { level in
            guard level != .none, let tier = tier(for: level) else { return false }

            return matchesStatus(tier.verificationStatus)
        }
    }
}
