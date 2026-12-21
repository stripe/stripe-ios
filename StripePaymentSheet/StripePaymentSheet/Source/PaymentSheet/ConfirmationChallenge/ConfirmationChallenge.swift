//
//  ConfirmationChallenge.swift
//  StripePaymentSheet
//
//  Created by Joyce Qin on 10/29/25.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripePayments

actor ConfirmationChallenge {
    private var passiveCaptchaChallenge: PassiveCaptchaChallenge?
    private var attestationChallenge: AttestationChallenge?

    private var timeout: TimeInterval = 6 // same as web

    func setTimeout(timeout: TimeInterval) {
        self.timeout = timeout
    }

    typealias ChallengeTokens = (hcaptchaToken: String?, assertion: StripeAttest.Assertion?)

    public init(elementsSession: STPElementsSession, stripeAttest: StripeAttest) {
        self.init(elementsSession: elementsSession, stripeAttest: stripeAttest, hcaptchaFactory: PassiveHCaptchaFactory())
    }

    init(elementsSession: STPElementsSession, stripeAttest: StripeAttest, hcaptchaFactory: HCaptchaFactory) {
        if let passiveCaptchaData = elementsSession.passiveCaptchaData {
            self.passiveCaptchaChallenge = PassiveCaptchaChallenge(passiveCaptchaData: passiveCaptchaData, hcaptchaFactory: hcaptchaFactory)
        }
        if elementsSession.shouldAttestOnConfirmation {
            self.attestationChallenge = AttestationChallenge(stripeAttest: stripeAttest, canSyncState: elementsSession.linkSettings?.attestationStateSyncEnabled ?? false)
        }
    }

    public func makeRadarOptions(for paymentMethodType: STPPaymentMethodType) async -> STPRadarOptions? {
        // for card testing prevention, we only care to create and attach radar options for card payment methods
        // Link in payment method mode has no means of distinguishing if it's a card or otherwise, so we always include it to be safe
        guard paymentMethodType == .card || paymentMethodType == .link else {
            return nil
        }
        let (hcaptchaToken, assertion) = await fetchTokensWithTimeout()
        return STPRadarOptions(hcaptchaToken: hcaptchaToken, assertion: assertion)
    }

    func fetchTokensWithTimeout() async -> ChallengeTokens {
        let startTime = Date()
        let getPassiveCaptchaToken: () async throws -> PassiveCaptchaChallenge.ConsumedToken? = {
            guard let passiveCaptchaChallenge = self.passiveCaptchaChallenge else {
                return nil
            }
            return try await passiveCaptchaChallenge.consumeToken()
        }

        let getAttestationAssertion: () async throws -> StripeAttest.Assertion? = {
            guard let attestationChallenge = self.attestationChallenge else {
                return nil
            }
            return await attestationChallenge.fetchAssertion()
        }

        let (hcaptchaTokenResult, assertionResult) = await withTimeout(timeout, getPassiveCaptchaToken, getAttestationAssertion)
        if let passiveCaptchaChallenge {
            switch hcaptchaTokenResult {
            case .success(let consumedToken):
                STPAnalyticsClient.sharedClient.logPassiveCaptchaAttach(siteKey: passiveCaptchaChallenge.passiveCaptchaData.siteKey, isReady: consumedToken?.wasReady ?? false, duration: Date().timeIntervalSince(startTime))
            case .failure(let error):
                if error is TimeoutError {
                    STPAnalyticsClient.sharedClient.logPassiveCaptchaError(error: error, siteKey: passiveCaptchaChallenge.passiveCaptchaData.siteKey, duration: Date().timeIntervalSince(startTime))
                }
            }
        }
        if case .failure(let error) = assertionResult, error is TimeoutError {
            STPAnalyticsClient.sharedClient.logAttestationConfirmationError(error: error, duration: Date().timeIntervalSince(startTime))
        }
        let hcaptchaToken: String? = try? hcaptchaTokenResult.get()?.value
        let assertion: StripeAttest.Assertion? = try? assertionResult.get()
        return (hcaptchaToken: hcaptchaToken, assertion: assertion)
    }

    // TODO: Temporary solution for promotion codes. Captcha for promotion codes will be reworked before launch (for
    // example, to share confirmation's token or to prefetch its own), so this is deliberately minimal.
    /// Mints a passive captcha token on demand, without consuming the token prefetched for confirmation.
    /// - Returns: The token, or `nil` if the session has no passive captcha or the challenge fails or times out.
    func mintPassiveCaptchaToken() async -> String? {
        guard let passiveCaptchaData = passiveCaptchaChallenge?.passiveCaptchaData else {
            return nil
        }
        let challenge = PassiveCaptchaChallenge(passiveCaptchaData: passiveCaptchaData)
        return try? await withTimeout(timeout) { try await challenge.consumeToken() }.get().value
    }

    // must be called after completing the signed request
    public func complete() async {
        await attestationChallenge?.complete()
    }

}
