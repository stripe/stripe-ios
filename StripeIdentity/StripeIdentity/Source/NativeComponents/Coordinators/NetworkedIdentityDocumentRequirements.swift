//
//  NetworkedIdentityDocumentRequirements.swift
//  StripeIdentity
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

struct NetworkedIdentityDocumentRequirements: Equatable {
    let allowedDocumentTypes: [NetworkedIdentityDocumentType]
    let requiresLiveCapture: Bool

    func allows(
        _ document: NetworkedIdentityDocument,
        at currentTime: TimeInterval
    ) -> Bool {
        document.documentType != .unparsable
            && allowedDocumentTypes.contains(document.documentType)
            && (!requiresLiveCapture || document.liveCaptured == true)
            && document.expirationDate.map { TimeInterval($0) > currentTime } != false
    }
}

// In an extension to keep the memberwise initializer
extension NetworkedIdentityDocumentRequirements {
    init(verificationPage: StripeAPI.VerificationPage) {
        allowedDocumentTypes = verificationPage.documentSelect.idDocumentTypeAllowlistKeys
            .compactMap(NetworkedIdentityDocumentType.init(rawValue:))
        requiresLiveCapture = verificationPage.documentCapture.requireLiveCapture
    }
}
