//
//  APIClient+Auth_V1.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 10/15/25.
//

import Foundation

extension APIClient {
    func fetchConfiguration(livemode: Bool) async throws -> BackendConfiguration {
        try await request("config", queryItems: [URLQueryItem(name: "livemode", value: String(livemode))])
    }

    func createAuthIntent(email: String, livemode: Bool) async throws -> CreateAuthIntentResponse {
        try await request(
            "link/auth_intent",
            method: .POST,
            body: CreateAuthIntentRequest(email: email, livemode: livemode)
        )
    }

    func completeAuthIntent(flowToken: String, cryptoCustomerId: String, email: String, livemode: Bool) async throws {
        let response: CompleteAuthIntentResponse = try await request(
            "link/auth_intent/complete",
            method: .POST,
            body: CompleteAuthIntentRequest(cryptoCustomerId: cryptoCustomerId),
            bearerToken: flowToken
        )

        let backendSession = BackendSession(
            email: email,
            cryptoCustomerId: cryptoCustomerId,
            livemode: livemode,
            sessionToken: response.sessionToken
        )

        setBackendSession(backendSession)
    }

    func createLinkAuthToken() async throws -> CreateLinkAuthTokenResponse {
        try await request("link/auth_token", method: .POST, bearerToken: authenticatedSession.sessionToken)
    }
}
