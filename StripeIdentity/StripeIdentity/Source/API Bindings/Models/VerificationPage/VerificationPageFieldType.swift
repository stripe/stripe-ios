//
//  VerificationPageFieldType.swift
//  StripeIdentity
//
//  Created by Mel Ludowise on 2/26/22.
//  Copyright © 2022 Stripe, Inc. All rights reserved.
//

import Foundation

extension StripeAPI {
    enum VerificationPageFieldType: String, Codable, Equatable, CaseIterable {
        case biometricConsent = "biometric_consent"
        case face = "face"
        case idDocumentBack = "id_document_back"
        case idDocumentFront = "id_document_front"
        case idNumber = "id_number"
        case dob = "dob"
        case name = "name"
        case address = "address"
        case phoneNumber = "phone_number"
        case phoneOtp = "phone_otp"
        /// An unknown requirement of a `VerificationPage`. `VerificationPageData` does not accept unknown requirements.
        case unparsable
    }
}

extension StripeAPI.VerificationPageFieldType {
    func supportsForceConfirm() -> Bool {
        return self == .idDocumentFront || self == .idDocumentBack
    }
}
