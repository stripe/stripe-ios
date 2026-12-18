//
//  EmptyFinancialConnectionsAPIClient.swift
//  StripeFinancialConnectionsTests
//
//  Created by Krisjanis Gaidis on 1/20/23.
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore
@_spi(InternalOnlyAPI) import StripeCoreTestUtils
@testable import StripeFinancialConnections

class EmptyFinancialConnectionsAPIClient: FinancialConnectionsAPI {
    var backingAPIClient: STPAPIClient = .shared
    var isLinkWithStripe: Bool = false
    var hasRequestedDataPermissions: Bool = false
    var consumerPublishableKey: String?
    var consumerSession: StripeFinancialConnections.ConsumerSessionData?
    var authenticatedLinkBrand: LinkBrand?

    func completeAssertion(
        possibleError: Error?,
        api: FinancialConnectionsAPIClientLogger.API,
        pane: FinancialConnectionsSessionManifest.NextPane
    ) -> Error? {
        return nil
    }

    func fetchFinancialConnectionsAccounts(clientSecret: String, startingAfterAccountId: String?) -> Promise<
        StripeAPI.FinancialConnectionsSession.AccountList
    > {
        return Promise<StripeAPI.FinancialConnectionsSession.AccountList>()
    }

    func fetchFinancialConnectionsSession(clientSecret: String) -> Promise<StripeAPI.FinancialConnectionsSession> {
        return Promise<StripeAPI.FinancialConnectionsSession>()
    }

    func synchronize(
        clientSecret: String,
        returnURL: String?,
        initialSynchronize: Bool,
        preCollectedConsent: FinancialConnectionsPreCollectedConsent?
    ) -> Future<FinancialConnectionsSynchronize> {
        return Promise<FinancialConnectionsSynchronize>()
    }

    func markConsentAcquired(clientSecret: String) -> Promise<FinancialConnectionsSessionManifest> {
        return Promise<FinancialConnectionsSessionManifest>()
    }

    func fetchFeaturedInstitutions(clientSecret: String) -> Promise<FinancialConnectionsInstitutionList> {
        return Promise<FinancialConnectionsInstitutionList>()
    }

    func fetchInstitutions(clientSecret: String, query: String) -> Future<FinancialConnectionsInstitutionSearchResultResource> {
        return Promise<FinancialConnectionsInstitutionSearchResultResource>()
    }

    func createAuthSession(clientSecret: String, institutionId: String) -> Promise<FinancialConnectionsAuthSession> {
        return Promise<FinancialConnectionsAuthSession>()
    }

    func selectInstitution(clientSecret: String, institutionId: String) -> Promise<FinancialConnectionsSelectInstitution> {
        return Promise<FinancialConnectionsSelectInstitution>()
    }

    func repairAuthSession(clientSecret: String, coreAuthorization: String) -> Promise<FinancialConnectionsRepairSession> {
        return Promise<FinancialConnectionsRepairSession>()
    }

    func cancelAuthSession(clientSecret: String, authSessionId: String) -> Promise<FinancialConnectionsAuthSession> {
        return Promise<FinancialConnectionsAuthSession>()
    }

    func retrieveAuthSession(
        clientSecret: String,
        authSessionId: String
    ) -> Future<FinancialConnectionsAuthSession> {
        return Promise<FinancialConnectionsAuthSession>()
    }

    func retrieveAuthSessionPolling(clientSecret: String, authSessionId: String) -> Future<FinancialConnectionsAuthSession> {
        return Promise<FinancialConnectionsAuthSession>()
    }

    func fetchAuthSessionOAuthResults(clientSecret: String, authSessionId: String) -> Future<
        FinancialConnectionsMixedOAuthParams
    > {
        return Promise<FinancialConnectionsMixedOAuthParams>()
    }

    func authorizeAuthSession(clientSecret: String, authSessionId: String, publicToken: String?) -> Promise<
        FinancialConnectionsAuthSession
    > {
        return Promise<FinancialConnectionsAuthSession>()
    }

    func fetchAuthSessionAccounts(
        clientSecret: String,
        authSessionId: String,
        initialPollDelay: TimeInterval
    ) -> Future<FinancialConnectionsAuthSessionAccounts> {
        return Promise<FinancialConnectionsAuthSessionAccounts>()
    }

    func selectAuthSessionAccounts(clientSecret: String, authSessionId: String, selectedAccountIds: [String])
        -> Promise<FinancialConnectionsAuthSessionAccounts>
    {
        return Promise<FinancialConnectionsAuthSessionAccounts>()
    }

    func markLinkingMoreAccounts(clientSecret: String) -> Promise<FinancialConnectionsSessionManifest> {
        return Promise<FinancialConnectionsSessionManifest>()
    }

    func completeFinancialConnectionsSession(
        clientSecret: String,
        terminalError: String?
    ) -> Future<StripeAPI.FinancialConnectionsSession> {
        return Promise<StripeAPI.FinancialConnectionsSession>()
    }

    func fetchMicrodepositStatus(clientSecret: String) -> Future<FinancialConnectionsMicrodepositUpdate> {
        return Promise<FinancialConnectionsMicrodepositUpdate>()
    }

    func verifyMicrodepositAmounts(
        clientSecret: String,
        amountsInCents: [Int]
    ) -> Future<FinancialConnectionsMicrodepositUpdate> {
        return Promise<FinancialConnectionsMicrodepositUpdate>()
    }

    func detachPaymentAccount(clientSecret: String) -> Future<FinancialConnectionsMicrodepositUpdate> {
        return Promise<FinancialConnectionsMicrodepositUpdate>()
    }

    func attachBankAccountToLinkAccountSession(
        clientSecret: String,
        accountNumber: String,
        routingNumber: String,
        consumerSessionClientSecret: String?
    ) -> Future<FinancialConnectionsPaymentAccountResource> {
        return Promise<FinancialConnectionsPaymentAccountResource>()
    }

    func attachLinkedAccountIdToLinkAccountSession(
        clientSecret: String,
        linkedAccountId: String,
        consumerSessionClientSecret: String?
    ) -> Future<FinancialConnectionsPaymentAccountResource> {
        return Promise<FinancialConnectionsPaymentAccountResource>()
    }

    func recordAuthSessionEvent(
        clientSecret: String,
        authSessionId: String,
        eventNamespace: String,
        eventName: String
    ) -> Future<EmptyResponse> {
        return Promise<EmptyResponse>()
    }

    func saveAccountsToNetworkAndLink(
        shouldPollAccounts: Bool,
        selectedAccounts: [FinancialConnectionsPartnerAccount]?,
        emailAddress: String?,
        phoneNumber: String?,
        country: String?,
        consumerSessionClientSecret: String?,
        clientSecret: String,
        isRelink: Bool
    ) -> Future<(
        manifest: FinancialConnectionsSessionManifest,
        customSuccessPaneMessage: String?
    )> {
        return Promise<(
            manifest: FinancialConnectionsSessionManifest,
            customSuccessPaneMessage: String?
        )>()
    }

    func disableNetworking(
        disabledReason: String?,
        clientSuggestedNextPaneOnDisableNetworking: String?,
        clientSecret: String
    ) -> Future<FinancialConnectionsSessionManifest> {
        Promise<StripeFinancialConnections.FinancialConnectionsSessionManifest>()
    }

    func fetchNetworkedAccounts(
        clientSecret: String,
        consumerSessionClientSecret: String
    ) -> StripeCore.Future<StripeFinancialConnections.FinancialConnectionsNetworkedAccountsResponse> {
        return Promise<StripeFinancialConnections.FinancialConnectionsNetworkedAccountsResponse>()
    }

    func markLinkVerified(
        clientSecret: String
    ) -> StripeCore.Future<StripeFinancialConnections.FinancialConnectionsSessionManifest> {
        return Promise<StripeFinancialConnections.FinancialConnectionsSessionManifest>()
    }

    func selectNetworkedAccounts(
        selectedAccountIds: [String],
        clientSecret: String,
        consumerSessionClientSecret: String,
        consentAcquired: Bool?
    ) -> StripeCore.Future<StripeFinancialConnections.ShareNetworkedAccountsResponse> {
        return Promise<StripeFinancialConnections.ShareNetworkedAccountsResponse>()
    }

    func consumerSessionLookup(
        emailAddress: String,
        clientSecret: String,
        sessionId: String,
        emailSource: FinancialConnectionsAsyncAPIClient.EmailSource,
        useMobileEndpoints: Bool,
        pane: FinancialConnectionsSessionManifest.NextPane
    ) -> Future<StripeFinancialConnections.LookupConsumerSessionResponse> {
        return Promise<StripeFinancialConnections.LookupConsumerSessionResponse>()
    }

    func consumerSessionStartVerification(
        otpType: String,
        customEmailType: String?,
        connectionsMerchantName: String?,
        consumerSessionClientSecret: String
    ) -> StripeCore.Future<StripeFinancialConnections.ConsumerSessionStartVerificationResponse> {
        return Promise<StripeFinancialConnections.ConsumerSessionStartVerificationResponse>()
    }

    func consumerSessionConfirmVerification(
        otpCode: String,
        otpType: String,
        consumerSessionClientSecret: String
    ) -> StripeCore.Future<StripeFinancialConnections.ConsumerSessionConfirmVerificationResponse> {
        return Promise<StripeFinancialConnections.ConsumerSessionConfirmVerificationResponse>()
    }

    func linkAccountSignUp(
        emailAddress: String,
        phoneNumber: String,
        country: String,
        amount: Int?,
        currency: String?,
        incentiveEligibilitySession: ElementsSessionContext.IntentID?,
        useMobileEndpoints: Bool,
        pane: FinancialConnectionsSessionManifest.NextPane
    ) -> Future<LinkSignUpResponse> {
        return Promise<StripeFinancialConnections.LinkSignUpResponse>()
    }

    func attachLinkConsumerToLinkAccountSession(
        linkAccountSession: String,
        consumerSessionClientSecret: String
    ) -> Future<AttachLinkConsumerToLinkAccountSessionResponse> {
        return Promise<StripeFinancialConnections.AttachLinkConsumerToLinkAccountSessionResponse>()
    }

    func paymentDetails(
        consumerSessionClientSecret: String,
        bankAccountId: String,
        billingAddress: BillingAddress?,
        billingEmail: String?,
        clientAttributionMetadata: STPClientAttributionMetadata?
    ) -> StripeCore.Future<StripeFinancialConnections.FinancialConnectionsPaymentDetails> {
        Promise<StripeFinancialConnections.FinancialConnectionsPaymentDetails>()
    }

    func sharePaymentDetails(
        consumerSessionClientSecret: String,
        paymentDetailsId: String,
        expectedPaymentMethodType: String,
        billingEmail: String?,
        billingPhone: String?,
        allowRedisplay: String?,
        clientAttributionMetadata: STPClientAttributionMetadata?
    ) -> Future<FinancialConnectionsSharePaymentDetails> {
        Promise<StripeFinancialConnections.FinancialConnectionsSharePaymentDetails>()
    }

    func paymentMethods(
        consumerSessionClientSecret: String,
        paymentDetailsId: String,
        billingDetails: ElementsSessionContext.BillingDetails?,
        allowRedisplay: String?,
        clientAttributionMetadata: STPClientAttributionMetadata?
    ) -> StripeCore.Future<StripeFinancialConnections.LinkBankPaymentMethod> {
        Promise<StripeFinancialConnections.LinkBankPaymentMethod>()
    }

    func updateAvailableIncentives(consumerSessionClientSecret: String, sessionID: String, paymentDetailsID: String) -> Future<AvailableIncentives> {
        Promise<AvailableIncentives>()
    }
}
