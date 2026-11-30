//
//  CryptoOnrampCoordinator+Authorization.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 11/30/26.
//

@_spi(CryptoOnrampAlpha)
import StripeCryptoOnramp
import UIKit

extension CryptoOnrampCoordinator {

    /// Authorizes the backend-created Link auth intent, then exchanges its flow token for a session after consent.
    @MainActor
    func authorize(email: String, livemode: Bool, from viewController: UIViewController) async throws -> AuthorizationResult {
        let intent = try await APIClient.shared.createAuthIntent(email: email, livemode: livemode)

        let result = try await authorize(linkAuthIntentId: intent.authIntentId, from: viewController)

        if case let .consented(cryptoCustomerId) = result {
            try await APIClient.shared.completeAuthIntent(flowToken: intent.flowToken, cryptoCustomerId: cryptoCustomerId, email: email, livemode: livemode)
        }

        return result
    }
}
