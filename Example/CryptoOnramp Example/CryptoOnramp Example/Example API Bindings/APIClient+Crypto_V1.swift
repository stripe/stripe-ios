//
//  APIClient+Crypto_V1.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/15/25.
//

import Foundation

extension APIClient {
    func fetchCustomerInfo() async throws -> CustomerInformationResponse {
        let session = try authenticatedSession
        return try await request("customers/\(session.cryptoCustomerId)", bearerToken: session.sessionToken)
    }

    func fetchCustomerWallets() async throws -> CustomerWalletsResponse {
        let session = try authenticatedSession
        return try await request("customers/\(session.cryptoCustomerId)/wallets", bearerToken: session.sessionToken, queryItems: [.pageSize(50)])
    }

    func fetchPaymentTokens() async throws -> PaymentTokensResponse {
        let session = try authenticatedSession
        return try await request("customers/\(session.cryptoCustomerId)/payment_tokens", bearerToken: session.sessionToken, queryItems: [.pageSize(50)])
    }

    func createOnrampSession(requestObject: CreateOnrampSessionRequest) async throws -> CreateOnrampSessionResponse {
        try await request("onramp/sessions", method: .POST, body: requestObject, bearerToken: authenticatedSession.sessionToken)
    }

    @discardableResult
    func refreshQuote(onrampSessionId: String) async throws -> QuoteResponse {
        try await request("onramp/sessions/\(onrampSessionId)/quote", method: .POST, bearerToken: authenticatedSession.sessionToken)
    }

    func checkout(onrampSessionId: String) async throws -> CheckoutResponse {
        try await request("onramp/sessions/\(onrampSessionId)/checkout", method: .POST, bearerToken: authenticatedSession.sessionToken)
    }
}

private extension URLQueryItem {
    static func pageSize(_ value: Int) -> URLQueryItem {
        URLQueryItem(name: "limit", value: String(value))
    }
}
